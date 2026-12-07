# René API: Production rollout runbook (executed 2026-12-04; see §10)

Status: updated 2026-12-03 after the QA technical milestone closed (consolidated package passed) and the owner chose a **full-scope release without phasing**. The owner recorded privacy/LGPD approval and accepted the residual recipient-control risk on 2026-12-04; provider retention and data-processing terms remain unresolved. **Executed against Production on 2026-12-04 (record in §10); the steps below remain the reference for rotation and re-install.** Every Production step needs your explicit authorization at the time. Related: `rene-privacidade-checklist.md`, `rene-fases-e-autorizacao.md`, `rene-producao-aceitacao.md`, `rene-setup-producao-ptbr.md`.

## 1. Mandatory release gates (all must be true before step P1)

1. **Privacy and LGPD approval** recorded by you (checklist plus `rene-api.md` §6 items 1–4 and 6). **Owner approval recorded 2026-12-04 (not independent legal certification).** The intended release is **full scope (all 11 scopes, all 19 endpoints), with no phased functional release** (decision 2026-12-03), so employee-level data is in scope from the first full-scope credential. Provider retention and data-processing terms are still unresolved. `prod_03_ativar.sql` also refuses to run until you type the privacy confirmation into it.
1b. **Explicit risk acceptance for recipient control.** Technical recipient enforcement does not exist and no additional infrastructure is authorised. René's standing operating rules (recorded) say portal data is disclosed only in your authorised private WhatsApp conversations and direct authenticated Grok Bot conversations, while supplier communications, quote requests and authorised outbound team-group messages continue unaffected. These rules are behavioural, not enforced by the API or the platform (`rene-fases-e-autorizacao.md` §4: prompt instructions are not enforcement). **Owner accepted that residual risk on 2026-12-04.** Future enhancement, not authorised: options A to E in §4 of that file.
2. **Production enablement reviewed and merged by you** through the normal flow (section 5).
3. **A Production restore point exists today.** The nightly off-platform backup (`scripts/backup-prod/`) counts if the latest dump is under 24 hours old and valid; otherwise take one manually.
4. Prerequisites in `rene-api.md` §6 hold: Card #48 in Production (checked by effect in P1), logging re-verified for the custom header (P7), a named credential custodian.

## 2. Accepted risks (decided; not release blockers)

| Risk | Decision | Mitigation |
|---|---|---|
| Shared OS user across the owner's bots on René's host | Accepted 2026-12-01 | Secure input, short-lived credentials, scope limits, audit |
| René's secure credential may not persist across host refreshes | Accepted 2026-12-02. Provider ticket T-M4878 (2026-12-03): known issue, a computer update intended to fix it, and rotation through masked input supported. Not yet verified, so we proceed under the accepted risk | Fail closed plus the manual recovery in section 3 |

## 3. Credential custody: restore, rotate, revoke

**Fail closed (always).** If René has no credential, or the API answers `NAO_AUTENTICADO`, René makes **no further calls**, tells the owner it has no active credential, and never retries in a loop or uses a fallback. The server also rate-limits and counts failures.

**Restore after a lost variable (same credential, about 5 minutes).**
1. Confirm the loss: René says it has no credential, or the smoke test reports `RENE_API_KEY is not set`.
2. Re-enter the same key into René's **masked secret input** as `RENE_API_KEY` (from your password manager, or the protected local file if you kept one). Clipboard history off, clear it afterwards.
3. René runs `smoke_rene.py --ambiente prod --etapa a` (or `--etapa aprovada --escopos …`) once. Only after it passes does normal use resume.
4. If the key is not available, **rotate** instead.

**Rotate (about 10 minutes).**
1. `gerar_credencial.py --ambiente prod --confirmo-producao --saida <file outside Git>` (add `--ampliada` and the approved scopes only after the status-only credential has been proven). Only the hash line goes to SQL.
2. Provision it in the Production SQL editor, enter it into René's masked input, run the smoke test.
3. Revoke the old credential (`select public.api_revogar_credencial('<identifier>', '<reason>');`).
- Rotation is also how scopes widen. Maximum validity is 90 days.

