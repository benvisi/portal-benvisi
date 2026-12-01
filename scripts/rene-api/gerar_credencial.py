"""Generate a René API credential locally (Portal Benvisi API, Slice 0).

The plaintext credential is written ONLY to the output file you choose (outside
the Git repository) and is never printed. The script prints the SQL statement
to run in the QA SQL editor, which contains only the non-secret identifier and
the SHA-256 hash, so plaintext never reaches the database, logs or reports.

Usage:
    python -I scripts/rene-api/gerar_credencial.py --saida /secure/path/rene_qa.env

Slice 0 supports QA credentials only (the database refuses anything else).
Standard library only.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import secrets
import subprocess
import sys
from pathlib import Path

ESCOPOS_CONHECIDOS = {
    "status", "catalogo", "termos_busca", "vendas", "atendimentos", "desempenho",
    "checklist", "escala", "operacoes", "embalagens", "treinamentos",
}


def raiz_git(caminho: Path) -> Path | None:
    try:
        saida = subprocess.run(
            ["git", "-C", str(caminho), "rev-parse", "--show-toplevel"],
            capture_output=True,
            text=True,
            check=True,
        )
    except (OSError, subprocess.CalledProcessError):
        return None
    return Path(saida.stdout.strip()).resolve()


def literal_sql(valor: str) -> str:
    return "'" + valor.replace("'", "''") + "'"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--saida", required=True, type=Path, help="New file that will hold RENE_API_KEY=... (must not exist, must be outside any Git repository)")
    parser.add_argument("--escopos", default="status", help="Comma-separated scopes (default: status)")
    parser.add_argument("--validade-dias", type=int, default=30, help="1-90 (default: 30)")
    parser.add_argument("--rotulo", default="René QA", help="Human-readable label (max 80 chars)")
    args = parser.parse_args()

    escopos = [e.strip() for e in args.escopos.split(",") if e.strip()]
    desconhecidos = set(escopos) - ESCOPOS_CONHECIDOS
    if not escopos or desconhecidos:
        parser.error(f"invalid scopes: {sorted(desconhecidos) or 'none given'}")
    if not 1 <= args.validade_dias <= 90:
        parser.error("--validade-dias must be between 1 and 90")
    if not 1 <= len(args.rotulo) <= 80 or not re.fullmatch(r"[\w .\-()À-ÿ]+", args.rotulo):
        parser.error("--rotulo must be 1-80 letters, digits, spaces or . - ( )")

    saida = args.saida.expanduser().resolve()
    if saida.exists():
        parser.error(f"{saida} already exists; refusing to overwrite")
    if not saida.parent.is_dir():
        parser.error(f"directory {saida.parent} does not exist")
    if raiz_git(saida.parent) is not None:
        parser.error("output file must be outside any Git repository")

    identificador = f"rene_qa_{secrets.token_hex(4)}"
    segredo = secrets.token_urlsafe(32)  # 32 random bytes -> 43 url-safe chars
    token = f"{identificador}.{segredo}"
    assert re.fullmatch(r"rene_qa_[0-9a-f]{8}\.[A-Za-z0-9_-]{43}", token)
    token_hash = hashlib.sha256(token.encode("utf-8")).hexdigest()

    fd = os.open(saida, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as arquivo:
        arquivo.write(f"RENE_API_KEY={token}\n")
    del token, segredo

    escopos_sql = "array[" + ", ".join(literal_sql(e) for e in escopos) + "]"
    print(f"Credential written to: {saida}")
    print(f"Identifier (not secret): {identificador}")
    print()
    print("Run in the QA SQL editor (contains only the hash):")
    print(
        f"select public.api_provisionar_credencial({literal_sql(identificador)}, "
        f"{literal_sql(token_hash)}, {escopos_sql}, {literal_sql(args.rotulo)}, {args.validade_dias});"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
