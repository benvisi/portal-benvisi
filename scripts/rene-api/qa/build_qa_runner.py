"""Build the consolidated René API QA runner (one SQL Editor execution).

Concatenates the 17 transactional QA steps (10 suites + 7 rollback rehearsals)
in dependency order into scripts/rene-api/qa/rene_api_qa_runner.sql. Each step
keeps its OWN `begin; ... rollback;` transaction, byte-for-byte; nothing is
merged into a shared transaction.

The only change made to step content: every ASSERT message and every
`raise exception '<literal>'` inside a DO block gets a step tag, e.g.
`[QA-S03 api_termos_busca] B3 unknown produto`, so a failure in the combined
run always names its step (several messages are shared across files).
Function bodies (`create function ... as $x$ ... $x$`) are never touched: the
rollback rehearsals recreate original employee RPCs verbatim and hash-check
them.

The build verifies, and refuses to write otherwise, that:
  * removing the inserted tags reproduces every source file exactly;
  * every ASSERT token in every DO block received a tag;
  * every step starts with `begin;` and ends with `rollback;`, and contains
    no COMMIT at top level.

Usage (standard library only):
    python -I scripts/rene-api/qa/build_qa_runner.py          # (re)write runner
    python -I scripts/rene-api/qa/build_qa_runner.py --check  # verify runner is current
"""

from __future__ import annotations

import hashlib
import re
import sys
from pathlib import Path

RAIZ = Path(__file__).resolve().parents[3]
SAIDA = RAIZ / "scripts/rene-api/qa/rene_api_qa_runner.sql"

ETAPAS = [
    ("S01", "supabase/tests/api_maquina_foundation.sql", "Slice 0 suite"),
    ("S02", "supabase/tests/api_catalogo.sql", "Slice 1 suite"),
    ("S03", "supabase/tests/api_termos_busca.sql", "Slice 2 suite"),
    ("S04", "supabase/tests/api_vendas_desempenho.sql", "Slice 3 suite"),
    ("S05", "supabase/tests/api_checklist.sql", "Slice 4 suite"),
    ("S06", "supabase/tests/api_operacoes.sql", "Slice 5 suite"),
    ("S07", "supabase/tests/api_embalagens_treinamentos.sql", "Slice 6 suite"),
    ("S08", "supabase/tests/api_regressao_consolidada.sql", "Consolidated regression (all endpoints)"),
    ("S09", "scripts/rene-api/qa/slice6_rollback_rehearsal.sql", "Slice 6 rollback rehearsal"),
    ("S10", "scripts/rene-api/qa/slice5_rollback_rehearsal.sql", "Slice 5 rollback rehearsal"),
    ("S11", "scripts/rene-api/qa/slice4_rollback_rehearsal.sql", "Slice 4 rollback rehearsal"),
    ("S12", "scripts/rene-api/qa/slice3_rollback_rehearsal.sql", "Slice 3 rollback rehearsal"),
    ("S13", "scripts/rene-api/qa/slice2_rollback_rehearsal.sql", "Slice 2 rollback rehearsal"),
    ("S14", "scripts/rene-api/qa/slice1_rollback_rehearsal.sql", "Slice 1 rollback rehearsal"),
    ("S15", "scripts/rene-api/qa/full_chain_rollback_rehearsal.sql", "Full-chain rollback rehearsal (20261207_101 reconciliation first, then 6 -> 0)"),
    ("S16", "supabase/tests/api_producao_provisionamento.sql", "Production provisioning guards (simulated prod, rolled back)"),
    ("S17", "supabase/tests/api_estoque_reconciliacao.sql", "Inventory reconciliation endpoints (rene_estoque_total / rene_estoque_excecoes)"),
]

DOLLAR = re.compile(r"\$([A-Za-z_][A-Za-z0-9_]*)?\$")


class ErroBuild(Exception):
    pass


def pular_aspas(s: str, i: int) -> int:
    """s[i] == "'"; return index just past the closing quote."""
    j = i + 1
    while True:
        k = s.find("'", j)
        if k < 0:
            raise ErroBuild("unterminated string literal")
        if k + 1 < len(s) and s[k + 1] == "'":
            j = k + 2
            continue
        return k + 1


def pular_dollar(s: str, i: int) -> tuple[int, int, int]:
    """s[i:] starts a dollar quote; return (body_start, body_end, after_close)."""
    m = DOLLAR.match(s, i)
    tag = m.group(0)
    fim = s.find(tag, m.end())
    if fim < 0:
        raise ErroBuild(f"unterminated dollar quote {tag}")
    return m.end(), fim, fim + len(tag)


def fim_comentario(s: str, i: int) -> int | None:
    if s.startswith("--", i):
        k = s.find("\n", i)
        return len(s) if k < 0 else k
    if s.startswith("/*", i):
        k = s.find("*/", i + 2)
        if k < 0:
            raise ErroBuild("unterminated block comment")
        return k + 2
    return None