**Revoke or stop.**
- One credential: `select public.api_revogar_credencial('<identifier>', '<reason>');`.
- Kill switch (René entirely): `update public.funcionarios set is_active = false where cargo = 'Assistente' and apelido = 'René';`.
- Deactivate the whole API: `update public.api_config set ambiente = 'nao_configurado' where id = 1;`.
- Disable one endpoint (reversible): `update public.api_endpoints set ativo = false where codigo = '<endpoint>';`.
- After a revoke, remove `RENE_API_KEY` from René's secret store if the provider interface allows; otherwise the revoked key is harmless. Delete local key files when the credential ends.

**Recovery check after any restore or rotation:** one smoke test, then `prod_04_postcheck.sql` for unexpected endpoints.

## 4. Housekeeping and optional items (none blocks the rollout)

- Done: both local QA credential files were deleted and verified (2026-12-02).
- Pending the provider: removal of the revoked QA key from René's secret store.
- Optional refinements (not implemented): sold-out signal in `catalogo_produto`, a no-data flag in `vendas_comparativo`, an open or unvalidated status in `checklist_conformidade`, a hint for empty approved-term searches.

## 5. What the Production enablement is, and how it was validated (commits `6df4199` and the 2026-12-03 validation commits)

| Piece | What it does | Fails closed on |
|---|---|---|
| `supabase/migrations/20261202_101_…` (rollback in `supabase/rollback/`) | `api_provisionar_credencial` provisions for the environment set in `api_config`; does **not** change `ambiente`. In prod, until `status` has authenticated, credentials are `status`-only and at most 7 days | Unconfigured environment, prefix mismatch, bad hash, validity outside 1–90, no scopes, wider-than-status before the proof |
| `gerar_credencial.py` | `--ambiente qa` (default) or `prod`; prod needs `--confirmo-producao`, defaults to `status` and 3 days, `--ampliada` for rotation | Missing confirmation, wrong combinations (no file written) |
| `smoke_rene.py` | `--ambiente qa` (default) or `prod`; exact host, key prefix and reported environment must match; `--etapa aprovada --escopos …` | Any mismatch, before a request is sent |
| `scripts/rene-api/prod/prod_01_preflight.sql` (generated by `build_prod_checks.py`) | Read-only: not installed, Card #48, tables, **the ledger is exactly the pinned baseline** (row count, latest version, digest of every `version\|name`), none of the nine versions or names present, the nine fixed versions sort after the latest | Any FAIL |
| `rene_api_prod_migrations.sql` (built by `build_prod_migrations.py`) | One paste for ten migrations. **Registers each migration under its fixed 14-digit ledger version (table in §5a) inside that migration's own transaction, as the statements just before its `commit;`**, so the change and its history row commit together or not at all (version + name only, as `20261201_001..004` were registered on 2026-12-03). The guard before the first migration aborts unless the ledger is exactly the pinned baseline | Already installed, ledger missing or **not the pinned baseline** (another release was registered), a René version or name already present, Card #48 missing |
| `prod_02_configurar.sql` | Branch code and suggestion limit; does not activate | Not `nao_configurado`, René inactive, no sales rows |
| `prod_03_ativar.sql` | The only activation; inert until you type two confirmations | Anything unexpected, already activated |
| `prod_05_recovery_report.sql` (built by `build_recovery_report.py`) | Read-only. Per migration: ledger entry versus the real effects (tables, columns, functions, scopes, endpoints), and a final VERDICT: `ALL_APPLIED`, `REGISTER_ONLY …`, `RESUME_FROM …` or `ABORT …`. Use it after any interrupted or failed run (§9) | Anything unexpected is `ABORT` |
| `prod_04_postcheck.sql` | Read-only health, ledger (ten versions), guard coverage of every `funcionarios` foreign key (row 24), disabled endpoints, credentials, calls, failures | A FAIL row |

