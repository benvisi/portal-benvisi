# René API: consolidated manual QA package (Slices 0–6)

QA project **`fupdeihsucacsprunljk` only**: Supabase dashboard → QA project → **SQL Editor → New query**.

For each step:

1. Run the PowerShell line.
2. Paste into the editor.
3. Press **Run**.

Every step is a single transaction that ends in `ROLLBACK` (or is read-only), so nothing persists. The data is fictional only.

**Never run the files in `supabase/rollback/` directly.** They are the real, committing rollbacks. Run only the rehearsals below.

PowerShell, from any folder:

```powershell
$W = 'C:\Users\benvi\OneDrive\Documentos\GitHub\portal-benvisi-worktrees\rene-api'
```

## Current state (as of 2026-12-01)

- **Migrations applied to QA, in order:** `20261127_101` → `20261130_201` → `20261130_301` → `20261130_401` → `20261130_501` → `20261201_101` → `20261201_201` → `20261201_301`. Nothing is pending.
- **Already run via MCP 2026-11-30 / 12-01, all PASS:**
  - Slice 2–6 suites (48, 52, 32, 55 and 25 assertion statements)
  - consolidated regression
  - final post-check (27/27)
- **Earlier manual runs, PASS:** Slice 0 and Slice 1 suites and the Slice 0/1 rollback rehearsals (before Slices 2–6 existed).
- **Pending:** the rollback rehearsals for Slices 2–6 and the full-chain rehearsal; MCP declined destructive DDL. The Slice 0 and Slice 1 suites have not been re-run since Slices 2–6 were added.

## Ordered steps

**Stop condition for every step:** any `ERROR` stops the package. Record the step and the assertion id (for example `B3 …`), do not continue to later steps, and report it. Each step's expected success result is **"Success. No rows returned"**, except steps 0 and 13 (result rows).

| # | What | PowerShell | Expected |
|---|---|---|---|
| 0 | Pre-check (read-only) | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\final_post_check.sql" \| Set-Clipboard` | 27 PASS + 1 INFO. **Any FAIL: stop**; QA changed since the overnight run. |
| 1 | Slice 0 suite (regression) | `Get-Content -Raw -Encoding UTF8 "$W\supabase\tests\api_maquina_foundation.sql" \| Set-Clipboard` | Success |
| 2 | Slice 1 suite (regression) | `Get-Content -Raw -Encoding UTF8 "$W\supabase\tests\api_catalogo.sql" \| Set-Clipboard` | Success |
| 3 | Slice 2 suite | `Get-Content -Raw -Encoding UTF8 "$W\supabase\tests\api_termos_busca.sql" \| Set-Clipboard` | Success |
| 4 | Slice 3 suite | `Get-Content -Raw -Encoding UTF8 "$W\supabase\tests\api_vendas_desempenho.sql" \| Set-Clipboard` | Success |
| 5 | Slice 4 suite | `Get-Content -Raw -Encoding UTF8 "$W\supabase\tests\api_checklist.sql" \| Set-Clipboard` | Success |
| 6 | Slice 5 suite | `Get-Content -Raw -Encoding UTF8 "$W\supabase\tests\api_operacoes.sql" \| Set-Clipboard` | Success |
| 7 | Slice 6 suite | `Get-Content -Raw -Encoding UTF8 "$W\supabase\tests\api_embalagens_treinamentos.sql" \| Set-Clipboard` | Success |
| 8 | Consolidated regression (all 19 endpoints) | `Get-Content -Raw -Encoding UTF8 "$W\supabase\tests\api_regressao_consolidada.sql" \| Set-Clipboard` | Success |
| 9 | Slice 6 rollback rehearsal | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\slice6_rollback_rehearsal.sql" \| Set-Clipboard` | Success |
| 10 | Slice 5 rollback rehearsal | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\slice5_rollback_rehearsal.sql" \| Set-Clipboard` | Success |
| 11a | Slice 4 rollback rehearsal | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\slice4_rollback_rehearsal.sql" \| Set-Clipboard` | Success |
| 11b | Slice 3 rollback rehearsal | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\slice3_rollback_rehearsal.sql" \| Set-Clipboard` | Success |
| 11c | Slice 2 rollback rehearsal | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\slice2_rollback_rehearsal.sql" \| Set-Clipboard` | Success |
| 11d | Slice 1 rollback rehearsal | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\slice1_rollback_rehearsal.sql" \| Set-Clipboard` | Success |
| 12 | **Full-chain rollback rehearsal**: all rollbacks 6 → 0 in one transaction, asserting a return to the exact pre-René Production state (hash-checked) | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\full_chain_rollback_rehearsal.sql" \| Set-Clipboard` | Success |
| 13 | Final post-check (read-only), same file as step 0 | `Get-Content -Raw -Encoding UTF8 "$W\scripts\rene-api\qa\final_post_check.sql" \| Set-Clipboard` | 27 PASS + 1 INFO, identical to step 0. Proves no residual data, no active credential and no schema change. |

`scripts/rene-api/qa/slice0_rollback_rehearsal.sql` is valid **only** after every later slice has been rolled back. Its coverage is included in step 12.

The editor may warn about destructive operations in steps 9–12. Confirm: every script ends in `ROLLBACK`.

## What the package proves

| Area | Where |
|---|---|
| Authentication: no, malformed, unknown, expired, revoked or cross-environment credential; deactivated identity | Slice 0 suite (step 1); consolidated (step 8) on every endpoint |
| Authorization: explicit scopes per endpoint, scope-denial auditing | Each slice suite; consolidated (step 8) |
| Field exposure: response key allowlists; no legal names, ids, actors, customer or employee free text, credentials | Each slice suite; consolidated secret-field scan (step 8) |
| Rate limits (atomic, per minute and per Manaus day) | Slice 0 (step 1); consolidated (step 8); HTTP 80-request concurrency burst (2026-11-27) |
| Audit integrity: allowlisted parameters, truncation, bounded growth, no plaintext | Slice 0 and each slice suite; consolidated (step 8) |
| Operational exclusions: René has no login or session, is in no selector, is not on the Escala or in any operational table; Observador unchanged | Slice 0 (step 1); Slice 5 (step 6); consolidated (step 8) |
| Existing employee functionality: the 6 refactored RPCs are identical to verbatim pre-refactor copies, and keep their contracts | Slice 1 (step 2), Slice 5 (step 6), consolidated (step 8) |
| Reversibility | Steps 9–12 |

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
