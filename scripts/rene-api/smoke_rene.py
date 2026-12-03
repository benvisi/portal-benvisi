"""René API smoke test for the end-to-end QA integration (stdlib only).

Runs on René's machine. The credential is read from the RENE_API_KEY
environment variable (injected by René's secret input) or, alternatively,
from a key file (--arquivo). It is sent ONLY in the X-Rene-Api-Key header and
never printed; only the non-secret identifier is shown.

Environment:
    RENE_API_URL       https://<project>.supabase.co (not secret); must be exactly the
                       project of the chosen environment (QA or Production)
    RENE_API_ANON_KEY  that project's publishable key, sent in the apikey header (not secret)
    RENE_API_KEY       René's credential (SECRET; omit when using --arquivo)

The environment is NEVER inferred from the URL or the key. --ambiente defaults to
qa; Production needs --ambiente prod, and then the URL host, the credential prefix
(rene_prod_) and the environment reported by the API must all be Production, or the
test stops before sending anything (fail closed).

Usage:
    python3 -I smoke_rene.py --etapa a
    python3 -I smoke_rene.py --etapa b                  (QA only: all 11 scopes, fictional fixtures)
    python3 -I smoke_rene.py --etapa aprovada --escopos status,vendas
    python3 -I smoke_rene.py --ambiente prod --etapa a
    python3 -I smoke_rene.py --ambiente prod --etapa aprovada --escopos status,vendas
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
import urllib.parse
import urllib.request
from pathlib import Path

TODOS_ESCOPOS = sorted([
    "atendimentos", "catalogo", "checklist", "desempenho", "embalagens", "escala",
    "operacoes", "status", "termos_busca", "treinamentos", "vendas",
])


PROJETOS = {"qa": "fupdeihsucacsprunljk", "prod": "ugfogsseikupsfqqznzi"}


def formato(ambiente: str) -> re.Pattern[str]:
    return re.compile(rf"rene_{ambiente}_[0-9a-f]{{8}}\.[A-Za-z0-9_-]{{43}}")


def validar(chave: str, ambiente: str = "qa") -> str:
    if not formato(ambiente).fullmatch(chave):  # never echo the value
        raise SystemExit(f"FAIL: credential does not match environment '{ambiente}' (expected rene_{ambiente}_<8 hex>.<43 chars>); re-enter the right one")
    return chave


def validar_url(url: str, ambiente: str) -> str:
    """The host must be exactly <project of the environment>.supabase.co over https."""
    partes = urllib.parse.urlsplit(url)
    if partes.scheme != "https" or partes.hostname != f"{PROJETOS[ambiente]}.supabase.co" or partes.port or partes.path not in ("", "/") or partes.username:
        raise SystemExit(f"FAIL: RENE_API_URL is not the {ambiente.upper()} project; refusing to send anything")
    return f"https://{partes.hostname}"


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
    modo.add_argument("--etapa", choices=["a", "b", "aprovada"], help="a: status-only credential; b: all 11 scopes (QA only); aprovada: exactly the scopes in --escopos")
    modo.add_argument("--revogada", action="store_true", help="expect the credential to be rejected")
    ap.add_argument("--ambiente", choices=["qa", "prod"], default="qa", help="environment under test (default: qa; never inferred)")
    ap.add_argument("--escopos", help="with --etapa aprovada: comma-separated approved scopes")
    args = ap.parse_args()

    if args.etapa == "b" and args.ambiente != "qa":
        raise SystemExit("FAIL: --etapa b uses fictional QA fixtures; use --etapa aprovada in Production")
    aprovados: list[str] = []
    if args.etapa == "aprovada":
        aprovados = sorted({e.strip() for e in (args.escopos or "").split(",") if e.strip()})
        if "status" not in aprovados or not set(aprovados) <= set(TODOS_ESCOPOS):
            raise SystemExit("FAIL: --escopos must list known scopes and include status")
    elif args.escopos:
        raise SystemExit("FAIL: --escopos is only valid with --etapa aprovada")

    url = validar_url(os.environ.get("RENE_API_URL", "").strip(), args.ambiente)
    anon = os.environ["RENE_API_ANON_KEY"]
    print(f"Environment under test: {args.ambiente.upper()}")
    if args.arquivo:
        chave = validar(ler_chave(args.arquivo.expanduser()), args.ambiente)
    else:
        chave = os.environ.get("RENE_API_KEY", "").strip()
        if not chave:
            raise SystemExit("FAIL: RENE_API_KEY is not set (inject it with René's secret input)")
        validar(chave, args.ambiente)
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
        esperado = ["status"] if args.etapa == "a" else aprovados if args.etapa == "aprovada" else TODOS_ESCOPOS
        checar("rene_status ok", st == 200 and r.get("ok") is True, f"http {st} erro={r.get('erro')}")
        checar("identity René / Assistente", d.get("identidade") == {"apelido": "René", "cargo": "Assistente"}, json.dumps(d.get("identidade"), ensure_ascii=False))
        checar(f"environment {args.ambiente} + identifier", cred.get("ambiente") == args.ambiente and cred.get("identificador") == identificador, f"{cred.get('ambiente')} {cred.get('identificador')}")
        checar(f"scopes = {esperado if args.etapa != 'b' else 'all 11'}", sorted(cred.get("escopos") or []) == esperado, json.dumps(cred.get("escopos")))
        lim = d.get("limites") or {}
        checar("limits 60/min, 3000/day", lim.get("por_minuto") == 60 and lim.get("por_dia") == 3000, json.dumps(lim))
        print(f"  expires at: {cred.get('expira_em')}")

        # Scope probe: a denied scope must be refused (no data read); a granted one
        # is a tiny read-only call. Fictional demo term in QA, a neutral one in Production.
        termo = "camisa polo demo" if args.ambiente == "qa" else "polo"
        st, r = chamar(url, anon, "rene_catalogo_buscar", chave, {"p_termo": termo, "p_limite": 1 if args.ambiente == "prod" else 5})
        if "catalogo" not in esperado:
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
