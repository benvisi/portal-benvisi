"""Build the consolidated René API Production migration runner (one paste).

Concatenates the ten René migrations, in dependency order, byte-for-byte, into
scripts/rene-api/prod/rene_api_prod_migrations.sql. Each migration keeps its
OWN begin/commit transaction, so a failure stops the run at that migration and
earlier ones stay applied (the post-install query shows what is installed).

The runner starts with a guard that aborts unless this is a fresh install (no
api_config table) and Production's migration ledger (supabase_migrations.schema_migrations)
is EXACTLY the pinned baseline (row count, latest version and a digest of every
version|name pair, all recorded in ledger_versions.json) with none of the ten versions or
names present. If another Portal release was registered since the baseline was read, the guard
aborts: versions are never reassigned at execution time. Each migration is recorded under its
fixed 14-digit ledger version (ledger_versions.json, the single source of truth) INSIDE ITS OWN
transaction, as the statements immediately before that migration's final `commit;`, so the schema
change and its history row commit together or not at all (never a migration without its row,
never a row for a migration that failed). A pre-existing version or name aborts and rolls the
migration back. The migration files themselves are unchanged and the manifest hashes are of the
unmodified sources. It ends with a read-only verification. It sets NO environment:
api_config.ambiente stays 'nao_configurado' (activation is prod_03_ativar.sql, a separate step).

The build refuses to write when a migration does not start with `begin;`, does
not end with `commit;`, or contains a top-level ROLLBACK.

Usage (standard library only):
    python -I scripts/rene-api/prod/build_prod_migrations.py          # (re)write runner
    python -I scripts/rene-api/prod/build_prod_migrations.py --check  # verify it is current
"""

from __future__ import annotations

import hashlib
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ledger_versions as lv  # noqa: E402  (single source of truth for ledger versions and names)

RAIZ = Path(__file__).resolve().parents[3]
SAIDA = RAIZ / "scripts/rene-api/prod/rene_api_prod_migrations.sql"
VERSOES = lv.ARQUIVOS  # migration file prefixes, in application order
NL = chr(10)

GUARDA = """do $$
declare
  v_n bigint;
  v_max text;
  v_dig text;
begin
  if to_regclass('public.api_config') is not null then
    raise exception 'ABORTADO: the René API is already installed (api_config exists). Do not re-run the migrations; use prod_04_postcheck.sql to inspect.';
  end if;
  if to_regclass('supabase_migrations.schema_migrations') is null then
    raise exception 'ABORTADO: migration ledger not found (supabase_migrations.schema_migrations)';
  end if;
  select count(*), max(version collate "C"), __DIGEST__
    into v_n, v_max, v_dig
  from supabase_migrations.schema_migrations;
  if v_n is distinct from __ROWS__ or v_max is distinct from '__MAX__' or v_dig is distinct from '__DIG__' then
    raise exception 'ABORTADO: the migration ledger is not the pinned baseline (rows %, latest %, digest %). Another release may have been registered. Do not paste this runner: review the new rows, then re-baseline ledger_versions.json and rebuild (runbook, "If the baseline changed").', v_n, v_max, v_dig;
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations l join (values __PARES__) m(v, n) on l.version = m.v or l.name = m.n) then
    raise exception 'ABORTADO: a René migration version or name is already in the ledger';
  end if;
  if not exists (select 1 from pg_constraint where conname = 'funcionarios_cargo_check' and pg_get_constraintdef(oid) like '%Observador%') then
    raise exception 'ABORTADO: Card #48 (20261127_001) is not applied';
  end if;
end;
$$;
"""

VERIFICACAO = r"""-- Read-only verification of the install (nothing here activates anything).
select (select count(*) from pg_proc where proname like 'rene\_%' and pronamespace = 'public'::regnamespace) as rene_endpoints_esperado_19,
       (select count(*) from public.api_endpoints where ativo) as endpoints_ativos_esperado_19,
       (select count(*) from public.api_escopos) as escopos_esperado_11,
       (select ambiente from public.api_config) as ambiente_esperado_nao_configurado,
       (select count(*) from public.api_credenciais) as credenciais_esperado_0,
       position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef('public.api_provisionar_credencial(text,text,text[],text,int,text)'::regprocedure)) > 0 as provisionamento_prod_ok,
       (select count(*) from supabase_migrations.schema_migrations l join (values __PARES__) m(v, n) on l.version = m.v and l.name = m.n) as ledger_esperado_10,
       (select count(*) from supabase_migrations.schema_migrations) as ledger_linhas_esperado___ROWS9__;
"""


