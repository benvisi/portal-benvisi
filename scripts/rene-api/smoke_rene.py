"""René API smoke test for the end-to-end QA integration (stdlib only).

Runs on René's machine. The credential is read from the RENE_API_KEY
environment variable (injected by René's secret input) or, alternatively,
from a key file (--arquivo). It is sent ONLY in the X-Rene-Api-Key header and
never printed; only the non-secret identifier is shown.

Environment:
    RENE_API_URL       https://fupdeihsucacsprunljk.supabase.co   (QA, not secret)
    RENE_API_ANON_KEY  QA publishable key, sent in the apikey header (not secret)
    RENE_API_KEY       René's credential (SECRET; omit when using --arquivo)

Usage:
    python3 -I smoke_rene.py --etapa a
    python3 -I smoke_rene.py --etapa b
    python3 -I smoke_rene.py --revogada
    python3 -I smoke_rene.py --arquivo ~/.config/rene-api/qa-a.env --etapa a

Exit code 0 = every check PASS.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import stat
import sys
import urllib.error
import urllib.request
from pathlib import Path

TODOS_ESCOPOS = sorted([
    "atendimentos", "catalogo", "checklist", "desempenho", "embalagens", "escala",
    "operacoes", "status", "termos_busca", "treinamentos", "vendas",
])


FORMATO = re.compile(r"rene_qa_[0-9a-f]{8}\.[A-Za-z0-9_-]{43}")


def validar(chave: str) -> str:
    if not FORMATO.fullmatch(chave):  # never echo the value
        raise SystemExit("FAIL: credential has the wrong format (expected rene_qa_<8 hex>.<43 chars>); re-enter it")
    return chave


def ler_chave(caminho: Path) -> str:
    info = caminho.stat()
    if os.name == "posix" and info.st_mode & (stat.S_IRWXG | stat.S_IRWXO):
        raise SystemExit(f"FAIL: {caminho} is readable by group/others; run: chmod 600 {caminho}")
    for linha in caminho.read_text(encoding="utf-8").splitlines():
        if linha.startswith("RENE_API_KEY="):
            return linha.split("=", 1)[1].strip()
    raise SystemExit("FAIL: RENE_API_KEY= line not found in the key file")


def chamar(url: str, anon: str, endpoint: str, chave: str | None, corpo: dict | None = None) -> tuple[int, dict]:
    req = urllib.request.Request(f"{url}/rest/v1/rpc/{endpoint}", data=json.dumps(corpo or {}).encode(), method="POST")
    req.add_header("apikey", anon)
    req.add_header("Content-Type", "application/json")
    if chave is not None:
        req.add_header("X-Rene-Api-Key", chave)
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e:  # never include request headers in output
        try:
            return e.code, json.loads(e.read())
        except ValueError:
            return e.code, {}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--arquivo", type=Path, help="key file written by gerar_credencial.py (default: read RENE_API_KEY)")
    modo = ap.add_mutually_exclusive_group(required=True)
    modo.add_argument("--etapa", choices=["a", "b"], help="a: status-only credential; b: all 11 scopes")
    modo.add_argument("--revogada", action="store_true", help="expect the credential to be rejected")
    args = ap.parse_args()

    url = os.environ["RENE_API_URL"].rstrip("/")
    anon = os.environ["RENE_API_ANON_KEY"]
    if "fupdeihsucacsprunljk" not in url:
        raise SystemExit("FAIL: RENE_API_URL is not the QA project")
    if args.arquivo:
        chave = validar(ler_chave(args.arquivo.expanduser()))
    else:
        chave = os.environ.get("RENE_API_KEY", "").strip()
        if not chave:
            raise SystemExit("FAIL: RENE_API_KEY is not set (inject it with René's secret input)")
        validar(chave)
    identificador = chave.split(".", 1)[0]
    print(f"Credential identifier (not secret): {identificador}")

    resultados: list[tuple[str, bool, str]] = []

    def checar(nome: str, ok: bool, detalhe: str = "") -> None:
        resultados.append((nome, ok, detalhe))

    if args.revogada:
        st, r = chamar(url, anon, "rene_status", chave)
        checar("revoked credential rejected", st == 200 and r.get("erro") == "NAO_AUTENTICADO", f"http {st} erro={r.get('erro')}")
    else:
        st, r = chamar(url, anon, "rene_status", None)
        checar("no credential -> NAO_AUTENTICADO", st == 200 and r.get("erro") == "NAO_AUTENTICADO", f"http {st} erro={r.get('erro')}")

        st, r = chamar(url, anon, "rene_status", chave)
        d = r.get("dados") or {}
        cred = d.get("credencial") or {}
        esperado = ["status"] if args.etapa == "a" else TODOS_ESCOPOS
        checar("rene_status ok", st == 200 and r.get("ok") is True, f"http {st} erro={r.get('erro')}")
        checar("identity René / Assistente", d.get("identidade") == {"apelido": "René", "cargo": "Assistente"}, json.dumps(d.get("identidade"), ensure_ascii=False))
        checar("environment qa + identifier", cred.get("ambiente") == "qa" and cred.get("identificador") == identificador, f"{cred.get('ambiente')} {cred.get('identificador')}")
        checar(f"scopes = {esperado if args.etapa == 'a' else 'all 11'}", sorted(cred.get("escopos") or []) == esperado, json.dumps(cred.get("escopos")))
        lim = d.get("limites") or {}
        checar("limits 60/min, 3000/day", lim.get("por_minuto") == 60 and lim.get("por_dia") == 3000, json.dumps(lim))
        print(f"  expires at: {cred.get('expira_em')}")

        st, r = chamar(url, anon, "rene_catalogo_buscar", chave, {"p_termo": "camisa polo demo", "p_limite": 5})
        if args.etapa == "a":
            checar("catalogo without scope -> ESCOPO_NEGADO", st == 200 and r.get("erro") == "ESCOPO_NEGADO", f"http {st} erro={r.get('erro')}")
        else:
            checar("catalogo with scope -> ok", st == 200 and r.get("ok") is True, f"http {st} erro={r.get('erro')} itens={(r.get('dados') or {}).get('quantidade')}")

    falhas = 0
    for nome, ok, detalhe in resultados:
        print(f"{'PASS' if ok else 'FAIL'}  {nome}  {detalhe if not ok else ''}".rstrip())
        falhas += not ok
    print(f"{len(resultados) - falhas}/{len(resultados)} PASS")
    return 1 if falhas else 0


if __name__ == "__main__":
    sys.exit(main())
