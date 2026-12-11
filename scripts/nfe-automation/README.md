# NF-e automation (`process_nf.py`)

Hourly local automation that turns Devanlay NF-e XMLs dropped in OneDrive
`Incoming` into `Devanlay_NF_<n>.xlsx`, `Tabela_NF_<n>.html`,
`NF_<n>_para_importar.txt` (+ the XML/PDF) in OneDrive `Output`.
Runs on the store PC with the embedded runtime `C:\Benvisi_Automation\Python_Engine\python.exe`
via the scheduled task *"Automação NF Entrada - Ciclo Python"* → `executar_automacao.bat`.

Trello #49 (v5.0): reference / color / size are no longer cut out of `cProd` at fixed
offsets (3-character colors only). They come from **Linx** (`dbo.PRODUTOS_BARRA`) by EAN,
so 3- and 4-character colors (DCFH, DB4Z, DCDL, …) both work.

## Files

| file | purpose |
| --- | --- |
| `process_nf.py` | the production script (single file, same deployment shape as v4.9) |
| `export-linx-snapshot.mjs` | read-only, **targeted** Linx → local snapshot refresh (Node, uses the repo's `mssql`) |
| `snapshot-lib.mjs`, `test-snapshot-lib.mjs` | pure helpers + `node --test` unit tests |
| `tests/` | Python `unittest` suite (resolution, snapshot policy, isolated Incoming→Output end-to-end) |
| `fixtures/` | genuine Linx rows (`snapshot/`) used by the synthetic 4-character XMLs; **no real invoices** |
| `tools/regression_compare.py`, `tools/e2e_compare.py` | local before/after comparison against real XMLs (data never committed) |

## Resolution rules

* EANs are **strings** end to end (leading zeros kept). Key = zero-padded GTIN-14, so the
  UPC-A / EAN-13 / GTIN-14 spellings of one number match.
* `cEAN` is used; if it is not a GTIN (`SEM GTIN`) `cEANTrib` is used; if both are GTINs they
  must resolve to the same SKU.
* Output columns come from Linx: `PRODUTO` = `PRODUTOS_BARRA.PRODUTO`, `COR` = `COR_PRODUTO`
  (3 **or** 4 chars), `TAMANHO` = `PRODUTOS_BARRA.GRADE` (the size label; verified equal to
  `PRODUTOS_TAMANHOS.TAMANHO_<n>` for every checked row). All trimmed; trailing commas are
  removed from the size (the old *enfant* rule, now general). Quantities, prices, subtotals,
  RESUMO grouping, barcode txt (one cEAN per unit), file names and PDF/XML handling are unchanged.
* The old positional parser `get_product_parts` is kept **only as a diagnostic** (the log reports
  how many lines differ from it). `cProd` vs Linx is classified `MATCH` / `EAN_AS_CPROD` /
  `FORMAT_DIFF` / `UNRELATED`; `UNRELATED` (e.g. perfume invoices use supplier-own codes) is only a
  warning by default (`NFE_CPROD_UNRELATED=quarantine` makes it blocking).
* **All-or-nothing per invoice.** Any unresolved line → no outputs at all.

| situation | result |
| --- | --- |
| every line resolved | outputs published (staged `.partial` → rename; rolled back on failure) |
| **EAN absent from Linx** (new collection not registered yet) | **deferred and retried each cycle** (XML stays in `Input`, no output) for up to `NFE_DEFER_MAX_H` (24 h) after the **first** deferral; then quarantined. Each retry needs a *fresh* "not found" answer from the snapshot (see below) |
| `SEM GTIN`, several active SKUs, only-inactive EAN, empty size label, cEAN≠cEANTrib (or any of these mixed with a missing EAN) | **quarantine immediately** to `Input\_erros` + `<xml>.diagnostico.txt` (reasons, EANs, snapshot state, how to retry) |
| snapshot missing/corrupt/too old, EAN never queried, negative answer older than the limit | **deferred**, never quarantined (infrastructure problem, not a data problem); after 24 h the log escalates to `ERRO … Verifique o refresh` every cycle |
| emitter CNPJ in `NFE_LEGACY_SUPPLIER_CNPJS` (default: Olver do Brasil `47184601000165`) | **legacy v4.9 processing**: positional parser, cEAN written as-is (`SEM GTIN` lines included), no Linx lookup, no snapshot needed |

**Legacy (non-merchandise) suppliers** are identified only by emitter CNPJ (configurable, comma
separated). There is no generic fallback: a merchandise invoice that cannot be resolved is never
processed with the positional parser. Verified: the two historical Olver invoices produce
byte-for-byte the same lines and barcode files as v4.9.

**Invoices that arrive before their products exist in Linx.** The first time an invoice has
only-missing EANs, `Input\_estado\adiadas.json` records `first_deferred_at` (keyed by the XML's hash, so a
renamed or re-dropped identical file keeps its timer; retries only update `last_checked_at`). Every cycle the
exporter re-queries all pending EANs, so the snapshot's "not found" answer is at most one refresh old; the
script only acts on a negative answer ≤ `NFE_NEGATIVE_MAX_H` old. After `NFE_DEFER_MAX_H` hours with a fresh
"still absent" answer the invoice is quarantined with a diagnostic (`[após 25h de tentativas; limite 24h]`).
When Linx registers the EAN, the next cycle publishes the invoice exactly once and removes its state entry.
If the state file is unreadable, the log says so and the timers restart (fail-safe: more waiting, never a
silent quarantine).

**First real 4-character NF-e:** deployment is validated with synthetic 4-character XMLs built from
genuine Linx rows. The first real invoice containing DCFH/DB4Z/DCDL-style colors must be reviewed by a
person (compare the `.xlsx` COR column and the log line `cProd: MATCH=…`) before trusting it unattended.

Retry of a quarantined invoice: fix Linx / confirm the EAN, wait for the next refresh, move the
XML (+PDF) from `_erros` back to `Input`.

## Snapshot

`C:\Benvisi_Automation\linx_snapshot\` (override `NFE_SNAPSHOT_DIR`):
`linx_ean_snapshot.json`, `…last-good.json`, `…status.json`.

* **Targeted, not full:** the exporter scans pending XMLs (`Incoming` + `Input`), and queries
  Linx only for those EANs (`SELECT … FROM PRODUTOS_BARRA WHERE CODIGO_BARRA IN (…)`, `VarChar`
  parameters so the index is used, 300 EANs per round trip, `readOnlyIntent`). The 1M-row table is
  never exported. It also records *negative* answers (`not_found`) with a timestamp, which is what
  lets the reader tell "not in Linx" from "not asked yet".
* **Measured** on the 44 distinct historical XMLs (1,949 EANs): SQL ≈ 0.2–0.4 s, total ≈ 0.7–1 s,
  snapshot 348 KB (≈180 B/EAN). A normal hour (tens of EANs) is a few KB and well under a second.
  Entries unused for 120 days are pruned.
* **Atomic + last-known-good:** write temp file → fsync → rename; the previous validated file is
  copied to `last-good` first; structure is validated before and after publishing. On any Linx/IO
  failure the snapshot is left untouched, `status.json` records `ok:false` + a credential-free error,
  exit code 2.
* **Freshness policy** (env-tunable): positive EAN→SKU entries are accepted up to 14 days
  (`NFE_POSITIVE_MAX_H=336`, warning after 24 h); negative answers (not found / conflict / inactive)
  only while ≤ 3 h old (`NFE_NEGATIVE_MAX_H`), because Linx may be fixed afterwards. Beyond that the
  invoice is deferred, never guessed. The log states snapshot age, source (current / last-good) and
  last refresh failure at every cycle.

## Configuration (all optional; production defaults unchanged)

`NFE_INCOMING`, `NFE_OUTPUT`, `NFE_WORKSPACE`, `NFE_LOG`, `NFE_SNAPSHOT_DIR`,
`NFE_STATE_DIR` (default `<workspace>\\_estado`), `NFE_POSITIVE_WARN_H`, `NFE_POSITIVE_MAX_H`, `NFE_NEGATIVE_MAX_H`,
`NFE_DEFER_MAX_H`, `NFE_LEGACY_SUPPLIER_CNPJS`, `NFE_CPROD_UNRELATED` (`warn` default — a `cProd` unrelated to an
EAN that resolves uniquely to an active Linx SKU only logs a warning; `quarantine` blocks).
Exporter: `--scan <dir>`, `--eans-file`, `--snapshot-dir`, `--env-file`, `--dry-run`
(`NFE_SCAN_DIRS`, `NFE_SNAPSHOT_DIR`, `NFE_ENV_FILE`, `NFE_NODE_MODULES_ROOT`). Credentials live only in
`scripts/nfe-automation/.env` (gitignored; template `.env.example`, read-only Linx login).

## Tests

```powershell
cd scripts\nfe-automation
node --test test-snapshot-lib.mjs
C:\Benvisi_Automation\Python_Engine\python.exe -B -m unittest discover -s tests -v
# local, against real XMLs (not committed):
python tools\regression_compare.py <xml_dir> <snapshot_dir>
python tools\e2e_compare.py <xml_dir> <snapshot_dir> <work_dir> <v4.9 process_nf.py>
```

## Cloud readiness (assessment — nothing cloud-specific is implemented)

* **Core is path/scheduler independent.** `parse_invoice`, `resolve_invoice`/`resolve_item` (pure functions of
  XML text + a snapshot dict + `now`) and `build_outputs` (writes the three files into any directory) know
  nothing about Windows, Task Scheduler, OneDrive or Incoming/Output. Only `main()`/`process_invoice` do
  folder orchestration, and every folder comes from `NFE_*` variables.
* **Snapshot retrieval is one function** (`load_snapshot`, JSON in → dict). The snapshot file is the whole
  interface: a cloud job could fetch the same JSON (or build it with the same exporter logic) without touching
  resolution rules. The exporter is a separate Node process with its own `.env`.
* **Remaining local assumptions** (deliberately left, to be handled by the cloud card): the deferral state is a
  local JSON file (`_estado`), quarantine is a local folder, outputs are published by file moves, and the log is
  a local file. Default paths and the `.bat` are Windows-only.

## Production deployment (NOT done yet — needs approval)

Production runs from stable folders under `C:\Benvisi_Automation` — **never** from a git checkout or worktree.

| item | production location / requirement |
| --- | --- |
| `process_nf.py` | `C:\Benvisi_Automation\process_nf.py` (single file; no new Python packages) |
| exporter | `C:\Benvisi_Automation\nfe-exporter\` = `export-linx-snapshot.mjs` + `snapshot-lib.mjs` (same folder, ES import) + `package.json` + `package-lock.json` + `node_modules` (`npm ci --omit=dev`, installs `mssql`) + `.env` |
| Node.js | ≥ 20 (store PC: v22.14.0, `C:\Program Files\nodejs\node.exe` — absolute path in the `.bat`) |
| `.env` | `LINX_SQL_*` only (template `.env.example`), read-only Linx login; ACL limited to the task user + SYSTEM + Administrators; never committed or printed |
| generated folders | `C:\Benvisi_Automation\linx_snapshot\` (exporter), `Input\_estado\` (script); OneDrive `Incoming`/`Output` unchanged |
| account | the scheduled task runs as interactive user `joshua`, who has OneDrive, Node and network access to `aplserver:1433` |

1. Copy the five exporter files (see table) from the merged `main` into `C:\Benvisi_Automation\nfe-exporter\`, run `npm ci --omit=dev` there, create `.env` (`LINX_SQL_*`) and restrict its ACL.
2. `node export-linx-snapshot.mjs --dry-run`, then a real run against a scratch `--snapshot-dir` (e.g. with `--eans-file fixtures\fixture_eans.txt`) and check `status.json` says `"ok": true`.
3. Back up `process_nf.py` → `process_nf_v4.9.py` and `executar_automacao.bat` → `executar_automacao.bat.v4.9` (in `C:\Benvisi_Automation\backup_v4.9_<date>\`). Do it between cycles (the task runs at :00) with Input/Incoming empty.
4. Copy the new `process_nf.py`.
5. Edit `executar_automacao.bat` (refresh first; a failed refresh must not stop the cycle, hence no `&&`):
   ```bat
   @echo off
   cd /d "C:\Benvisi_Automation"
   "C:\Program Files\nodejs\node.exe" "C:\Benvisi_Automation\nfe-exporter\export-linx-snapshot.mjs" >> Logs\snapshot_refresh.log 2>&1
   "C:\Benvisi_Automation\Python_Engine\python.exe" process_nf.py > debug_log.txt 2>&1
   exit
   ```
   (Optionally also run the exporter every 10–15 min in its own task so new EANs are known earlier.)
6. Smoke test in a sandbox (never through live Output) and watch the first scheduled cycles in `Logs\automation_log.txt` (`Snapshot Linx: …`, `concluída`, `ADIADA`, `ERRO`); review the first real 4-character invoice.

**Rollback:** restore `process_nf.py` and `executar_automacao.bat` from the backup folder (`process_nf_v4.9.py`, `executar_automacao.bat.v4.9`) (v4.9 is also commit `b854308` of this
branch). Leave `linx_snapshot` and `Input\_estado` in place (inert for v4.9). Deferred invoices are still plain XMLs in
`Input`, which v4.9 processes on its next run; quarantined ones: move them from `Input\_erros` back to `Input`.

## Before/after v4.9 → v5.0 (real historical XMLs, aggregated)

44 distinct invoices / 2,117 lines / 1,949 EANs. Quantities, unit prices, subtotals, totals, barcode
txt and file sets are **identical** in all 44 invoices (compared cell by cell, by
running both scripts through isolated Incoming→Output); all 44 invoices are published, the 16 Olver lines identically to v4.9.

| category | lines | note |
| --- | ---: | --- |
| unchanged | 1,960 | |
| `cProd` is the EAN itself | 55 | v4.9 produced `361707293 / 119 / 3`; now `TH2827-23 / TTV / 3` |
| other mis-splits: reference ending `-23` (`TJ4204-23…`, `AG528-23…`), bags (`NF1888PM00000`, size `0`→`00`), layette (`5W1084` + `001`), boxers | 60 | v4.9 put part of the reference into COR/TAMANHO |
| perfume invoices (supplier-own codes) | 26 | v4.9: `4501002 / '' / ''`; now `LC001A02 / 000 / ONE` |
| **SEM GTIN** (Olver, non-merchandise) | 16 (2 invoices) | unchanged: recognised legacy supplier, identical to v4.9 |

All 105 Devanlay lines that disagreed with Linx in v4.9 (55 EAN-as-`cProd` + 50 mis-splits) now resolve
to the Linx SKU; size changes in 101 of them, none elsewhere. Details per line stay local.
