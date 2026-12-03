# René API: Production rollout runbook (draft, not executed)

Status: updated 2026-12-02 after the Production enablement was implemented (commit `6df4199`). **Nothing in this file has been run against Production.** Every Production step needs your explicit authorization at the time. Privacy checklist: `rene-privacidade-checklist.md`.

## 1. Mandatory release gates (all must be true before step P1)

1. **Privacy and data-handling approval** for sending Production data to René's external service, recorded by you (the checklist in `rene-privacidade-checklist.md`, plus `rene-api.md` §6 items 1–4 and 6). **Without it, stop.** `prod_03_ativar.sql` also refuses to run until you type the privacy confirmation into it.
2. **Production enablement reviewed and merged by you** through the normal flow. It is implemented and tested on QA, but not yet reviewed (section 5).
3. **A Production restore point exists today.** The nightly off-platform backup (`scripts/backup-prod/`) counts if the latest dump is under 24 hours old and valid; otherwise take one manually.
4. Prerequisites in `rene-api.md` §6 hold: Card #48 (`20261127_001`) in Production (`prod_01_preflight.sql` checks this by effect), logging re-verified for the custom header (P7), and a named credential custodian.

## 2. Accepted risks (decided; not release blockers)

| Risk | Decision | Mitigation |
|---|---|---|
| Shared OS user across the owner's bots on René's host | Accepted 2026-12-01 | Secure input, short-lived credentials, scope limits, audit |
| René's secure credential may not persist across host refreshes (seen once, 2026-12-02) | Accepted 2026-12-02. Permanent fix awaits provider confirmation, and we do not wait for it | Fail closed plus the manual recovery in section 3 |

## 3. Credential custody: restore, rotate, revoke

**Fail closed (always).** If René has no credential, or the API answers `NAO_AUTENTICADO`, René makes **no further calls**, tells the owner it has no active credential, and never retries in a loop or uses a fallback. The server also rate-limits and counts failures.

**Restore after a lost variable (same credential, about 5 minutes).**
1. Confirm the loss: René says it has no credential, or the smoke test reports `RENE_API_KEY is not set`.
2. Re-enter the same key into René's **masked secret input** as `RENE_API_KEY`. Take it from your password manager, or from the protected local file if you chose to keep one. Use the clipboard with history off and clear it afterwards.
3. René runs the smoke test once (`--ambiente prod`). Only after it passes does normal use resume.
4. If the key is not available, **rotate** instead.

**Rotate (new credential, about 10 minutes).**
1. Generate a new key locally with `gerar_credencial.py --ambiente prod --confirmo-producao` (add `--ampliada` and the approved scopes only once the status-only credential has been proven). Only the hash line goes to SQL.
2. Provision it in the Production SQL editor, enter it into René's masked input, run the smoke test.
3. Revoke the old credential (`select public.api_revogar_credencial('<identifier>', '<reason>');`).
- Rotation is also how scopes widen, because no function widens a credential in place. Maximum validity is 90 days.

**Revoke or stop.**
- Revoke one credential: `select public.api_revogar_credencial('<identifier>', '<reason>');`.
- Kill switch (stops René entirely): `update public.funcionarios set is_active = false where cargo = 'Assistente' and apelido = 'René';`.
- **Deactivate the whole API** (no credential authenticates, none can be provisioned): `update public.api_config set ambiente = 'nao_configurado' where id = 1;`.
- After a revoke, remove `RENE_API_KEY` from René's secret store. If the provider offers no deletion interface, the revoked key stays harmless.
- Local key files are deleted when the credential ends.

**Recovery check after any restore or rotation:** one smoke test, then a read-only look at the audit (`prod_04_postcheck.sql`) for unexpected endpoints.

## 4. Housekeeping and optional items (none blocks the rollout)

- Done: both local QA credential files were deleted and verified (2026-12-02).
- Pending the provider: permanent removal of the revoked QA key from René's secret store. The key is revoked, so it is harmless.
- Optional refinements (not implemented): sold-out signal in `catalogo_produto`, a no-data flag in `vendas_comparativo`, an open or unvalidated status in `checklist_conformidade`, a hint for empty approved-term searches.
- Optional: register the nine migration versions in `supabase_migrations.schema_migrations` if you track migrations there. The runner does not do it, and it is your call.

## 5. What the Production enablement is (implemented 2026-12-02, commit `6df4199`)

| Piece | What it does | Fails closed on |
|---|---|---|
| `supabase/migrations/20261202_101_enable_rene_prod_provisioning.sql` (rollback in `supabase/rollback/`) | `api_provisionar_credencial` provisions for the environment set in `api_config`. It does **not** change `api_config.ambiente` | Unconfigured environment, identifier prefix different from the environment, bad hash, validity outside 1–90 days, no scopes |
| Same migration, Production stage rule | Until a prod credential has authenticated successfully on `status`, new prod credentials may be `status`-only and at most 7 days | Anything wider before the proof (`PRODUCAO_ESTAGIO_INICIAL`) |
| `gerar_credencial.py` | `--ambiente qa` (default) or `prod`. Prod needs `--confirmo-producao`, defaults to `status`, 3 days, and refuses wider or longer without `--ampliada` | Missing confirmation, wrong combinations (no file is written) |
| `smoke_rene.py` | `--ambiente qa` (default) or `prod`. The host must be exactly that environment's project, the key prefix must match, and the API must report that environment. `--etapa aprovada --escopos …` checks the approved scopes. `--etapa b` (QA fixtures) is refused in prod | Any mismatch, before a single request is sent |
| `scripts/rene-api/prod/prod_01_preflight.sql` | Read-only: not installed yet, Card #48 present, required tables exist | Any FAIL |
| `prod_02_configurar.sql` | Sets branch code and suggestion limit. Does not activate | Not `nao_configurado`, René inactive, no sales rows |
| `prod_03_ativar.sql` | The only activation. Inert as committed: you must edit two confirmations (privacy approval, backup). Checks 19 endpoints, 11 scopes, the new provisioning function, René, and no credentials or audit rows | Anything unexpected, or already activated. On QA it aborts because QA is `qa` |
| `prod_04_postcheck.sql` | Read-only health, credentials, calls by endpoint, failures | A FAIL row |
| `build_prod_migrations.py` → `rene_api_prod_migrations.sql` | One paste for the nine migrations, hash manifest, fresh-install guard, read-only verification at the end | Already installed, Card #48 missing, any build mismatch |

