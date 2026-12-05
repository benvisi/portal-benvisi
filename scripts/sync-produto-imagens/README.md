# Lacoste product-image worker (Trello #10)

Acquires and publishes Lacoste product images for Portal Benvisi's Consulta
de Estoque. Standalone nested npm project, deliberately isolated from the
Portal root dependency graph — `package.json` here is independent of the
repo root `package.json`, and none of this worker's dependencies are added
there.

## Why isolated

Playwright (bundles a full Chromium download) and Sharp (per-platform
native bindings) are heavy, platform-specific, ops-only dependencies with no
reason to exist in Portal's browser bundle, Vercel build, or the root
lockfile every contributor installs. This repo's existing ops-script
precedent
([`scripts/sync-estoque`](../sync-estoque)) puts its one dependency
(`mssql`) in the root `package.json` as a devDependency — acceptable for a
slim SQL driver, not for this set. This worker gets its own `node_modules`
instead.

## Why headed Chromium, why Windows

Lacoste's site (and its image CDN) sits behind Akamai Bot Manager. Across
this engagement's discovery POCs: plain HTTP, the default Playwright
headless shell, and both `channel: 'chromium'` and `channel: 'chrome'`
headless modes were all confirmed blocked (some only after initially
working, then regressing mid-session — see project history). **Headed
Chromium (`headless: false`) is the only mode proven reliable**, which
means this worker needs to render into an active, logged-in Windows desktop
session — it cannot run as a typical unattended background/SYSTEM service
today. The exact deployment/scheduling answer for that constraint is a
separate decision, not resolved by this slice.

## What this slice is

Foundation only: the nested project, its dependencies, and a dependency
health-check script that validates each library loads/imports correctly in
this environment. No Lacoste acquisition, no AI calls, no Supabase access,
no Storage, no Portal UI changes.

## Setup

```sh
cd scripts/sync-produto-imagens
npm install
cp .env.example .env
# .env is not required to pass `npm run check` in this slice — it exists
# now so later slices don't need a setup-order change.
```

## Validate the dependency foundation

```sh
npm run check
```

This imports every worker dependency (Playwright, Sharp, the Anthropic SDK)
and reports pass/fail per library, plus confirms a Chromium browser binary
is installed for Playwright. It makes **no network calls** — no Lacoste
navigation, no Anthropic API call, no Supabase connection. See the script's
own output for exact results on this machine.

## Dependencies (current versions, pinned loosely via `^`)

| package             | role                                                                                                                                                                                                                                                                                  | tier        |
| ------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------- |
| `playwright`        | headed Chromium automation against lacoste.com.br                                                                                                                                                                                                                                     | acquisition |
| `sharp`             | image resize/optimize (webp) before publish                                                                                                                                                                                                                                           | publish     |
| `@anthropic-ai/sdk` | bounded vision calls for ALL candidate visual judgments structured metadata can't answer — person/model present, complete-vs-crop, likely front/back/other view, and whether a plausible secondary view is materially useful — advisory candidate scoring only, never auto-publishing | scoring     |

