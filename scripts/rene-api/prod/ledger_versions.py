"""Single source of truth for the Production ledger registration of the nine René migrations.

Reads ledger_versions.json, validates it, and exposes it to every builder and test:
  ARQUIVOS   the nine migration file prefixes, in application (dependency) order
  LEDGER     file prefix -> 14-digit ledger version
  NOME       file prefix -> ledger name (the migration file name without .sql)
  BASELINE   the pinned state of Production's ledger the mapping was made against
Nothing here touches a database.
"""

from __future__ import annotations

import json
import re
from pathlib import Path

AQUI = Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]


class ErroLedger(SystemExit):
    pass


def _carregar():
    dados = json.loads((AQUI / "ledger_versions.json").read_text(encoding="utf-8"))
    base = dados["baseline"]
    mig = dados["migrations"]
    if len(mig) != 9:
        raise ErroLedger("ledger_versions.json must map exactly nine migrations")
    for chave in ("rows", "max_version", "digest_md5"):
        if chave not in base:
            raise ErroLedger(f"baseline.{chave} missing")
    if not re.fullmatch(r"[0-9]{14}", base["max_version"]) or not re.fullmatch(r"[0-9a-f]{32}", base["digest_md5"]):
        raise ErroLedger("baseline max_version / digest_md5 malformed")
    arquivos, ledger, nome = [], {}, {}
    anterior = base["max_version"]
    for m in mig:
        f, v = m["file"], m["ledger_version"]
        if not re.fullmatch(r"[0-9]{14}", v):
            raise ErroLedger(f"{f}: ledger version {v} is not a 14-digit timestamp")
        if v <= anterior:
            raise ErroLedger(f"{f}: ledger version {v} must be strictly greater than the previous one ({anterior}) and than the baseline")
        achados = sorted((RAIZ / "supabase/migrations").glob(f"{f}_*.sql"))
        if len(achados) != 1:
            raise ErroLedger(f"{f}: expected exactly one migration file, found {len(achados)}")
        arquivos.append(f)
        ledger[f] = v
        nome[f] = achados[0].stem
        anterior = v
    if len(set(arquivos)) != 9:
        raise ErroLedger("duplicate migration in ledger_versions.json")
    return arquivos, ledger, nome, base


ARQUIVOS, LEDGER, NOME, BASELINE = _carregar()


def pares_sql() -> str:
    """('version', 'name'), ... for use in a VALUES list."""
    return ", ".join(f"('{LEDGER[f]}', '{NOME[f]}')" for f in ARQUIVOS)


def versoes_sql() -> str:
    return ", ".join(f"'{LEDGER[f]}'" for f in ARQUIVOS)


def nomes_sql() -> str:
    return ", ".join(f"'{NOME[f]}'" for f in ARQUIVOS)


def digest_sql(tabela: str = "supabase_migrations.schema_migrations") -> str:
    return f"md5(string_agg(version || '|' || coalesce(name, ''), ';' order by version collate \"C\"))"