def fim_instrucao(s: str, i: int) -> tuple[int, int | None]:
    """From i, find the terminating ';' at depth 0. Return (pos_semicolon, pos_last_top_level_comma)."""
    prof = 0
    virgula = None
    while i < len(s):
        c = s[i]
        f = fim_comentario(s, i)
        if f is not None:
            i = f
            continue
        if c == "'":
            i = pular_aspas(s, i)
            continue
        if c == "$" and DOLLAR.match(s, i):
            i = pular_dollar(s, i)[2]
            continue
        if c in "([":
            prof += 1
        elif c in ")]":
            prof -= 1
        elif c == "," and prof == 0:
            virgula = i
        elif c == ";" and prof == 0:
            return i, virgula
        i += 1
    raise ErroBuild("statement without terminating ';'")


def etiquetar_corpo_do(corpo: str, etiqueta: str) -> tuple[str, int, int, list[tuple[int, str]]]:
    """Tag ASSERT/raise messages inside a DO body. Returns (new_body, asserts_found, tagged, insertions)."""
    insercoes: list[tuple[int, str]] = []  # (position in ORIGINAL body, inserted text)
    asserts = 0
    i = 0
    while i < len(corpo):
        c = corpo[i]
        f = fim_comentario(corpo, i)
        if f is not None:
            i = f
            continue
        if c == "'":
            i = pular_aspas(corpo, i)
            continue
        if c == "$" and DOLLAR.match(corpo, i):
            i = pular_dollar(corpo, i)[2]  # nested dollar quotes are opaque
            continue
        m = re.compile(r"assert\b", re.I).match(corpo, i)
        if m and (i == 0 or not (corpo[i - 1].isalnum() or corpo[i - 1] == "_")):
            asserts += 1
            ponto, virgula = fim_instrucao(corpo, m.end())
            if virgula is None:
                insercoes.append((ponto, f", '{etiqueta} (assert without message)'"))
            else:
                j = virgula + 1
                while corpo[j].isspace():
                    j += 1
                if corpo[j] == "'":
                    insercoes.append((j + 1, f"{etiqueta} "))
                else:
                    insercoes.append((j, f"'{etiqueta} ' || ("))
                    insercoes.append((ponto, ")"))
            i = ponto + 1
            continue
        m = re.compile(r"raise\s+exception\s+'", re.I).match(corpo, i)
        if m and (i == 0 or not (corpo[i - 1].isalnum() or corpo[i - 1] == "_")):
            insercoes.append((m.end(), f"{etiqueta} "))
            i = pular_aspas(corpo, m.end() - 1)
            continue
        i += 1
    novo = aplicar(corpo, insercoes)
    return novo, asserts, len([t for _, t in insercoes if t != ")"]), insercoes


def aplicar(texto: str, insercoes: list[tuple[int, str]]) -> str:
    partes = []
    anterior = 0
    for pos, t in sorted(insercoes, key=lambda x: x[0]):
        partes.append(texto[anterior:pos])
        partes.append(t)
        anterior = pos
    partes.append(texto[anterior:])
    return "".join(partes)


def remover(texto: str, insercoes_absolutas: list[tuple[int, str]]) -> str:
    """Inverse of aplicar, given insertions at ORIGINAL positions: rebuild original from tagged text."""
    saida = []
    cursor = 0  # in tagged text
    original_cursor = 0
    for pos, t in sorted(insercoes_absolutas, key=lambda x: x[0]):
        trecho = pos - original_cursor
        saida.append(texto[cursor:cursor + trecho])
        cursor += trecho
        if texto[cursor:cursor + len(t)] != t:
            raise ErroBuild("inserted tag not found where expected")
        cursor += len(t)
        original_cursor = pos
    saida.append(texto[cursor:])
    return "".join(saida)


def etiquetar_arquivo(fonte: str, etiqueta: str) -> tuple[str, int, int]:
    insercoes: list[tuple[int, str]] = []
    total_asserts = 0
    total_marcas = 0
    inicio_instrucao = 0
    i = 0
    while i < len(fonte):
        c = fonte[i]
        f = fim_comentario(fonte, i)
        if f is not None:
            i = f
            continue
        if c == "'":
            i = pular_aspas(fonte, i)
            continue
        if c == ";":
            inicio_instrucao = i + 1
        if c == "$" and DOLLAR.match(fonte, i):
            ini, fim, depois = pular_dollar(fonte, i)
            cabeca = re.sub(r"--[^\n]*", "", fonte[inicio_instrucao:i]).strip().lower()
            if re.match(r"do\b", cabeca) and not re.search(r"\bfunction\b|\bprocedure\b", cabeca):
                _, n_assert, n_marcas, ins = etiquetar_corpo_do(fonte[ini:fim], etiqueta)
                insercoes.extend((ini + p, t) for p, t in ins)
                total_asserts += n_assert
                total_marcas += n_marcas
            elif not re.search(r"\bfunction\b|\bprocedure\b", cabeca):
                raise ErroBuild(f"{etiqueta}: dollar quote in unexpected statement: {cabeca[:60]!r}")
            i = depois
            continue
        i += 1
    novo = aplicar(fonte, insercoes)
    if remover(novo, insercoes) != fonte:
        raise ErroBuild(f"{etiqueta}: removing tags does not reproduce the source")
    return novo, total_asserts, total_marcas


