# René API: Production rollout runbook (draft, not executed)

Status: updated 2026-12-03 after the QA technical milestone closed (consolidated package passed) and the owner chose a **full-scope release without phasing**. Privacy/LGPD approval and recipient-control risk acceptance are still pending. **Nothing in this file has been run against Production.** Every Production step needs your explicit authorization at the time. Related: `rene-privacidade-checklist.md`, `rene-fases-e-autorizacao.md`, `rene-producao-aceitacao.md`, `rene-setup-producao-ptbr.md`.

## 1. Mandatory release gates (all must be true before step P1)

1. **Privacy and LGPD approval** recorded by you (checklist plus `rene-api.md` §6 items 1–4 and 6). **Pending as of 2026-12-03.** The intended release is **full scope (all 11 scopes, all 19 endpoints), with no phased functional release** (decision 2026-12-03), so employee-level data is in scope from the first full-scope credential. Provider retention and data-processing terms are still unresolved. `prod_03_ativar.sql` also refuses to run until you type the privacy confirmation into it.
1b. **Explicit risk acceptance for recipient control.** Technical recipient enforcement does not exist and no additional infrastructure is authorised. René's standing operating rules (recorded) say portal data is disclosed only in your authorised private WhatsApp conversations and direct authenticated Grok Bot conversations, while supplier communications, quote requests and authorised outbound team-group messages continue unaffected. These rules are behavioural, not enforced by the API or the platform (`rene-fases-e-autorizacao.md` §4: prompt instructions are not enforcement). **Pending your explicit acceptance of that residual risk.** Future enhancement, not authorised: options A to E in §4 of that file.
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
| P8 | **Full-scope rotation (all 11 scopes; no endpoint is disabled).** `gerar_credencial.py --ambiente prod --confirmo-producao --ampliada`, paste the printed `select`, enter the key into René's masked input, run `smoke_rene.py --ambiente prod --etapa aprovada --escopos <all 11>`. The provisioning guard only allows this after `status` has authenticated (P6/P7). The status-only credential is kept through P5 to P7 and is revoked or left to expire after the full-scope key passes: **confirm which you want (open question)** | You, René | 11 scopes, 19 endpoints reachable | Any FAIL |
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

- The migration runner has not run anywhere (nine migrations already exist on QA, so it cannot be rehearsed there). Its guard, registration statements and generated structure were rehearsed or checked by hash, but the first full run is Production's P2, with the abort-on-anything-unexpected design as the safety net. `build_prod_migrations.py --check` ties it to the reviewed files.
- The successful path of `prod_03_ativar.sql` is now rehearsed on a fresh-install look-alike, but not on a genuinely empty database.
- The consolidated QA package (16-step runner, rehearsals, post-check; commit `eabe395`) **passed in your QA run on 2026-12-03** (no errors, 27 PASS, 0 FAIL, 1 INFO). I did not execute the full package myself.
- Production logging of the custom header is verified at P7, after the first call.
- The Production publishable key must be substituted into `rene-setup-producao-ptbr.md` by you before sending (not fetched).
- Recipient control for employee-level data is a known, unenforced limitation, accepted only if you say so explicitly (gate 1b). With a full-scope release, a failure of René's behavioural rules (for example a portal answer posted to a team group) has no technical backstop except the kill switches in §3.

## 9. Migration runner: partial-failure recovery (review; no change implemented)

**How the runner behaves today** (`build_prod_migrations.py`). Nine migrations, each in its own `begin; … commit;`, each followed by a separate ledger `insert … where not exists`. A guard at the top aborts if `api_config` already exists or any of the nine versions is already in the ledger.

| Failure | State left | Detection | Today's recovery |
|---|---|---|---|
| Migration *k* fails (error inside its transaction) | Migrations 1..k-1 committed and registered; *k* rolled back; later ones not run | Error message; post-install query; post-check row 22 shows < 9 | Fix cause; **re-pasting the whole runner is blocked by the guard** (`api_config` exists), so the remaining migrations must be run by hand |
| Migration *k* commits, its ledger insert fails or the session dies between the two statements | Objects present, version missing from ledger | Preflight row 12 / post-check row 22; effects present but version absent | Register that one version by hand (documented). The run stops there, so later migrations are not applied either |
| Session or editor drops mid-run | A prefix of migrations committed; the migration in flight is atomic (all or nothing), its ledger entry may be missing | Same as above | Verify by effects, then resume manually |

**Why a blind re-run is unsafe.** Migration 20261127_101 creates tables; 20261130_401 and 20261130_501 add columns; several migrations insert endpoint and scope rows without `on conflict`. Re-applying a committed migration fails or duplicates rows. Only 20261202_101 (function replace) is naturally idempotent.

**Verify the real state before resuming (read-only, run through the Production RO connector).** For each version: ledger presence, plus an effect probe: `api_config` and its columns (`limite_sugestoes_dia`, `codigo_filial`), `api_escopos` and `api_endpoints` row counts (scopes 1, 2, 3 … up to 11; endpoints up to 19), the `rene_*` function count, and the `PRODUCAO_ESTAGIO_INICIAL` text in `api_provisionar_credencial`. Because each migration is a single transaction, the applied set is always a prefix of the nine; the first missing effect marks the resume point. Resume only from the first version that is **absent in both the ledger and the effects**; if effects exist but the ledger entry is missing, register the entry only.

Recommendation (feasibility and options) is reported separately and **not implemented** pending your approval.
