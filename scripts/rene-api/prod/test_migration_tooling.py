"""Offline tests for the Production migration runner and the recovery report generators.

No database, no network. Run:  python -I scripts/rene-api/prod/test_migration_tooling.py
"""

from __future__ import annotations

import importlib.util
import re
import subprocess
import sys
import unittest
from pathlib import Path

AQUI = Path(__file__).resolve().parent
RAIZ = AQUI.parents[2]


def carregar(nome: str):
    spec = importlib.util.spec_from_file_location(nome, AQUI / f"{nome}.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


runner = carregar("build_prod_migrations")
relatorio = carregar("build_recovery_report")


def cortes(texto: str) -> dict[str, str]:
    """Chunk of each migration inside the runner, keyed by version."""
    out = {}
    for m in re.finditer(r"-- ===== BEGIN (\d{8}_\d{3})_[^\n]*=====\n(.*?)-- ===== END ", texto, re.S):
        out[m.group(1)] = m.group(2)
    return out


class Runner(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.texto = runner.construir()
        cls.cortes = cortes(cls.texto)

    def test_nine_chunks(self):
        self.assertEqual(list(self.cortes), runner.VERSOES)

    def test_registration_is_inside_the_transaction_before_the_final_commit(self):
        for v, chunk in self.cortes.items():
            linhas = [l.strip() for l in chunk.split("\n") if l.strip() and not l.strip().startswith("--")]
            self.assertEqual(linhas[0].lower(), "begin;", v)
            self.assertEqual(linhas[-1].lower(), "commit;", v)
            self.assertEqual(chunk.count("insert into supabase_migrations.schema_migrations"), 1, v)
            # the registration is the last statement before the final commit
            self.assertTrue(linhas[-2].startswith("where not exists") and f"version = '{v}'" in linhas[-2], v)
            self.assertLess(chunk.index("insert into supabase_migrations.schema_migrations"), chunk.rindex("commit;"), v)

    def test_nothing_after_the_commit_but_comments(self):
        for v, chunk in self.cortes.items():
            resto = chunk[chunk.rindex("commit;") + len("commit;"):]
            self.assertEqual("".join(l for l in resto.split("\n") if l.strip() and not l.strip().startswith("--")), "", v)

    def test_original_migration_bytes_are_preserved(self):
        for v, chunk in self.cortes.items():
            fonte = sorted((RAIZ / "supabase/migrations").glob(f"{v}_*.sql"))[0].read_bytes().decode("utf-8").replace("\r\n", "\n").rstrip()
            sem = re.sub(r"-- ledger entry: same transaction.*?\n(insert .*?;\n)", "", chunk, count=1, flags=re.S).rstrip()
            self.assertEqual(sem, fonte, f"{v}: the chunk differs from its source beyond the registration")

    def test_manifest_hashes_are_of_the_unmodified_sources(self):
        import hashlib
        for v in runner.VERSOES:
            fonte = sorted((RAIZ / "supabase/migrations").glob(f"{v}_*.sql"))[0].read_bytes().decode("utf-8").replace("\r\n", "\n")
            self.assertIn(f"{v}  sha256 {hashlib.sha256(fonte.encode()).hexdigest()[:16]}", self.texto)

    def test_no_registration_outside_a_chunk(self):
        # the old post-commit entries are gone: every insert into the ledger lives inside a chunk
        total = self.texto.count("insert into supabase_migrations.schema_migrations")
        self.assertEqual(total, 9)

    def test_missing_final_commit_is_refused(self):
        with self.assertRaises(runner.ErroBuild):
            runner.com_registro("begin;\nselect 1;\nselect 2;\n", "x", "y")
        with self.assertRaises(runner.ErroBuild):
            runner.com_registro("begin;\nselect 1;\ncommit;\nselect 2;\n", "x", "y")

    def test_generated_files_are_current(self):
        for script in (AQUI / "build_prod_migrations.py", AQUI / "build_recovery_report.py"):
            r = subprocess.run([sys.executable, "-I", str(script), "--check"], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, r.stderr)


class Relatorio(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sql = relatorio.construir()

    def test_is_one_read_only_statement(self):
        corpo = "\n".join(l for l in self.sql.split("\n") if not l.strip().startswith("--")).strip()
        sem_str = re.sub(r"'(?:[^']|'')*'", "''", corpo)
        self.assertTrue(sem_str.startswith("with"))
        self.assertEqual(sem_str.count(";"), 1)
        self.assertTrue(sem_str.endswith(";"))
        for proibido in ("insert", "update", "delete", "drop", "alter", "truncate", "create", "grant"):
            self.assertIsNone(re.search(r"" + proibido + r"", sem_str, re.I), proibido)

    def test_expected_counts(self):
        self.assertEqual(len(re.findall(r"'scope', '", self.sql)), 11)
        self.assertEqual(len(re.findall(r"'endpoint', '", self.sql)), 19)
        self.assertEqual(len(set(re.findall(r"'(\d{8}_\d{3})', '[a-z_0-9]+', '", self.sql))), 9)

    def test_names_match_the_runner_registration(self):
        runner_txt = runner.construir()
        for v, nome in set(re.findall(r"'(\d{8}_\d{3})', '([a-z_0-9]+)', '", self.sql)):
            self.assertIn(f"select '{v}', '{nome}'", runner_txt)

    def test_replaced_functions_are_not_effects_of_the_replacing_migration(self):
        # api_provisionar_credencial is created by 20261127_101 and only replaced by 20261202_101
        self.assertNotIn("'20261202_101', 'enable_rene_prod_provisioning', 'function'", self.sql)

    def test_verdicts_are_fail_closed(self):
        for texto in ("ABORT: the migration ledger", "ABORT: unexpected state", "ALL_APPLIED", "REGISTER_ONLY", "RESUME_FROM"):
            self.assertIn(texto, self.sql)


if __name__ == "__main__":
    unittest.main(verbosity=2)
