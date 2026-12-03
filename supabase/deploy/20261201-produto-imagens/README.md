# Production deployment package: product-image migrations 20261201_001..004

Prepared 2026-12-02 for application on 2026-12-03 by an authorized operator.

**Status: applied to Production on 2026-12-03.** Migration history versions
`20261203000001`..`20261203000004` are registered; V0..V4 passed (independently verified
after application); candidate/approval/publication counts and both fingerprints are
unchanged; automatic approval is disabled with cap 0; no correction permission is granted;
no locks remain. The rest of this document is kept as the runbook and rollback reference.
Nothing was applied to QA. Everything in this folder was
exercised on isolated in-memory PostgreSQL (`supabase/tests/harness`,
`node validate-rollback.mjs`, 15 checks).

## Contents

| Path                                                | Purpose                                                                             |
| --------------------------------------------------- | ----------------------------------------------------------------------------------- |
| `../../migrations/20261201_00{1,2,3,4}_*.sql`       | The four migrations, **unchanged**, each already one `begin; … commit;` transaction |
| `MANIFEST.sha256`                                   | SHA-256 of the four files (`sha256sum -c MANIFEST.sha256` from the repo root)       |
| `register_history.sql`                              | Migration-history registration, one statement per migration                         |
| `verify/V0_preflight.sql` … `V4_after_004.sql`      | Read-only verification, one per step                                                |
| `rollback/R0…R4_*.sql`                              | Non-destructive rollback (restore Production behaviour, delete nothing)             |
| `rollback/pre-migration-functions.sql`              | Production definitions of the six functions the migrations replace                  |
| `rollback/FULL_REVERSAL_requires_authorization.sql` | Destructive schema reversal, guarded, needs separate authorization                  |

## Atomicity

Each migration is a single transaction (`begin;` … `commit;`). Run each file
**whole, as a single script, in one session** (SQL editor, or
`psql -X -v ON_ERROR_STOP=1 -f <file>`). If anything errors, the transaction is not
committed: nothing from that file persists. In that case stop, do not register the
migration, and report the exact error. The migrations only add objects and replace
functions (`create or replace`, one `drop function` + recreate of
`get_candidatos_imagem_pendentes`, one constraint replacement); they write only two things:
the single `insert` of the disabled configuration row (001), and one backfill `update` in
002 that sets `exige_aprovacao_humana = true` on pending candidates whose colour already had
an earlier candidate (it matched 0 of the 4 pending candidates in Production when checked
on 2026-12-03; V0/V4 fingerprints do not cover that column).

## Application order and history mapping

Apply strictly in this order, verifying before the next one.

| Step | File                                                       | History `version` | History `name`                                         |
| ---- | ---------------------------------------------------------- | ----------------- | ------------------------------------------------------ |
| 1    | `20261201_001_add_produto_imagem_aprovacao_automatica.sql` | `20261203000001`  | `20261201_001_add_produto_imagem_aprovacao_automatica` |
| 2    | `20261201_002_add_produto_imagem_correcao_admin.sql`       | `20261203000002`  | `20261201_002_add_produto_imagem_correcao_admin`       |
| 3    | `20261201_003_add_listar_publicacoes_imagem_esgotadas.sql` | `20261203000003`  | `20261201_003_add_listar_publicacoes_imagem_esgotadas` |
| 4    | `20261201_004_add_cancelamento_reaquisicao_imagem.sql`     | `20261203000004`  | `20261201_004_add_cancelamento_reaquisicao_imagem`     |

Method (matches Production's two latest rows, `20261201000001/2`, registered by hand with
only `version` and `name`): after each migration succeeds, run its statement from
`register_history.sql`. The file names share the prefix `20261201`, so
**`supabase db push` must not be used** (it would derive the same version for all four).
Production's latest version before this package is `20261201000002`.

## Runbook

0. **Before anything**
   - `sha256sum -c supabase/deploy/20261201-produto-imagens/MANIFEST.sha256` (repo root): all `OK`.
   - Confirm tonight's physical backup finished and note its timestamp; note the current UTC time.
   - Workers: none is running or scheduled on the development machine (checked
     2026-12-02: no node/python process for the pipeline; the only scheduled task is
     `Portal Benvisi - Supabase Keepalive`, unrelated). The persistent pipeline was never
     started. Confirm the same for any other host (Windows server) before step 1.
   - Run `verify/V0_preflight.sql`: every `ok` true. **Write down the `info` rows**
     (counts and fingerprints); every later check compares against them.
1. Apply migration 001 → `register_history.sql` statement 1 → `verify/V1_after_001.sql`.
2. Apply 002 → statement 2 → `V2_after_002.sql`.
3. Apply 003 → statement 3 → `V3_after_003.sql`.
4. Apply 004 → statement 4 → `V4_after_004.sql` (includes the final state check).
5. Tell the assistant; it repeats V1..V4 read-only from its side.

