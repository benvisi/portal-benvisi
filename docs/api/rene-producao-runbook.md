# René API: Production rollout runbook (draft, not executed)

Status: updated 2026-12-03 after the validation tasks (enablement rehearsals, migration-ledger registration, René's Production guide, acceptance matrix, phased-rollout review). **Nothing in this file has been run against Production.** Every Production step needs your explicit authorization at the time. Related: `rene-privacidade-checklist.md`, `rene-fases-e-autorizacao.md`, `rene-producao-aceitacao.md`, `rene-setup-producao-ptbr.md`.

## 1. Mandatory release gates (all must be true before step P1)

1. **Privacy and data-handling approval** recorded by you (checklist plus `rene-api.md` §6 items 1–4 and 6), **for the phase you intend to start with**. Phases 0 to 1b expose no employee-level data and do not need a recipient control; **phase 2 (employee-level) needs the approval and an enforceable recipient control** (`rene-fases-e-autorizacao.md` §4). Provider retention and data-processing terms are still unresolved as of 2026-12-03. `prod_03_ativar.sql` also refuses to run until you type the privacy confirmation into it.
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
| `scripts/rene-api/prod/prod_01_preflight.sql` | Read-only: not installed, Card #48, tables, **ledger convention and none of the nine registered** | Any FAIL |
| `rene_api_prod_migrations.sql` (built by `build_prod_migrations.py`) | One paste for nine migrations. **Registers each version in `supabase_migrations.schema_migrations` right after that migration commits** (version + name only, as in the 2026-08 manual backfill) | Already installed, version already registered, ledger missing or not in the `YYYYMMDD_NNN` convention, Card #48 missing |
| `prod_02_configurar.sql` | Branch code and suggestion limit; does not activate | Not `nao_configurado`, René inactive, no sales rows |
| `prod_03_ativar.sql` | The only activation; inert until you type two confirmations | Anything unexpected, already activated |
| `prod_04_postcheck.sql` | Read-only health, ledger (nine versions), disabled endpoints, credentials, calls, failures | A FAIL row |

**Migration history rules.** Existing history is preserved (inserts only; the runner never updates or deletes ledger rows). A version is recorded only after its own migration has committed, and a failed migration stops the run before its entry, so history never lists an unapplied migration. A version already present blocks the run, and `where not exists` makes each insert idempotent. If a migration commits but its ledger insert fails, `prod_01_preflight.sql` row 12 and the post-check row 22 show the mismatch and you register that one version by hand. The ledger format in Production is **confirmed read-only at P1**; I have not read it.

**Validation done on QA (2026-12-03), all rolled back, nothing committed as `prod`:**
- Simulated-Production suite and provisioning guards (earlier).
- `scripts/rene-api/qa/prod_rehearsals.sql`: A. `prod_03_ativar.sql` succeeds on a fresh-install look-alike (credential and audit tables swapped for empty ones by rename) and is then refused; B. the migration rollback restores the original function **byte-identically** with no grants, and the forward migration re-applies exactly; C. the ledger guard and registration; D. disabling `vendas_periodo` leaves `vendas_comparativo` working.
- One-paste package `scripts/rene-api/qa/qa_validation_package.sql` (16-step runner, rehearsals, post-check).

## 6. Steps

"Me (read-only)" means I run the script through the read-only Production connector; you paste nothing. Phases are defined in `rene-fases-e-autorizacao.md`.

| # | Action | Who | Expected | Stop if |
|---|---|---|---|---|
| P0 | Confirm section 1, choose the phase, record the approval | You | All true | Any false |
| P1 | `prod_01_preflight.sql`, plus a read-only look at the ledger format | Me (read-only) | Every row PASS | Any FAIL |
| P2 | Paste `rene_api_prod_migrations.sql` once. Last query: 19, 19, 11, `nao_configurado`, 0, true, 9 | You, then me | As listed | Any error: stop, report |
| P3 | Paste `prod_02_configurar.sql` | You | `nao_configurado`, `060420`, 20 | Any abort |
| P4 | Edit the two confirmations in `prod_03_ativar.sql`, paste it | You | `prod`, 0 credentials | Any abort |
| P5 | `gerar_credencial.py --ambiente prod --confirmo-producao --saida <file outside Git>`, paste the printed `select` into Production | You | One credential, `status` only, 3 days | Any error |
| P6 | Enter the key into René's masked input; René runs `smoke_rene.py --ambiente prod --etapa a` | You, René | 7/7 PASS | Any FAIL |
| P7 | `prod_04_postcheck.sql` (`status` ok, `catalogo_buscar` `escopo_negado`) and re-verify that Production logs do not contain the `X-Rene-Api-Key` value | Me (read-only) | Matches QA Stage A; header absent | Unexpected endpoint, header in logs |
| P8 | **One paste:** for phase 1b only, `update public.api_endpoints set ativo = false where codigo in ('vendas_periodo','lista_vez','limpeza','organizacao');` followed by the provisioning line for the new credential (`--ampliada`, the phase's scopes). Enter it, run `smoke_rene.py --ambiente prod --etapa aprovada --escopos <list>`, then revoke the status-only key | You, René | Scopes as approved | Any FAIL |
| P9 | Acceptance run from `rene-producao-aceitacao.md`, only the rows of the active phase | René, then me | As that file says | Any employee-level leak: kill switch |
| P10 | Day-1 and day-7 review with `prod_04_postcheck.sql` | Me (read-only) | No anomalies | — |

## 7. Shortest safe sequence for the first Production phase (phase 1: catalogue and search terms)

1. You: record the privacy approval for phase 1, confirm the restore point, review and merge the enablement.
2. Me: P1. You: P2, P3, P4 (three pastes). Me: confirm.
3. You: P5, P6. Me: P7.
4. You: P8 (rotate to `status`, `catalogo`, `termos_busca`; no endpoint switch needed). Me: P9 with rows S1 to T1 and N1/P1.
5. Me: day-1 and day-7 reviews.
Employee-level phases are separate, later decisions.

**Estimated hands-on time for you, excluding the privacy decisions and the code review: about 1.25 hours for phase 1 (range 1 to 1.75), in two sessions** (P0 to P7 about 45 minutes, P8 and P9 about 30 minutes). Phase 1b adds about 5 minutes (one extra statement in P8). P10 needs no effort from you.

## 8. Limitations and open items

- The migration runner has not run anywhere (nine migrations already exist on QA, so it cannot be rehearsed there). Its guard, registration statements and generated structure were rehearsed or checked by hash, but the first full run is Production's P2, with the abort-on-anything-unexpected design as the safety net. `build_prod_migrations.py --check` ties it to the reviewed files.
- The successful path of `prod_03_ativar.sql` is now rehearsed on a fresh-install look-alike, but not on a genuinely empty database.
- The full 16-step QA runner was **not executed by me** (it is a 261 KB paste; it is bundled in `qa_validation_package.sql` for you to run in one paste). Only the changed pieces and the new rehearsals were run.
- Production logging of the custom header is verified at P7, after the first call.
- The Production publishable key must be substituted into `rene-setup-producao-ptbr.md` by you before sending (not fetched).
- Recipient control for employee-level data is unresolved (`rene-fases-e-autorizacao.md` §4).
