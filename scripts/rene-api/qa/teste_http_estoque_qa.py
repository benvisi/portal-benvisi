"""Live REST checks of rene_estoque_total / rene_estoque_excecoes against QA (release 20261207_101).

One phase per run, interleaved with the numbered steps of qa_live_estoque_passos.sql (see its header for the order):

    python -I scripts/rene-api/qa/teste_http_estoque_qa.py <fase>
    fases: sem_captura captura_a captura_b falha recuperada desativado reativado limite revogada

Environment (QA only; the tool refuses a URL or key that does not look like QA):
    RENE_API_URL                     QA project URL, e.g. https://<ref>.supabase.co
    RENE_API_ANON_KEY                QA publishable (anon) key, not secret
    RENE_API_KEY_FILE                file written by gerar_credencial.py for a credential with scopes status,catalogo
    RENE_API_KEY_FILE_SEM_ESCOPO     file for a credential with only the status scope (scope-denial checks)
    RENE_TEST_STATE                  optional path of the small state file (capture ids only, no secrets)

Credentials are never printed. Standard library only.
"""

from __future__ import annotations

import json
import os
import re
import sys
import tempfile
import time
import urllib.error
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

RAJADA = 80
LIMITE_MINUTO = 60
ESTADO = Path(os.environ.get("RENE_TEST_STATE") or Path(tempfile.gettempdir()) / "rene_estoque_qa_state.json")


def ler_token(variavel: str) -> str:
    for linha in Path(os.environ[variavel]).read_text(encoding="utf-8").splitlines():
        if linha.startswith("RENE_API_KEY="):
            return linha.split("=", 1)[1].strip()
    raise SystemExit(f"RENE_API_KEY not found in the file named by {variavel}")


def chamar(url: str, anon: str, endpoint: str, token: str | None, corpo: dict | None = None) -> dict:
    requisicao = urllib.request.Request(f"{url}/rest/v1/rpc/{endpoint}", data=json.dumps(corpo or {}).encode(), method="POST")
    requisicao.add_header("apikey", anon)
    requisicao.add_header("Content-Type", "application/json")
    if token:
        requisicao.add_header("X-Rene-Api-Key", token)
    try:
        with urllib.request.urlopen(requisicao, timeout=30) as resposta:
            return json.loads(resposta.read())
    except urllib.error.HTTPError as erro:
        try:
            return {"_http": erro.code, **json.loads(erro.read())}
        except ValueError:
            return {"_http": erro.code}


def estado() -> dict:
    return json.loads(ESTADO.read_text(encoding="utf-8")) if ESTADO.exists() else {}


def guardar(chave: str, valor: str) -> None:
    dados = estado()
    dados[chave] = valor
    ESTADO.write_text(json.dumps(dados), encoding="utf-8")


def main() -> int:
    if len(sys.argv) != 2 or sys.argv[1] not in FASES:
        print(__doc__)
        return 2
    fase = sys.argv[1]
    url = os.environ["RENE_API_URL"].rstrip("/")
    anon = os.environ["RENE_API_ANON_KEY"]
    token = ler_token("RENE_API_KEY_FILE")
    sem_escopo = ler_token("RENE_API_KEY_FILE_SEM_ESCOPO")
    if not re.fullmatch(r"rene_qa_[0-9a-f]{8}\.[A-Za-z0-9_-]{43}", token) or not re.fullmatch(r"rene_qa_[0-9a-f]{8}\.[A-Za-z0-9_-]{43}", sem_escopo):
        raise SystemExit("REFUSED: both credentials must be QA credentials (rene_qa_...)")
    if not url.startswith("https://") and not re.match(r"^http://(127\.0\.0\.1|localhost)(:\d+)?$", url):
        raise SystemExit("REFUSED: the URL must be the QA https URL")

    falhas: list[str] = []

    def verificar(condicao: bool, descricao: str) -> None:
        print(("PASS " if condicao else "FAIL ") + descricao)
        if not condicao:
            falhas.append(descricao)

    def total(chave: str | None = token) -> dict:
        return chamar(url, anon, "rene_estoque_total", chave)

    def excecoes(chave: str | None = token, **parametros) -> dict:
        return chamar(url, anon, "rene_estoque_excecoes", chave, parametros)

    FASES[fase](url, anon, token, sem_escopo, total, excecoes, verificar)
    print(f"{'ALL PASS' if not falhas else str(len(falhas)) + ' FAILED'} ({fase})")
    return 1 if falhas else 0


# --------------------------------------------------------------------------------------------------------------------
# phases
# --------------------------------------------------------------------------------------------------------------------