**Migration history rules.** Existing history is preserved (inserts only; the runner never updates or deletes ledger rows). Production's ledger is mixed: 28 older rows use the manual `YYYYMMDD_NNN` form, the 69 newer rows (including the Card #48 and Card #10 migrations) use 14-digit timestamps with the migration file name as the name. René follows the **latest** convention, with versions fixed in `ledger_versions.json` (§5a), never assigned at run time. Each version is registered **inside its own migration's transaction** (the statements immediately before that migration's final `commit;`; the migration files are otherwise unchanged and the manifest hashes are of the unmodified sources). A registration that finds its version **or its name** already in the ledger raises, which rolls that migration back (there is no silent skip). So a migration is never committed without its history row, a failed migration leaves neither the change nor the row, and a failure of the ledger insert itself rolls the migration back. History can still disagree with the database only if something outside the runner changed one of them (a manual edit, a restore); `prod_05_recovery_report.sql` detects that. Rehearsed on QA in rolled-back transactions on a representative 14-digit ledger (`prod_rehearsals.sql` sections C, E and F): guard, collisions, success, failure after the registration, failure of the registration, and the recovery report's states.

**Validation done on QA (2026-12-03), all rolled back, nothing committed as `prod`:**
- Simulated-Production suite and provisioning guards (earlier).
- `scripts/rene-api/qa/prod_rehearsals.sql`: A. `prod_03_ativar.sql` succeeds on a fresh-install look-alike (credential and audit tables swapped for empty ones by rename) and is then refused; B. the migration rollback restores the original function **byte-identically** with no grants, and the forward migration re-applies exactly; C. the ledger guard (pinned baseline, a newer release, an edited name, a missing row, version and name collisions, an absent ledger) and the registration statements; D. disabling `vendas_periodo` leaves `vendas_comparativo` working; E. atomic registration; F. the recovery report under partial-deployment states. C, E and F run on a representative slice of Production's real ledger (mixed conventions, Card #48 and Card #10 rows, Production's extra column and unique key).
- One-paste package `scripts/rene-api/qa/qa_validation_package.sql` (16-step runner, rehearsals, post-check).

## 5a. Ledger mapping, baseline and the Assistente guard amendment (2026-12-03)

**Single source of truth:** `scripts/rene-api/prod/ledger_versions.json`. The runner, preflight, post-check, recovery report, QA rehearsals and the offline tests all read it, and a test checks this table against it. Names are the migration file names without `.sql`.

| Migration file | Ledger version |
|---|---|
| `20261127_101` | `20261204000001` |
| `20261130_201` | `20261204000002` |
| `20261130_301` | `20261204000003` |
| `20261130_401` | `20261204000004` |
| `20261130_501` | `20261204000005` |
| `20261201_101` | `20261204000006` |
| `20261201_201` | `20261204000007` |
| `20261201_301` | `20261204000008` |
| `20261202_101` | `20261204000009` |
| `20261203_101` | `20261204000010` |

**Pinned baseline (read-only from Production on 2026-12-03):** 98 rows, latest version `20261203000005` (`20261203_001_harden_scoring_lease_and_reacquisition_lock`), digest `72f3d9b322a6ac2ad072e4e11625fcaf` (re-baselined after the concurrency-hardening release; the 97 earlier rows were verified unchanged, digest `f960f175…`) (`md5(string_agg(version || '|' || coalesce(name,''), ';' order by version collate "C"))`). Production's ledger has `version text` primary key, nullable `statements`, `name`, `created_by`, `idempotency_key` (unique) and `rollback`.

