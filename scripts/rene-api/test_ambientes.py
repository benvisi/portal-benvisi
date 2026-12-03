"""Offline tests for the environment guards of gerar_credencial.py and smoke_rene.py.

No network, no database, no real credential: secrets are dummy constants and the
HTTP function is replaced by a fake. Run:  python -I scripts/rene-api/test_ambientes.py
"""

from __future__ import annotations

import contextlib
import importlib.util
import io
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

AQUI = Path(__file__).resolve().parent


def carregar(nome: str):
    spec = importlib.util.spec_from_file_location(nome, AQUI / f"{nome}.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


gerar = carregar("gerar_credencial")
smoke = carregar("smoke_rene")
SEGREDO = "D" * 43  # dummy, not a credential
CHAVE_PROD = f"rene_prod_0000abcd.{SEGREDO}"
CHAVE_QA = f"rene_qa_0000abcd.{SEGREDO}"
URL_QA = "https://fupdeihsucacsprunljk.supabase.co"
URL_PROD = "https://ugfogsseikupsfqqznzi.supabase.co"


class Gerar(unittest.TestCase):
    def test_prefixos_e_hash(self):
        for amb in ("qa", "prod"):
            ident, token, h = gerar.novo_token(amb, SEGREDO)
            self.assertTrue(ident.startswith(f"rene_{amb}_"))
            self.assertTrue(token.startswith(ident + "."))
            self.assertEqual(len(h), 64)

    def test_ambiente_invalido(self):
        with self.assertRaises(ValueError):
            gerar.novo_token("staging", SEGREDO)
        with self.assertRaises(ValueError):
            gerar.novo_token("qa", "curto")

    def test_guardas_de_producao(self):
        self.assertIsNone(gerar.validar_producao(["status"], 3, False))
        self.assertIsNone(gerar.validar_producao(["status"], 7, False))
        self.assertIsNotNone(gerar.validar_producao(["status"], 8, False))
        self.assertIsNotNone(gerar.validar_producao(["status", "vendas"], 3, False))
        self.assertIsNotNone(gerar.validar_producao(["vendas"], 3, False))
        self.assertIsNone(gerar.validar_producao(["status", "vendas"], 90, True))

    def cli(self, *args):
        with tempfile.TemporaryDirectory() as d:
            saida = Path(d) / "k.env"
            r = subprocess.run([sys.executable, "-I", str(AQUI / "gerar_credencial.py"), "--saida", str(saida), *args], capture_output=True, text=True)
            return r, saida

    def test_cli_producao_exige_confirmacao_e_limites(self):
        for args in (["--ambiente", "prod"],
                     ["--ambiente", "prod", "--confirmo-producao", "--escopos", "status,vendas"],
                     ["--ambiente", "prod", "--confirmo-producao", "--validade-dias", "30"],
                     ["--ambiente", "qa", "--confirmo-producao"],
                     ["--ambiente", "qa", "--ampliada"]):
            r, saida = self.cli(*args)
            self.assertEqual(r.returncode, 2, args)
            self.assertFalse(saida.exists(), f"file written for {args}")

    def test_cli_qa_padrao_inalterado(self):
        r, saida = self.cli()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("rene_qa_", r.stdout)
        self.assertNotIn("rene_prod_", r.stdout)
        self.assertIn("QA SQL editor", r.stdout)
        self.assertNotIn("RENE_API_KEY", r.stdout)  # secret never printed


class Smoke(unittest.TestCase):
    def test_url_estrita(self):
        self.assertEqual(smoke.validar_url(URL_QA, "qa"), URL_QA)
        self.assertEqual(smoke.validar_url(URL_PROD + "/", "prod"), URL_PROD)
        for url, amb in ((URL_PROD, "qa"), (URL_QA, "prod"), ("http://" + URL_PROD[8:], "prod"),
                         (URL_PROD + ".evil.com", "prod"), ("https://evil.com/" + URL_PROD[8:], "prod"),
                         ("https://x@" + URL_PROD[8:], "prod"), (URL_PROD + ":8443", "prod"), ("", "prod")):
            with self.assertRaises(SystemExit, msg=url):
                smoke.validar_url(url, amb)

    def test_prefixo_da_chave(self):
        self.assertEqual(smoke.validar(CHAVE_PROD, "prod"), CHAVE_PROD)
        self.assertEqual(smoke.validar(CHAVE_QA, "qa"), CHAVE_QA)
        with self.assertRaises(SystemExit):
            smoke.validar(CHAVE_QA, "prod")
        with self.assertRaises(SystemExit):
            smoke.validar(CHAVE_PROD, "qa")

    def executar(self, argv, url, chave, respostas=None):
        env = {"RENE_API_URL": url, "RENE_API_ANON_KEY": "anon", "RENE_API_KEY": chave}
        chamadas = []

        def falso(u, a, endpoint, k, corpo=None):
            chamadas.append(endpoint)
            return respostas(endpoint, k, corpo) if respostas else (500, {})

        saida = io.StringIO()
        with mock.patch.dict(os.environ, env, clear=True), mock.patch.object(smoke, "chamar", falso), \
                mock.patch.object(sys, "argv", ["smoke", *argv]), contextlib.redirect_stdout(saida):
            try:
                codigo = smoke.main()
            except SystemExit as e:
                codigo = e.code
        return codigo, chamadas, saida.getvalue()

    def test_falha_fechada_antes_de_qualquer_chamada(self):
        casos = [
            (["--ambiente", "prod", "--etapa", "a"], URL_QA, CHAVE_PROD),
            (["--ambiente", "prod", "--etapa", "a"], URL_PROD, CHAVE_QA),
            (["--etapa", "a"], URL_PROD, CHAVE_PROD),          # default is QA, never prod
            (["--etapa", "a"], URL_QA, CHAVE_PROD),
            (["--ambiente", "prod", "--etapa", "b"], URL_PROD, CHAVE_PROD),
            (["--ambiente", "prod", "--etapa", "aprovada"], URL_PROD, CHAVE_PROD),
            (["--ambiente", "prod", "--etapa", "aprovada", "--escopos", "vendas"], URL_PROD, CHAVE_PROD),
            (["--ambiente", "prod", "--etapa", "a", "--escopos", "status"], URL_PROD, CHAVE_PROD),
        ]
        for argv, url, chave in casos:
            codigo, chamadas, _ = self.executar(argv, url, chave)
            self.assertNotEqual(codigo, 0, argv)
            self.assertEqual(chamadas, [], f"network call made for {argv}")

    def resposta_status(self, ambiente, escopos):
        def f(endpoint, k, corpo):
            if k is None:
                return 200, {"ok": False, "erro": "NAO_AUTENTICADO"}
            if endpoint == "rene_status":
                return 200, {"ok": True, "dados": {"identidade": {"apelido": "René", "cargo": "Assistente"},
                             "credencial": {"ambiente": ambiente, "identificador": k.split(".")[0], "escopos": escopos, "expira_em": "x"},
                             "limites": {"por_minuto": 60, "por_dia": 3000}}}
            return 200, {"ok": False, "erro": "ESCOPO_NEGADO"}
        return f

    def test_producao_status_only_passa(self):
        codigo, chamadas, saida = self.executar(["--ambiente", "prod", "--etapa", "a"], URL_PROD, CHAVE_PROD, self.resposta_status("prod", ["status"]))
        self.assertEqual(codigo, 0, saida)
        self.assertIn("Environment under test: PROD", saida)
        self.assertNotIn(SEGREDO, saida)

    def test_producao_ambiente_errado_na_resposta_falha(self):
        codigo, _, saida = self.executar(["--ambiente", "prod", "--etapa", "a"], URL_PROD, CHAVE_PROD, self.resposta_status("qa", ["status"]))
        self.assertEqual(codigo, 1, saida)
        self.assertIn("FAIL  environment prod", saida)

    def test_producao_escopos_divergentes_falham(self):
        codigo, _, saida = self.executar(["--ambiente", "prod", "--etapa", "a"], URL_PROD, CHAVE_PROD, self.resposta_status("prod", ["status", "vendas"]))
        self.assertEqual(codigo, 1, saida)

    def test_qa_etapa_a_inalterada(self):
        codigo, _, saida = self.executar(["--etapa", "a"], URL_QA, CHAVE_QA, self.resposta_status("qa", ["status"]))
        self.assertEqual(codigo, 0, saida)


if __name__ == "__main__":
    unittest.main(verbosity=2)