def sem_captura(url, anon, token, sem_escopo, total, excecoes, verificar):
    """Before PASSO 1: no capture exists."""
    verificar(total().get("erro") == "ESTOQUE_INDISPONIVEL", "total without a capture -> ESTOQUE_INDISPONIVEL (not zero)")
    verificar(excecoes().get("erro") == "ESTOQUE_INDISPONIVEL", "exceptions without a capture -> ESTOQUE_INDISPONIVEL")
    verificar("dados" not in total(), "no data is returned without a capture")
    verificar(total(sem_escopo).get("erro") == "ESCOPO_NEGADO", "total with a status-only credential -> ESCOPO_NEGADO")
    verificar(excecoes(sem_escopo).get("erro") == "ESCOPO_NEGADO", "exceptions with a status-only credential -> ESCOPO_NEGADO")
    verificar(total(None).get("erro") == "NAO_AUTENTICADO", "total without a credential -> NAO_AUTENTICADO")
    verificar(excecoes(None).get("erro") == "NAO_AUTENTICADO", "exceptions without a credential -> NAO_AUTENTICADO")
    verificar(total("rene_qa_00000000." + "A" * 43).get("erro") == "NAO_AUTENTICADO", "unknown credential -> NAO_AUTENTICADO")
    corpo = chamar(url, anon, "rene_estoque_excecoes", token, {"parametro_inexistente": 1})
    verificar(corpo.get("_http") == 404 or corpo.get("code") == "PGRST202", "unknown parameter name is rejected by PostgREST (404 PGRST202)")


def captura_a(url, anon, token, sem_escopo, total, excecoes, verificar):
    """After PASSO 1: capture A (signed total 16, 6 exceptions)."""
    r = total()
    d = r.get("dados", {})
    verificar(r.get("ok") is True, "total ok")
    verificar((d.get("unidades_total"), d.get("unidades_positivas"), d.get("unidades_negativas")) == (16, 20, -4), "signed total 16 = +20 / -4 (negatives reduce the total)")
    verificar((d.get("referencias_com_estoque"), d.get("skus_com_estoque")) == (3, 9), "3 references and 9 SKUs with stock")
    verificar(d.get("ultima_sincronizacao_falhou") is False and d.get("desatualizado") is False, "no failure flag, not stale")
    verificar(isinstance(d.get("idade_minutos"), int) and 0 <= d["idade_minutos"] <= 30, "age in minutes is small and consistent with the capture time")
    verificar(r.get("meta", {}).get("estoque_atualizado_em") == d.get("estoque_atualizado_em"), "freshness is the same in dados and meta")
    verificar(r.get("meta", {}).get("captura_id") == d.get("captura_id"), "the capture id is the same in dados and meta")
    cats = {c["codigo"]: c for c in d.get("excecoes", {}).get("categorias", [])}
    verificar(cats.get("estoque_negativo", {}).get("status") == "detectado" and cats["estoque_negativo"]["niveis"]["agregado"]["unidades"] == -4
              and cats["estoque_negativo"]["niveis"]["sku"]["unidades"] == -5, "negatives: aggregate level -4, size-cell level -5, kept apart")
    verificar(all(cats.get(c, {}).get("status") == "indisponivel" and cats[c]["ocorrencias"] is None
                  for c in ("estoque_reservado", "estoque_defeituoso", "estoque_em_transito")), "unsupported categories are unavailable with null counts, never zero")
    verificar(d.get("excecoes", {}).get("divergencias_agregado_tamanhos", {}).get("ocorrencias") == 2, "two aggregate-vs-cells divergences reported separately")
    verificar(d.get("excecoes", {}).get("total_ocorrencias") == 6, "6 exception occurrences")
    captura_id = d.get("captura_id")
    guardar("captura_a", captura_id)

    # pagination: 3 pages of 2, deterministic, no gaps and no duplicates, the generation guard is honoured
    itens: list[dict] = []
    apos = None
    paginas = 0
    while True:
        parametros = {"p_limite": 2, "p_captura_id": captura_id}
        if apos is not None:
            parametros["p_apos"] = apos
        p = excecoes(**parametros)
        verificar(p.get("ok") is True, f"page {paginas + 1} ok")
        pag = p["dados"]["paginacao"]
        itens += p["dados"]["itens"]
        paginas += 1
        if pag["completo"]:
            verificar(pag["proxima_apos"] is None, "last page has no next cursor")
            break
        apos = pag["proxima_apos"]
        if paginas > 10:
            break
    ordens = [i["ordem"] for i in itens]
    verificar(paginas == 3 and ordens == [1, 2, 3, 4, 5, 6], "three pages of two cover orders 1..6 once")
    verificar(pag["total"] == 6 == d["excecoes"]["total_ocorrencias"], "pagination total equals the total's occurrence count")
    chaves = {(i["categoria"], i["nivel"], i["produto"], i["cor_codigo"], i["tamanho_key"]) for i in itens}
    verificar(len(chaves) == 6, "no duplicated exception")
    sku = next((i for i in itens if i["nivel"] == "sku"), {})
    verificar(sku.get("tamanho") in ("P", "M") and sku.get("posicao_rotulada") is True and sku.get("quantidade", 0) < 0, "SKU-level item carries size label, labelled position and a negative quantity")
    verificar(excecoes(p_limite=200).get("dados", {}).get("paginacao", {}).get("completo") is True, "limit 200 returns everything and is complete")
    for ruim in ({"p_limite": 0}, {"p_limite": 201}, {"p_apos": -1}):
        verificar(excecoes(**ruim).get("erro") == "PARAMETRO_INVALIDO", f"{ruim} -> PARAMETRO_INVALIDO")
    verificar(excecoes(p_captura_id=str(uuid.uuid4())).get("erro") == "CAPTURA_ALTERADA", "a foreign capture id -> CAPTURA_ALTERADA")