def validar_transacao(fonte: str, etiqueta: str) -> None:
    sem_comentarios = re.sub(r"--[^\n]*", "", fonte)
    linhas = [l.strip() for l in sem_comentarios.splitlines() if l.strip()]
    if linhas[0].lower() != "begin;" or linhas[-1].lower() != "rollback;":
        raise ErroBuild(f"{etiqueta}: must start with 'begin;' and end with 'rollback;'")
    if any(re.fullmatch(r"(commit|end transaction|commit work)\s*;", l, re.I) for l in linhas):
        raise ErroBuild(f"{etiqueta}: contains COMMIT")
    if sum(1 for l in linhas if re.fullmatch(r"(begin|start transaction)\s*;", l, re.I)) != 1:
        raise ErroBuild(f"{etiqueta}: must contain exactly one top-level begin")
    if sum(1 for l in linhas if l.lower() == "rollback;") != 1:
        raise ErroBuild(f"{etiqueta}: must contain exactly one rollback")


def construir() -> str:
    blocos = []
    mapa = []
    for codigo, caminho, descricao in ETAPAS:
        fonte = (RAIZ / caminho).read_text(encoding="utf-8").replace("\r\n", "\n")
        etiqueta = f"[QA-{codigo} {Path(caminho).stem}]"
        validar_transacao(fonte, etiqueta)
        novo, n_assert, n_marcas = etiquetar_arquivo(fonte, etiqueta)
        n_assert_texto = len(re.findall(r"(?<![\w])assert\b", re.sub(r"--[^\n]*", "", fonte), re.I))
        if n_assert != n_assert_texto:
            raise ErroBuild(f"{etiqueta}: {n_assert_texto} ASSERT tokens in file but {n_assert} found in DO blocks")
        if n_marcas < n_assert:
            raise ErroBuild(f"{etiqueta}: {n_assert} asserts but only {n_marcas} tags")
        sha = hashlib.sha256(fonte.encode("utf-8")).hexdigest()[:16]
        mapa.append(f"--   {codigo}  {descricao:<42} {caminho}  (sha256 {sha}, {n_assert} asserts)")
        blocos.append(
            f"-- =============================================================================\n"
            f"-- {codigo} — {descricao}\n-- Source: {caminho} (sha256 {sha})\n"
            f"-- =============================================================================\n"
            + novo.rstrip("\n") + "\n"
        )
    cabecalho = (
        "-- GENERATED FILE — do not edit. Rebuild: python -I scripts/rene-api/qa/build_qa_runner.py\n"
        "-- René API consolidated QA runner: 17 steps, ONE SQL Editor execution, QA project only.\n"
        "--\n"
        "-- Each step is its own transaction (begin ... rollback). PostgreSQL stops the\n"
        "-- whole script at the first error, so later steps never run after a failure,\n"
        "-- and nothing is ever committed. Every assertion message carries its step\n"
        "-- tag, e.g. '[QA-S03 api_termos_busca] B3 ...'.\n"
        "--\n"
        "-- Expected result: ONE row, resultado = PASS, etapas = 17.\n"
        "-- Any ERROR: stop, record the [QA-Snn ...] tag and assertion id.\n"
        "--\n"
        "-- Steps:\n" + "\n".join(mapa) + "\n\n"
    )
    rodape = (
        "\n-- =============================================================================\n"
        "-- Reached only if all 17 steps completed without error (fail-fast).\n"
        "-- =============================================================================\n"
        "select 'PASS' as resultado, 17 as etapas,\n"
        "       'S01-S08 suites, S09-S15 rollback rehearsals, S16 simulated-Production suite and S17 inventory-reconciliation suite completed; every step rolled back' as detalhe;\n"
    )
    return cabecalho + "\n".join(blocos) + rodape


def main() -> int:
    try:
        conteudo = construir()
    except ErroBuild as e:
        print(f"BUILD FAILED: {e}", file=sys.stderr)
        return 1
    if "--check" in sys.argv[1:]:
        atual = SAIDA.read_text(encoding="utf-8") if SAIDA.exists() else ""
        if atual.replace("\r\n", "\n") != conteudo:
            print("STALE: runner does not match its sources; rebuild before running QA.", file=sys.stderr)
            return 1
        print(f"OK: {SAIDA.relative_to(RAIZ)} is current (sha256 {hashlib.sha256(conteudo.encode()).hexdigest()[:16]}).")
        return 0
    with open(SAIDA, "w", encoding="utf-8", newline="\n") as f:
        f.write(conteudo)
    print(f"Wrote {SAIDA.relative_to(RAIZ)} ({len(conteudo) // 1024} KB, sha256 {hashlib.sha256(conteudo.encode()).hexdigest()[:16]}).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
