# René API: Production rollout runbook (draft, not executed)

Status: prepared 2026-12-02 from the completed QA end-to-end work. **Nothing in this file has been run against Production.** Every step below needs your explicit authorization at the time.

## Hard gates (all must be true before step P1)

1. **Privacy and data-handling approval** for sending Production data to René's external service is recorded. This is the mandatory release gate (`rene-api.md` §6). Without it, stop.
2. **Secret persistence on René's host** is confirmed: the secure environment variable survives machine refreshes and restarts, or a supported restore exists (`rene-api.md` §6 item 8). René fails closed while it is missing.
3. The code is reviewed and merged by you in the normal flow. This runbook never pushes, merges or deploys.
4. A Production backup or restore point exists.

## Accepted risks, housekeeping and optional items (none of these blocks the rollout)

- **Accepted risk:** the owner's bots share one OS user on René's host, so file permissions give no inter-bot isolation (accepted 2026-12-01). The credential is protected by the secure input, its short life and the scope limits.
- **Housekeeping:** the revoked QA key may still sit in René's secret settings, and `qa-b.env` may remain on your PC. Delete both. Neither is a risk, because the key is revoked.
- **Optional refinements:** the future items in `rene-api-progress.md` (sold-out signal in `catalogo_produto`, a no-data flag in `vendas_comparativo`, an open or unvalidated status in `checklist_conformidade`, a hint for empty approved-term searches). None is required.

## What is reused from QA, unchanged

- The eight migrations of this feature, in order:
  `20261127_101` foundation, `20261130_201` Escala exclusion, `20261130_301` catalog, `20261130_401` search terms, `20261130_501` sales and performance, `20261201_101` checklist, `20261201_201` operations, `20261201_301` packaging and training.
- `scripts/rene-api/gerar_credencial.py` (local key generation, hash only in SQL) and `smoke_rene.py`.
- The WhatsApp acceptance matrix and the message batches (`rene-e2e-matriz-whatsapp.md`, `rene-e2e-b6-mensagens.md`), with the review file as the expected-results source.
- The audit checks used in QA (`api_auditoria`, `api_falhas_autenticacao`).

## What must differ in Production

- Credential prefix `rene_prod_`, Production project URL, and `api_config.ambiente = 'prod'` set deliberately as the **last** step before the first real credential.
- **No fictional dataset and no QA conventions.** The PIN `0000` convention (Blueprint §4.4) is QA-only and must never be used in Production.
- First credential is **status only**, short-lived (3 days), as in Stage A. Widen scopes by rotation, never in place.
- Real employee data: the privacy gate defines what René may see. Do not widen beyond the approved scope list.

## Steps

| # | Action | Who | Expected | Stop if |
|---|---|---|---|---|
| P0 | Confirm the four gates above | You | All true | Any false |
| P1 | List applied Production migrations (read-only) and confirm none of the eight are applied yet | Me | Matches the expected state | Unexpected drift |
| P2 | Apply the eight migrations in order | You or me, with approval | Each succeeds | Any error: stop, do not continue |
| P3 | Confirm René exists as an active `Assistente` employee and `api_config.ambiente` is still `qa`-safe (not yet `prod`) | Me | Present, active | Missing |
| P4 | Set `api_config.ambiente = 'prod'` | You, with approval | Row updated | — |
| P5 | Generate a `rene_prod_` status-only key on your PC (`gerar_credencial.py`, output outside OneDrive and Git), provision only the hash line | You | One credential, scope `status` | Any error |
| P6 | Enter the key into René's secure input as `RENE_API_KEY` (clipboard history off, clear after) | You | — | — |
| P7 | René runs `smoke_rene.py` against Production | René | 7/7 PASS | Any FAIL |
| P8 | Verify the audit (read-only): `status` ok, `catalogo_buscar` `escopo_negado` | Me | Matches Stage A pattern | Unexpected endpoint |
| P9 | Rotate to the approved wider scopes and re-run the smoke test | You, with approval | Scopes as approved | — |
| P10 | A **small** production acceptance run: a handful of read-only questions from the matrix, no suggestion test unless approved | René | Values match Production | A privacy leak: kill switch, then stop |
| P11 | Review audit and limits after the first day | Me | No anomalies | — |

## Kill switch and rollback

- Kill switch: `update public.funcionarios set is_active = false where cargo = 'Assistente' and apelido = 'René';`
- Revoke a credential: `select public.api_revogar_credencial('<identifier>', '<reason>');`
- Both are immediate and read-only for René. Database migrations are not rolled back; the feature stays inert without an active credential.

## Minimizing your manual work

- Credential generation and the clipboard step (P5–P6) must stay manual. They keep the secret out of the AI conversation.
- Everything else (checks, audit reads, summaries) I can run through MCP on request, once Production access is authorized for that purpose.
