"""Generate a René API credential locally (Portal Benvisi API, Slice 0).

The plaintext credential is written ONLY to the output file you choose (outside
the Git repository) and is never printed. The script prints the SQL statement
to run in the QA SQL editor, which contains only the non-secret identifier and
the SHA-256 hash, so plaintext never reaches the database, logs or reports.

Usage (QA is the default; Production is never implied):
    python -I scripts/rene-api/gerar_credencial.py --saida /secure/path/rene_qa.env
    python -I scripts/rene-api/gerar_credencial.py --ambiente prod --confirmo-producao         --saida /secure/path/rene_prod.env

The identifier prefix (rene_qa_ / rene_prod_) must match api_config.ambiente in
the database that receives the SQL, or provisioning fails closed. Production
credentials start short-lived (3 days by default) and status-only; the database
enforces the same limits until a prod credential has authenticated on `status`.
Widening (--ampliada) is for the rotation step after that proof.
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


def novo_token(ambiente: str, segredo: str | None = None) -> tuple[str, str, str]:
    """Return (identifier, token, sha256 hex). `segredo` is for tests only."""
    if ambiente not in ("qa", "prod"):
        raise ValueError("ambiente must be 'qa' or 'prod'")
    identificador = f"rene_{ambiente}_{secrets.token_hex(4)}"
    segredo = segredo or secrets.token_urlsafe(32)  # 32 random bytes -> 43 url-safe chars
    token = f"{identificador}.{segredo}"
    if not re.fullmatch(rf"rene_{ambiente}_[0-9a-f]{{8}}\.[A-Za-z0-9_-]{{43}}", token):
        raise ValueError("generated credential has the wrong format")
    return identificador, token, hashlib.sha256(token.encode("utf-8")).hexdigest()


def validar_producao(escopos: list[str], validade_dias: int, ampliada: bool) -> str | None:
    """Production guard rails; returns an error message or None."""
    if not ampliada and (escopos != ["status"] or validade_dias > 7):
        return ("production credentials start status-only and at most 7 days; "
                "use --ampliada only for the rotation step after the status-only credential was proven")
    return None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--saida", required=True, type=Path, help="New file that will hold RENE_API_KEY=... (must not exist, must be outside any Git repository)")
    parser.add_argument("--ambiente", choices=["qa", "prod"], default="qa", help="Target environment (default: qa; prod needs --confirmo-producao)")
    parser.add_argument("--confirmo-producao", action="store_true", help="Required with --ambiente prod")
    parser.add_argument("--ampliada", action="store_true", help="Production only: allow more than status or more than 7 days (rotation after the status-only proof)")
    parser.add_argument("--escopos", default="status", help="Comma-separated scopes (default: status)")
    parser.add_argument("--validade-dias", type=int, default=None, help="1-90 (default: 30 for qa, 3 for prod)")
    parser.add_argument("--rotulo", default=None, help="Human-readable label (max 80 chars)")
    args = parser.parse_args()

    if args.ambiente == "prod" and not args.confirmo_producao:
        parser.error("--ambiente prod requires --confirmo-producao")
    if args.ambiente == "qa" and (args.confirmo_producao or args.ampliada):
        parser.error("--confirmo-producao and --ampliada apply to --ambiente prod only")
    if args.validade_dias is None:
        args.validade_dias = 3 if args.ambiente == "prod" else 30
    if args.rotulo is None:
        args.rotulo = "René Produção" if args.ambiente == "prod" else "René QA"

    escopos = [e.strip() for e in args.escopos.split(",") if e.strip()]
    desconhecidos = set(escopos) - ESCOPOS_CONHECIDOS
    if not escopos or desconhecidos:
        parser.error(f"invalid scopes: {sorted(desconhecidos) or 'none given'}")
    if not 1 <= args.validade_dias <= 90:
        parser.error("--validade-dias must be between 1 and 90")
    if args.ambiente == "prod":
        erro = validar_producao(escopos, args.validade_dias, args.ampliada)
        if erro:
            parser.error(erro)
    if not 1 <= len(args.rotulo) <= 80 or not re.fullmatch(r"[\w .\-()À-ÿ]+", args.rotulo):
        parser.error("--rotulo must be 1-80 letters, digits, spaces or . - ( )")

    saida = args.saida.expanduser().resolve()
    if saida.exists():
        parser.error(f"{saida} already exists; refusing to overwrite")
    if not saida.parent.is_dir():
        parser.error(f"directory {saida.parent} does not exist")
    if raiz_git(saida.parent) is not None:
        parser.error("output file must be outside any Git repository")

    identificador, token, token_hash = novo_token(args.ambiente)

    fd = os.open(saida, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as arquivo:
        arquivo.write(f"RENE_API_KEY={token}\n")
    del token

    escopos_sql = "array[" + ", ".join(literal_sql(e) for e in escopos) + "]"
    print(f"Credential written to: {saida}")
    print(f"Identifier (not secret): {identificador}")
    print()
    destino = "PRODUCTION" if args.ambiente == "prod" else "QA"
    print(f"Run in the {destino} SQL editor ONLY (contains only the hash). The database refuses it if its environment is not '{args.ambiente}':")
    print(
        f"select public.api_provisionar_credencial({literal_sql(identificador)}, "
        f"{literal_sql(token_hash)}, {escopos_sql}, {literal_sql(args.rotulo)}, {args.validade_dias});"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
