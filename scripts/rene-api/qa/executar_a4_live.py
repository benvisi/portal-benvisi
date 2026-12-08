"""Guided runner for the QA live REST validation (A4) of rene_estoque_total / rene_estoque_excecoes.

What it automates: generating the two temporary credentials (secrets stay in a temp folder outside the repository and are
deleted at the end, whatever happens), the environment of the HTTP test, running each HTTP phase of teste_http_estoque_qa.py
and interpreting its result, and the key-file cleanup.

What stays manual (the QA connector declines writes): pasting each SQL step into the QA SQL editor as postgres. This script
puts the step on the clipboard (a copy is also written to the temp folder), tells you when to paste it, and waits for Enter.
Nothing here writes to the database or prints a secret. QA only: the HTTP test refuses any other project or credential.

    python -I scripts/rene-api/qa/executar_a4_live.py --url https://fupdeihsucacsprunljk.supabase.co --anon-key <publishable key>

The publishable (anon) key is not a secret; it can also be given through RENE_API_ANON_KEY. If a phase fails, the run does not
continue: it moves straight to PASSO 7 (revoke) and PASSO 8 (cleanup) so QA is left clean, then exits non-zero.
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

QA = Path(__file__).resolve().parent
GERAR = QA.parent / "gerar_credencial.py"
PASSOS_SQL = QA / "qa_live_estoque_passos.sql"
HTTP = QA / "teste_http_estoque_qa.py"
QA_REF = "fupdeihsucacsprunljk"

# (SQL step, HTTP phase run after it). Same order as the header of qa_live_estoque_passos.sql.
PLANO = [
    ("0", "sem_captura"),
    ("1", "captura_a"),
    ("2", "captura_b"),
    ("3", "falha"),
    ("4", "recuperada"),
    ("5", "desativado"),
    ("6", "reativado"),
    (None, "limite"),
    ("7", "revogada"),
    ("8", None),
]


def carregar_passos() -> dict[str, str]:
    texto = PASSOS_SQL.read_text(encoding="utf-8").replace("\r\n", "\n")
    partes = re.split(r"(?m)^-- ===== PASSO ", texto)[1:]
    return {p[0]: "-- ===== PASSO " + p for p in partes}


def gerar_credencial(destino: Path, escopos: str) -> str:
    r = subprocess.run(
        [sys.executable, "-I", str(GERAR), "--ambiente", "qa", "--saida", str(destino), "--escopos", escopos,
         "--rotulo", "QA estoque live", "--validade-dias", "3"],
        capture_output=True, text=True,
    )
    if r.returncode != 0:
        raise SystemExit("gerar_credencial.py failed: " + (r.stderr or r.stdout).strip()[:300])
    for linha in r.stdout.splitlines():
        if linha.startswith("select public.api_provisionar_credencial"):
            return linha
    raise SystemExit("gerar_credencial.py did not print the provisioning statement")


def copiar(texto: str) -> bool:
    try:
        subprocess.run(["clip"], input=("﻿" + texto).encode("utf-16-le"), check=True)
        return True
    except Exception:
        return False


def pedir_colar(rotulo: str, sql: str, pasta: Path) -> None:
    arq = pasta / f"colar_{rotulo}.sql"
    arq.write_text(sql, encoding="utf-8")
    ok = copiar(sql)
    print()
    print(f">>> MANUAL: QA SQL editor ({QA_REF}) as postgres: paste and RUN step {rotulo}.")
    print("    " + ("It is on your clipboard." if ok else "Clipboard unavailable: open this file and copy it:") + f" (copy also at {arq})")
    input("    The step must finish without an error. Press Enter here when done... ")


def rodar_fase(fase: str, env: dict[str, str]) -> bool:
    print(f"\n--- HTTP phase: {fase}")
    r = subprocess.run([sys.executable, "-I", str(HTTP), fase], env=env, capture_output=True, text=True)
    saida = [l for l in r.stdout.splitlines() if re.match(r"^(PASS|FAIL|ALL PASS|\d+ FAILED|burst)", l)]
    print("\n".join(saida))
    if r.returncode != 0:
        print((r.stderr or "")[-600:])
    return r.returncode == 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--url", default=os.environ.get("RENE_API_URL"))
    ap.add_argument("--anon-key", default=os.environ.get("RENE_API_ANON_KEY"))
    a = ap.parse_args()
    if not a.url or not a.anon_key:
        raise SystemExit("--url and --anon-key (the publishable key) are required")
    local = os.environ.get("RENE_A4_VALIDACAO_LOCAL") == "1" and a.url.startswith("http://127.0.0.1")  # offline self-test only
    if QA_REF not in a.url and not local:
        raise SystemExit("refusing: the URL is not the QA project")

    pasta = Path(tempfile.mkdtemp(prefix="rene-a4-"))
    try:
        completa, sem_escopo = pasta / "chave_completa.env", pasta / "chave_status.env"
        prov = [gerar_credencial(completa, "status,catalogo"), gerar_credencial(sem_escopo, "status")]
        env = {**os.environ, "RENE_API_URL": a.url, "RENE_API_ANON_KEY": a.anon_key,
               "RENE_API_KEY_FILE": str(completa), "RENE_API_KEY_FILE_SEM_ESCOPO": str(sem_escopo),
               "RENE_TEST_STATE": str(pasta / "estado.json")}
        passos = carregar_passos()
        print(f"Two temporary credentials generated in {pasta} (deleted at the end). Steps: {len(PLANO)}.")
        falhas: list[str] = []
        abortado = False
        for passo, fase in PLANO:
            if abortado and passo not in ("7", "8"):
                continue
            if passo is not None:
                sql = passos[passo]
                if passo == "0":
                    # provision first, then the baseline select: the editor shows the last result (credenciais_do_teste = 2)
                    sql = "-- QA estoque live: two temporary credentials (hashes only)\n" + "\n".join(prov) + "\n\n" + sql
                pedir_colar(passo, sql, pasta)
            if fase is not None:
                if not rodar_fase(fase, env):
                    falhas.append(fase)
                    if not abortado:
                        abortado = True
                        print(f"\n!!! Phase {fase} failed. Skipping the rest and going straight to PASSO 7 (revoke) and PASSO 8 (cleanup).")
        print()
        if falhas:
            print("RESULT: FAILED phases:", ", ".join(falhas), "(QA is being left clean; send this output back for diagnosis)")
        else:
            print("RESULT: every live phase passed. After PASSO 8 compare its result with the QA baseline "
                  "(3 credentials, 98 audit rows, 6 failure counters, 0 disabled endpoints, 0 attempts).")
        return 1 if falhas else 0
    finally:
        shutil.rmtree(pasta, ignore_errors=True)
        print(f"Temporary key files deleted: {not pasta.exists()}")


if __name__ == "__main__":
    raise SystemExit(main())
