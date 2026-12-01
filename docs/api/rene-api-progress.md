# René API — progress checkpoint

Durable recovery file for the overnight implementation, authorised 2026-11-30. It contains no credentials and no personal data. Update it before any database execution, after milestones, and after each slice.

**On resumption:**

1. Reconcile `git log`, this file, and the actual QA state, using the read-only checks in `scripts/rene-api/qa/` and `pg_proc` / `api_endpoints`.
2. Never reapply a migration whose status below is "uncertain". Check its objects first.

## Branch

- Worktree: `portal-benvisi-worktrees/rene-api`, branch `feature/rene-api`. Local only: no pushes, PRs or merges.
- Base: `origin/main` @ `9ac89c5` (Card #48 merge).

## Slices

| Slice | Status | Commit | QA migration | QA tests |
|---|---|---|---|---|
| 0 Foundation | CLOSED | 59df1d4, 25cbe24, 533b4a8 | `20261127_101`, `20261130_201` applied | PASS (manual 2026-11-30) |
| 1 Catalog | CLOSED | 9abf6ba (+ closure commit) | `20261130_301` applied | PASS (manual 2026-11-30) |
| 2 Search-term suggestions | IMPLEMENTED | 5407744 | `20261130_401` applied (verified) | suite PASS via MCP (48 assertions); rollback rehearsal PENDING manual (`scripts/rene-api/qa/slice2_rollback_rehearsal.sql`) |
| 3 Sales and performance | IMPLEMENTED | baa6571 | `20261130_501` applied (verified) | suite PASS via MCP (52 assertions); rollback rehearsal PENDING manual (`scripts/rene-api/qa/slice3_rollback_rehearsal.sql`) |
| 4 Checklist compliance | IMPLEMENTED | a0814d7 | `20261201_101` applied (verified) | suite PASS via MCP (32 assertions); rollback rehearsal PENDING manual (`scripts/rene-api/qa/slice4_rollback_rehearsal.sql`) |
| 5 Operations (Escala, attendance, Lista da Vez, Limpeza, Organização) | IMPLEMENTED | 4a8a176 | `20261201_201` applied (verified) | suite PASS via MCP (55 assertions incl. old-vs-new equivalence); rollback rehearsal PENDING manual (`scripts/rene-api/qa/slice5_rollback_rehearsal.sql`) |
| 6 Packaging and training | IMPLEMENTED | b99906a | `20261201_301` applied (verified) | suite PASS via MCP (25 assertions); rollback rehearsal PENDING manual (`scripts/rene-api/qa/slice6_rollback_rehearsal.sql`) |

## QA database state (project `fupdeihsucacsprunljk`)

- Applied: `20261127_101`, `20261130_201`, `20261130_301`, `20261130_401`, `20261130_501`, `20261201_101`, `20261201_201`, `20261201_301`.
- Pending: none.
- Uncertain: none.
- Baseline after Slice 1: 292 public objects.
- **Final baseline after Slice 6 (2026-12-01):** 314 public objects, fingerprint `244bab123e2c288724859ddaa14ede58`; 19 endpoints and 11 scopes; 0 active credentials; 62 audit rows; 3 failure-counter rows; 3 rate-limit windows; 0 René suggestions; 0 residual fixtures. `final_post_check.sql` is 27/27 PASS.

## Manual QA scripts (durable)

- `supabase/tests/api_maquina_foundation.sql` (Slice 0 suite / regression)
- `supabase/tests/api_catalogo.sql` (Slice 1 suite)
- `scripts/rene-api/qa/slice0_rollback_rehearsal.sql`: valid only after later slices are rolled back
- `scripts/rene-api/qa/slice1_rollback_rehearsal.sql`, `scripts/rene-api/qa/slice1_post_check.sql` (historical; superseded by `final_post_check.sql`)
- Slice 2–6 suites: `supabase/tests/api_termos_busca.sql`, `api_vendas_desempenho.sql`, `api_checklist.sql`, `api_operacoes.sql`, `api_embalagens_treinamentos.sql`
- Consolidated regression: `supabase/tests/api_regressao_consolidada.sql` (PASS via MCP)
- Rollback rehearsals: `scripts/rene-api/qa/slice2..6_rollback_rehearsal.sql`, `full_chain_rollback_rehearsal.sql` (PENDING manual)
- **Ordered package: `scripts/rene-api/qa/rene_api_qa_package.md`**
- Final post-check: `scripts/rene-api/qa/final_post_check.sql`

## Outstanding decisions / blockers

- Production privacy and data-handling approval: a mandatory release gate (`rene-api.md` §6).
- D2.1: René suggestions require the reference to exist in current inventory (employee suggestions do not). Conservative; confirm.
- D3.1: atendimento conversion for a period generalises the approved Card #36 'today' definition; it counts all employees with concluded atendimentos in the window (not only today's active Vendedor roster). Confirm.
- D5.1: Escala `ferias`/`folga` exposed as scheduling categories (no sensitive reasons stored). Confirm.
- D5.2: 'operational controls' interpreted as a cross-module health overview. Confirm.
- D6.1: training progress reports each employee's latest attempt per module; attempts on older versions are flagged `versao_atual = false`. Confirm.
- MCP permissions overnight: transactional test suites run; destructive-DDL rollback rehearsals are declined, so they go in the manual package.

## Next action

Overnight scope COMPLETE (Slices 2–6 implemented, applied to QA, suites PASS; consolidated regression PASS). Waiting on the user:

1. Run the manual package `scripts/rene-api/qa/rene_api_qa_package.md`. Steps 9–12 (the rollback rehearsals) are the outstanding verification.
2. Decide D2.1, D3.1, D5.1, D5.2 and D6.1.
3. Then plan René's first end-to-end QA integration (credential via `gerar_credencial.py` with the needed scopes).

Do not start new slices without instruction.
