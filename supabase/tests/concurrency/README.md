# Real-PostgreSQL concurrency tests (product images)

The PGlite harness (`../harness`) has a single connection, so it cannot exercise
locks. These scenarios open **independent sessions** (separate backend processes)
against a **disposable PostgreSQL 17 server** and check the safeguards of the
product-image functions: daily cap, one publication per colour, scoring leases,
reacquisition races and the automatic-approval kill switch.

Everything is synthetic: no AI call, no scraping, no Supabase project, no Production
or QA credential. The runner reads the server only from `CONCURRENCY_PG_URL`, has no
default, and refuses any host that is not loopback.

## Run on GitHub

Actions → **Product-image concurrency tests** → _Run workflow_ (manual only). The job
starts its own `postgres:17` service container and discards it afterwards.

## Run locally

Needs any throwaway PostgreSQL 17 you can create databases on (for example
`docker run --rm -p 5432:5432 -e POSTGRES_PASSWORD=postgres postgres:17`):

```powershell
cd supabase/tests/harness;     npm ci   # helpers that read baseline + migrations
cd ../concurrency;             npm ci
$env:CONCURRENCY_PG_URL = "postgres://postgres:postgres@127.0.0.1:5432/postgres"
npm test                       # all files
node run.mjs 03                # files whose name contains "03"
```

A template database (`portal_concorrencia_tpl`: roles, baseline, every migration after
the watermark) is built once; each scenario repetition clones a fresh database from it
and drops it afterwards. Worker functions run as `service_role`, session RPCs as `anon`,
fixtures as the superuser.

## Files

| File                            | Covers                                                                                                        |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------- |
| `01_limite_diario.mjs`          | Parallel automatic approvals never exceed the daily cap; the same candidate is approved once                  |
| `02_mesma_cor.mjs`              | Same product/colour: approve vs reject, automatic vs human, double approval, activation and replacement races |
| `03_leases_pontuacao.mjs`       | One paid attempt per lease, 3-attempt ceiling across expiries, single refund, stale-result protection         |
| `04_reaquisicao.mjs`            | Requests, cancellations, scoring lease vs request, and the acquisition worker racing a cancellation           |
| `05_desativacao_automatica.mjs` | Disabled switch holds automatic publications, never human-approved ones; in-flight approvals vs the disable   |

## Interleavings

Most scenarios fire the calls in the same tick. Where the interleaving matters, the test
forces it: an open transaction holds an uncommitted row or lock, and `esperarBloqueio`
waits until the other backend is really blocked (`pg_stat_activity`). Repetitions give
the timing-dependent scenarios more chances to fail.

## Known defects

A scenario with `defeitoConhecido` documents a defect in the application SQL that has
not been fixed. It prints `KNOWN` and does not fail the run; if it starts passing the
run fails so the flag is removed. Current ones:

1. `03` stale scoring result: `registrar_pontuacao_candidato` ignores the lease id and
   an existing `scoring_notes`, so a worker whose lease expired overwrites the newer
   worker's result.
2. `04` cancellation vs acquisition: the acquisition insert trigger and
   `cancelar_reaquisicao_imagem` share no lock, so a request can be cancelled and also
   fulfilled by a candidate.
