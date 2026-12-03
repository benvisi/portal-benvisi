# René API: Production rollout runbook (draft, not executed)

Status: updated 2026-12-02 after the QA closeout. **Nothing in this file has been run against Production.** Every Production step needs your explicit authorization at the time. Privacy checklist: `rene-privacidade-checklist.md`.

## 1. Mandatory release gates (all must be true before step P1)

1. **Privacy and data-handling approval** for sending Production data to René's external service, recorded by you (the checklist in `rene-privacidade-checklist.md`, plus `rene-api.md` §6 items 1–4 and 6). **Without it, stop.**
2. **Production enablement is implemented and reviewed.** The QA tooling is QA-only by design, so this is required work, not an optional refinement:
   - A migration that lets `api_provisionar_credencial` accept `ambiente = 'prod'` and `rene_prod_…` identifiers (today it raises `PROVISIONAMENTO_SOMENTE_QA`).
   - `gerar_credencial.py` generating `rene_prod_…` (today it hard-codes `rene_qa_`).
   - `smoke_rene.py` accepting the Production URL and prefix (today it requires the QA project).
   - A Production `api_config` setup script (the per-environment `codigo_filial` and the suggestion limit).
3. The code is reviewed and merged by you in the normal flow, and a Production backup or restore point exists.
4. Prerequisites in `rene-api.md` §6 still hold: Card #48 (`20261127_001`) is in Production (released 2026-11-30, re-verify), logging re-verified for the custom header, and a named credential custodian.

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
3. René runs the smoke test once. Only after it passes does normal use resume.
4. If the key is not available, **rotate** instead.

**Rotate (new credential, about 10 minutes).**
1. Generate a new key locally (`gerar_credencial.py`); only the hash line goes to SQL.
2. Provision it, enter it into René's masked input, run the smoke test.
3. Revoke the old credential (`select public.api_revogar_credencial('<identifier>', '<reason>');`).
- Rotation is also how scopes widen, because no function widens a credential in place. Maximum validity is 90 days.

**Revoke or stop.**
- Revoke one credential: `select public.api_revogar_credencial('<identifier>', '<reason>');`.
- Kill switch (stops René entirely): `update public.funcionarios set is_active = false where cargo = 'Assistente' and apelido = 'René';`.
- After a revoke, remove `RENE_API_KEY` from René's secret store. If the provider offers no deletion interface, the revoked key stays harmless.
- Local key files are deleted when the credential ends.

**Recovery check after any restore or rotation:** one smoke test, then a read-only look at the audit for unexpected endpoints.

## 4. Housekeeping and optional items (none blocks the rollout)

- Done: both local QA credential files were deleted and verified (2026-12-02).
- Pending the provider: permanent removal of the revoked QA key from René's secret store (René cannot find the interface). The key is revoked, so it is harmless.
- Optional refinements (not implemented): sold-out signal in `catalogo_produto`, a no-data flag in `vendas_comparativo`, an open or unvalidated status in `checklist_conformidade`, a hint for empty approved-term searches.

## 5. What is reused from QA, unchanged

- The eight migrations, in order: `20261127_101` foundation, `20261130_201` Escala exclusion, `20261130_301` catalog, `20261130_401` search terms, `20261130_501` sales and performance, `20261201_101` checklist, `20261201_201` operations, `20261201_301` packaging and training. Six existing employee RPCs are refactored into shared internal functions; this is behaviour-neutral but part of the release.
- The local key-generation and masked-input workflow, the WhatsApp matrix and message batches (`rene-e2e-matriz-whatsapp.md`, `rene-e2e-b6-mensagens.md`), and the audit checks.

## 6. Steps

| # | Action | Who | Expected | Stop if |
|---|---|---|---|---|
| P0 | Confirm the section 1 gates | You | All true | Any false |
| P1 | Read-only Production check: migrations applied, `20261127_001` present, none of the eight present | Me (read-only) | As expected | Drift |
| P2 | Apply the migrations in order. Use your normal migration flow in one pass if you have one (one command), otherwise one paste per file | You | Each succeeds | Any error: stop |
| P3 | Production `api_config` setup, then verify René exists and is active | You, then me | Row set, René active | Missing |
| P4 | Set `api_config.ambiente = 'prod'` (last step before any credential) | You | Row updated | — |
| P5 | Generate the `rene_prod_` **status-only** key locally (3 days); provision only the hash line | You | One credential | Error |
| P6 | Enter the key into René's masked input; René runs the smoke test | You, René | 7/7 PASS | Any FAIL |
| P7 | Read-only audit check: `status` ok, `catalogo_buscar` `escopo_negado` | Me | Matches Stage A | Unexpected endpoint |
| P8 | Rotate to the **approved** scopes and re-run the smoke test | You | Scopes as approved | — |
| P9 | A small read-only production acceptance run (a handful of matrix questions, in one or two messages). No suggestion test unless approved | René, then me | Values match Production | A privacy leak: kill switch, stop |
| P10 | Day-1 review of audit, limits and failure counters, then the 7-day review | Me | No anomalies | — |

## 7. Where manual steps can shrink (without weakening safety)

| Opportunity | Effect | Safety kept |
|---|---|---|
| One migration pass through your normal flow, instead of 9 SQL pastes | Saves the most time | Production writes stay yours, and you see each result |
| Pre-build a Production runner like the QA one (`build_qa_runner.py`) | One paste instead of many | Same files, checked by hash |
| A Production pre-flight and post-check as read-only scripts (like `preflight_b.sql`) | One look instead of many queries | Read-only |
| Credential steps (P5–P6) stay manual | — | Keeps the secret out of the AI conversation |
| I run all audits and summaries (P1, P7, P10) | Zero effort for you | Read-only |
| Combine the P9 questions into one message | Fewer round trips | Fresh-call and audit checks remain |
| Do **not** skip P5–P7 (status-only first) | — | Keeps the staged exposure |

Estimated hands-on time for you, excluding the privacy decisions: about 1.5 to 2.5 hours at a PC. This assumes the enablement work (gate 2) is already done by me.
