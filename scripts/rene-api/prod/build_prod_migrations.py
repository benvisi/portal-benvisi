"""Build the consolidated René API Production migration runner (one paste).

Concatenates the nine René migrations, in dependency order, byte-for-byte, into
scripts/rene-api/prod/rene_api_prod_migrations.sql. Each migration keeps its
OWN begin/commit transaction, so a failure stops the run at that migration and
earlier ones stay applied (the post-install query shows what is installed).

The runner starts with a guard that aborts unless this is a fresh install (no
api_config table, none of the nine versions in the migration ledger), so
re-pasting it can never re-apply the migrations. It also refuses to start unless
the ledger (supabase_migrations.schema_migrations) exists and already holds
versions in the project's manual convention (YYYYMMDD_NNN, version + name only,
as backfilled in 2026-08), so history is never written in a format that differs
from the existing one. Each version is recorded INSIDE ITS OWN migration's transaction, as the statement
immediately before that migration's final `commit;`, so the schema change and its
history row commit together or not at all (never a migration without its row, never a row
for a migration that failed, never twice). The migration files themselves are unchanged and
the manifest hashes are of the unmodified sources. It ends
with a read-only verification. It sets NO environment: api_config.ambiente stays
'nao_configurado' (activation is prod_03_ativar.sql, a separate step).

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

RAIZ = Path(__file__).resolve().parents[3]
SAIDA = RAIZ / "scripts/rene-api/prod/rene_api_prod_migrations.sql"
VERSOES = ["20261127_101", "20261130_201", "20261130_301", "20261130_401", "20261130_501",
           "20261201_101", "20261201_201", "20261201_301", "20261202_101"]

GUARDA = """do $$
begin
  if to_regclass('public.api_config') is not null then
    raise exception 'ABORTADO: the René API is already installed (api_config exists). Do not re-run the migrations; use prod_04_postcheck.sql to inspect.';
  end if;
  if to_regclass('supabase_migrations.schema_migrations') is null then
    raise exception 'ABORTADO: migration ledger not found (supabase_migrations.schema_migrations)';
  end if;
  if not exists (select 1 from supabase_migrations.schema_migrations where version ~ '^[0-9]{8}_[0-9]{3}$') then
    raise exception 'ABORTADO: the ledger has no YYYYMMDD_NNN versions; its convention differs from the manual one, decide before registering';
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations where version = any(array[__VERSOES__])) then
    raise exception 'ABORTADO: one of these migration versions is already in the ledger';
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
       (select count(*) from supabase_migrations.schema_migrations where version = any(array[__VERSOES__])) as ledger_esperado_9;
"""


class ErroBuild(Exception):
    pass


def sem_comentarios(texto: str) -> list[str]:
    return [l.strip() for l in texto.splitlines() if l.strip() and not l.strip().startswith("--")]


def registro(versao: str, nome: str) -> str:
    return ("insert into supabase_migrations.schema_migrations (version, name)\n"
            f"select '{versao}', '{nome}'\n"
            f"where not exists (select 1 from supabase_migrations.schema_migrations where version = '{versao}');\n")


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
        manifesto.append(f"--   {v}  sha256 {hashlib.sha256(texto.encode()).hexdigest()[:16]}  {achados[0].name}")
        nome = achados[0].stem[len(v) + 1:]
        partes.append(f"-- ===== BEGIN {achados[0].name} =====\n{com_registro(texto, v, nome)}\n-- ===== END {achados[0].name} =====\n")
    cab = ("-- René API: Production migration runner (generated; do not edit by hand).\n"
           "-- Paste into the PRODUCTION SQL editor only after prod_01_preflight.sql is all PASS.\n"
           "-- Nothing is activated: api_config.ambiente stays 'nao_configurado'.\n"
           "-- Manifest (sources are checked by build_prod_migrations.py --check):\n"
           + "\n".join(manifesto) + "\n\n")
    lista = ", ".join(f"'{v}'" for v in VERSOES)
    return (cab + GUARDA.replace("__VERSOES__", lista) + "\n" + "\n".join(partes) + "\n"
            + VERIFICACAO.replace("__VERSOES__", lista))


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
