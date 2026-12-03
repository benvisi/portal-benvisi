# Deployment note: 20261203_001_harden_scoring_lease_and_reacquisition_lock

Found by the real-PostgreSQL tests in `supabase/tests/concurrency`. Not applied anywhere yet.
Requires `20261201_001..004` (already in Production). One incremental migration; no table,
column, constraint or row is touched.

## What it fixes

1. **Stale scoring results.** `registrar_pontuacao_candidato` now requires the attempt id from
   `iniciar_tentativa_pontuacao` and, on the locked candidate row, refuses an expired,
   superseded or already completed attempt (`TENTATIVA_NAO_ABERTA` / `JA_PONTUADO`) without
   changing anything. Retry counting and refunds are unchanged. The old 7-argument function is
   dropped, so there is no bypass.
2. **Cancelled and fulfilled reacquisition.** The candidate-origin trigger takes the same
   product/colour advisory lock as cancellation and every other mutation, before it reads the
   open request. Cancellation already re-checked eligibility under that lock.

Lock ordering: automatic approval = global cap lock, then colour lock. The trigger takes only
a colour lock (re-entrant when a function of the same session already holds it). No path holds
a colour lock and then waits for the global one, so no cycle. Mixed-workload deadlock test:
`06_ordem_de_travas.mjs`. The worker inserts one candidate per statement (one statement
carrying several colours in opposite orders could deadlock).

## Deployment order (strict)

1. **Stop every product-image worker** (none runs today; the persistent pipeline has never
   started). Confirm on every host.
2. Record `verify.sql` output (the `info` rows) and the UTC time; a physical backup exists.
3. Apply `supabase/migrations/20261203_001_...sql` whole, in one session (it is one
   `begin; ... commit;`). Suggested `lock_timeout = '5s'`, `statement_timeout = '60s'` as
   session settings in the same call: the migration only replaces two functions.
4. Register it: `insert into supabase_migrations.schema_migrations (version, name) values
('20261203000005', '20261203_001_harden_scoring_lease_and_reacquisition_lock');`
   (use a version above the latest one in Production; never `supabase db push`).
5. Run `verify.sql`: every `ok` true, `info` rows equal to step 2.
6. **Then** deploy the updated worker (`scripts/sync-produto-imagens`). Never the other way
   round: the new worker calls the new function and fails against the old database
   (`p_tentativa_id` unknown), and the old worker fails against the new database (the
   7-argument function is gone). Both fail closed (no result is recorded, no AI result is
   lost silently: the attempt stays counted).

The frontend does not call these functions: no frontend change or ordering constraint.

## Worker compatibility

- `buildPersistParams` requires `tentativaId` and sends `p_tentativa_id`; `score.mjs` passes the
  id it reserved. A discarded result (`TENTATIVA_NAO_ABERTA` / `JA_PONTUADO`) is logged and the
  attempt is not closed again.
- Other callers of `registrar_pontuacao_candidato`: none (checked in `scripts/`, `src/`).

## Rollback

`rollback.sql` restores the 7-argument function and the original trigger (validated on PGlite:
byte-identical definitions and ACLs, idempotent). It reopens both defects. Roll the worker back
first. Data is never touched.

## Remaining risks

- A result arriving after the 15-minute lease is discarded even when nobody replaced the
  attempt: the paid call is lost (the attempt stays counted). Intended; the lease is long
  relative to one scoring call.
- The worker's candidate insert now waits for the colour lock held by an in-flight RPC of the
  same colour (milliseconds); it never waits for the global lock.
- Real concurrency is covered by the GitHub Actions workflow (manual) and was run against a
  throwaway PostgreSQL 17; PGlite only covers sequential behaviour.