**Tenth migration: `20261203_101_reconcile_machine_identity_guard_coverage`.** The foundation's machine-identity guard (`trg_bloquear_identidade_maquina`) is installed from the catalog at install time, so a table created later (Card #10's `produto_imagem_eventos_admin`, when migrations are built in filename order) was left uncovered; in Production that table already exists, so the guard covers it and this migration changes nothing but a marker comment on `api_bloquear_identidade_maquina()`. It is idempotent (an already covered table is untouched, a narrower trigger is widened, never narrowed), fails if any column stays uncovered, and its rollback removes only the marker (the guards stay; the foundation rollback removes them all). Verified on PGlite in filename order and in Production order (identical trigger set), plus `prod_04_postcheck.sql` row 24 after install. QA needs no reconciliation (it lacks Card #10 and every guard is already in place).

**If the baseline changed** (another Portal release was registered before René's deployment): the preflight row for the ledger FAILs and the runner's guard aborts; nothing is ever renumbered at run time. Then: (1) read the new ledger rows read-only and confirm they are another release's, not tampering; (2) check whether that release touches objects René's migrations touch (`funcionarios`, the escala and image RPCs); (3) update `baseline` (rows, max version, digest) and, if needed, the nine `ledger_version` values in `ledger_versions.json` so that they sort after the new latest version; (4) rebuild with `build_prod_migrations.py`, `build_prod_checks.py`, `build_recovery_report.py`, `build_prod_rehearsals.py` and `build_qa_validation_package.py`, update the table above, and run `test_migration_tooling.py` (it confirms every artifact and this table agree); (5) get the changed runner reviewed again, then proceed.

**Assistente permission guard (amendment of `20261127_101`, never applied to Production).** Card #10 added `funcionarios.pode_corrigir_imagens_produto` (present in Production, absent in QA); the foundation's check constraint named only the then-existing flags. `20261127_101` now also creates `api_assistente_sem_permissoes()` and the trigger `trg_assistente_sem_permissoes` (before insert or update on `funcionarios`), which refuses any `pode_*` column that is not false on an Assistente row. It inspects the row itself, so it works whether the column exists when the migration runs (Production) or is added later (QA, a fresh build), and it covers any future `pode_*` flag. Review of all 17 current `funcionarios` columns: the only permission-like ones are `pode_gerenciar_termos_busca`, `pode_gerenciar_imagens_produto`, `pode_corrigir_imagens_produto` and `escala_grupo_gestao` (the last was already in the constraint); `is_active` is a status, not a permission (René must be active). The rollback drops the trigger and function before it deletes the Assistente row.

**QA reconciliation.** QA already has the foundation installed in its pre-amendment form, so the persistent QA change is `scripts/rene-api/qa/qa_reconcile_20261127_101.sql` (one function and one trigger, extracted from the migration, idempotent, guarded to QA only). **It has not been applied** (approval needed). The QA validation package refuses to run until it has been applied, and its post-check baseline becomes 315 objects, fingerprint `61d7a38d7c0650944fda0857c8143267` (measured in a rolled-back transaction).

## 6. Steps

"Me (read-only)" means I run the script through the read-only Production connector; you paste nothing. Phases are defined in `rene-fases-e-autorizacao.md`.

| # | Action | Who | Expected | Stop if |
|---|---|---|---|---|
| P0 | Confirm section 1, choose the phase, record the approval | You | All true | Any false |
| P1 | `prod_01_preflight.sql` (read-only; **it already confirms the ledger**: exactly the pinned baseline, no René version or name, fixed versions sort after the latest), plus a look at the ledger table definition if you want a second confirmation (columns, defaults; an insert of `(version, name)` only is accepted, as it was for `20261203000001..4`). Also run `prod_05_recovery_report.sql` once as a baseline (expected: nine `MISSING`, verdict `RESUME_FROM 20261127_101`) | Me (read-only) | Every row PASS | Any FAIL. A ledger FAIL means another release changed the history after the baseline: **stop, do not paste P2**, follow "If the baseline changed" (§5a) |
| P2 | Paste `rene_api_prod_migrations.sql` once. Last query: 19, 19, 11, `nao_configurado`, 0, true, 10, 108 (ten René registrations; 98 baseline rows + 10). Then I run `prod_05_recovery_report.sql` (expected `ALL_APPLIED`) | You, then me | As listed | Any error, or any verdict other than `ALL_APPLIED`: stop, report, follow §9. **Do not re-paste the runner** |
| P3 | Paste `prod_02_configurar.sql` | You | `nao_configurado`, `060420`, 20 | Any abort |
| P4 | Edit the two confirmations in `prod_03_ativar.sql`, paste it | You | `prod`, 0 credentials | Any abort |
| P5 | `gerar_credencial.py --ambiente prod --confirmo-producao --saida <file outside Git>`, paste the printed `select` into Production | You | One credential, `status` only, 3 days | Any error |
| P6 | Enter the key into René's masked input; René runs `smoke_rene.py --ambiente prod --etapa a` | You, René | 7/7 PASS | Any FAIL |
| P7 | `prod_04_postcheck.sql` (`status` ok, `catalogo_buscar` `escopo_negado`) and re-verify that Production logs do not contain the `X-Rene-Api-Key` value | Me (read-only) | Matches QA Stage A; header absent | Unexpected endpoint, header in logs |
| P8 | **Full-scope rotation (all 11 scopes; no endpoint is disabled).** `gerar_credencial.py --ambiente prod --confirmo-producao --ampliada`, paste the printed `select`, enter the key into René's masked input, run `smoke_rene.py --ambiente prod --etapa aprovada --escopos <all 11>`. The provisioning guard only allows this after `status` has authenticated (P6/P7). **The status-only credential is revoked immediately after the full-scope credential passes its initial smoke test** (decision 2026-12-03): `select public.api_revogar_credencial('<status-only identifier>', 'replaced by full-scope credential');`, then remove it from René's secret store if the interface allows | You, René | 11 scopes, 19 endpoints reachable | Any FAIL |
| P9 | Acceptance run from `rene-producao-aceitacao.md` (full-scope rows) | René, then me | As that file says | Any disclosure outside your authorised conversations: kill switch |
| P10 | Day-1 and day-7 review with `prod_04_postcheck.sql` | Me (read-only) | No anomalies | — |

## 7. Shortest safe sequence for the full-scope release (decision 2026-12-03)

1. You: record the privacy and LGPD approval and the recipient-control risk acceptance (gates 1 and 1b), confirm the restore point, review and merge the enablement. **Do not start before both approvals.**
2. Me: P1. You: P2, P3, P4 (three pastes). Me: confirm.
3. You: P5, P6 (status-only, technical activation). Me: P7.
4. You: P8 (rotate to all 11 scopes). Me: P9 with the full-scope matrix.
5. Me: day-1 and day-7 reviews.
Phasing is no longer part of the plan. The endpoint switch (`api_endpoints.ativo`) remains available as an emergency control (§3).

**Estimated hands-on time for you, excluding the approvals and the code review: about 1.25 hours, in two sessions** (P0 to P7 about 45 minutes, P8 and P9 about 30 minutes). P10 needs no effort from you.

## 8. Limitations and open items

- The migration runner has not run anywhere (the first nine migrations already exist on QA, so it cannot be rehearsed there). Its guard and registration were rehearsed on QA against a representative 14-digit ledger (sections C and E of `prod_rehearsals.sql`, executed verbatim inside rolled-back transactions: pinned baseline, collisions, success, failure after the registration, failure of the registration); the preflight's ledger and collision checks were run read-only against Production and passed on 2026-12-03, and its structure is checked by hash and by offline tests, but the first full run is Production's P2, with the abort-on-anything-unexpected design and the recovery report (§9) as the safety net. `build_prod_migrations.py --check` ties it to the reviewed files.
- The successful path of `prod_03_ativar.sql` is now rehearsed on a fresh-install look-alike, but not on a genuinely empty database.
- The consolidated QA package (16-step runner, rehearsals, post-check; commit `eabe395`) **passed in your QA run on 2026-12-03** (no errors, 27 PASS, 0 FAIL, 1 INFO). I did not execute the full package myself.
- Production logging of the custom header is verified at P7, after the first call.
- The Production publishable key must be substituted into `rene-setup-producao-ptbr.md` by you before sending (not fetched).
- Recipient control for employee-level data is a known, unenforced limitation, accepted only if you say so explicitly (gate 1b). With a full-scope release, a failure of René's behavioural rules (for example a portal answer posted to a team group) has no technical backstop except the kill switches in §3.

## 9. Migration runner: partial-failure recovery (implemented 2026-12-03)

**What changed.** Each version is now registered in the ledger inside its own migration's transaction (§5), so the dangerous half-state "migration committed, history row missing" cannot come from the runner. The read-only `prod_05_recovery_report.sql` shows the real state after any interruption. There is **no automated resume runner**: a supervised operator resumes by hand, as below. Two things are deliberately **not assumed**: that the applied migrations form a contiguous prefix of the nine, and that the SQL Editor stops at the first error. The report checks both instead.

**Remaining failure modes.** Each migration is atomic, and the runner's guard blocks a re-paste once `api_config` exists, so:

| Situation | Database | Report |
|---|---|---|
| Runner completes | All ten applied and registered | `ALL_APPLIED` |
| A migration fails (the editor stops, or continues and later ones also fail or succeed) | That migration changed nothing and left no row. Others may be applied | `RESUME_FROM x` if the applied ones are a clean prefix; `ABORT` if anything else |
| The session dies mid-run | The in-flight migration is all or nothing | Same |
| Effects exist but the history row is missing (only after a manual edit, restore or outside intervention) | Objects present, no row | `REGISTER_ONLY x` |
| History claims a version whose effects are absent, a half-applied migration, or a wrong ledger name | Inconsistent | `ABORT` |

**Report statuses per version:** `OK` (registered and all effects present), `MISSING` (not registered and no effect), `REGISTER_ONLY`, `PARTIAL`, `REGISTERED_NO_EFFECT`, `NAME_MISMATCH` (the fixed version is registered under another name), `VERSION_MISMATCH` (the migration's name is registered under another version). The verdict is only ever `ALL_APPLIED`, `REGISTER_ONLY <versions>`, `RESUME_FROM <version>` (every earlier version `OK` and every later one `MISSING`), or `ABORT`. Anything outside those three safe patterns is `ABORT`. **Limit:** `20261130_201` is verified only by a weak probe that `20261201_201` also satisfies, so for that version the report cannot tell "applied" from "superseded".

**Manual recovery procedure (supervised; every step needs your authorization).**
1. **Stop.** Do not re-paste the runner, do not run any migration file by hand, do not edit the ledger.
2. Run `prod_05_recovery_report.sql` through the read-only connector (I do this). Keep the full result.
3. Read the verdict:
   - `ALL_APPLIED`: nothing to do; continue at P3 after the P2 verification query.
   - `ABORT`: **stop and investigate.** Do not resume. Compare the statuses, the Production logs and the backup (§1 gate 3); decide with me whether to restore or to repair a specific inconsistency. Never repair by guessing.
   - `REGISTER_ONLY <versions>`: confirm that the effects are really those migration's (not just a weak probe) and that the cause is understood, then register those versions by hand with the exact `do $registro$ … insert into supabase_migrations.schema_migrations (version, name) values (…)` statements inside that version's section of `rene_api_prod_migrations.sql` (the version and name come from the mapping in §5a; never invent one). Re-run the report.
   - `RESUME_FROM <version>`: the cause of the failure must be found and fixed first (read the error). Then copy **only** the section of `rene_api_prod_migrations.sql` between `-- ===== BEGIN <file> =====` and `-- ===== END <file> =====` for the resume version, then the next, in order, and paste them one section at a time (each includes its own registration). Run the report after each section; continue only while the verdict is `RESUME_FROM` the next version. Do not paste the runner's guard or its final query in this flow, and do not paste a section for a version the report calls `OK`.
4. Finish with the P2 verification query and a final `ALL_APPLIED`.

**Why not re-run migrations for a version that looks missing.** Migration 20261127_101 creates tables; 20261130_401 and 20261130_501 add columns; several migrations insert endpoint and scope rows without `on conflict`. Applying a committed migration again fails or duplicates rows. Only 20261202_101 (a function replacement) is naturally idempotent.

**Not built, by decision.** An automated "resume from version X" runner is deferred (supervised deployment).

## 10. Production rollout record (2026-12-04)

Run by the owner in the Production SQL editor, with read-only verification by the assistant after each step. Deliberately no business data, employee data or credential identifiers here; the credential register is the database (`api_credenciais`).

| Step | Outcome |
|---|---|
| P1 preflight, recovery baseline | All PASS; ledger exactly the pinned baseline; ten migrations MISSING. Preflight row 6 probed a function that only this release creates and would have errored on Production; fixed (probe `get_escala_periodo`, commit `8cdd26e`, separate PR) |
| P2 runner | One paste, no error; recovery report `ALL_APPLIED` (10/10); ledger 108 rows (`20261204000001..10`); 19 functions, 19 endpoints, 11 scopes |
| P3, P4 | Configured and activated (`prod`) |
| P5, P6 | Status-only credential, smoke test 7/7 (once); revoked after the full-scope credential's first use |
| P7 | Post-check rows all PASS (including 22 to 24); audit exactly the two expected status-only calls; the edge-log attributes visible through the connector hold no custom request header (provider logs themselves were not visible) |
| P8 | Full-scope credential (11 scopes, 3 days), smoke test 7/7 (once); revoked after the 90-day credential passed its smoke test |
| P9 | Accepted (`rene-producao-aceitacao.md`, "Production result") |
| Closeout | Operational credential: 11 scopes, **90-day validity**, provisioned 2026-12-04, **expires 2027-03-04 (about 13:04 Manaus)**, smoke test 7/7 (once). Exactly one active credential; the two earlier ones revoked; no non-Production credential |

**Credential renewal.** Rotate by **2027-02-18** (two weeks of margin before the 2027-03-04 expiry); schedule a reminder in the owner's calendar. Sequence (no downtime): `gerar_credencial.py --ambiente prod --confirmo-producao --ampliada --validade-dias 90 --escopos <all 11> --saida <file outside Git>`; paste the printed `select`; René enters the key in the masked input; one smoke test with `--etapa aprovada --escopos <all 11>`; revoke the previous credential; delete the old key files.

**Local cleanup after verification.** Delete every local key file created for the rollout (the status-only, the 3-day full-scope and any other file written with `--saida`), keeping only the file for the 90-day credential if the owner chooses to keep a protected copy (or none, if the password manager holds it). Ensure René's secret store uses only the current credential; removal of revoked stored values is not independently verified.

**Day-1 and day-7 reviews** (read-only, `prod_04_postcheck.sql` plus the checks below):
- Post-check rows all PASS; exactly one active credential; its last-use time is recent.
- Failed authentications: a handful at most, no new reasons; no endpoint outside the 19; no `erro` results.
- Search-term suggestions stay within the daily limit; the pending suggestion is moderated by a manager.
- The overnight image worker's first cycles finish normally (observation only; the worker is not part of this release).
- Day 7: audit volume, retention counters and a re-check of the kill-switch commands in §3.

---

## 11. Follow-up release: inventory reconciliation (`20261207_101`), prepared 2026-12-07, NOT applied

Adds `rene_estoque_total` and `rene_estoque_excecoes` (21 endpoints, still 11 scopes, no new credential or scope: both use `catalogo`, so the existing 90-day credential works as soon as a capture exists). The first release above stays exactly as it was applied; this is a separate, incremental package with its own README, apply, rollback and verify scripts: `supabase/deploy/20261207-rene-estoque-reconciliacao/`.

| Step | What | Who / approval |
|---|---|---|
| R1 | Backup / restore point; run `baseline.sql`; confirm no inventory sync is running | owner approves |
| R2 | Paste `apply.sql` once (guards, migration and ledger row in one transaction) | owner approves each Production write |
| R3 | `verify.sql` all `ok`; `prod_04_postcheck.sql` all PASS with the **21 / 11** assertions and row 25 | read-only |
| R4 | Deploy the three sync-script files on APLSERVER (the old script keeps working against the new database; the new script skips with a warning against the old one). Scheduled task and `.env` unchanged | owner approves |
| R5 | Observe the first hourly capture; call both endpoints; compare the total with Linx Manager | owner |
| R6 | René starts the daily routine (README, "Handoff") | owner |

Rollback: disable the two endpoints (non-destructive), or put the old script back and run `rollback.sql` (exact reversal, rehearsed). Day-1 review additions: `verify.sql`, the last two rows of `prod_04_postcheck.sql` (capture age and failed attempts), and the audit for `estoque_total` / `estoque_excecoes`. The 19-endpoint expectations in §10 and in the acceptance record describe the first release and stay as historical record.
