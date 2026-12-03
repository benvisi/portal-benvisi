"""Build prod_01_preflight.sql and prod_04_postcheck.sql from their templates.

The two read-only scripts the operator pastes into Production embed the ledger mapping and the pinned
baseline, so they are generated from ledger_versions.json (the single source of truth) exactly like the
runner and the recovery report. Edit the .tpl files, never the generated .sql files.

Usage (standard library only):
    python -I scripts/rene-api/prod/build_prod_checks.py          # (re)write
    python -I scripts/rene-api/prod/build_prod_checks.py --check  # verify they are current
"""

from __future__ import annotations

import hashlib
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ledger_versions as lv  # noqa: E402

AQUI = Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]
ALVOS = ["prod_01_preflight", "prod_04_postcheck"]


def preencher(texto: str) -> str:
    valores = {
        "__DIGEST__": lv.digest_sql(),
        "__ROWS9__": str(lv.BASELINE["rows"] + len(lv.ARQUIVOS)),
        "__ROWS__": str(lv.BASELINE["rows"]),
        "__MAX__": lv.BASELINE["max_version"],
        "__DIG__": lv.BASELINE["digest_md5"],
        "__READ_ON__": lv.BASELINE.get("read_on", "the baseline date"),
        "__PARES__": lv.pares_sql(),
        "__VERSOES_VALUES__": ", ".join(f"('{lv.LEDGER[f]}')" for f in lv.ARQUIVOS),
    }
    for k, v in valores.items():
        texto = texto.replace(k, v)
    sobras = [k for k in valores if k in texto]
    if sobras:
        raise SystemExit(f"unreplaced placeholder(s): {sobras}")
    return texto


def construir(nome: str) -> str:
    cab = f"-- GENERATED from {nome}.tpl and ledger_versions.json by build_prod_checks.py. Do not edit by hand.\n"
    return cab + preencher((AQUI / f"{nome}.tpl").read_bytes().decode("utf-8").replace("\r\n", "\n"))


def main() -> int:
    ok = True
    for nome in ALVOS:
        conteudo = construir(nome)
        destino = AQUI / f"{nome}.sql"
        if "--check" in sys.argv[1:]:
            atual = destino.read_text(encoding="utf-8") if destino.exists() else ""
            if atual.replace("\r\n", "\n") != conteudo:
                print(f"STALE: {destino.relative_to(RAIZ)} does not match its template and mapping; rebuild it.", file=sys.stderr)
                ok = False
            else:
                print(f"OK: {destino.relative_to(RAIZ)} is current (sha256 {hashlib.sha256(conteudo.encode()).hexdigest()[:16]}).")
        else:
            with open(destino, "w", encoding="utf-8", newline="\n") as f:
                f.write(conteudo)
            print(f"Wrote {destino.relative_to(RAIZ)} (sha256 {hashlib.sha256(conteudo.encode()).hexdigest()[:16]}).")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
