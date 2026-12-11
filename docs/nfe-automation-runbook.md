# NF-e entry automation — runbook (Trello #49)

**Status:** v5.0 (EAN/Linx resolution, 3- and 4-character colors). Source, tests and detailed notes:
[`scripts/nfe-automation/`](../scripts/nfe-automation/README.md). Deployment record: section 8.

## 1. Purpose
Hourly local job on the store PC. Devanlay NF-e XMLs dropped in OneDrive `Incoming` become
`Devanlay_NF_<n>.xlsx`, `Tabela_NF_<n>.html`, `NF_<n>_para_importar.txt` (+ XML/PDF) in OneDrive `Output`,
which downstream Power Automate flows pick up. Power Automate is **not** part of this change.

## 2. Architecture
```
Task Scheduler (hourly, :00, user joshua, interactive, highest)
  └─ C:\Benvisi_Automation\executar_automacao.bat
       1. node nfe-exporter\export-linx-snapshot.mjs   → refreshes the Linx EAN snapshot (read-only SQL)
       2. python_engine\python.exe process_nf.py        → resolves, publishes or defers/quarantines
```
* Reference, color (3 **or** 4 chars) and size come from Linx `dbo.PRODUTOS_BARRA` by EAN (`PRODUTO`,
  `COR_PRODUTO`, `GRADE` = size label), not from fixed `cProd` offsets (kept as diagnostic only).
* The exporter queries only the EANs of pending XMLs (Incoming + Input), never the whole table; it is independent of
  the inventory sync. Snapshot: `C:\Benvisi_Automation\linx_snapshot\` (`linx_ean_snapshot.json`, `.last-good.json`,
  `.status.json`; atomic writes, validated, last-known-good kept).
* Output contracts (xlsx/html/txt/PDF/XML names and layout) are unchanged.

## 3. Paths and configuration
| what | where |
| --- | --- |
| script | `C:\Benvisi_Automation\process_nf.py` |
| exporter + `.env` (`LINX_SQL_*`, read-only login) | `C:\Benvisi_Automation\nfe-exporter\` |
| workspace / quarantine / deferral state | `C:\Benvisi_Automation\Input` / `Input\_erros` / `Input\_estado\adiadas.json` |
| logs | `Logs\automation_log.txt`, `Logs\snapshot_refresh.log`, `debug_log.txt` |
| tunables (env, defaults) | `NFE_POSITIVE_MAX_H=336`, `NFE_NEGATIVE_MAX_H=3`, `NFE_DEFER_MAX_H=24`, `NFE_LEGACY_SUPPLIER_CNPJS=47184601000165` (Olver), `NFE_CPROD_UNRELATED=warn` |

## 4. Retry / quarantine behavior (per invoice, all-or-nothing)
* All lines resolved → outputs published (staged, rolled back on failure).
* EAN **not yet in Linx** → deferred, retried every cycle (fresh Linx answer each time) up to 24 h after the first
  deferral, then quarantined.
* SEM GTIN, conflicting/inactive EAN, empty size label, cEAN≠cEANTrib → quarantined at once with a
  `.diagnostico.txt` in `Input\_erros`.
* Snapshot missing/stale → deferred, never quarantined; the log escalates after 24 h.
* Non-merchandise suppliers by CNPJ (Olver) → legacy v4.9 processing, no Linx.
* To retry a quarantined invoice: fix Linx, wait for a refresh, move the XML (+PDF) back to `Input`.

## 5. Rollback
Restore `process_nf.py` and `executar_automacao.bat` from `C:\Benvisi_Automation\backup_v4.9_<date>\`. Leave
`linx_snapshot`, `nfe-exporter` and `Input\_estado` (inert for v4.9). Deferred XMLs are plain files in `Input` that v4.9
processes on its next run; quarantined ones move back from `_erros`.

## 6. Pending manual verification
**The first real invoice with a 4-character color (DCFH, DB4Z, DCDL, …) must be reviewed by a person** — compare the
`.xlsx` COR column with the NF and the log line `cProd: MATCH=…`. Until then 4-character support is validated only
with synthetic XMLs built from genuine Linx rows.

## 7. Cloud migration notes (future card)
Parsing, EAN resolution (`resolve_invoice`) and output generation (`build_outputs`) are independent of Windows and
paths; snapshot loading is one function. Still local: deferral state, quarantine folder, file-move publishing, logs.

## 8. Deployment record
_Filled in after the production deployment._
