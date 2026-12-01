"""Build the rolled-back dry run of the René end-to-end QA dataset.

dataset_dryrun.sql = one transaction that
  0. inserts decoy rows that cleanup must preserve (dataset_dryrun_decoys.sql),
  1. fingerprints every table the dataset touches (md5 of all rows),
  2. runs dataset_apply.sql, dataset_verify.sql and dataset_cleanup.sql
     (their bodies, without their own begin/commit/rollback),
  3. asserts every fingerprint is identical again (exact restoration),
  4. ROLLBACK — nothing persists, even on success.

Usage (standard library only):
    python -I scripts/rene-api/qa/e2e/build_dataset_dryrun.py          # (re)write
    python -I scripts/rene-api/qa/e2e/build_dataset_dryrun.py --check  # verify current
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

PASTA = Path(__file__).resolve().parent
SAIDA = PASTA / "dataset_dryrun.sql"
FONTES = [("APPLY", "dataset_apply.sql", "commit;"), ("VERIFY", "dataset_verify.sql", "rollback;"), ("CLEANUP", "dataset_cleanup.sql", "commit;")]

TABELAS = [
    "funcionarios", "estoque_atual", "estoque_barcodes", "estoque_precos_atual", "estoque_cores_mapeamento", "estoque_termos_busca",
    "vendas_diarias_loja", "vendas_diarias_vendedor", "atendimentos", "atendimento_clientes", "atendimento_checklists",
    "checklist_pendencias", "checklist_pendencia_resolucoes", "checklist_conclusoes_avulsas", "escala_publicacoes", "escala_entradas",
    "turno_presenca", "lista_vez_fila", "lista_vez_eventos", "limpeza_atribuicoes", "estoque_organizacao_atribuicoes",
    "contagens", "contagem_itens",
]
# api_* tables are excluded on purpose: the verify step provisions a temporary
# credential and writes audit rows, and cleanup never deletes audit evidence.


def corpo(nome: str, fim: str) -> str:
    texto = (PASTA / nome).read_text(encoding="utf-8").replace("\r\n", "\n")
    linhas = texto.split("\n")
    inicio = next(i for i, l in enumerate(linhas) if l.strip() == "begin;")
    final = max(i for i, l in enumerate(linhas) if l.strip() == fim)
    meio = linhas[inicio + 1:final]
    if any(re.fullmatch(r"\s*(begin|commit|rollback)\s*;\s*", l, re.I) for l in meio):
        raise SystemExit(f"BUILD FAILED: {nome} has transaction control inside its body")
    return "\n".join(meio).strip("\n")


def construir() -> str:
    impressao = "\n  union all ".join(
        f"select '{t}', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.{t} x), ''))" for t in TABELAS
    )
    partes = [
        "-- GENERATED FILE — do not edit. Rebuild: python -I scripts/rene-api/qa/e2e/build_dataset_dryrun.py",
        "-- René end-to-end QA dataset: DRY RUN (apply + verify + cleanup, then exact-restoration",
        "-- check). One transaction, ROLLED BACK: nothing persists. QA project only.",
        "-- Expected: \"Success. No rows returned\".",
        "begin;",
        "",
        "-- ===== DECOYS (unrelated rows cleanup must preserve): dataset_dryrun_decoys.sql =====",
        corpo("dataset_dryrun_decoys.sql", "rollback;"),
        "",
        "create temp table dryrun_antes on commit drop as",
        "  " + impressao + ";",
        "",
    ]
    for rotulo, nome, fim in FONTES:
        partes += [f"-- ===== {rotulo}: {nome} =====", corpo(nome, fim), ""]
    partes += [
        "-- ===== Exact restoration =====",
        "do $$",
        "declare v_dif text;",
        "begin",
        "  select string_agg(a.t, ', ') into v_dif",
        "  from dryrun_antes a(t, h)",
        "  join (",
        "  " + impressao,
        "  ) d(t, h) using (t)",
        "  where a.h is distinct from d.h;",
        "  assert v_dif is null, 'DRYRUN tables not restored exactly: ' || v_dif;",
        "end;",
        "$$;",
        "",
        "rollback;",
        "",
    ]
    return "\n".join(partes)


def main() -> int:
    conteudo = construir()
    if "--check" in sys.argv[1:]:
        atual = SAIDA.read_text(encoding="utf-8").replace("\r\n", "\n") if SAIDA.exists() else ""
        if atual != conteudo:
            print("STALE: dataset_dryrun.sql does not match its sources; rebuild.", file=sys.stderr)
            return 1
        print("OK: dataset_dryrun.sql is current.")
        return 0
    with open(SAIDA, "w", encoding="utf-8", newline="\n") as f:
        f.write(conteudo)
    print(f"Wrote {SAIDA.name} ({len(conteudo) // 1024} KB).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
