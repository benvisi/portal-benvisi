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
| `SEM GTIN`, EAN absent from Linx (fresh answer), several active SKUs, only-inactive EAN, empty size label, cEAN≠cEANTrib | **quarantine** to `Input\_erros` + `<xml>.diagnostico.txt` (reasons, EANs, snapshot state, how to retry) |
| snapshot missing/corrupt/too old, EAN never queried, negative answer older than the limit | **deferred**: XML stays in `Input`, nothing is written, retried next cycle (no duplicates) |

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
`NFE_POSITIVE_WARN_H`, `NFE_POSITIVE_MAX_H`, `NFE_NEGATIVE_MAX_H`, `NFE_CPROD_UNRELATED`.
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

## Production deployment (NOT done yet — needs approval)

1. Make sure the repo checkout on the store PC has `node_modules` (`mssql`), then create
   `scripts\nfe-automation\.env` from `.env.example` and enter the read-only password by hand.
2. `mkdir C:\Benvisi_Automation\linx_snapshot`; run
   `node scripts\nfe-automation\export-linx-snapshot.mjs --dry-run`, then once without `--dry-run`.
3. Back up: copy `process_nf.py` → `process_nf_v4.9.py` and `executar_automacao.bat` → `executar_automacao.bat.v4.9`.
4. Copy the new `process_nf.py` over the production one.
5. Edit `executar_automacao.bat` (refresh first; a failed refresh must not stop the cycle, hence no `&&`):
   ```bat
   cd /d "C:\Benvisi_Automation"
   node "<repo>\scripts\nfe-automation\export-linx-snapshot.mjs" >> Logs\snapshot_refresh.log 2>&1
   "C:\Benvisi_Automation\Python_Engine\python.exe" process_nf.py > debug_log.txt 2>&1
   exit
   ```
   (Optionally also run the exporter every 10–15 min in its own task so EANs are known earlier.)
6. Watch the first cycles in `Logs\automation_log.txt` (`Snapshot Linx: …`, `concluída`, `ADIADA`, `ERRO`).

**Rollback:** restore `process_nf_v4.9.py` and the old `.bat` (v4.9 is also commit `b854308` of this
branch). The snapshot folder can stay. Invoices v5.0 quarantined/deferred are plain XMLs: move them
from `Input\_erros` back to `Input` and v4.9 reprocesses them as before.

## Before/after v4.9 → v5.0 (real historical XMLs, aggregated)

44 distinct invoices / 2,117 lines / 1,949 EANs. Quantities, unit prices, subtotals, totals, barcode
txt and file sets are **identical** in all 42 invoices that v5.0 publishes (compared cell by cell, by
running both scripts through isolated Incoming→Output).

| category | lines | note |
| --- | ---: | --- |
| unchanged | 1,960 | |
| `cProd` is the EAN itself | 55 | v4.9 produced `361707293 / 119 / 3`; now `TH2827-23 / TTV / 3` |
| other mis-splits: reference ending `-23` (`TJ4204-23…`, `AG528-23…`), bags (`NF1888PM00000`, size `0`→`00`), layette (`5W1084` + `001`), boxers | 60 | v4.9 put part of the reference into COR/TAMANHO |
| perfume invoices (supplier-own codes) | 26 | v4.9: `4501002 / '' / ''`; now `LC001A02 / 000 / ONE` |
| **SEM GTIN** (non-merchandise invoice from another supplier) | 16 (2 invoices) | now quarantined instead of producing outputs with "SEM GTIN" barcodes |

All 105 Devanlay lines that disagreed with Linx in v4.9 (55 EAN-as-`cProd` + 50 mis-splits) now resolve
to the Linx SKU; size changes in 101 of them, none elsewhere. Details per line stay local.
