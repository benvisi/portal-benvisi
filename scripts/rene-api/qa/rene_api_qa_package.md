# René API: manual QA package (Slices 0–6) — three SQL Editor executions

QA project **`fupdeihsucacsprunljk` only**: Supabase dashboard → QA project → **SQL Editor → New query**. For each execution:

1. Run the PowerShell lines.
2. Paste into the editor.
3. Press **Run**.

Nothing persists. Execution 1 and execution 3 are read-only. Execution 2 runs 15 separate transactions that each end in `ROLLBACK`. All data is fictional.

**Never run the files in `supabase/rollback/` directly.** They are the real, committing rollbacks.

PowerShell, from any folder:

```powershell
$W = 'C:\Users\benvi\OneDrive\Documentos\GitHub\portal-benvisi-worktrees\rene-api'
```

## Current state (2026-12-01)

- **Migrations applied to QA, in order:** `20261127_101` → `20261130_201` → `20261130_301` → `20261130_401` (including the D2.1 correction, re-applied 2026-12-01) → `20261130_501` → `20261201_101` → `20261201_201` → `20261201_301`. Nothing is pending.
- **Already PASS via MCP:**
  - the Slice 2–6 suites;
  - the Slice 2 suite re-run after D2.1 (60 assertion statements);
  - the consolidated regression;
  - the post-check against the new baseline (27/27, 314 objects, fingerprint `58ffbe27…`).
- **Manual run 2026-12-01 (first runner execution):** S01–S13 **PASS**. That covers all 8 suites, including the Slice 0/1 regression re-runs and D2.1, and the Slice 6 → Slice 2 rollback rehearsals. It stopped at **S14** with `[QA-S14 slice1_rollback_rehearsal] R3 Slice 0 endpoint affected`. QA was afterwards verified identical to the baseline.
  - **Root cause: a stale assertion, not a rollback defect.** R3 hard-coded "after the Slice 1 rollback, the only endpoint left is `status`". That was true when the rehearsal was written (Slices 0–1 only) and false with Slices 2–6 installed, where 16 other endpoints legitimately remain. The Slice 1 rollback is independent of Slices 2–6: no later object references a Slice 1 object (checked in the repository and in the live QA function bodies), and it only deletes `catalogo`-scoped rows.
  - **Fix:** the rehearsal now snapshots everything outside Slice 1 before the rollback (258 objects on QA: endpoints, scopes, credential grants, non-catalog audit and failure rows, and the definition and grants of every function not owned by Slice 1) and asserts it is exactly unchanged afterwards. This is valid with or without Slices 2–6 and stricter than before. All original assertions are kept.
- **Manual run 2026-12-08 (after applying `20261207_101`):** S01–S14 **PASS**, stopped at **S15** with `C1 René functions left`.
  - **Root cause: a stale assumption, not a rollback defect.** S15 rolls back only the historical six-slice chain and then asserts that no `api_*` / `rene_*` function is left. With the incremental reconciliation release installed, its 8 functions (`rene_estoque_*`, `api_estoque_*`, `api_meta_estoque_reconciliacao`, `estoque_reconciliacao_*`) are by design not part of that chain. QA was verified read-only afterwards: release installed, 21 endpoints, 3 credentials, 98 audit rows, no capture rows, nothing persisted.
  - **Fix:** S15 first rolls back the incremental release with the unchanged body of `20261207_101_rene_estoque_reconciliacao_ROLLBACK.sql` (idempotent), asserts the release is fully gone and the original API is intact (19 endpoints, 11 scopes, 19 `rene_*` functions), then rolls back the chain as before. The end-state assertions C1–C8 are unchanged and still strict. S14 is unaffected (its snapshot excludes `catalogo`-scoped rows and it only touches Slice 1 objects). `slice0_rollback_rehearsal.sql` is not part of the runner and stays valid only after every later slice and release is rolled back.
  - The runner requires the reconciliation migration to be installed (S08 expects 21 endpoints, S17 tests them): apply the migration first, then run it.
- **Outstanding:** re-run the runner from S01 (it is fully rolled back and repeatable).

## The three executions

| # | What | PowerShell | Expected result | Stop condition |
|---|---|---|---|---|
| 1 | **Baseline pre-check** (read-only) | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\final_post_check.sql" \| Set-Clipboard` | 28 rows: **27 PASS + 1 INFO** | Any `FAIL`: stop. QA changed since 2026-12-01; report the failing rows. |
| 2 | **All suites and rollback rehearsals** (15 steps, one execution) | `python -I "$W\scripts\rene-api\qa\build_qa_runner.py" --check`<br>then<br>`Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\rene_api_qa_runner.sql" \| Set-Clipboard` | **One row:** `resultado = PASS`, `etapas = 15` | `--check` prints `STALE`: do not run. Any `ERROR`: stop; record the `[QA-Snn …]` tag and the assertion id. |
| 3 | **Final integrity post-check** (read-only, same file as 1) | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\final_post_check.sql" \| Set-Clipboard` | **27 PASS + 1 INFO**, identical to execution 1 | Any `FAIL`: report. Something persisted or the schema changed. |

The editor may warn about destructive operations in execution 2. Confirm: every step inside ends in `ROLLBACK`.

### Execution 2: steps in order

The runner is generated from the step files by `build_qa_runner.py` and is never edited by hand.

