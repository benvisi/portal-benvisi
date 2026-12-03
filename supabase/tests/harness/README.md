# Isolated SQL test harness

Runs `supabase/tests/*.sql` against a throwaway Postgres built from source
control: Supabase API roles, `supabase/baseline` and every migration after the
baseline watermark, in order. [PGlite](https://pglite.dev) runs Postgres 17
inside the Node process, in memory. Nothing here connects to Production, QA
or any other server, and no Docker or local Postgres install is needed.

```powershell
cd supabase/tests/harness
npm install          # once; keep it inside this folder (not --prefix)
npm test             # every SQL test file, each on a fresh database
node run.mjs ../produto_imagem_aprovacao_automatica.sql
npm run mutantes     # each weakened safeguard must make the behaviour test fail
npm run rollback      # validates the 20261201_001..004 deployment package (supabase/deploy)
```

The dependency is local to this folder on purpose: it is not part of the app
or the worker.

## Limits

- PGlite has a single connection. Concurrency safeguards (advisory and row
  locks, the daily-cap lock order, scoring leases) are covered here by
  sequential behaviour tests and static checks; real parallel sessions are
  exercised by `../concurrency` against a disposable PostgreSQL 17 server.
- The baseline README describes psql. Here psql meta-commands are commented
  out and the session `search_path` is restored after the baseline, as a
  fresh psql session would have it.
- When the baseline watermark moves, update `WATERMARK` in `db.mjs`.