Production is never the default anywhere: scripts default to QA, and nothing sets `ambiente = 'prod'` except the guarded `prod_03_ativar.sql`.

Migrations in the runner, in order: `20261127_101` foundation, `20261130_201` Escala exclusion, `20261130_301` catalog, `20261130_401` search terms, `20261130_501` sales and performance, `20261201_101` checklist, `20261201_201` operations, `20261201_301` packaging and training, `20261202_101` Production provisioning. Six existing employee RPCs are refactored into shared internal functions: behaviour-neutral, but part of the release.

## 6. Steps

"Me (read-only)" means I run the script through the read-only Production connector, so you paste nothing.

| # | Action | Who | Expected | Stop if |
|---|---|---|---|---|
| P0 | Confirm section 1: privacy approval recorded, code reviewed and merged, restore point under 24 h | You | All true | Any false |
| P1 | `prod_01_preflight.sql` | Me (read-only) | Every row PASS | Any FAIL |
| P2 | Paste `rene_api_prod_migrations.sql` once. Check its last query: 19, 19, 11, `nao_configurado`, 0, true | You (one paste), then me | As listed | Any error: stop, report |
| P3 | Paste `prod_02_configurar.sql` | You | Row shows `nao_configurado`, `060420`, 20 | Any abort |
| P4 | Edit the two confirmations in `prod_03_ativar.sql` and paste it | You | `prod`, 0 credentials | Any abort |
| P5 | `gerar_credencial.py --ambiente prod --confirmo-producao --saida <file outside Git>`, then paste the single `select` it prints into Production | You | One credential: `status` only, 3 days | Any error |
| P6 | Enter the key into René's masked input; René runs `smoke_rene.py --ambiente prod --etapa a` | You, René | 7/7 PASS | Any FAIL |
| P7 | `prod_04_postcheck.sql`: `status` ok, `catalogo_buscar` `escopo_negado`. Also re-verify that Production logs do not contain the `X-Rene-Api-Key` value (`rene-api.md` §4 method) | Me (read-only) | Matches QA Stage A, header absent | Unexpected endpoint or the header in logs |
| P8 | Rotate to the **approved** scopes: generate with `--ampliada`, provision, enter, `smoke_rene.py --ambiente prod --etapa aprovada --escopos <list>`, revoke the status-only key | You, René | Scopes as approved | Any FAIL |
| P9 | Small read-only acceptance run (section 7). No suggestion test unless approved | René, then me | Values match Production | A privacy leak: kill switch, stop |
| P10 | Day-1 and day-7 review with `prod_04_postcheck.sql` | Me (read-only) | No anomalies | — |

## 7. Production acceptance run (P9), to define with you before running

QA acceptance used fictional fixtures that do not exist in Production, so the QA question set cannot be reused as is. Plan: 5 to 6 questions in one or two messages, chosen from the approved scopes (for example store sales for yesterday, a catalog lookup of one known reference, the Escala for this week), each with the expected value computed by me from Production beforehand through the read-only connector, so René's answer can be checked. The question list needs your approval before P9.

## 8. Where manual steps shrank, and where they stay

| Change | Effect | Safety kept |
|---|---|---|
| One-paste migration runner | Nine pastes become one | Hash manifest, fresh-install guard, per-migration transaction |
| Pre-flight, post-check and audits run by me through the read-only connector | Zero effort for you | Read-only |
| Activation is a separate guarded script | One edit and one paste | Inert unless both confirmations are typed |
| Credential steps (P5–P6, P8) stay manual | Unchanged | The secret never enters the AI conversation |
| The status-only first credential is **enforced by the database** | No process step to remember | Wider credentials are refused until `status` has worked in Production |
| P5–P7 are not skippable | — | Staged exposure |

**Estimated hands-on time for you, excluding the privacy decisions: about 1.5 hours (range 1.25 to 2 hours)**, in two sessions: session one P0–P7 (about 50–60 minutes), session two P8–P9 (about 30–45 minutes), with P10 reviews needing no effort from you. Reviewing and merging the enablement code is separate and not counted.

## 9. Limitations and open items

- The successful path of `prod_03_ativar.sql` could not be simulated on QA (the QA connector declined the `DELETE` statements needed to emulate a fresh install). Each guard and the abort paths were tested; the final `update` is a single statement. P4 is therefore its first real run, with the abort-on-anything-unexpected design as the safety net.
- `prod_01_preflight.sql` checks Card #48 by effect, so it does not depend on how Production tracks migrations.
- The Production publishable key and URL for René's `RENE_API_URL` and `RENE_API_ANON_KEY` are public values but belong to the Production project (`ugfogsseikupsfqqznzi`). René's setup guide for Production is not written yet.
- Production logging of the custom header is verified at P7, after the first call, not before.