A local TensorFlow (`tfjs-node` + `coco-ssd`) person-detection tier was
evaluated and dropped before this dependency set was finalized: `tfjs-node`
requires a native build toolchain (Visual Studio "Desktop development with
C++") that isn't present on the target Windows worker machine, and
installing it was explicitly ruled out rather than pursued. The bounded
Anthropic vision step now covers person/model detection too, not just the
front/back materiality judgment it was always going to handle — still
advisory-only, still gated by mandatory human approval.

## Slice 2 — bounded deterministic acquisition worker

```sh
npm run acquire -- --produtos=46SMA0045BR:02H,FH2349-23:02S,NF2142AA:A91 --dry-run
```

- `--produtos=REF:COR,REF:COR,...` — explicit bounded input. This slice has
  **no full-catalog path**: omitting `--produtos` is a usage error, not a
  silent whole-catalog scan.
- `--limit N` — caps how many parsed `--produtos` items are processed
  (default hard cap: 5, applied even without `--limit`).
- `--dry-run` — performs real acquisition/verification against Lacoste but
  skips all Supabase writes (no `produto_imagem_execucoes` row, no
  `produto_imagem_candidatos` row).

### How resolution works

One headed Chromium page visits the BRECOM homepage once per run to
establish an Akamai-trusted session, then every `PRODUTO:COR` is resolved
via the same-origin `Product-PartialsData` endpoint, called with `fetch()`
from that page's JS context — never via `page.goto()` to the endpoint
itself (confirmed: direct top-level navigation to
`/on/demandware.store/...` controller URLs gets silently bounced back to
the homepage; in-page `fetch()` from an already-trusted session does not
have this problem, and no per-item page navigation is needed at all — the
same homepage-established session serves every item's `fetch()` call).

**Confirmed, load-bearing fact:** an invalid/unavailable color on a valid
master PID does **not** error. The endpoint silently falls back to a
default color variant and still returns HTTP 200 with a fully-formed
`product` object whose `color.id` differs from what was requested. HTTP
200 is therefore never sufficient — `product.masterProductId` and
`product.color.id` are checked exactly against the request on every call.
See `src/lacoste.mjs` for the full `EXACT_MATCH` /
`PRODUCT_FOUND_COLOR_NOT_FOUND` / `AMBIGUOUS` / `NOT_FOUND` classification.

Gallery images of `type: "look"` (styling/outfit shots) are excluded
before any row is written — only `type: "image"` entries reach
`gallery_json`.

### What this slice does not do

No AI/vision calls, no primary/secondary candidate selection, no image
downloads/Storage, no `produto_imagem_publicadas`, no approval/rejection
RPCs. Those are later slices.

## Scoring response reliability

- The scoring call asks for the tool result with `tool_choice: auto` (forced `tool_choice` is rejected by claude-sonnet-5-5). `max_tokens` is bounded per gallery: `min(8000, 4000 + 250 x images)`. It also covers the model reasoning and is only a cap; billing is for tokens actually generated.
- A response that stops at `max_tokens` is **never validated** (its tool input is partial): it fails as `[truncada]`. Other failures are `[malformada]` (schema/contract violation), `[recusada]` or `[sem_ferramenta]`. Each message carries `stop_reason` and `output_tokens/ceiling` and is stored in `pontuacao_ultimo_erro`; the dry-run/persist log adds a `diag` object. Successful results store `stop_reason` in `scoring_notes`.
- Confidence is never defaulted or promoted: a missing or unknown value fails the attempt (counted like any scoring failure; no automatic paid retry).
- Optional `ANTHROPIC_SCORING_STRICT=1` sends the tool with `strict: true` (nullable indexes expressed with `anyOf`). Off by default until validated in one supervised canary.

## AI spending budget

Every paid scoring request (`npm run score`, with or without `--persist`, `npm run lote`, `npm run pipeline`
and `npm run calibrar-amostra`) goes through one call site (`scoreCandidate` in `src/score.mjs`) that requires
a machine-local ledger (`src/orcamento-ia.mjs`). The ledger is shared by every worker snapshot on the machine.

**Limits (defaults, configurable in `.env`; see `.env.example`):** USD 1 per budget day, USD 20 per calendar
month, 20 paid attempts per budget day. The budget day runs **noon to noon in America/Manaus** (UTC-04:00), so a night
run that crosses midnight stays in one day; the month follows the Manaus calendar. A request is charged to the day and
month in which it was **reserved**, even if it is reconciled later.

**How a request is metered**

1. _Gate:_ before the browser starts and before the candidate's database attempt is consumed, `score.mjs` checks
   that the smallest possible request still fits. Exhaustion therefore never costs a candidate one of its 3 attempts
   (if a limit is hit after the attempt was reserved, it is refunded like a credits outage).
2. _Reserve, durably, before sending:_ estimated input tokens plus the full `max_tokens` (thinking is inside it),
   at the model's price, appended and `fsync`ed to the ledger under a cross-process lock. The request is refused if the
   reservation would break the daily USD, monthly USD or daily attempt limit.
3. _Reconcile:_ the actual `usage` replaces the reservation (also for truncated or invalid responses, which are billed).
   `output_tokens` already includes thinking tokens; they are not added again.
4. _Failures:_ the provider documentation does not prove zero billing for any request that fails without usage
   information, so **every** such failure (any HTTP status, timeout, connection error, abort) keeps the **full
   reservation**; nothing is ever released. Every dispatched request counts toward the attempt limit. The SDK client keeps `maxRetries: 0`.
5. _Crashes:_ a reservation that is never reconciled (killed process, restart) stays charged at its full amount. An
   incomplete last line in the ledger is charged as a worst-case request and recorded as a `fragment` event. It is
   never discarded. An unreadable line anywhere else stops paid scoring.

**What stops, and how it is reported**

| Situation                                                              | Paid scoring            | Approval and publication | Reported as                                              |
| ---------------------------------------------------------------------- | ----------------------- | ------------------------ | -------------------------------------------------------- |
| Limit reached (`orcamento_ia_esgotado`)                                | stops, nothing acquired | continue                 | routine alert, no e-mail; `score.mjs` exit 4             |
| Ledger/configuration problem, estimate exceeded (`orcamento_ia_falha`) | stops                   | continue                 | operational alert + exception e-mail; `score.mjs` exit 5 |

Fail-closed causes: ledger never initialized, ledger file missing after initialization (it is **never recreated**),
corrupted or foreign ledger, ledger locked by a live process, invalid `AI_BUDGET_*` value, model without a price, and an
actual cost above its reservation (the real cost is recorded; paid scoring stays stopped until
`npm run orcamento -- --reconhecer-excesso` after review). The pipeline summary carries `orcamentoIa` (before and after).

### Server initialization (once)

```powershell
# 1. Folder (the worker user needs write access; nothing else should)
New-Item -ItemType Directory -Force C:PortalBenvisistateorcamento-ia
# 2. Read what was already spent today (budget day) and this month in the Anthropic console, then:
npm run orcamento -- --inicializar --gasto-dia=0.18 --gasto-mes=0.43 --avaliacoes-dia=9
# 3. Check
npm run orcamento
```

Initialization writes the opening balance for the _current_ budget day and month and refuses to run again. To start a
new ledger on purpose, move the folder away first. Back up `C:PortalBenvisistateorcamento-ia` with the other server state.

### Residual limitations

- The input-token figure is an **empirical estimate** (documented 28 px patch rule per image, prompt bytes/2, +15%
  margin; 20-30% above every Production call so far), not a proven upper bound. Output is bounded by `max_tokens`.
  If a response ever costs more than reserved, scoring stops and an alert is raised. The USD limit is a strong local
  control, **not an unconditional guarantee**.
- It only sees this machine and this ledger: other hosts, other Windows users (the default path is machine-wide, but an
  explicit `AI_BUDGET_DIR` can diverge), older worker snapshots (before this change) and anything using the same
  `ANTHROPIC_API_KEY` elsewhere are not metered. Keep a single snapshot wired to the scheduled task. Provider-side
  spending limits remain a useful complement.
- The ledger is a plain file: anyone with write access can edit or delete it (deletion is detected, editing is not).
  The clock of the machine decides the budget day.
- Whether failed requests are billed is not stated in the provider documentation, so no failure releases money. A
  burst of rejected requests (for example 429 rate limiting) therefore consumes dollars and attempts at the full
  reservation each, and can exhaust the day early; this errs on the side of spending less.

## Confidence calibration (2026-12-05) and historical recovery

**Status: the revised scoring prompt is ADOPTED** (`SYSTEM_PROMPT` in `src/scoring.mjs`; the previous text is kept as
`SYSTEM_PROMPT_ANTERIOR`, only as the control of `calibrar-confianca.mjs`). Production read-only findings: 110 pending
candidates stopped only at `confidence-not-high`; 88% used a discretionary secondary rule (`fabric_texture` 76%,
`alternative_view` 12%), and their stored `limitacoes` (the `limitacoes text[]` column, filled from the model's
`limitations` on every score) almost always say the secondary "is a judgement call". The old prompt never defined
confidence and told the model to lower it "when images are ambiguous".

**What changed in the prompt** (exactly two sentences; every hard eligibility rule is untouched, and so is the approval
policy): confidence is certainty about (1) product/colour identity and (2) primary-image suitability only. An uncertain
optional secondary becomes `secondary.index = null`, rule `none`, plus a `secondary:` limitation, and never lowers
confidence. Dropping the secondary can still send a candidate to review through the unchanged policy
(`informative-secondary-missing`), which stays a separate decision.

**Calibration run** (40 paid calls, US$1.012, shared Production ledger, same 20 candidates): original prompt re-run 9/20
auto-eligible; revised prompt 18/20, including 16/17 non-negative controls. Three results were flagged and inspected
against the real galleries: NF1887PM:000 (the "grey" shell is lighting on an interior close-up; every image is the same
black bag), RK8727-23:001 (every image is the same white visor; a different primary is a reasonable alternative) and
49SMA0095BR:042 (images 0-4 are the same white/navy sneaker; only image 5 is a different shoe, and the primary and the
sneaker secondary rule - back or side views - never select it). No wrong-product or wrong-colour selection was found, so
minor secondary-image imperfections are accepted as a trade-off. A gallery that contains a foreign image remains a
known, pre-existing hazard that the prompt tells the model to exclude and report in `limitacoes`.

**Historical recovery** (database RPC + worker command; nothing runs by itself):

- Migration `20261205_001_add_reabrir_pontuacao_candidato_imagem.sql` (NOT applied yet): `reabrir_pontuacao_candidato_imagem`
  (service_role only, security definer) reopens the scoring of ONE candidate and archives the previous evaluation in
  `produto_imagem_pontuacoes_arquivadas` (RLS on, no grants to any API role, unique per candidate = at most one reopening).
  It accepts only a pending candidate, without human review, with verified identity, whose stored verdict is
  `human_review` with the single reason `confidence-not-high` and confidence `medium`; anything else is refused
  (`NAO_ELEGIVEL_REAVALIACAO`, `APROVACAO_HUMANA_EXIGIDA`, `IDENTIDADE_NAO_VERIFICADA`, `JA_REABERTO`, ...). It approves,
  rejects, publishes and deletes nothing. It was exercised on the QA database inside a rolled-back transaction (all
  branches above, grants verified). Rollback: `supabase/rollback/20261205_001_..._ROLLBACK.sql`.
- `src/recuperar-confianca.mjs` (`run-recuperar-confianca.ps1`): preview by default. With `--persist` it reopens up to
  `--limite` (default 40, at most 120) candidates, oldest first, skipping the ones the RPC refuses without using a slot.
  It also skips candidates whose stored `limitacoes` point at an identity or primary-image concern (a different
  product or colour, a name/image mismatch, a cropped or partly hidden primary): on the 109 eligible Production
  candidates that excludes 10 (including the three flagged ones) and leaves 99. It makes no Anthropic call.
- The nightly pipeline then scores the reopened candidates (it already scores pending candidates without a score,
  within the shared AI budget, with the new prompt, about US$0.03 each) and the unchanged automatic-approval RPC decides
  each one (kill switch, daily cap, policy version, categories, concurrency, idempotency). Candidates that come out
  non-high again simply stay in human review; they cannot be reopened a second time.

Install on APLSERVER (a new folder; the scheduled worker and its configuration are not touched):

```powershell
$zip  = 'C:\PortalBenvisi\incoming\produto-imagens-confianca-<sha7>.zip'
$dest = 'C:\PortalBenvisi\workers\produto-imagens\confianca-<sha7>'
(Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash        # must equal the published SHA-256
Expand-Archive -LiteralPath $zip -DestinationPath $dest
$worker  = Join-Path $dest 'scripts\sync-produto-imagens'
$nodeDir = [string](Import-Clixml "$env:LOCALAPPDATA\PortalBenvisi\secure\produto-imagens-worker.xml").NodeDirectory
$env:PATH = "$nodeDir;$env:PATH"
Set-Location $worker
npm ci
```

Recovery, after the migration has been applied to Production by the owner (the RPC does not exist before that):

```powershell
Set-Location $worker
powershell -NoProfile -ExecutionPolicy Bypass -File .\run-recuperar-confianca.ps1                    # preview, read-only
powershell -NoProfile -ExecutionPolicy Bypass -File .\run-recuperar-confianca.ps1 -Persist -Limite 40  # reopen 40
```

Repeat with another `-Limite` until the preview lists nothing. To make the nightly worker use the adopted prompt, point
`WorkerDirectory` at the new snapshot with `Set-ProdutoImagensWorkerDirectory.ps1` (preview, then `-Apply`), as for any
worker update.

The experiment tooling remains available for later validation (`run-calibrar-confianca.ps1`: preview by default, then
`-Execute`; shared Production ledger plus its own US$2 / 40-call ceiling derived from that ledger; refused from 23:20 to
08:40 and while a nightly task runs; the original prompt is the control arm).

## Slice 4B — human approval and publication

Approval and publication are separate stages with separate actors:

1. **Approval (employee, browser).** `aprovar_candidato_imagem(token, candidato, indice_principal, indice_secundaria?, observacao?, confirmar_divergencia?)`
   and `rejeitar_candidato_imagem(token, candidato, observacao)`. The reviewer
   comes only from the session token and must have
   `funcionarios.pode_gerenciar_imagens_produto`. Indices refer to the stored
   gallery and may differ from the AI recommendation, but every chosen index
   (primary and secondary) must have a stored AI evaluation with
   `has_person = false` and `product_only_still = true`. There is no override:
   `confirmar_divergencia` is kept only for signature compatibility and has no
   effect. `scoring_notes.human_reviewed` is never read.
   Approval creates a `pendente` publication with DB-assigned immutable paths:
   `{produto}/{cor}/{publicacao_id}/{principal|secundaria}.webp`.
2. **Publication (this worker, service_role).**

   ```bash
   npm run publicar                  # dry-run: list + validate, no writes
   npm run publicar -- --persist     # download, convert, upload, activate
   npm run publicar -- --persist --limit=3
   ```

   Each approved image is fetched through the headed browser, converted to
   WebP (longest edge 1200 px, quality 82) and uploaded to the public bucket
   `produto-imagens-publicadas` with `upsert: false`. The set goes live in one
   transaction (`ativar_publicacao_imagem`), superseding the previous set for
   that product/colour.

**Bucket.** `produto-imagens-publicadas` is provisioned once per project
(not by a migration): public read, `image/webp` only, 2 MB file limit, and no
`storage.objects` policies, so only `service_role` can upload, overwrite,
delete or list. Production was provisioned on 2026-11-02:

```sql
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('produto-imagens-publicadas', 'produto-imagens-publicadas', true, 2097152, array['image/webp'])
on conflict (id) do nothing;
```

**Integrity.** The approved URL must carry Salesforce Commerce Cloud's
content-version token (`/dw<hex>/`) and the approved colour code in its file
name, so the published bytes are the asset version the reviewer saw. Source
and WebP SHA-256 are recorded per file.

**Retries.** Files already recorded are skipped. An object that already exists
is accepted only if byte-identical (crash after upload); otherwise the run
refuses and never overwrites. Failures increment `tentativas`/`ultimo_erro`
and the set stays `pendente`; see "Scheduled runs" below for the retry limits.

**Revocation / replacement.** `revogar_publicacao_imagem(token, publicacao, motivo)`
hides a set from Consulta immediately. A newer approval replaces the active
set only when it is activated. Rows are never deleted.

**Manual cleanup (~30 days).** Superseded/revoked/cancelled files stay in the
bucket. Paths eligible for manual deletion:

```sql
select a.storage_path, p.status, p.encerrado_em
  from produto_imagem_publicacoes p
  join produto_imagem_publicacao_arquivos a on a.publicacao_id = p.id
 where p.status in ('substituida', 'revogada', 'cancelada')
   and a.enviado_em is not null
   and p.encerrado_em < now() - interval '30 days'
 order by p.encerrado_em;
```

**Reviewer previews.** Lacoste CDN gallery URLs load directly in a normal
browser `<img>` (verified from a cookieless browser on a foreign origin), so
the review UI can show them without storing unapproved images anywhere.

## Scheduled runs (Windows Task Scheduler)

Validated on the development PC: a task set to "Run only when user is logged
on" launches headed Chromium and fetches a Lacoste CDN image both with the
desktop unlocked and locked. **Not** expected to work when the user is logged
out or before the first login after a reboot (no interactive desktop). The
CDN serves images as AVIF to Chromium; `toWebp` decodes it (covered by
`test/avif.test.mjs`).

### Safeguards

| concern          | behavior                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| ---------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| overlapping runs | `--persist` takes a lock file (`PUBLICAR_LOCK_FILE`, default `%TEMP%\portal-benvisi-publicar.lock`) holding the owner PID. A second run logs "outra execução em andamento" and exits 0. A lock whose owner is **alive is never taken over, however old**; a dead owner's lock is taken over (serialized by a guard folder, so two runs cannot both win). If a crash left a lock whose PID was reused by an unrelated program, delete the lock file named in the log message. |
| whole-run limit  | `PUBLICAR_MAX_RUNTIME_MIN` (default 20): close Chromium, exit 124; 30 s later force exit. The wrapper adds an outer limit that kills the whole process tree.                                                                                                                                                                                                                                                                                                                 |
| hung item        | `PUBLICAR_ITEM_TIMEOUT_SEC` (default 180): the item is recorded as a failed attempt and the run stops, so one bad item cannot block the queue head forever.                                                                                                                                                                                                                                                                                                                  |
| interruption     | Ctrl+C / SIGTERM close Chromium and release the lock. A hard kill leaves a stale lock that the next run recovers. Interrupted work costs no attempt and resumes safely (immutable paths, sha checks).                                                                                                                                                                                                                                                                        |
| empty queue      | No browser, no execution row, exit 0.                                                                                                                                                                                                                                                                                                                                                                                                                                        |
| dry-run          | Never takes the lock, launches a browser or writes.                                                                                                                                                                                                                                                                                                                                                                                                                          |
| bounded retries  | Migration `20261103_001`: failure 1-4 back off 15 min, 1 h, 4 h, 6 h; failure 5 is permanent (`falha_permanente_em`). The approval stays intact and the publication stays `pendente`.                                                                                                                                                                                                                                                                                        |

Exit codes: 0 ok / nothing to do / another run active; 1 run-level error;
2 a publication failed (recorded, will retry unless permanent); 124 time limit;
130/143 interrupted; 3 wrapper problem.

### Wrapper

`run-publicar.ps1` runs the worker, appends timestamped output and the exit code
to `%LOCALAPPDATA%\PortalBenvisi\logs\publicar-YYYYMMDD.log` (30 days kept) and
returns the worker's exit code. It is **dry-run unless `-Persist` is given**.
Paths are parameters or `PUBLICAR_WORKER_DIR`, `PUBLICAR_LOG_DIR`,
`PUBLICAR_NODE`, so the same script works on another machine.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File run-publicar.ps1            # dry-run
powershell.exe -NoProfile -ExecutionPolicy Bypass -File run-publicar.ps1 -Persist   # publishes
```

### Manual publication

Double-click **`publicar-agora.cmd`** ("Publicar imagens agora"). It only starts
`run-publicar.ps1 -Persist`, so logging, the lock and the time limits are the
same as for the scheduled run, then prints the outcome in Portuguese (done /
a publication failed and will retry / time limit / error) and where the log
is. If a scheduled run is in progress, the manual run exits without doing
anything; nothing is duplicated.

### Operating model

- **One automatic run daily at 03:00**, plus **manual runs at any time**. Both
  go through the same wrapper and the same single-instance lock.
- **Missed runs lose nothing.** Approved publications stay queued
  (`pendente`) and are picked up by the next run, scheduled or manual.
- **Windows must be awake with the user logged in** (screen lock is fine).
  There is no auto-login and no change to Windows security settings; if the PC
  is asleep, off or logged out at 03:00, the run is simply missed.
- A publication that fails is retried on later runs with backoff (15 min, 1 h,
  4 h, 6 h) and parked after the 5th failure (see below). With one run a day,
  a failed item is therefore retried about once a day.

Task settings to use when the task is created (it is **not** created or
activated by this repo): trigger daily at 03:00; run as the interactive user,
"Run only when user is logged on"; not elevated; do not start a new instance;
stop after 30 minutes; "start when available" **off** (a late catch-up run
while someone is using the PC is not wanted - use the manual shortcut instead);
do not wake the computer. Action: `powershell.exe -NoProfile
-ExecutionPolicy Bypass -File "<worker folder>
un-publicar.ps1" -Persist`.

### Finding and re-queuing permanently failed publications

```sql
select p.id, p.produto, p.cor_codigo, p.tentativas, p.ultimo_erro, p.ultimo_erro_em
  from produto_imagem_publicacoes p
 where p.status = 'pendente' and p.falha_permanente_em is not null
 order by p.ultimo_erro_em;

-- after fixing the cause (service_role / SQL editor only):
select reenfileirar_publicacao_imagem('<publicacao id>');
```

## Stock-prioritized batch (`npm run lote`)

Fills the review queue with candidates for colours that are **in stock**,
highest stock first, without anyone typing `--produtos`.

```sh
npm run lote                        # dry-run: prints the selection only
npm run lote -- --persist           # acquire + score (paid Anthropic calls)
npm run lote -- --persist --limit=10
```

- **Selection:** `listar_cores_estoque_sem_imagem` (service_role-only, read-only;
  migration `20261106_001`). Stock = sum of `quantidade_estoque` over all sizes in
  `estoque_atual`. Excluded: any colour that already has a candidate in any
  status (pending review, approved or rejected) and any colour with a pending or
  active publication. Default 25, max 100 (`--limit`).
- **Freshness:** the stock sync's completion time is checked; older than
  `LOTE_MAX_IDADE_ESTOQUE_HORAS` (default 36) stops the run with a clear error.
- **Execution:** reuses `acquire.mjs` then `score.mjs --persist`, 5 colours at a
  time. Nothing is approved, rejected or published. Colours Lacoste cannot match
  exactly are remembered locally for 3 days
  (`%LOCALAPPDATA%\PortalBenvisi\lote-imagens-ignorados.json`) so they are not
  retried on every run.
- **Resume:** re-run the same command. Colours that already have a candidate are
  excluded, and candidates acquired but not yet scored are scored first (an
  already-scored candidate is never re-scored, so nothing is paid twice).
- **Overlap:** a lock file (`LOTE_LOCK_FILE`, default `%TEMP%\portal-benvisi-lote.lock`)
  makes a second run exit immediately.
- **Windows background run:** double-click or run `iniciar-lote.cmd [limit]`. It
  starts `run-lote.ps1 -Persist` minimised and returns at once; you can close the
  window and keep working. Log: `%LOCALAPPDATA%\PortalBenvisi\logs\lote-YYYYMMDD.log`.
  Requirements: you must stay logged in (headed Chromium needs the desktop
  session), and the PC must not sleep, log off or shut down. Whole-run limit
  150 min (`-MaxMinutes`); to stop early, end the `node` process or the
  `powershell` window (the lock clears itself).

### Target mode (`--limit`, `--round`)

`--limit=N` is the **target of successfully scored, reviewable candidates** (default 25, max 500), not the
number of attempts. The batch selects `--round` combinations at a time (default 25), re-reading stock each
round, until the target is reached or no eligible combination remains. Acquisition misses and unscored
candidates do not count. Diversity rule: highest stock first, but at most 2 colours of one product per pass,
so a few products cannot fill a round. A combination is never selected twice in one run (it either becomes a
candidate, which the RPC then excludes, or goes to the 3-day skip list / in-run exclusion). Three consecutive
chunks with nothing acquired abort the run (likely a site block). The Windows launcher scales its time limit
(5 min per target candidate, 150 min–24 h). Observed on a 10-candidate sample: ~8 min total, ~7.2k input and
~1k output tokens per candidate.

    iniciar-lote.cmd 250        # background, returns at once; log in %LOCALAPPDATA%\PortalBenvisi\logs

### Scoring-only recovery (`--score-only`)

`node src/lote.mjs --score-only [--limit=N] [--persist]` scores pending candidates that have no
`scoring_notes` (for example after Anthropic credits ran out). It never acquires, reads stock or publishes.
Dry-run by default (lists identifiers); `--persist` makes the paid calls. Each candidate is attempted once per
run; credit/authentication errors stop the run (exit code 2); two chunks in a row with no success also stop it.
The final `RESUMO` line reports attempted, scored, failed and remaining.

### Category-aware selection policy and shadow calibration

`src/politica-imagens.mjs` decides, per scored candidate, `auto_approve` or `human_review` (it never rejects).
`score.mjs` now asks the model for per-category secondary rules (sneakers/caps alternate angle, t-shirt back
print, polo back-neck crocodile, fabric texture, pants rear crocodile, other accessories) plus four feature
flags, and stores the verdict under `scoring_notes.policy` (advisory; approval is unchanged and still human).
Auto-approval requires high confidence, an eligible primary, an eligible and non-redundant secondary that fits
the category rule, and no missing informative secondary. Routine approvals have a blank observation.

`npm run calibrar` is read-only (no API calls, no writes): it replays the policy on stored scores of reviewed
candidates and compares with the human decision. Scores made before this change have no feature flags, so the
feature-dependent rules cannot be replayed from them.

### Production shadow mode (`npm run sombra`)

Every candidate scored by `score.mjs` (through `npm run lote` or `--score-only`) stores the policy verdict in
`scoring_notes.policy` (`version`, `decision`, `reasons`, `advisories`). Approval stays human: the verdict is
advisory and nothing is approved or published automatically.

`npm run sombra -- --version=2026-11-27` (read-only, no API calls) compares the stored verdict with what the
reviewer then did: exact agreement, acceptable variation, material quality error and critical eligibility
error; the proposed auto-approval and human-review rates; results by category; and scoring failures found in
the worker logs (`%LOCALAPPDATA%\PortalBenvisi\logs\lote-*.log`, or `--logs=<dir>`) with whether each
candidate was later scored. Target: about 100 reviewed candidates under one policy version before any
automatic approval is considered. Candidates scored before the policy existed have no verdict and are
excluded. Run batches through `iniciar-lote.cmd` so their output lands in the log folder.

### Scoring retry limit (`npm run tentativas`)

Requires migration `20261201_001`. Before any paid call `score.mjs` reserves an
attempt in the database (`iniciar_tentativa_pontuacao`). After 3 consecutive
failed attempts the candidate is skipped by every run and stays pending for
human review. A successful score resets the counter. An Anthropic credit or
auth outage is refunded and does not count. An interrupted run keeps its
reservation counted. Without the migration, `--persist` scoring stops
(fail closed).

Migration `20261203_001` also requires the attempt id when the result is recorded
(`registrar_pontuacao_candidato(p_candidato_id, p_tentativa_id, ...)`). The database refuses
a result whose lease expired, was superseded by a newer attempt, or whose candidate was
already scored (`TENTATIVA_NAO_ABERTA` / `JA_PONTUADO`); the worker logs it as discarded and
does not close the attempt. A worker older than this change fails closed against the new
database (the 7-argument function no longer exists), and this worker needs the migration:
deploy the migration first, then the worker, and keep the worker stopped in between.

```powershell
npm run tentativas                                    # list candidates at the limit (read-only)
npm run tentativas -- --redefinir=PROD:COR            # dry-run
npm run tentativas -- --redefinir=PROD:COR --persist  # allow 3 new attempts (fix the cause first)
```

Each reservation is a 15-minute lease with its own attempt id. While it is
open, no other run can score that candidate (`PONTUACAO_EM_ANDAMENTO`, so it
is skipped). An attempt can be closed or refunded only once, with its own id.
A lease that expires (an interrupted run) stays counted.

### Automatic approval (backend only, disabled)

Migration `20261201_001` adds `aprovar_candidato_imagem_automatico(candidato_id)`,
which is callable by `service_role` only. The caller supplies only the candidate
id. The database re-validates the stored verdict (`scoring_notes.policy`):
`auto_approve` with no reasons, an accepted policy version, an allowed
category and high confidence. It also re-checks the stored primary and
secondary (index against URL, Lacoste `image` entry, no person or product-only,
uncropped primary) and the verified identity. It refuses a colour that
already has a pending or active publication. On success it queues the usual
publication. The audit fields are `aprovacao_automatica = true`, no reviewer
(`revisado_por` null), `revisado_em`, `aprovacao_politica_versao` and
`aprovacao_motivo`, with a blank observation.

The safeguards live in one row of `produto_imagem_aprovacao_automatica_config`,
which no API role can read or write. It ships disabled: `habilitada = false`,
`limite_diario = 0`, and empty categories and versions. The daily cap
(America/Sao_Paulo day) is enforced under a global transaction lock. Enabling
it is a deliberate SQL change by the database owner, and only after the
shadow validation is complete, for example:

```sql
update public.produto_imagem_aprovacao_automatica_config
   set versoes_politica_aceitas = '{2026-11-27}', categorias_permitidas = '{polo}',
       limite_diario = 10, habilitada = true;
-- kill switch:
update public.produto_imagem_aprovacao_automatica_config set habilitada = false;
```

The pipeline (`npm run pipeline`, below) is the only caller. Revocation stays
`revogar_publicacao_imagem` (an authorised employee).

**Kill switch and queued work:** while `habilitada = false`, publications of
automatically approved candidates that are already queued are held. The
publication worker does not list them, and activation refuses them
(`APROVACAO_AUTOMATICA_DESATIVADA`). They resume when the switch is turned
back on, or an employee revokes them. Human-approved publications are never
held. `get_aprovacao_automatica_status()` reports how many are queued
(`publicacoes_automaticas_pendentes`).

### Administrator corrections and reacquisition (Trello #64)

Migration `20261201_002` adds the correction tools of the image page
(`/administrativo/imagens-produto`). They need the
`funcionarios.pode_corrigir_imagens_produto` capability as well as
`pode_gerenciar_imagens_produto`. Nobody has it until it is granted per
employee. What it means for the worker:

- **Reacquisition.** An administrator can ask for a colour to be acquired
  again. `listar_cores_estoque_sem_imagem` then lists that colour first, even
  with no stock. The next `lote` run acquires it through the usual
  `acquire.mjs` insert; no worker change is involved. A database trigger links
  the new candidate to the request and marks it `exige_aprovacao_humana`.
  A Lacoste miss goes into the usual 3-day skip list, and the request stays
  open until a candidate arrives.
- **No automatic-approval loop.** Every candidate of a colour that already had
  one gets `exige_aprovacao_humana` (correction, reacquisition or manual
  re-acquisition). `aprovar_candidato_imagem_automatico` refuses it with
  `APROVACAO_HUMANA_EXIGIDA`, which the pipeline counts as a normal refusal.
  The candidate stays pending for an employee to decide.
- **Corrections are never scored.** "Corrigir seleção" copies the acquired
  images and the stored AI notes into a new pending candidate. If the original
  candidate was never scored, the copy's retry counter is set at the limit, so
  no run pays to score it, and `npm run tentativas` refuses to reset it.

## End-to-end pipeline (`npm run pipeline`)

```powershell
npm run pipeline                                   # read-only preview (default)
npm run pipeline -- --persist                      # acquire, score (PAID), auto-approve, publish
npm run pipeline -- --persist --max-candidatos=40 --max-chamadas=50 --max-minutos=90 --max-publicacoes=10
```

| Option              | Range | Default | Meaning                                                                 |
| ------------------- | ----- | ------- | ----------------------------------------------------------------------- |
| `--max-candidatos`  | 1–500 | 10      | scored candidates to aim for (`lote --limit`)                           |
| `--max-chamadas`    | 0–500 | 20      | candidates sent to scoring in this run; an upper bound on paid calls    |
| `--max-minutos`     | 5–600 | 120     | whole-run limit; checked between blocks (one block can take ≤ 25 min)   |
| `--max-publicacoes` | 0–20  | 5       | publications processed (`publicar --limit`); 0 skips publication        |
| `--max-aprovacoes`  | 0–500 | 100     | approval sweep bound per run (candidates offered to the RPC)            |
| `--sem-aquisicao`   | flag  | off     | drain mode: no acquisition or paid scoring, only approval + publication |

The pipeline runs these steps in order:

1. A read-only check of migrations `20261201_001`, `20261201_002` and `20261201_003`. If any is missing, the run
   fails with `falha_configuracao` (exit 3) before any lock or write.
2. It takes the `lote` and `publicar` locks without waiting, so a standalone
   worker or another pipeline run means `bloqueado` and nothing runs. Its
   own child processes inherit the locks (`PORTAL_LOCKS_HERDADOS`) instead of
   taking them again.
3. `lote.mjs --persist` acquires and scores, within the paid-call and time
   limits. It resumes unscored candidates first and respects the scoring
   retry limit and leases.
4. Automatic approval **sweep**, only when the database has it enabled; disabled is
   normal. Every pending candidate with a stored `auto_approve` verdict, high confidence, no policy objections
   and no human-review requirement is offered to `aprovar_candidato_imagem_automatico`, whichever run scored it
   (oldest first, at most `--max-aprovacoes`). See "Approval sweep and independent stages" below. Every refusal
   leaves the candidate pending for human review. The daily cap, or the switch being turned off mid-run, ends
   this step.
5. `publish.mjs --persist` publishes the queue: human and automatic
   approvals, never held ones.
6. A JSON summary is printed and saved as
   `%LOCALAPPDATA%\PortalBenvisi\logs\pipeline-<start>.json`.

A systemic acquisition/scoring failure (site problem, acquisition retries exhausted, Anthropic credits or auth,
an unexpected lote error) is still the run's outcome (`falha_sistemica` / `erro`, alert, exit 1, Healthchecks
`/fail`), but it no longer skips approval and publication, which only need the database. A publication run
error ends the run as before. Anything not approved stays pending for human review.

**Outcomes** (`resultado`; exit code in brackets):

- `sucesso` [0]
- `sucesso_sem_trabalho` [0]: an empty eligible queue and nothing to publish
- `parcial` [0]: a time, paid-call or daily-cap limit was reached, the run was
  interrupted, or some publications failed (they are retried later)
- `bloqueado` [0]
- `previa` [0]
- `falha_configuracao` [3]
- `falha_sistemica` [1]
- `erro` [1]

`precisaAtencao` is true for failures and for any alert other than the
routine ones: approval disabled, a time or paid-call limit, or the daily cap.
The summary is meant as the input for future exception e-mails. Its fields
are `versao`, `execucaoId`, `inicio`/`fim`/`duracaoS`, `resultado`,
`codigoParada`, `limites`, `compatibilidade`, `aprovacaoConfig`, `etapas`
(`aquisicao`, `pontuacao`, `aprovacao`, `publicacao`) and `alertas`.

### Approval sweep and independent stages (hotfix 2026-12-05)

Root cause (first overnight run): approval only looked at candidates scored **by the same execution**, and any
systemic acquisition/scoring failure returned before approval and publication. Window 1 stopped with
`site_bloqueado`, so 10 candidates scored with a high-confidence `auto_approve` verdict stayed pending until a person
approved them through the RPC.

- **Sweep.** Stage 4 reads the database, not the run: pending, `scoring_notes.policy.decision = auto_approve`,
  `confidence = high`, empty `policy.reasons`, `exige_aprovacao_humana = false`, oldest first, paged (200 per page,
  5 pages max), at most `--max-aprovacoes` (default 100) per run. It is a cheap pre-filter only:
  `aprovar_candidato_imagem_automatico` remains the authoritative gate (kill switch, daily cap, policy versions,
  categories, human review, identity, advisory lock, idempotency: an already approved candidate returns its
  publication and is not pending anymore). No Anthropic call, no schema change.
- **Resumable, no starvation.** Approved candidates leave the pending set, so an interrupted execution is picked up
  by the next one. A refusal about the candidate itself (policy version, category, ineligible image, existing
  publication...) is remembered for 6 h in `%LOCALAPPDATA%\PortalBenvisi\aprovacao-recusadas.json` and skipped by
  later sweeps, so permanent refusals cannot be retried in a loop or hide newer eligible candidates. Run-level
  refusals (`LIMITE_DIARIO_ATINGIDO`, `APROVACAO_AUTOMATICA_DESATIVADA`) end the sweep and remember nothing. The file
  is machine-local and optional: losing it only costs a few harmless refusals.
- **Independent stages.** Acquisition/scoring, approval and publication no longer gate each other. After a
  systemic lote failure the run still sweeps and publishes, then ends as `falha_sistemica`/`erro` with the same
  `codigoParada` and alert as before. Overlap (`bloqueado`) and operator interruption still stop everything.
  Budget exhaustion keeps working as before (no scoring, approval and publication still run).
- **Deadlines.** The sweep stops at the run limit (`--max-minutos`) and at the window admission deadline
  (`WORKER_DEADLINE_EPOCH_MS`); the summary records `etapas.aprovacao.recuperadas` (approved from earlier executions).
- **Drain mode.** After a batch that failed only because the storefront was unreachable
  (`site_bloqueado`/`falha_sistemica_aquisicao`), the failed batch itself already approved and published (stages are
  independent). If publication may still have work left (the queue hit the batch limit, or the batch was cut short
  before reaching its end), the overnight window runs further batches with `--sem-aquisicao` while they publish
  something, then ends as the original failure (`pipeline_site_bloqueado`), so Healthchecks still receives `/fail`.
  `--sem-aquisicao` skips only the acquisition and scoring stage (no acquisition browser, no paid call); publication
  still runs as its own `publish.mjs` process with its own browser session. A queue smaller than the batch limit was
  listed and processed whole, so nothing is left behind; isolated publication failures do not stop the drain while
  other items are published, and a batch that publishes nothing does (each publication keeps its 5-attempt limit).

### Acquisition failure classification (hotfix 2026-12-05)

`site_bloqueado` used to fire after 3 consecutive blocks of 5 combinations that produced no candidate, whatever
the reason. A block with no candidate is the **ordinary** outcome when colours are not sold on the storefront.
`acquire.mjs` now writes a per-item summary (`--resumo-json`) and `lote.mjs` classifies each item:

| Type           | Storefront evidence                                                                                          | Effect                                                               |
| -------------- | ------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------- |
| `encontrado`   | exact variant verified                                                                                       | candidate exists                                                     |
| `indisponivel` | explicit `404`, another product id, or color fallback (product-level answer)                                 | skipped 3 days; **never** counts towards a block                     |
| `sinal_site`   | fetch/network error, non-JSON (challenge) page, JSON without product and without `404`, or an item exception | not skipped; counts only if the whole block has no definitive answer |

A block is **suspected** only when it produced no candidate and has no `indisponivel` answer, or when the worker
exited non-zero or left no summary. A definitive answer resets the counter. After 3 suspected blocks in a row the
run pauses **once** (default 10 min, `LOTE_COOLDOWN_BLOQUEIO_MIN`, `0` disables; only if it fits before the run limit
and the window deadline, and never after an interruption), resets, and tries again; a second streak stops with
`site_bloqueado`. No header or fingerprint tweaks, no unlimited retries: the existing session retry (30 s, 2 min) is
unchanged.

### Confidence calibration — investigation only (2026-12-05)

Nothing here changes scoring, stored verdicts or the approval threshold. Findings from a read-only look at
Production (candidates scored by `claude-sonnet-5-5` since 2026-12-04; 110 pending candidates whose only policy
objection is `confidence-not-high`, spread over all eight categories):

- **The primary image is not the problem.** All 110 have a valid primary (no person, product-only still, whole
  product, not a crop). Identity is verified deterministically before scoring (exact product id and color id).
- **The uncertainty sits in the secondary slot.** 104 of 110 have a secondary; 88% use a _discretionary_ secondary
  rule: `fabric_texture` 76% (84) and `alternative_view` 12% (13). Non-high confidence rate by rule: `fabric_texture`
  25–50% (t-shirts 50%, sneakers 50%, accessories 33%), `alternative_view` (accessories) 59%, versus ~0–5% for
  objective rules (`rear_view` 5%, sneaker `alternate_angle` 3%, `back_neck_crocodile` and `front_and_back` 0%) and
  0–6% when no secondary is chosen.
- **The prompt does not define confidence.** `SYSTEM_PROMPT` only says "State uncertainty in limitations and lower
  confidence when images are ambiguous" and "Prefer index null over a doubtful or redundant secondary"; with no
  definition of high/medium/low and no statement that an optional secondary must not drive the overall level,
  doubt about "is this close-up informative enough?" lowers the single confidence value that gates approval.
- **The reason is stored.** `limitations` (the model's own explanation) is persisted in the `limitacoes text[]`
  column on every score, so the reason can be audited per candidate (an earlier version of this note wrongly said it was
  not stored); in the sample it almost always reads "choosing the secondary is a judgement call".
- Image count matters little (2–7 images: 19–36% non-high; 1 image: 0%; 8+: 16%).

**Smallest safe improvement (needs your decision, not applied):** (1) define confidence in the prompt as certainty about product identity and the
primary image only, and make the secondary's doubt show as `secondary.index = null` (rule `none`) plus a
limitation rather than a lower confidence; (2) validate on the sample below with an explicit, capped paid re-score
before touching any production behaviour; (3) only then consider a bounded policy change (for example approving a
valid primary with _no_ secondary instead of a doubtful one). Doubtful secondaries must never be published
automatically.

**Validation sample (20 of the 110, stratified, deterministic by `md5(id)`)** — product:color (secondary rule):

| Category  | Candidates                                                                                       |
| --------- | ------------------------------------------------------------------------------------------------ |
| accessory | NF1887PM:000 (alternative_view), NF1888PM:B43 (fabric_texture), RA1095-23:522 (alternative_view) |
| cap       | RK8727-23:001 (alternate_angle)                                                                  |
| other     | BH1349-23:02S, IF3803-23:49Y (fabric_texture)                                                    |
| pants     | FH3347-23:70V, MH9088-23:6AI (fabric_texture), HH5753-23:166 (rear_view)                         |
| polo      | L1212-21:107, PF8023-23:HBP, PJ2680:001, L1264-23:KC9 (fabric_texture)                           |
| shirt     | CF0054-23:166, CH3568-23:031 (fabric_texture)                                                    |
| sneaker   | 49SMA0095BR:042 (alternate_angle) — the only single-reason sneaker                               |
| t-shirt   | TH0217-23:9N5, TH6709-23:3LA, TH7618-23:SIW, TJ0966:TN2 (fabric_texture)                         |

(Only one sneaker is a confidence-only exception, so its stratum has 1 row and the polo stratum, the second
largest, has 4.)

### Exception e-mails

At the end of every `npm run pipeline` run, the summary goes through
`src/notificacoes.mjs`. Only problems that need a person send an e-mail, to
`NOTIFICACAO_PARA` (default `josh@benvisi.com.br`):

| Sends an e-mail                                                                                                   | Never sends an e-mail                                                       |
| ----------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------- |
| Lacoste acquisition failed after its automatic retries (`falha_sistemica_aquisicao`, `site_bloqueado`)            | Successful runs, empty queues                                               |
| Anthropic credits or authentication (`creditos_anthropic`)                                                        | Candidates referred to human review                                         |
| Migration or configuration incompatible (`migracao_ausente`, missing `.env`, invalid arguments)                   | Run, paid-call or daily-cap limits; overlapping runs                        |
| Publications with exhausted retries (5 failures, `listar_publicacoes_imagem_esgotadas`, migration `20261201_003`) | Publication failures that are still being retried; an operator interruption |
| Unexpected errors, including a failed publication run                                                             | Automatic approval switched off, before or during a run                     |

Previews (`npm run pipeline` without `--persist`) never send an e-mail.

- **One e-mail per run, in pt-BR.** It says what the problem is, what work it
  affects and what to do, and gives the run summary file and the log folder.
- **Deduplication.** The state is kept in `NOTIFICACAO_ESTADO_FILE`
  (`%LOCALAPPDATA%\PortalBenvisi\notificacoes-estado.json`) and survives
  across runs. The same problem is e-mailed once, then as a reminder every
  24 h while it continues. Exhausted publications are e-mailed once per
  publication. A completed run without the problem closes it, so a later
  recurrence is new again; a blocked run or a failure at an earlier stage
  closes nothing.
- **Flood control.** At most 6 e-mails in any 24 h. Anything over the cap is
  left for a later run.
- **Delivery failures.** A failure to send is logged and recorded in the
  summary (`notificacao`). It is never thrown, and it never changes the run's
  result or exit code. Because it isn't recorded as sent, the next run tries
  again.
- **Credentials.** Keys, tokens and JWTs are redacted, together with the
  value of any environment variable named like a key, secret, token or
  password. This applies to the e-mail, the printed summary and the saved
  summary.

Safe test mode (no database, no API, never sends):

```powershell
npm run notificacoes -- --simular=anthropic   # aquisicao | anthropic | configuracao | publicacao_esgotada | erro | sucesso
```

It always uses the mock transport and a temporary state file, and prints the
e-mail it would send.

**Transports** (`NOTIFICACAO_TRANSPORTE`):

| Value            | What it does                                                                                      |
| ---------------- | ------------------------------------------------------------------------------------------------- |
| `mock` (default) | Writes each e-mail as JSON to `%LOCALAPPDATA%\PortalBenvisi\notificacoes-mock`. Nothing is sent.  |
| `desativado`     | No e-mail at all.                                                                                 |
| `graph`          | Sends through Microsoft Graph (`src/email-graph.mjs`), from `MAIL_SENDER`, to `NOTIFICACAO_PARA`. |

The deduplication state of `mock` and `desativado` lives in its own file
(`...estado.simulado.json`), so a mock run can never suppress a later real
notification. Missing or wrong e-mail configuration never stops the pipeline:
the failure is logged and reported in the summary (`notificacao`), and the next
run tries again.

#### Microsoft Graph (`NOTIFICACAO_TRANSPORTE=graph`)

Application-only OAuth 2.0 client credentials through `@azure/msal-node`
(scope `https://graph.microsoft.com/.default`, tenant-specific authority; the
token is cached by msal and reused until it nears expiry), then
`POST https://graph.microsoft.com/v1.0/users/<MAIL_SENDER>/sendMail` with
`saveToSentItems: true`. HTTP 202 means the message was **accepted**, not that
it was delivered.

Read from the **process environment** (Windows environment variables; never
put them in source, Git, logs or a shared config file):

| Variable                       | Value                                     |
| ------------------------------ | ----------------------------------------- |
| `AZURE_TENANT_ID`              | Entra tenant                              |
| `AZURE_CLIENT_ID`              | Entra application (client) id             |
| `PORTAL_BENVISI_CLIENT_SECRET` | Client secret **value**                   |
| `MAIL_SENDER`                  | `portal@benvisi.com.br`                   |
| `NOTIFICACAO_PARA`             | Recipient (default `josh@benvisi.com.br`) |

The Entra application deliberately has **zero API permissions**. Sending is
authorized only by Exchange Online Application RBAC scoped to the Portal
mailbox. Do not add API permissions and do not change that configuration. A
`403` from Graph means the RBAC assignment (or its scope) is the thing to
check, not the Entra permissions.

Delivery rules (`src/email-graph.mjs`, covered by `test/email-graph.test.mjs`
with mocked authentication and HTTP):

- Bounded time: 15 s to obtain a token, 20 s per request, 90 s overall.
- Retried: `429` (throttled before processing) and `503` (waits `Retry-After`,
  at most 60 s, at most 3 attempts), one token refresh after a `401`, and DNS
  or connection-refused errors before the request left the machine. `sendMail`
  has no idempotency key, so after a `503` a duplicate is unlikely but not
  ruled out; for an exception-only notice that is accepted over a lost one.
- **Never retried** because the message may already have been processed:
  timeouts, connection loss after sending and `5xx` other than `503`. The
  e-mail is then recorded as sent (outcome `incerta`) so the next run does not
  duplicate it; the 24 h reminder covers a genuinely lost one (incidents and
  exhausted publications alike).
- Authentication errors expose only the error code (for example
  `invalid_client`), never the message, token or secret.

Reusable by future Portal features: `criarTransporteGraph(env)` returns
`{ enviar({ para, assunto, texto }) }` and knows nothing about the pipeline.

**Test e-mail** (no database, no pipeline, no deduplication state):

```powershell
npm run email-teste             # dry run: checks the configuration, prints the message, sends nothing
npm run email-teste -- --enviar # sends ONE test e-mail through NOTIFICACAO_TRANSPORTE
```

With `NOTIFICACAO_TRANSPORTE=graph` the second form sends a real e-mail to
`NOTIFICACAO_PARA`; with `mock` it only writes a file and says so.

**Credential renewal.** The client secret was created on 2026-12-01 with a
180-day lifetime (expires about 2027-05-30; a reminder is set for 2027-05-01).
To renew without downtime:

1. In Entra, add a **new** client secret to the same application (do not
   delete the old one yet) and copy its **value**.
2. Set the Windows environment variable `PORTAL_BENVISI_CLIENT_SECRET` to the
   new value on the server (machine or the service account that runs the
   pipeline), then start a new terminal or restart the scheduled task so it is
   picked up.
3. Run `npm run email-teste -- --enviar` and confirm the e-mail arrives.
4. Delete the old secret in Entra.

If the secret expires before it is replaced, e-mails fail with
`invalid_client` (logged and shown in the summary); the pipeline keeps working.
Restricted credential storage on the server and the external heartbeat are
part of the Windows server configuration milestone.

**Not covered: runs that never happen.** A server that is off, asleep, has
lost its network or whose scheduled task is broken cannot report its own
failure. Detecting a missed run needs an outside watcher, for example:

- a heartbeat ping at the end of every run to a dead-man's-switch service
  (Healthchecks.io, Better Stack, Cronitor) that e-mails when a ping is late;
- or a check in Supabase on the latest `pipeline` run time.

This is not implemented yet.

## Overnight orchestration (`npm run noturno`)

Runs the pipeline unattended in two processing windows, **server local time (Manaus)**: **23:30–01:45** and
**02:05–08:30**. The gap protects the 02:00 production backup. One invocation handles the window the clock is in:
sequential `pipeline --persist` batches until the window closes, the work runs out, the AI budget is spent and
the publication backlog is drained, or something systemic fails. It never runs outside a window (no catch-up).

```powershell
npm run noturno                      # read-only preview: window, deadlines, task preconditions, first batch size
npm run noturno -- --persist         # run the current window (scheduled tasks call run-noturno.ps1 -Persist)
npm run noturno -- --agora=2026-12-05T02:05:00-04:00   # preview as if it were that instant (never with --persist)
```

### What the existing timeouts really bound (and what was added)

`pipeline --max-minutos` is **not** a bound on the whole pipeline: it is lote's `--max-minutos`, the approval loop's
deadline and the publication's `PUBLICAR_MAX_RUNTIME_MIN`. `lote` checks it only **between blocks**; one block can
legitimately run long (acquisition up to 25 min per attempt with up to two backed-off retries, then scoring up to
25 min). Publication closes the browser at its limit, which fails the item in flight. Nothing stopped a block that
began just before the end of a window, so the worker now has one **absolute admission deadline** that every stage
inherits (`WORKER_DEADLINE_EPOCH_MS`, epoch ms; an invalid value fails closed):

| Stage                   | After the deadline                                                                    |
| ----------------------- | ------------------------------------------------------------------------------------- |
| `lote`                  | starts no round or block (`tempo_limite`)                                             |
| `acquire`               | starts no combination (nothing at all if already past; no audit row, no browser)      |
| `score`                 | starts no candidate (no database attempt consumed, no paid call); exit 0              |
| `publish`               | starts no publication (`tempo_limite`); nothing at all if already past                |
| approval (database RPC) | unchanged: runs until the batch time limit, because it is cheap and feeds publication |

Work already admitted finishes. The orchestrator sets `A = window end − 5 min` as that deadline, so scoring,
acquisition and publication all stop admitting new work at 01:40 / 08:25, and a batch is only started when at
least 6 minutes remain before `A`. Each batch also gets `--max-minutos` up to the window end.

### Per-window behaviour

- **Preconditions (fail closed), re-checked before every batch**, through the Task Scheduler (read-only):
  - both windows: `\Portal Benvisi - Sincronização de Estoque` must have run since the last 22:55, be `Ready` and
    have `LastTaskResult` 0;
  - window 2 also: `\Portal Benvisi - Production Backup` must have run since today's 02:00, not be running, and
    have `LastTaskResult` 0.
    Running, late, failed (the scheduler may still retry) or unreadable states are waited out and re-checked every
    minute until no batch could still start; then the window ends as a failure
    (`precondicao_atrasada` / `precondicao_falhou` / `precondicao_indeterminada`). Timestamps tolerate 2 minutes of skew.
- **Batch size:** `min(25, 0.8 × time left to A ÷ seconds per candidate)`, starting at 120 s per candidate and
  refined from observed batches. `--max-chamadas` equals the batch target. Publication stays at **20 per
  invocation**; more batches are run instead.
- **Stop rules** (from the structured pipeline summary, not exit codes):

| Pipeline outcome                                 | Orchestrator                                                                                                                                                                                      |
| ------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `falha_sistemica`, `falha_configuracao`, `erro`  | stop, window = failure (credits, site, budget ledger, publication run); after a **storefront** failure with approved images waiting (queue may not be empty) it first **drains** them (see below) |
| `sucesso_sem_trabalho` or nothing left to select | stop, window = success (`sem_trabalho`), no polling loop                                                                                                                                          |
| `orcamento_ia_esgotado`                          | scoring is over; keep running batches **only while the publication queue is full (20)**, then stop, success (`orcamento_esgotado`)                                                                |
| `bloqueado` (another worker run holds a lock)    | wait 2 min and retry, up to 5 times, then failure                                                                                                                                                 |
| two batches with no progress                     | stop, `atencao` (`sem_progresso`)                                                                                                                                                                 |
| window time left < 6 min before `A`              | stop, success (`janela_encerrada`)                                                                                                                                                                |

The approval cap (500/day) and the AI budget ledger are enforced exactly as before (database RPC and
`orcamento-ia.mjs`); this orchestrator adds no limit of its own beyond the batch size.

- **Overlap:** a second orchestrator (lock file `%LOCALAPPDATA%\PortalBenvisi\state\noturno.lock`) is ignored with
  exit 0. The pipeline keeps its own worker locks, leases and notification deduplication.

### Hung-process recovery (never routine)

Normal operation never terminates anything. A batch still running at **window end + 10 min** (01:55 / 08:40; the
backup starts at 02:00) is treated as hung: its process tree is terminated (`taskkill /T /F`), the window ends as
`pipeline_encerrado_a_forca` (exit 1) and the log says so. Consequences are the ones already handled: the dead
worker's lock is recovered by the next run, scoring leases expire, the AI budget keeps the full reservation of any
unreconciled request, and publication items are idempotent. The Task Scheduler execution limits (148 min for window 1, 400 min for window 2, i.e. the window plus a short margin) are only a
backstop beyond that. Residual: the admission reserve (5 min) covers a normal unit of work (one acquisition,
one scored candidate, one publication of at most 180 s); an unusually slow unit that does not finish in 15 min after
`A` is cut by this watchdog.

### Output (UTF-8)

In `%LOCALAPPDATA%\PortalBenvisi\logs`: `noturno-<window>.log` (orchestrator and pipeline output),
`noturno-<window>.json` (summary, rewritten after every batch: window and deadlines, preconditions and waiting time,
per-batch arguments/outcome/counters/decision, totals, AI budget state, `motivoFim`, `precisaAtencao`),
`noturno-estado.json` (latest state, with `ultimaConcluida`, `proximaJanela` and `atualizadoEm`, atomically
replaced) and `noturno-wrapper.log` (launcher problems). `<window>` is `YYYY-MM-DD-j1|j2` (the date the window
started). An external missed-run watchdog only needs `noturno-estado.json`: `atualizadoEm` and
`ultimaConcluida.janela` older than the last scheduled window means a window did not run. Exit code 0 = nothing to
fix (ignored triggers included), 1 = needs attention, 3 = invalid arguments or launcher problem. The orchestrator
sends no e-mail itself; the pipeline's own exception e-mails (deduplicated) are unchanged.

### External watchdog (optional): Healthchecks.io

A dead-man's switch that works even when APLSERVER is down. Entirely optional: with no ping URL configured
nothing is sent. It complements the pipeline's Graph e-mails (unchanged).

**What is sent** (only by the two scheduled tasks, which pass `-Monitor`; `-Monitor` requires `-Persist` and
`-Janela`). A preview, a test, a manual run without `-Monitor`, an ignored trigger (outside a window, or another
orchestrator already running) and a trigger whose label does not match the window the clock is in never ping:

| Moment                                                                                        | Signal                                     |
| --------------------------------------------------------------------------------------------- | ------------------------------------------ |
| admitted window begins                                                                        | `/start` (fire-and-forget)                 |
| normal terminal outcome: window concluded, no work, budget exhausted and queue drained        | success ping                               |
| blocked preconditions, systemic failure, no progress, hung batch terminated, unexpected error | `/fail`                                    |
| Ctrl+C / SIGTERM / SIGBREAK while running                                                     | `/fail` ("interrompida")                   |
| killed hard, never started, or never finished                                                 | nothing: Healthchecks reports it by itself |

The signal comes from the structured window summary (`resultado` / `motivoFim`), not from the exit code. The POST
body is a concise sanitized pt-BR note (window, outcome, batches and totals, failed preconditions), at most 1500
characters. Each ping carries the run id as `?rid=`. Network timeout 10 s, up to 3 attempts, about 34 s at most; a
monitoring failure is logged with a fixed phrase and never interrupts the window, delays it or changes its
result. The ping URL is a bearer token: it is never logged, never written to a summary and only sent to its own
https host.

**Setup (nothing secret goes through chat or Git)**

1. In Healthchecks create two checks, one per window:
   - Window 1: name `Imagens noturno - janela 1`, schedule **cron** `30 23 * * *`, time zone **America/Manaus**,
     grace period **155 minutes** (window 135 min + 20).
   - Window 2: name `Imagens noturno - janela 2`, cron `5 2 * * *`, time zone **America/Manaus**, grace period
     **405 minutes** (window 385 min + 20).
   - Notifications: your e-mail only. Alerts fire on a state change, so one e-mail per incident; enable daily
     reminders for a check that stays down and turn off "up" (recovery) notices where the account offers those
     options. A started run that never finishes goes down at the end of its grace period.
2. On APLSERVER, in an interactive PowerShell of the same Windows user: `.\Set-ProdutoImagensPingUrls.ps1`
   (masked prompts for the two ping URLs, stored as DPAPI secrets `HEALTHCHECKS_PING_URL_JANELA_1/_2`; the old file
   is kept as `.bak-<timestamp>`; nothing is displayed). `-Remove` turns monitoring off.
3. Re-register the tasks so they pass `-Monitor`: `.\Register-NoturnoTasks.ps1` (preview shows "replace"), then
   `-Apply`.
4. Verify without waiting for the night: the next window's log shows `monitoramento: ping start enviado`, and the
   check turns green at the end. A missing or invalid URL is reported as `URL de ping desta janela ausente ou
inválida` (the value is never printed).

### Installation on APLSERVER (PowerShell 5.1, account BENVISI\joshua)

Nothing below touches existing scheduled tasks, the encrypted configuration's secrets, or the AI budget ledger.

1. Install the new worker ZIP with `Prepare-ProdutoImagensWorker` (creates a new `snapshot-...` folder).
2. Point the configuration at it (preview first; keeps secrets/settings, backs the file up):
   `.\Set-ProdutoImagensWorkerDirectory.ps1 -WorkerDirectory <new snapshot>\scripts\sync-produto-imagens` then add `-Apply`.
3. Preview: `.\run-noturno.ps1` (read-only; shows the window, deadlines and the real inventory/backup task states).
4. Optional: `npm run orcamento` and `npm run pipeline` (read-only) to confirm the budget and queue.
5. Register the tasks: `.\Register-NoturnoTasks.ps1` (preview), then `-Apply`. Creates
   `\Portal Benvisi - Imagens Noturno Janela 1` (daily 23:30) and `... Janela 2` (daily 02:05) as the interactive
   user, `MultipleInstances = IgnoreNew`, `StartWhenAvailable` off. Re-run with `-Apply` after each snapshot
   upgrade (it updates the script path); `-Remove -Apply` deletes only these two tasks.
6. Rollback: `Register-NoturnoTasks.ps1 -Remove -Apply`; the previous configuration is kept as
   `produto-imagens-worker.xml.bak-<timestamp>`.

**Reboot and logoff:** the tasks use the interactive token (headed Chromium). They run with the RDP session
disconnected, but **not** after a reboot or a logoff until the account is logged on to the desktop again; a window
missed that way is skipped, not caught up. After any reboot, sign in over RDP and disconnect (do not log off).

### Production state and runbook notes (2026-12-04)

- **Worker:** APLSERVER runs `snapshot-16CCAC4672D8-575576b7` (commit `36e0f74`, ZIP SHA256 `16CCAC46…B97A6`); account `BENVISI\joshua`, interactive logon (headed Chromium; RDP may stay disconnected, but a reboot or logoff stops the tasks until the session is restored).
- **Tasks (registered and verified, with `-Monitor`):** `\Portal Benvisi - Imagens Noturno Janela 1` (daily 23:30, window 23:30–01:45, execution limit **148 min**) and `... Janela 2` (daily 02:05, window 02:05–08:30, limit **400 min**). Existing tasks (stock sync, production backup, sales metrics) are untouched; window 2 requires today's backup to have completed.
- **Configuration:** DPAPI file `%LOCALAPPDATA%\PortalBenvisi\secure\produto-imagens-worker.xml` verified with **5 secrets and 10 settings** (includes the two Healthchecks ping URLs).
- **Healthchecks.io:** one check per window (America/Manaus; cron `30 23 * * *` / `5 2 * * *`; grace 155 / 405 min). Live connectivity, a controlled failure e-mail and the recovery e-mail were tested; both checks are green.
- **Spending limits:** Anthropic workspace limit **US$125** (notification at US$15), organization limit **US$500**. Worker ledger limits **US$50/day, US$100/month, 500 evaluation attempts/day** (`AI_BUDGET_*`; the worker limit is the first line, the provider limits are the backstop). Automatic approval enabled for all eight categories, cap 500/day; publication stays at 20 per invocation (batches repeat).
- **Pending validation:** the first real scheduled overnight execution (night of 2026-12-04 → 2026-12-05). Check `noturno-estado.json`, the window summaries and both Healthchecks.

**Entering the Healthchecks ping URLs over RDP.** `Read-Host -AsSecureString` (used by
`Set-ProdutoImagensPingUrls.ps1`) did not accept pasted text reliably through the RDP clipboard. The workaround used in
Production, which does not change the installed worker, builds the secret from the clipboard and clears it:

```powershell
$url = (Get-Clipboard -Raw).Trim()
if ($url -notmatch '^https://\S+$' -or $url -match '[?#@]') { throw 'not a plain https ping URL' }
$secure = ConvertTo-SecureString $url -AsPlainText -Force
Set-Clipboard -Value ' '          # clear the clipboard at once
Remove-Variable url
# then store $secure as HEALTHCHECKS_PING_URL_JANELA_1 (or _2) in the DPAPI configuration:
# Import-Clixml the file, set $cfg.Secrets[...] = $secure, copy the file to .bak-<timestamp> first,
# Export-Clixml -Depth 5 to a .new file, re-import to verify, then replace the original.
```

Never echo the URL or the variable, and never paste it into chat, tickets or Git. Verify with the launcher preview or the
next window's log line `monitoramento: ping start enviado`; the value itself is never printed.
