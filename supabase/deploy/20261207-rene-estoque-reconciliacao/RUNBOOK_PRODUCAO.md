# Production runbook: 20261207_101 inventory reconciliation (one page, in order)

Written for the owner (Joshua) running the release. Every step that writes needs the owner's explicit go; nothing here has been run.
Project: Production Supabase `ugfogsseikupsfqqznzi`. Server: **APLSERVER**, working directory `C:\Benvisi_Automacao\PortalEstoqueSync` (Node: `.\runtime\node.exe`; scripts in `.\scripts\sync-estoque\`;
wrapper `run-estoque-sync.cmd` in the root of the working directory, the existing hourly scheduled task). Branch/PR: `feat/rene-estoque-reconciliacao`, PR #44.
Out of scope: a morning capture schedule, any change to the scheduled task or `.env`, credential rotation, activating René's routine.

State verified read-only on 2026-12-08 (re-run section 1 right before you start; any difference is a stop condition):
ledger latest `20261205230221` (109 rows, nothing at or above `20261207000001`); `api_config.ambiente = prod`; 19 endpoints, all active; 11 scopes;
`catalogo` has 3 endpoints; no object named like the new ones; one active credential (all 11 scopes, expires 2027-03-04) and 2 revoked; no sync running;
hourly syncs `sucesso`; dependencies present (`api_autorizar`, `api_resposta_erro`, `api_registrar_auditoria`, `api_limpeza_oportunista`, `api_provisionar_credencial`,
`estoque_sync_execucoes.status/iniciado_em/concluido_em/erro`, `api_endpoints.parametros_auditaveis`, roles `anon`/`authenticated`/`service_role`).
PostgreSQL 17.6. Backup readiness is **not visible** to the read-only connector: step 1 is yours.

## 0. Merge order
The database part needs nothing from `main`: `apply.sql` is a self-contained file. Only the three sync-script files must be taken from the PR branch (or from `main` once you merge). Nothing in this runbook requires merging first.

## 1. Preconditions (owner)
1. Supabase dashboard, Production, Database, Backups: confirm a recent backup / PITR window and note the time. If none, **stop**.
2. SQL editor, as `postgres`, paste `supabase/deploy/20261207-rene-estoque-reconciliacao/baseline.sql` (read-only). Save the output.
   Expected today: 19 endpoints, credentials `1 / 2`, `estoque_atual` about 15,640 rows / 12,2xx units, latest sync within the last hour.
3. Confirm no sync is running (the `apply.sql` guard checks too). Best moment: right after an hourly run finishes (runs at xx:55, 09:55 to 22:55 Manaus), so you have the longest gap.

## 2. Apply the database release (owner approves)
Paste the **whole** file `supabase/deploy/20261207-rene-estoque-reconciliacao/apply.sql` into the Production SQL editor as `postgres` and run it once (single transaction; never use `supabase db push`).
- Expected: success, no rows. It registers ledger row `20261207000001 / 20261207_101_add_rene_estoque_reconciliacao`.
- **Stop conditions:** any `ABORTADO: ...` message (wrong environment, ledger missing, already registered, a ledger version at or above `20261207000001`, endpoint or scope count not 19/11, capture tables exist, sync running) means nothing was changed. Do not edit the file; send me the message.
- Never run it a second time.

## 3. Verify the database (read-only)
1. `verify.sql`: every row `ok = true`; the two INFO rows show an empty capture and 0 attempts.
2. `baseline.sql` again: identical to step 1.2 except endpoints `21` (and the sync-driven `estoque_atual` row, only if a sync ran in between).
3. `scripts/rene-api/prod/prod_04_postcheck.sql`: all PASS with 21 endpoints / 11 scopes; row 25 (release registered) PASS; row 26 is INFO.
4. At this point both endpoints answer `ESTOQUE_INDISPONIVEL` (no capture yet) to the existing credential. Nothing else changed.
- **Stop / roll back (section 7)** if any `ok` is false or any check other than the expected FAIL-free state appears.

## 4. Deploy the three script files on APLSERVER (owner approves; no scheduled-task or `.env` change)
In `C:\Benvisi_Automacao\PortalEstoqueSync\scripts\sync-estoque\` (PowerShell working directory `C:\Benvisi_Automacao\PortalEstoqueSync`):
1. Keep the old files aside: copy `sync-estoque.mjs` to `sync-estoque.mjs.pre-20261207`.
2. Copy from the PR branch: `sync-estoque.mjs`, `estoque-reconciliacao.mjs`, `linx-reconciliacao-query.sql` (the other files in that folder are unchanged; no `package.json`, lockfile or Node change).
3. The branch filter is the existing `LINX_FILIAL` setting (default `LACOSTE SHOPPING  MANAUS`, two spaces). Do not change it; the capture refuses any row of another branch.
4. Check without writing: `& ".\runtime\node.exe" ".\scripts\sync-estoque\sync-estoque.mjs" --dry-run` from `C:\Benvisi_Automacao\PortalEstoqueSync` (the bundled runtime, not a `node` from PATH). Expected: the normal dry-run lines, then a capture summary that is **not written** (signed total close to the Consulta's units; a few negative exceptions). Any error line mentioning the branch or `EMPTY_SOURCE` is a **stop condition**.

## 5. Controlled first capture (no waiting for the next hourly run)
Only when the scheduled task is **not** running (Task Scheduler shows it Ready, and it is not xx:55 to xx:58):
1. Run the normal wrapper once, as the account the task uses: `run-estoque-sync.cmd` from `C:\Benvisi_Automacao\PortalEstoqueSync` (the same command the hourly task runs; the inventory sync keeps its busy-lock, so a collision only skips). Expected log: the usual sync result, then one capture line (published; counts of exceptions).
2. If the inventory sync reports `busy`, the capture is skipped by design: wait for the task to finish and run it again.
3. Read-only checks (SQL editor):
   - `verify.sql` last two rows: capture present, attempts `1 / 0`.
   - `scripts/rene-api/prod/prod_04_postcheck.sql` row 26: age a few minutes, signed total present.
   - Cross-check against the Consulta data: `select sum(quantidade_estoque) from public.estoque_atual;` equals the capture's `unidades_positivas`, and the signed `unidades_total` is that minus the (few) negative-aggregate units. Last verified at Linx: positive 12,234 = Production 12,234; signed total 12,232 (two negative-aggregate groups, 3 negative size cells, no aggregate-vs-cells divergence).
4. **Stop condition:** a failed attempt (`attempts 1 / 1`), a capture with unexpected divergences, or `estoque_atual` changing in a way the sync does not explain. Roll back the script first (section 7).
5. Let the next two hourly runs happen unattended and re-run `verify.sql`: attempts keep growing as `ok`, no failures, `estoque_atual` still follows the normal sync.

## 6. Linx Manager comparison (owner; needs a Manager login)
1. Note the capture's `unidades_total` and `estoque_atualizado_em` (the `rene_estoque_total` answer, or `prod_04_postcheck.sql` row 26). In SSMS on `Lacoste_60420` (read-only): `select sum(ESTOQUE) from ESTOQUE_PRODUTOS where FILIAL = 'LACOSTE SHOPPING  MANAUS'` (two spaces). Same source: they match unless sales/receipts happened between the two moments.
2. In Linx Manager, stock-position report for the active Manaus store (the two-space branch; the single-space `LACOSTE SHOPPING MANAUS` is the deprecated inactive store, owner-confirmed): all products and colours, accessories included, **no** "only positive" or "hide zero" filter, grouped by product/colour. Read the grand total of the stock column.
3. Equal to step 1: the definition is confirmed. Different: write down both figures and the report's filters, stop, and do not change the definition. Record only "matched" (no figures) in `docs/api/rene-api-progress.md`.
René's routine is **not** activated before this comparison is recorded (section 8).

## 7. Rollback
- **Fastest, non-destructive (endpoints only):** `update public.api_endpoints set ativo = false where codigo in ('estoque_total', 'estoque_excecoes');` as `postgres`. Both answer `ENDPOINT_INDISPONIVEL`; data stays. Re-enable with `ativo = true`.
- **Script only:** on APLSERVER copy `sync-estoque.mjs.pre-20261207` back over `sync-estoque.mjs` (the two new files may stay; the old script never calls them), or run once with `--skip-reconciliation`. The inventory sync was never changed.
- **Full:** first put the old script back, then paste `rollback.sql` (same folder) as `postgres`: it removes the two endpoints (and their audit/failure rows), the 8 functions, the 3 tables and the ledger row, in one transaction (rehearsed on a Production look-alike as an exact reversal, safe to run twice). Then `baseline.sql`: identical to step 1.2 (19 endpoints).
No inventory data, credential or existing function is touched in either direction.

## 8. Handoff to René (after sections 3, 5 and 6 are green)
See `docs/api/rene-estoque-handoff.md`. No credential rotation: the existing credential already has the `catalogo` scope.
Activating the extension of René's 06:30 routine is a separate owner decision after Production acceptance; the morning capture schedule is not part of this release.

## Owner actions, in order
1. Backup check and `baseline.sql` (section 1). 2. Approve and paste `apply.sql` (2). 3. Run the read-only checks (3). 4. Approve the script copy and dry run (4). 5. Approve the one manual run (5). 6. Linx Manager comparison (6). 7. Decide when René's routine is extended (8).