def captura_b(url, anon, token, sem_escopo, total, excecoes, verificar):
    """After PASSO 2: capture B replaced A."""
    a = estado().get("captura_a")
    verificar(bool(a), "state file holds the id of capture A")
    verificar(excecoes(p_captura_id=a).get("erro") == "CAPTURA_ALTERADA", "pagination started on capture A is refused after the replacement")
    d = total().get("dados", {})
    verificar(d.get("captura_id") not in (None, a), "a new capture id is served")
    verificar(d.get("unidades_total") == 5 and d.get("unidades_negativas") == -2, "totals are those of capture B only")
    verificar(d.get("excecoes", {}).get("total_ocorrencias") == 2, "exception count is that of capture B only")
    itens = excecoes(p_limite=200).get("dados", {}).get("itens", [])
    verificar(len(itens) == 2 and all(i["produto"] == "ZZQA-LIVE-NOVO" for i in itens), "no exception of capture A survives the replacement")
    guardar("captura_b", d.get("captura_id"))


def falha(url, anon, token, sem_escopo, total, excecoes, verificar):
    """After PASSO 3: a capture attempt failed after capture B."""
    r, e = total(), excecoes()
    verificar(r.get("dados", {}).get("ultima_sincronizacao_falhou") is True, "total flags the failed attempt")
    verificar(e.get("dados", {}).get("ultima_sincronizacao_falhou") is True, "exceptions flag the failed attempt")
    verificar(r["dados"]["captura_id"] == estado().get("captura_b"), "the last good capture is still served, not replaced or re-stamped")
    verificar(r["dados"]["unidades_total"] == 5, "the last good total is unchanged")


def recuperada(url, anon, token, sem_escopo, total, excecoes, verificar):
    """After PASSO 4: capture C succeeded."""
    d = total().get("dados", {})
    verificar(d.get("ultima_sincronizacao_falhou") is False, "a later successful capture clears the failure flag")
    verificar(d.get("captura_id") not in (None, estado().get("captura_b")), "a new capture generation is served")


def desativado(url, anon, token, sem_escopo, total, excecoes, verificar):
    """After PASSO 5."""
    verificar(total().get("erro") == "ENDPOINT_INDISPONIVEL", "disabled total -> ENDPOINT_INDISPONIVEL")
    verificar(excecoes().get("erro") == "ENDPOINT_INDISPONIVEL", "disabled exceptions -> ENDPOINT_INDISPONIVEL")


def reativado(url, anon, token, sem_escopo, total, excecoes, verificar):
    """After PASSO 6."""
    verificar(total().get("ok") is True and excecoes().get("ok") is True, "both endpoints answer again after being enabled")


def limite(url, anon, token, sem_escopo, total, excecoes, verificar):
    """Rate limit: a concurrent burst in a fresh minute admits exactly 60."""
    time.sleep(61 - (time.time() % 60))
    with ThreadPoolExecutor(max_workers=RAJADA) as executor:
        resultados = list(executor.map(lambda _: total(), range(RAJADA)))
    admitidas = sum(1 for r in resultados if r.get("ok") is True)
    negadas = sum(1 for r in resultados if r.get("erro") == "LIMITE_EXCEDIDO")
    print(f"burst: {RAJADA} concurrent -> admitted={admitidas} rate_limited={negadas} other={RAJADA - admitidas - negadas}")
    verificar(admitidas == LIMITE_MINUTO and negadas == RAJADA - LIMITE_MINUTO, f"exactly {LIMITE_MINUTO} calls admitted in the minute")
    verificar(excecoes().get("erro") == "LIMITE_EXCEDIDO", "the same minute's quota is shared by both endpoints of the credential")


def revogada(url, anon, token, sem_escopo, total, excecoes, verificar):
    """After PASSO 7: the temporary credentials are revoked."""
    verificar(total().get("erro") == "NAO_AUTENTICADO", "revoked credential cannot read the total")
    verificar(excecoes().get("erro") == "NAO_AUTENTICADO", "revoked credential cannot read the exceptions")
    verificar(total(sem_escopo).get("erro") == "NAO_AUTENTICADO", "revoked status-only credential is refused too")


FASES = {f.__name__: f for f in (sem_captura, captura_a, captura_b, falha, recuperada, desativado, reativado, limite, revogada)}

if __name__ == "__main__":
    sys.exit(main())