| Tag | Step | Source |
|---|---|---|
| S01 | Slice 0 suite (regression) | `supabase/tests/api_maquina_foundation.sql` |
| S02 | Slice 1 suite (regression) | `supabase/tests/api_catalogo.sql` |
| S03 | Slice 2 suite (includes D2.1) | `supabase/tests/api_termos_busca.sql` |
| S04 | Slice 3 suite | `supabase/tests/api_vendas_desempenho.sql` |
| S05 | Slice 4 suite | `supabase/tests/api_checklist.sql` |
| S06 | Slice 5 suite | `supabase/tests/api_operacoes.sql` |
| S07 | Slice 6 suite | `supabase/tests/api_embalagens_treinamentos.sql` |
| S08 | Consolidated regression (all 19 endpoints) | `supabase/tests/api_regressao_consolidada.sql` |
| S09–S14 | Rollback rehearsals, Slice 6 → Slice 1 | `scripts/rene-api/qa/slice{6..1}_rollback_rehearsal.sql` |
| S15 | Full-chain rollback rehearsal: first the incremental reconciliation release (20261207_101), then 6 → 0, hash-checked return to the pre-René Production state | `scripts/rene-api/qa/full_chain_rollback_rehearsal.sql` |

`slice0_rollback_rehearsal.sql` is valid only after every later slice has been rolled back. Its coverage is inside S15.

### Why consolidating is safe here (evaluated 2026-12-01)

| Requirement | How it is preserved |
|---|---|
| **Full assertion coverage** | Every step file is included verbatim. The build proves that removing the inserted tags reproduces each source byte for byte, and that every one of the 491 `ASSERT`s (plus 10 `raise exception` messages) received a tag. Function bodies are never touched, because rehearsals hash-check the restored originals. |
| **Transaction isolation** | Each step keeps its own `begin … rollback`. Steps are **not** merged into one transaction, because several reuse the same test credential identifiers and expect empty audit counts. No step changes session-level settings; each starts with a clean slate. |
| **Dependency order** | Suites first (S01–S08), then rehearsals from the newest slice to the oldest (S09–S14), then the full chain (S15). Each rehearsal rolls back, so later steps see the fully migrated schema. |
| **Fail-fast** | PostgreSQL aborts the rest of a multi-statement script at the first error. This was verified on QA on 2026-12-01: a probe script's second step failed, and its third step and final `select` never ran. No transaction was left open (0 sessions idle in transaction). The final `PASS` row exists only if all 15 steps finished. |
| **Diagnostic clarity** | 17 assertion messages are shared between files (for example `C1`, `B1 keys`, `REHEARSAL_QA_ONLY`). In the runner, every assertion and raise message is prefixed with its step, for example `[QA-S03 api_termos_busca] B3 unknown produto`. |
| **Stale-runner risk** | `build_qa_runner.py --check` refuses a runner that does not match its sources. Each step's source sha256 is listed in the runner header. |

**Residual risk.** The 216 KB combined runner has not been executed end to end; MCP declines destructive DDL. All 15 steps have run individually: S03–S08 via MCP, and S01, S02 and the earlier rehearsals manually. Fail-fast behaviour was probed on QA. If the SQL Editor rejects the size or times out (the `postgres` role has no statement timeout), use the fallback below. That is not a test failure.

### Fallback: individual steps (diagnosis or an editor limit)

Run the same 15 files one at a time, in the order in the table above. Each one's expected result is "Success. No rows returned". Use one PowerShell line per file, for example:

```powershell
Get-Content -Raw -Encoding UTF8 "$W\supabase\tests\api_termos_busca.sql" | Set-Clipboard
```

After a failure in execution 2, re-run only the failed step's file to read its error in isolation. The step tag names the file.

## What the package proves

| Area | Where |
|---|---|
| Authentication: no, malformed, unknown, expired, revoked or cross-environment credential; deactivated identity | S01; S08 on every endpoint |
| Authorization: explicit scopes per endpoint, scope-denial auditing | Each slice suite; S08 |
| Field exposure: response key allowlists; no legal names, ids, actors, customer or employee free text, or credentials | Each slice suite; S08 secret-field scan |
| Rate limits (atomic, per minute and per Manaus day) | S01; S08; HTTP 80-request concurrency burst (2026-11-27) |
| Audit integrity: allowlisted parameters, truncation, bounded growth, no plaintext | S01 and each slice suite; S08 |
| D2.1: known out-of-stock references accepted, unknown references rejected, employee path unchanged | S03 section I |
| Operational exclusions: René has no login or session, is in no selector, is not on the Escala or in any operational table; Observador unchanged | S01; S06; S08 |
| Existing employee functionality: the 6 refactored RPCs are identical to verbatim pre-refactor copies and keep their contracts | S02, S06, S08 |
| Reversibility | S09–S15 |

## Migration order and dependencies (for any future environment)

| # | Migration | Depends on |
|---|---|---|
| 1 | `20261127_101_add_api_maquina_foundation` | Card #48 `20261127_001` (in Production) |
| 2 | `20261130_201_exclude_assistente_from_escala_periodo` | 1; Card #48 `20261130_101` (in Production) |
| 3 | `20261130_301_add_rene_catalogo` | 1 |
| 4 | `20261130_401_add_rene_termos_busca` | 1 |
| 5 | `20261130_501_add_rene_vendas_desempenho` | 1 |
| 6 | `20261201_101_add_rene_checklist` | 1, 5 (`api_resolver_intervalo`) |
| 7 | `20261201_201_add_rene_operacoes` | 1, 2 (current `get_escala_periodo` body) |
| 8 | `20261201_301_add_rene_embalagens_treinamentos` | 1, 5 |

Production has none of these. Applying them to Production is a separate, explicitly approved release step, gated on the privacy prerequisites in `docs/api/rene-api.md` §6.

## Next, separately: end-to-end demo dataset

The fictional dataset for René's first end-to-end session is **not** part of this package. Its plan, expected results and procedure are in `docs/api/rene-e2e-qa-dataset.md`. Run it only after executions 1–3 pass.