A step is accepted only if **every `ok` is true and every `info` marked "unchanged"
equals the V0 value**. Anything else: stop, do not continue, report.

## Expected state after step 4

- Automatic approval: disabled, daily cap 0 (config row `habilitada=false`, `limite_diario=0`).
- Candidates, approvals and publications: identical counts and fingerprints to V0; nothing
  re-queued, published or revoked.
- Nobody has the correction capability (`pode_corrigir_imagens_produto`); granting it is a
  separate, deliberate data change.
- New tables have RLS on and no table privileges for `anon`/`authenticated`/`service_role`;
  worker functions are `service_role` only; session RPCs are callable by `anon` (the Portal
  PIN/session model) and validate the session token inside.

## Compatibility (read from the SQL; checked in the harness, not against Production)

| Consumer          | With 001..004 applied                                                                                                                                                                                                                                                                     |
| ----------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Deployed frontend | `get_candidatos_imagem_pendentes(text)` is dropped and recreated; its first 15 columns and their order are unchanged, new columns are appended (V2 checks this). `revogar_publicacao_imagem` keeps its signature. No other RPC the old frontend uses is touched.                          |
| Existing workers  | `registrar_pontuacao_candidato`, `listar_publicacoes_imagem_pendentes`, `ativar_publicacao_imagem`, `listar_cores_estoque_sem_imagem` keep signatures and `service_role` grants (V1/V4). With auto-approval off, queued **automatic** publications are held; human-approved ones are not. |
| New frontend      | Needs 001..004 first (new RPCs). Deploy it only after V4 passes.                                                                                                                                                                                                                          |

## Rollback

Prefer forward fixes. If something must be undone, use the **non-destructive** scripts, in
this order, each atomic and idempotent (run whole):

`R0_desativar_aprovacao_automatica.sql` (safe any time after 001; also run first in any
incident) → `R4_reverter_004.sql` → `R3_reverter_003.sql` → `R2_reverter_002.sql` →
`R1_reverter_001.sql`.

Roll back only as far as needed, always newest first (to undo only 004: R4; only 004 and 003:
R4, R3; and so on). What they do and keep:

- **Restore** the Production behaviour of the six replaced functions from
  `pre-migration-functions.sql` (byte-identical to Production's captured definitions; ACLs
  preserved, verified) and the intermediate versions where a later migration replaced an
  earlier one.
- **Remove** the 16 new entry points (RPCs/functions) so neither the new frontend nor a new
  worker can call them.
- **Keep** tables, columns, constraints, indexes and triggers added by the migrations, and
  **every row**: audit events, candidates, approvals, scoring attempts, publications,
  configuration. The kept additions are compatible with the old code (the replaced check on
  `revisado_por` is a superset-compatible rule).
- Do **not** delete migration-history rows (the schema additions remain; re-applying the
  originals would fail). Re-introducing the feature later is a new, idempotent migration.
- R4 caveat: restoring the 002 helper makes a _cancelled_ reacquisition request count as
  outstanding again; check `select count(*) from public.produto_imagem_eventos_admin where
acao = 'cancelamento_reaquisicao';` first.

After a rollback run `verify/V0_preflight.sql`-style comparison of the six function hashes
(only the _function_ rows apply; the "no new tables/columns" rows will intentionally be false).

### Frontend

The previous Vercel production deployment is compatible with both the old and the new
database (see Compatibility). Roll back by promoting the previous deployment in Vercel
(instant rollback); no database action is required. Order for a full backout: frontend
first, then database R-scripts.

### Recovery from backup (last resort)

Production has daily physical backups (confirmed by the owner). Restoring one replaces the
**whole** database with its state at backup time, so everything written afterwards (all
Portal activity, not only product images) is lost. Use only for corruption that the R-scripts
cannot repair, with explicit owner authorization. Before applying the migrations record the
UTC time and the backup timestamp so the data-loss window is known. Whether point-in-time
recovery is enabled has not been verified from this session; the owner should confirm it in
the dashboard (Database → Backups), because PITR would shrink that window.

### Destructive reversal (needs separate authorization)

`FULL_REVERSAL_requires_authorization.sql` drops the new tables/columns (audit log, origin and
scoring-attempt columns, config table, capability column). It aborts atomically if any of that
data exists. If a guard fires, export the rows, get authorization, and adapt consciously.
Never run it as part of an ordinary rollback.

## Not covered here (later milestones)

- Real parallel-session concurrency tests in PostgreSQL (deferred by the owner until before
  automatic approval is enabled). Safeguards are covered only by the sequential PGlite tests.
- Enabling automatic approval (cap > 0), granting `pode_corrigir_imagens_produto`, starting the
  pipeline, scheduling, and the first real `email-teste -- --enviar`.