class ErroBuild(Exception):
    pass


def sem_comentarios(texto: str) -> list[str]:
    return [l.strip() for l in texto.splitlines() if l.strip() and not l.strip().startswith("--")]


def registro(versao: str, nome: str) -> str:
    """Ledger registration, run inside the migration's transaction. A pre-existing version OR name
    raises (rolling the whole migration back); there is no silent skip and no overwrite."""
    return (f"""do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '{versao}' or name = '{nome}') then
    raise exception 'ABORTADO: ledger already holds version {versao} or name {nome}; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('{versao}', '{nome}');
""")


MARCA = "-- ledger entry: same transaction as the migration; commits with it or not at all\n"


def com_registro(texto: str, versao: str, nome: str) -> str:
    """Insert the ledger registration immediately before the migration's final top-level `commit;`."""
    linhas = texto.rstrip().split("\n")
    idx = [i for i, l in enumerate(linhas) if l.strip().lower() == "commit;"]
    if not idx or any(l.strip() and not l.strip().startswith("--") for l in linhas[idx[-1] + 1:]):
        raise ErroBuild(f"{versao}: the final commit; is not the last statement")
    corpo = "\n".join(linhas[:idx[-1]])
    return corpo + "\n" + MARCA + registro(versao, nome) + "\n".join(linhas[idx[-1]:])


def construir() -> str:
    partes = []
    manifesto = []
    for v in VERSOES:
        achados = sorted((RAIZ / "supabase/migrations").glob(f"{v}_*.sql"))
        if len(achados) != 1:
            raise ErroBuild(f"expected exactly one migration for {v}, found {len(achados)}")
        texto = achados[0].read_bytes().decode("utf-8").replace("\r\n", "\n")
        linhas = sem_comentarios(texto)
        if linhas[0].lower() != "begin;" or linhas[-1].lower() != "commit;":
            raise ErroBuild(f"{achados[0].name} must start with begin; and end with commit;")
        if any(re.fullmatch(r"rollback;", l, re.I) for l in linhas):
            raise ErroBuild(f"{achados[0].name} contains a top-level ROLLBACK")
        manifesto.append(f"--   {v}  ledger {lv.LEDGER[v]}  sha256 {hashlib.sha256(texto.encode()).hexdigest()[:16]}  {achados[0].name}")
        partes.append(f"-- ===== BEGIN {achados[0].name} =====\n{com_registro(texto, lv.LEDGER[v], lv.NOME[v])}\n-- ===== END {achados[0].name} =====\n")
    cab = ("-- René API: Production migration runner (generated; do not edit by hand).\n"
           "-- Paste into the PRODUCTION SQL editor only after prod_01_preflight.sql is all PASS.\n"
           "-- Nothing is activated: api_config.ambiente stays 'nao_configurado'.\n"
           "-- Manifest (sources are checked by build_prod_migrations.py --check):\n"
           + "\n".join(manifesto) + "\n\n")
    guarda = (GUARDA.replace("__DIGEST__", lv.digest_sql()).replace("__ROWS__", str(lv.BASELINE["rows"]))
              .replace("__MAX__", lv.BASELINE["max_version"]).replace("__DIG__", lv.BASELINE["digest_md5"])
              .replace("__PARES__", lv.pares_sql()))
    verificacao = (VERIFICACAO.replace("__PARES__", lv.pares_sql())
                   .replace("__ROWS9__", str(lv.BASELINE["rows"] + len(lv.ARQUIVOS))))
    return cab + guarda + NL + NL.join(partes) + NL + verificacao


def main() -> int:
    try:
        conteudo = construir()
    except ErroBuild as e:
        print(f"BUILD FAILED: {e}", file=sys.stderr)
        return 1
    if "--check" in sys.argv[1:]:
        atual = SAIDA.read_text(encoding="utf-8") if SAIDA.exists() else ""
        if atual.replace("\r\n", "\n") != conteudo:
            print("STALE: runner does not match its sources; rebuild it.", file=sys.stderr)
            return 1
        print(f"OK: {SAIDA.relative_to(RAIZ)} is current (sha256 {hashlib.sha256(conteudo.encode()).hexdigest()[:16]}).")
        return 0
    with open(SAIDA, "w", encoding="utf-8", newline="\n") as f:
        f.write(conteudo)
    print(f"Wrote {SAIDA.relative_to(RAIZ)} ({len(conteudo) // 1024} KB, sha256 {hashlib.sha256(conteudo.encode()).hexdigest()[:16]}).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
