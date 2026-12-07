"""Offline tests for the Production migration runner, ledger mapping and recovery tooling.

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
sys.path.insert(0, str(AQUI))


def carregar(nome: str, pasta: Path = AQUI):
    spec = importlib.util.spec_from_file_location(nome, pasta / f"{nome}.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


lv = carregar("ledger_versions")
runner = carregar("build_prod_migrations")
relatorio = carregar("build_recovery_report")
checks = carregar("build_prod_checks")
reconcilia = carregar("build_qa_reconcile", RAIZ / "scripts/rene-api/qa")


def ler(rel: str) -> str:
    return (RAIZ / rel).read_bytes().decode("utf-8").replace("\r\n", "\n")


def cortes(texto: str) -> dict[str, str]:
    """Chunk of each migration inside the runner, keyed by migration file prefix."""
    out = {}
    for m in re.finditer(r"-- ===== BEGIN (\d{8}_\d{3})_[^\n]*=====\n(.*?)-- ===== END ", texto, re.S):
        out[m.group(1)] = m.group(2)
    return out


class Mapeamento(unittest.TestCase):
    """ledger_versions.json: the single source of truth for how the ten migrations are registered."""

    def test_ten_fixed_14_digit_versions_after_the_baseline(self):
        versoes = [lv.LEDGER[f] for f in lv.ARQUIVOS]
        self.assertEqual(len(versoes), 10)
        self.assertEqual(len(set(versoes)), 10)
        for v in versoes:
            self.assertRegex(v, r"^[0-9]{14}$")
        self.assertEqual(versoes, sorted(versoes), "versions must follow application order")
        self.assertGreater(versoes[0], lv.BASELINE["max_version"])

    def test_names_are_the_migration_file_names(self):
        for f in lv.ARQUIVOS:
            arq = sorted((RAIZ / "supabase/migrations").glob(f"{f}_*.sql"))
            self.assertEqual(len(arq), 1, f)
            self.assertEqual(lv.NOME[f], arq[0].stem)

    def test_baseline_is_complete(self):
        self.assertGreater(lv.BASELINE["rows"], 0)
        self.assertRegex(lv.BASELINE["digest_md5"], r"^[0-9a-f]{32}$")

    def test_malformed_mapping_is_refused(self):
        # a version that does not sort after the baseline must be rejected by the loader
        import json
        import tempfile
        dados = json.loads((AQUI / "ledger_versions.json").read_text(encoding="utf-8"))
        dados["migrations"][0]["ledger_version"] = lv.BASELINE["max_version"]
        with tempfile.TemporaryDirectory() as d:
            copia = Path(d) / "ledger_versions.json"
            copia.write_text(json.dumps(dados), encoding="utf-8")
            fonte = (AQUI / "ledger_versions.py").read_text(encoding="utf-8").replace(
                "AQUI = Path(__file__).resolve().parent", f"AQUI = Path({str(Path(d))!r})")
            fonte = fonte.replace("RAIZ = AQUI.parents[2]", f"RAIZ = Path({str(RAIZ)!r})")
            (Path(d) / "lv_mau.py").write_text(fonte, encoding="utf-8")
            with self.assertRaises(SystemExit):
                carregar("lv_mau", Path(d))

    def test_every_artifact_uses_the_same_mapping(self):
        artefatos = {
            "runner": ler("scripts/rene-api/prod/rene_api_prod_migrations.sql"),
            "preflight": ler("scripts/rene-api/prod/prod_01_preflight.sql"),
            "postcheck": ler("scripts/rene-api/prod/prod_04_postcheck.sql"),
            "report": ler("scripts/rene-api/prod/prod_05_recovery_report.sql"),
            "rehearsals": ler("scripts/rene-api/qa/prod_rehearsals.sql"),
        }
        for nome, texto in artefatos.items():
            for f in lv.ARQUIVOS:
                self.assertIn(lv.LEDGER[f], texto, f"{nome} lacks ledger version {lv.LEDGER[f]}")
                self.assertIn(lv.NOME[f], texto, f"{nome} lacks ledger name {lv.NOME[f]}")
        # the previous convention (file prefix as the ledger version) is gone everywhere
        for nome in ("runner", "preflight", "postcheck"):
            self.assertNotRegex(artefatos[nome], r"values \('\d{8}_\d{3}', ", nome)

    def test_runbook_table_matches_the_mapping(self):
        runbook = ler("docs/api/rene-producao-runbook.md")
        for f in lv.ARQUIVOS:
            self.assertRegex(runbook, rf"\|\s*`?{f}`?\s*\|\s*`?{lv.LEDGER[f]}`?\s*\|", f"runbook mapping row for {f}")
        self.assertIn(lv.BASELINE["digest_md5"], runbook)
        self.assertIn(lv.BASELINE["max_version"], runbook)


class Runner(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.texto = runner.construir()
        cls.cortes = cortes(cls.texto)

    def test_nine_chunks(self):
        self.assertEqual(list(self.cortes), runner.VERSOES)

    def test_registration_is_inside_the_transaction_before_the_final_commit(self):
        for f, chunk in self.cortes.items():
            linhas = [l.strip() for l in chunk.split("\n") if l.strip() and not l.strip().startswith("--")]
            self.assertEqual(linhas[0].lower(), "begin;", f)
            self.assertEqual(linhas[-1].lower(), "commit;", f)
            self.assertEqual(chunk.count("insert into supabase_migrations.schema_migrations"), 1, f)
            # the registration is the last statement before the final commit, under the fixed ledger version and name
            self.assertEqual(linhas[-3], "insert into supabase_migrations.schema_migrations (version, name)", f)
            self.assertEqual(linhas[-2], f"values ('{lv.LEDGER[f]}', '{lv.NOME[f]}');", f)
            self.assertLess(chunk.index("insert into supabase_migrations.schema_migrations"), chunk.rindex("commit;"), f)

    def test_registration_refuses_an_existing_version_or_name(self):
        for f, chunk in self.cortes.items():
            self.assertIn(f"where version = '{lv.LEDGER[f]}' or name = '{lv.NOME[f]}'", chunk, f)
            self.assertIn("raise exception 'ABORTADO: ledger already holds version", chunk, f)
            self.assertNotIn("where not exists", chunk[chunk.index("-- ledger entry"):], f"{f}: a silent skip would hide a collision")

    def test_nothing_after_the_commit_but_comments(self):
        for f, chunk in self.cortes.items():
            resto = chunk[chunk.rindex("commit;") + len("commit;"):]
            self.assertEqual("".join(l for l in resto.split("\n") if l.strip() and not l.strip().startswith("--")), "", f)

    def test_original_migration_bytes_are_preserved(self):
        for f, chunk in self.cortes.items():
            fonte = sorted((RAIZ / "supabase/migrations").glob(f"{f}_*.sql"))[0].read_bytes().decode("utf-8").replace("\r\n", "\n").rstrip()
            sem = re.sub(r"-- ledger entry:[^\n]*\ndo \$registro\$.*?\$registro\$;\ninsert into[^\n]*\nvalues[^\n]*;\n", "", chunk, count=1, flags=re.S).rstrip()
            self.assertEqual(sem, fonte, f"{f}: the chunk differs from its source beyond the registration")

    def test_manifest_hashes_are_of_the_unmodified_sources(self):
        import hashlib
        for f in runner.VERSOES:
            fonte = sorted((RAIZ / "supabase/migrations").glob(f"{f}_*.sql"))[0].read_bytes().decode("utf-8").replace("\r\n", "\n")
            self.assertIn(f"{f}  ledger {lv.LEDGER[f]}  sha256 {hashlib.sha256(fonte.encode()).hexdigest()[:16]}", self.texto)

    def test_exactly_ten_ledger_inserts(self):
        self.assertEqual(self.texto.count("insert into supabase_migrations.schema_migrations"), 10)

    def test_guard_pins_the_baseline_and_checks_collisions_before_anything_runs(self):
        guarda = self.texto[:self.texto.index("-- ===== BEGIN")]
        # the guard is the first executable block, before any migration
        self.assertIn(f"v_n is distinct from {lv.BASELINE['rows']}", guarda)
        self.assertIn(f"v_max is distinct from '{lv.BASELINE['max_version']}'", guarda)
        self.assertIn(f"v_dig is distinct from '{lv.BASELINE['digest_md5']}'", guarda)
        self.assertIn("ABORTADO: the migration ledger is not the pinned baseline", guarda)
        self.assertIn("ABORTADO: a René migration version or name is already in the ledger", guarda)
        self.assertIn(lv.pares_sql(), guarda)
        self.assertNotIn("YYYYMMDD_NNN", guarda)

    def test_missing_final_commit_is_refused(self):
        with self.assertRaises(runner.ErroBuild):
            runner.com_registro("begin;\nselect 1;\nselect 2;\n", "x", "y")
        with self.assertRaises(runner.ErroBuild):
            runner.com_registro("begin;\nselect 1;\ncommit;\nselect 2;\n", "x", "y")

    def test_generated_files_are_current(self):
        for script in (AQUI / "build_prod_migrations.py", AQUI / "build_recovery_report.py", AQUI / "build_prod_checks.py",
                       RAIZ / "scripts/rene-api/qa/build_qa_reconcile.py"):
            r = subprocess.run([sys.executable, "-I", str(script), "--check"], capture_output=True, text=True)
            self.assertEqual(r.returncode, 0, f"{script.name}: {r.stderr}")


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
            self.assertIsNone(re.search(r"\b" + proibido + r"\b", sem_str, re.I), proibido)

    def test_expected_counts(self):
        self.assertEqual(len(re.findall(r"'scope', '", self.sql)), 11)
        self.assertEqual(len(re.findall(r"'endpoint', '", self.sql)), 19)
        self.assertEqual(len(set(re.findall(r"\(\d+, '(\d{8}_\d{3})', '\d{14}', '", self.sql))), 10)

    def test_ledger_versions_and_names_come_from_the_mapping(self):
        for f in lv.ARQUIVOS:
            self.assertIn(f"'{f}', '{lv.LEDGER[f]}', '{lv.NOME[f]}'", self.sql)

    def test_names_match_the_runner_registration(self):
        runner_txt = runner.construir()
        for f in lv.ARQUIVOS:
            self.assertIn(f"values ('{lv.LEDGER[f]}', '{lv.NOME[f]}');", runner_txt)

    def test_replaced_functions_are_not_effects_of_the_replacing_migration(self):
        # api_provisionar_credencial is created by 20261127_101 and only replaced by 20261202_101
        self.assertNotIn("'20261202_101', '20261204000009', '20261202_101_enable_rene_prod_provisioning', 'function'", self.sql)

    def test_assistente_guard_is_an_effect_of_the_foundation(self):
        self.assertIn("'function', 'api_assistente_sem_permissoes'", self.sql)
        self.assertIn("'trigger', 'trg_assistente_sem_permissoes'", self.sql)

    def test_verdicts_are_fail_closed(self):
        for texto in ("ABORT: the migration ledger", "ABORT: unexpected state", "ALL_APPLIED", "REGISTER_ONLY", "RESUME_FROM",
                      "VERSION_MISMATCH", "NAME_MISMATCH"):
            self.assertIn(texto, self.sql)


class PreflightEPostcheck(unittest.TestCase):
    def test_preflight_pins_the_baseline_and_checks_collisions(self):
        sql = ler("scripts/rene-api/prod/prod_01_preflight.sql")
        self.assertIn(f"count(*) = {lv.BASELINE['rows']}", sql)
        self.assertIn(lv.BASELINE["digest_md5"], sql)
        self.assertIn(lv.BASELINE["max_version"], sql)
        self.assertIn("none of the ten René versions or names is registered", sql)
        self.assertNotIn("YYYYMMDD_NNN", sql)

    def test_postcheck_expects_at_least_baseline_plus_ten_rows(self):
        # ">=": later releases (e.g. 20261207_101) legitimately add ledger rows after the ten René ones.
        sql = ler("scripts/rene-api/prod/prod_04_postcheck.sql")
        self.assertIn(f">= {lv.BASELINE['rows'] + len(lv.ARQUIVOS)}", sql)
        self.assertIn("trg_assistente_sem_permissoes", sql)

    def test_postcheck_expects_21_endpoints_and_the_reconciliation_release(self):
        sql = ler("scripts/rene-api/prod/prod_04_postcheck.sql")
        self.assertIn("pronamespace = 'public'::regnamespace) = 21", sql)
        self.assertIn("(select count(*) from public.api_endpoints) = 21", sql)
        self.assertIn("20261207_101_add_rene_estoque_reconciliacao", sql)

    def test_templates_have_no_leftover_placeholders(self):
        for nome in checks.ALVOS:
            self.assertNotRegex(checks.construir(nome), r"__[A-Z0-9_]+__")


class GuardaDoAssistente(unittest.TestCase):
    """20261127_101 amendment: a machine identity can hold no pode_* permission, whatever column order the installs happen in."""

    migracao = "supabase/migrations/20261127_101_add_api_maquina_foundation.sql"

    def test_trigger_and_function_are_in_the_foundation_migration(self):
        t = ler(self.migracao)
        self.assertIn("create or replace function public.api_assistente_sem_permissoes()", t)
        self.assertIn("create trigger trg_assistente_sem_permissoes", t)
        self.assertIn("before insert or update on public.funcionarios", t)
        self.assertIn("revoke all on function public.api_assistente_sem_permissoes() from public, anon, authenticated, service_role;", t)
        # generic over every pode_* column, so it does not name the Card #10 column that QA lacks
        self.assertIn("e.key like 'pode\\_%' and e.value <> 'false'::jsonb", t)
        self.assertNotIn("pode_corrigir_imagens_produto", t[t.index("api_assistente_sem_permissoes()"):])

    def test_rollback_removes_the_guard_before_the_assistente_rows(self):
        r = ler("supabase/rollback/20261127_101_api_maquina_ROLLBACK.sql")
        self.assertIn("drop trigger if exists trg_assistente_sem_permissoes on public.funcionarios;", r)
        self.assertIn("drop function if exists public.api_assistente_sem_permissoes();", r)
        self.assertLess(r.index("trg_assistente_sem_permissoes"), r.index("delete from public.funcionarios where cargo = 'Assistente'"))

    def test_rehearsal_rollback_copies_remove_it_too(self):
        for rel in ("scripts/rene-api/qa/slice0_rollback_rehearsal.sql", "scripts/rene-api/qa/full_chain_rollback_rehearsal.sql"):
            t = ler(rel)
            self.assertIn("drop function if exists public.api_assistente_sem_permissoes();", t, rel)
            self.assertIn("'trg_assistente_sem_permissoes'", t, rel)

    def test_foundation_suite_covers_the_permission_flags(self):
        t = ler("supabase/tests/api_maquina_foundation.sql")
        for chave in ("ASSISTENTE_SEM_PERMISSAO: pode_gerenciar_termos_busca", "ASSISTENTE_SEM_PERMISSAO: pode_gerenciar_imagens_produto",
                      "ASSISTENTE_SEM_PERMISSAO: pode_corrigir_imagens_produto", "a human employee cannot hold permissions"):
            self.assertIn(chave, t)

    def test_qa_reconcile_block_is_exactly_the_migration_text(self):
        bloco = reconcilia.bloco()
        t = ler(self.migracao)
        self.assertIn(bloco.replace("create or replace trigger", "create trigger").rstrip("\n"), t)
        self.assertNotIn("drop ", bloco.lower().replace("-- ", ""))  # the QA connector declines statements that remove objects

    def test_qa_package_requires_the_reconciliation(self):
        pacote = ler("scripts/rene-api/qa/qa_validation_package.sql")
        self.assertIn("PRECONDITION FAILED: apply scripts/rene-api/qa/qa_reconcile_20261127_101.sql", pacote)
        self.assertIn("'schema objects', '327'", pacote)
        # The 20261207_101 schema delta is proven, not assumed: 12 new objects, and the fingerprint of the 315 earlier ones unchanged.
        self.assertIn("('reconciliation objects (20261207_101)', '12')", pacote)
        self.assertIn("('fingerprint of the objects that existed before 20261207_101', '61d7a38d7c0650944fda0857c8143267')", pacote)

    def test_funcionarios_permission_columns_are_all_covered(self):
        # Every boolean permission column that any migration adds to funcionarios is named pode_*, so the trigger covers it.
        for arq in sorted((RAIZ / "supabase/migrations").glob("*.sql")):
            t = arq.read_bytes().decode("utf-8")
            for col in re.findall(r"alter table public\.funcionarios\s+add column (\w+) boolean", t, re.I):
                self.assertTrue(col.startswith("pode_") or col in ("is_active", "escala_grupo_gestao"), f"{arq.name}: {col} would escape the Assistente guard")


class ReleaseReconciliacaoTests(unittest.TestCase):
    """Production package of 20261207_101 (inventory reconciliation)."""

    @classmethod
    def setUpClass(cls):
        cls.rel = carregar("build_release_reconciliacao")
        cls.aplicar = ler("supabase/deploy/20261207-rene-estoque-reconciliacao/apply.sql")
        cls.reverter = ler("supabase/deploy/20261207-rene-estoque-reconciliacao/rollback.sql")

    def test_generated_files_are_current(self):
        self.assertEqual(self.aplicar, self.rel.construir_aplicar())
        self.assertEqual(self.reverter, self.rel.construir_rollback())

    def test_apply_is_one_transaction_with_the_ledger_row(self):
        self.assertEqual(len(re.findall(r"^begin;$", self.aplicar, re.M)), 1)
        self.assertEqual(len(re.findall(r"^commit;$", self.aplicar, re.M)), 1)
        self.assertNotRegex(self.aplicar, r"(?im)^rollback;")
        self.assertIn("insert into supabase_migrations.schema_migrations (version, name) values ('20261207000001', '20261207_101_add_rene_estoque_reconciliacao')", self.aplicar)
        self.assertLess(self.aplicar.index("create table public.estoque_linx_captura"), self.aplicar.index("insert into supabase_migrations"))

    def test_apply_refuses_unsafe_states(self):
        for chave in ("api_config.ambiente must be prod", "already registered in the ledger", "ledger already holds a version >=",
                      "expected the 19 first-release", "capture tables already exist", "an inventory sync is running"):
            self.assertIn(chave, self.aplicar)

    def test_version_sorts_after_production_latest_and_ledger_name_is_the_file_name(self):
        self.assertGreater(self.rel.VERSAO, "20261205230221")
        self.assertEqual(len(self.rel.VERSAO), 14)
        self.assertTrue((RAIZ / "supabase/migrations" / (self.rel.NOME + ".sql")).exists())

    def test_rollback_removes_the_ledger_row_and_never_touches_inventory(self):
        self.assertIn("delete from supabase_migrations.schema_migrations where version = '20261207000001'", self.reverter)
        for proibido in ("estoque_atual", "estoque_aplicar_sync", "api_credenciais"):
            self.assertNotRegex(self.reverter, rf"(?i)(delete from|drop table|update)\s+public\.{proibido}")
        self.assertEqual(len(re.findall(r"^commit;$", self.reverter, re.M)), 1)

    def test_historical_first_release_is_untouched(self):
        self.assertNotIn("estoque_linx_captura", ler("scripts/rene-api/prod/rene_api_prod_migrations.sql"))


if __name__ == "__main__":
    unittest.main(verbosity=2)
