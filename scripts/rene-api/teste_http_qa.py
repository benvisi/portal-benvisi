"""End-to-end HTTP checks for the René API against QA (Portal Benvisi API, Slice 0).

Exercises the real PostgREST path with a QA credential: authentication,
rejection of credentials sent anywhere other than the X-Rene-Api-Key header,
and atomic rate limiting under a concurrent burst.

Environment:
    RENE_API_URL       QA project URL, e.g. https://<ref>.supabase.co
    RENE_API_ANON_KEY  QA publishable (anon) key
    RENE_API_KEY_FILE  file written by gerar_credencial.py (RENE_API_KEY=...)

The credential is never printed. Use a credential whose per-minute limit is
the default 60 and which has not been used in the current minute; the burst
waits for the start of a fresh minute. Standard library only.
"""

from __future__ import annotations

import json
import os
import secrets
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

RAJADA = 80
LIMITE_MINUTO = 60


def ler_token() -> str:
    caminho = Path(os.environ["RENE_API_KEY_FILE"])
    for linha in caminho.read_text(encoding="utf-8").splitlines():
        if linha.startswith("RENE_API_KEY="):
            return linha.split("=", 1)[1].strip()
    raise SystemExit("RENE_API_KEY not found in RENE_API_KEY_FILE")


def chamar(url: str, anon: str, cabecalhos: dict[str, str] | None = None, corpo: dict | None = None, metodo: str = "POST") -> tuple[int, dict]:
    dados = json.dumps(corpo if corpo is not None else {}).encode() if metodo == "POST" else None
    requisicao = urllib.request.Request(f"{url}/rest/v1/rpc/rene_status", data=dados, method=metodo)
    requisicao.add_header("apikey", anon)
    requisicao.add_header("Content-Type", "application/json")
    for nome, valor in (cabecalhos or {}).items():
        requisicao.add_header(nome, valor)
    try:
        with urllib.request.urlopen(requisicao, timeout=30) as resposta:
            return resposta.status, json.loads(resposta.read())
    except urllib.error.HTTPError as erro:
        try:
            return erro.code, json.loads(erro.read())
        except ValueError:
            return erro.code, {}


def main() -> int:
    url = os.environ["RENE_API_URL"].rstrip("/")
    anon = os.environ["RENE_API_ANON_KEY"]
    token = ler_token()
    falhas: list[str] = []

    def verificar(condicao: bool, descricao: str) -> None:
        print(("PASS " if condicao else "FAIL ") + descricao)
        if not condicao:
            falhas.append(descricao)

    # 1. Concurrent burst in a fresh minute: exactly LIMITE_MINUTO admitted.
    segundos = time.time() % 60
    time.sleep(61 - segundos)
    with ThreadPoolExecutor(max_workers=RAJADA) as executor:
        resultados = list(executor.map(lambda _: chamar(url, anon, {"X-Rene-Api-Key": token}), range(RAJADA)))
    admitidas = sum(1 for status, corpo in resultados if status == 200 and corpo.get("ok") is True)
    negadas = sum(1 for status, corpo in resultados if status == 200 and corpo.get("erro") == "LIMITE_EXCEDIDO")
    outras = RAJADA - admitidas - negadas
    print(f"burst: {RAJADA} concurrent -> admitted={admitidas} rate_limited={negadas} other={outras}")
    verificar(admitidas == LIMITE_MINUTO and negadas == RAJADA - LIMITE_MINUTO and outras == 0,
              f"concurrent burst admits exactly {LIMITE_MINUTO}")

    # Wait for a fresh minute before the functional checks.
    time.sleep(61 - time.time() % 60)

    status, corpo = chamar(url, anon, {"X-Rene-Api-Key": token})
    dados = corpo.get("dados", {})
    verificar(status == 200 and corpo.get("ok") is True, "valid credential in X-Rene-Api-Key is accepted")
    verificar(dados.get("identidade") == {"apelido": "René", "cargo": "Assistente"}, "identity payload is apelido + cargo only")
    verificar(token not in json.dumps(corpo), "response does not echo the credential")

    status, corpo = chamar(url, anon)
    verificar(status == 200 and corpo.get("erro") == "NAO_AUTENTICADO", "missing header -> NAO_AUTENTICADO")

    falso = f"rene_qa_{secrets.token_hex(4)}.{secrets.token_urlsafe(32)}"
    status, corpo = chamar(url, anon, {"X-Rene-Api-Key": falso})
    verificar(status == 200 and corpo.get("erro") == "NAO_AUTENTICADO", "unknown well-formed credential -> NAO_AUTENTICADO")

    status, corpo = chamar(url, anon, corpo={"p_api_key": falso})
    verificar(status == 404 and corpo.get("code") == "PGRST202", "credential in body is rejected (no such parameter)")

    status, _ = chamar(url, anon, {"X-Rene-Api-Key": token}, metodo="GET")
    verificar(status in (404, 405), f"GET is not served (status {status})")

    status, corpo = chamar(url, anon, {"X-Rene-Api-Key": falso, "Authorization": "Bearer invalido"})
    verificar(status == 401, "invalid Authorization header is rejected at the gateway")

    print()
    print("ALL HTTP CHECKS PASSED" if not falhas else f"{len(falhas)} HTTP CHECK(S) FAILED")
    return 0 if not falhas else 1


if __name__ == "__main__":
    sys.exit(main())
