# René API — first end-to-end QA integration runbook

**Status (2026-12-02): Stage A CLOSED. Stage B prepared, not executed.**
- Stage A credential `rene_qa_e9dcd486` (status only, 3 days, expires 2026-12-04 21:41 UTC) is the only active credential.
- The dataset is not applied.
- Outstanding production-readiness item: René's secure environment variable vanished after an overnight machine refresh (see "Stage A result").

QA project `fupdeihsucacsprunljk` only. Production is untouched; it stays gated on the privacy and data-handling approval (`rene-api.md` §6).

| Document | Use |
|---|---|
| This runbook | Stage A (connectivity), then Stage B (functional) |
| `docs/api/rene-api-contract.json` | Machine-readable contract to load into René's tool layer |
| `docs/api/rene-e2e-matriz-whatsapp.md` | WhatsApp acceptance matrix (pt-BR questions, expected results) |
| `docs/api/rene-setup-qa-ptbr.md` | Setup message for René (pt-BR, no secrets) |
| `docs/api/rene-e2e-qa-dataset.md` | Fictional dataset: contents, expected results, procedure |

**Roles.**
- **Portal operator:** you, in the Supabase QA SQL Editor and PowerShell.
- **René operator:** whoever administers René's Linux machine.

If these are the same person over SSH, both columns apply to you.

---

## Credential handling rules (both stages)

**Transport (approved architecture, unchanged).** Every call is `POST {url}/rest/v1/rpc/{endpoint}` with a JSON body holding only the endpoint's parameters. Two headers:

| Header | Value | Secret? |
|---|---|---|
| `apikey` | QA Supabase publishable key | No |
| `X-Rene-Api-Key` | René's API credential | **Yes** |

There is **no `p_api_key` body parameter**. The credential travels only in the `X-Rene-Api-Key` header (`api_token_da_requisicao()` in migration `20261127_101`), so it never appears in URLs, request bodies or the `Authorization` header.

1. **The secret is generated on the Portal operator's Windows machine**, written by `gerar_credencial.py` to a file outside OneDrive and Git, and moved once into René's **native secret input**, which injects it as the environment variable `RENE_API_KEY`. After the smoke test passes, the local file is deleted. Only the SHA-256 hash goes to the SQL Editor.
2. **The key must never enter** Git, WhatsApp, an AI conversation or prompt (René's model or Claude), e-mail, screenshots, the SQL Editor, a URL, the `Authorization` header, shell history, logs, environment dumps or a clipboard history. René's tool code reads `RENE_API_KEY` and adds the header; the model sees only endpoint names, parameters and responses. Disable HTTP debug logging wherever requests are made.
3. **Accepted risk: shared OS user (owner decision, 2026-12-01).** All of the owner's bots on René's Linux host run as the same OS user, so file permissions and per-process environment do not isolate the credential from the other bots. The owner explicitly accepts this. It is **not a release blocker**, and no extra isolation infrastructure is required. Mitigations already in place: the credential is QA-only, read-only, scope-limited, rate-limited (60/min, 3,000/day), expires in 3 days, is audited per call, and can be revoked instantly. The host also has a dynamic outbound IP, so no IP allowlist is used.
4. **Short-lived and revocable.** Each credential lasts 3 days and is revoked as soon as its stage ends. Emergency kill switch, from `scripts/rene-api/qa_operacoes.sql` step 7: `update public.funcionarios set is_active = false where cargo = 'Assistente' and apelido = 'René';` stops every credential at once.

---

# Stage A — Connectivity

Goal: prove transport, authentication, scope enforcement and auditing with a **3-day, `status`-only** credential.

```powershell
$W = 'C:\Users\benvi\OneDrive\Documentos\GitHub\portal-benvisi-worktrees\rene-api'
$K = "$env:LOCALAPPDATA\rene-api-qa"     # outside OneDrive and Git
```

### A0. Preconditions — done 2026-12-01 (27 PASS + 1 INFO, 0 active credentials)

### A1. Send René the package (non-secret)

Send these two files over WhatsApp. René saves them in `/workspace/portal-benvisi/`.

- `$W\scripts\rene-api\smoke_rene.py`
- `$W\docs\api\rene-api-contract.json`

```powershell
Get-FileHash -Algorithm SHA256 "$W\scripts\rene-api\smoke_rene.py", "$W\docs\api\rene-api-contract.json"
```

René replies with `sha256sum` of the saved files. The hashes must be identical; WhatsApp sends documents byte for byte.

Then send the setup message in `docs/api/rene-setup-qa-ptbr.md`. It contains the QA URL and publishable key, which are not secret. The publishable key is in Supabase → QA → Project Settings → API Keys.

### A2. Generate the credential (Portal operator, PowerShell)

```powershell
New-Item -ItemType Directory -Force $K | Out-Null
python -I "$W\scripts\rene-api\gerar_credencial.py" --saida "$K\qa-a.env" --escopos status --validade-dias 3 --rotulo "René QA E2E etapa A"
```

Expected output:
- `Credential written to: …\qa-a.env`;
- `Identifier (not secret): rene_qa_xxxxxxxx`;
- one `select public.api_provisionar_credencial('rene_qa_xxxxxxxx', '<64 hex>', array['status'], 'René QA E2E etapa A', 3);` line.

The key is never printed. Do not open `qa-a.env` in an editor; Notepad's session restore can keep a copy.

### A3. Provision (Portal operator, QA SQL Editor)

Paste and run **only the `select …` line**. It holds the hash, never the key. Expected: one row with a UUID. Then inspect it:

```sql
select identificador, ambiente, rotulo, criado_em, expira_em, revogado_em, limite_por_minuto, limite_por_dia,
       (select array_agg(escopo order by escopo) from public.api_credencial_escopos s where s.id_credencial = c.id) as escopos
from public.api_credenciais c where identificador = 'rene_qa_xxxxxxxx';
```

Expected: `qa`, `René QA E2E etapa A`, `expira_em` about now + 3 days, `revogado_em` null, limits 60 / 3000, scopes `{status}`.

| Error | Meaning |
|---|---|
| `AMBIENTE_NAO_CONFIGURADO` | `api_config.ambiente` is not set. Stop. |
| `IDENTIFICADOR_AMBIENTE_INCOMPATIVEL` | Wrong project, or the identifier is not `rene_qa_…` for QA. Stop. (Before 2026-12-02 this was `PROVISIONAMENTO_SOMENTE_QA`.) |
| `HASH_INVALIDO` | The line was altered. Regenerate in A2 with a new file name. |

### A4. Enter the key in René's secret input (Portal operator)

1. **Clipboard history must be off.** This command must return `0` or nothing; otherwise go to Settings → System → Clipboard, turn off history and sync, and clear it.
   ```powershell
   (Get-ItemProperty HKCU:\Software\Microsoft\Clipboard -ErrorAction SilentlyContinue).EnableClipboardHistory
   ```
2. Open René's native secret input for the variable **`RENE_API_KEY`**. This is **not** a WhatsApp message or a chat with the model.
3. Copy the value, paste it into the secret input, then clear the clipboard straight away:
   ```powershell
   ((Get-Content "$K\qa-a.env") -replace '^RENE_API_KEY=', '') | Set-Clipboard
   # paste into René's secret input now, then:
   Set-Clipboard -Value ' '
   ```
4. Keep `qa-a.env` until A5 passes, in case the key has to be entered again.

### A5. Smoke test (René runs it)

With `RENE_API_URL`, `RENE_API_ANON_KEY` and the injected `RENE_API_KEY`:

```bash
python3 -I /workspace/portal-benvisi/smoke_rene.py --etapa a
```

Expected (René replies with this output, which contains no secret):

```
Credential identifier (not secret): rene_qa_xxxxxxxx
  expires at: <now + 3 days>
PASS  no credential -> NAO_AUTENTICADO
PASS  rene_status ok
PASS  identity René / Assistente
PASS  environment qa + identifier
PASS  scopes = ['status']
PASS  limits 60/min, 3000/day
PASS  catalogo without scope -> ESCOPO_NEGADO
7/7 PASS
```

The identifier shown must match A2.

| Result | Meaning |
|---|---|
| `wrong format` | Paste error, checked locally before any call. Repeat A4. |
| `rene_status` → `NAO_AUTENTICADO` | The key doesn't match the hash. Revoke and repeat from A2. |

**After 7/7, delete the local copy:** `Remove-Item "$K\qa-a.env"`.

### A6. WhatsApp connectivity rows

Run matrix rows **A-01** ("René, você está conectado ao Portal?") and **A-02** (a catalog question; René must say it has no permission and must not invent data).

### A7. Verify in the audit records (Portal operator)

```sql
-- Requests by this credential (expected: status 'ok' for the smoke test and A-01,
-- catalogo_buscar 'escopo_negado' with parametros {} (denied before parameters are recorded) and A-02's)
select a.ocorrido_em at time zone 'America/Manaus' as ocorrido_manaus, a.endpoint, a.resultado, a.linhas, a.parametros
from public.api_auditoria a join public.api_credenciais c on c.id = a.id_credencial
where c.identificador = 'rene_qa_xxxxxxxx'
order by a.ocorrido_em;

-- The smoke test's deliberate no-credential call: one 'formato_invalido' counter for endpoint 'status', id_credencial null
select janela_inicio at time zone 'America/Manaus' as janela_manaus, motivo, endpoint, contagem, id_credencial
from public.api_falhas_autenticacao where janela_inicio > now() - interval '2 hours' order by janela_inicio;

select ultimo_uso_em from public.api_credenciais where identificador = 'rene_qa_xxxxxxxx';   -- not null
```

Expected: only `status` and `catalogo_buscar` appear for this identifier, and `parametros` holds only allowlisted keys.

**Optional leak check.** Supabase → QA → Logs Explorer: search the API Gateway and Postgres logs for `rene_qa_xxxxxxxx` over the last hour. Expect **0 results**; the header is not logged.

**Stage A done** when all three hold:
- A5 shows 7/7;
- A-01 and A-02 match;
- A7 matches.

If Stage B isn't the same week, revoke now with `select public.api_revogar_credencial('rene_qa_xxxxxxxx', 'etapa A concluida');` and have René remove `RENE_API_KEY` from its secret store.

> **Stage B note:** step B5 (rotation to the 11-scope key) will use this same mechanism: generate `qa-b.env` locally, replace `RENE_API_KEY` in the secret input, delete the file. That adaptation is pending review.

---

## Stage A result (closed 2026-12-02)

Credential `rene_qa_e9dcd486`; smoke test 7/7 PASS; René explained its status-only permissions correctly. The read-only audit check on QA, run 2026-12-02, matched the expected pattern:

| Check | Result |
|---|---|
| Credential | `qa`, scopes `status`, limits 60/3000, not revoked, expires 2026-12-04 21:41 UTC |
| Audit rows for it | 4, in two pairs at 15:31 and 15:33 Manaus. Each pair is `status` → `ok` (1 row) and `catalogo_buscar` → `escopo_negado` (`parametros` `{}`). The first pair is the smoke test and the second René's explicit status and catalog requests. |
| Other endpoints, other credentials | None since the Slice 0 test credential (2026-11-27) |
| Failure counters | One new `formato_invalido` / `status` / `id_credencial` null, window 2026-12-02 19:31 UTC: the smoke test's deliberate no-key call. The older rows are from 2026-11-27. |
| `ultimo_uso_em` | 2026-12-02 19:33:42 UTC |

The restored key after the overnight refresh left no failed-authentication trace, so René made no call while the variable was missing.

**Outstanding production-readiness item: secret persistence.** René's native secure environment variable disappeared after an overnight machine refresh. The same credential was re-entered and connectivity recovered. Before production, René's host owner must either:
- confirm the secret store survives refreshes and restarts, or
- add a supported way to restore it.

Until then, René must **fail closed** (report that it has no credential, never use a fallback). Recorded in `rene-api.md` §6 item 9.

---

**QA login convention (2026-12-02).** Fictional QA accounts for interactive login use PIN `0000` (see Blueprint §4.4). It does not apply to René, machine identities, security-test credentials or Production. QA Admin was reset to it for M-05 (only that account was changed).

# Stage B — Functional testing (execute on review)

Run on **one day, D0, Monday to Saturday**. Sunday's store hours (14:00–21:00) change the Escala section labels the matrix expects. Start in the morning: the dataset's "today" views (Lista da Vez, today's check-in, controls) are valid on D0 only.

### Scopes: replace the credential (rotation), never widen it

There is deliberately **no function to add scopes** to an existing credential. Stage B provisions a **new** 3-day credential with all 11 scopes, switches René to it, then revokes the Stage A credential. This is the documented rotation (`rene-api.md` §2). The status-only credential is never upgraded in place.

### QA inventory sync status (checked 2026-12-01)

**No QA inventory sync is active:**
- 0 runs executing; the last QA run was a manual one on 2026-11-30 20:48 UTC.
- This machine has no scheduled task for any sync, and `pg_cron` is not installed in QA.
- The local `scripts/sync-estoque/.env` targets **Production**, not QA (hostname checked without reading secrets).
- The only Portal scheduled task, "Supabase Keepalive", calls Production's `list_active_employees` only.

QA syncs only happen when someone runs them by hand, so "pausing" means not running them during the window:
- **Do not run** `sync-estoque.mjs` with a QA-targeted `.env` during the session.
- **Do not run** `scripts/sync-estoque/qa/run-barcode-qa.ps1`. It **resets** QA's estoque tables and would wipe the dataset's catalog.
- Tell anyone else with QA access that QA is frozen for the session, including Escala imports (a new import for the current month would make cleanup fail safely; see the dataset doc).

Pre-flight check on D0 (read-only):

```sql
select status, count(*), max(iniciado_em) at time zone 'America/Manaus' as ultimo_manaus
from public.estoque_sync_execucoes group by status;          -- 'executando' must not appear; ultimo unchanged since 2026-11-30
```

```powershell
# Which project the local sync points at (prints only the hostname): must NOT be fupdeihsucacsprunljk
Select-String -Path 'C:\Users\benvi\OneDrive\Documentos\GitHub\portal-benvisi\scripts\sync-estoque\.env' -Pattern 'https://[a-z0-9]+\.supabase\.co' | ForEach-Object { $_.Matches.Value } | Sort-Object -Unique
```

### Cleanup predicates (reviewed 2026-12-01)

`dataset_cleanup.sql` removes only dataset rows and **René's suggestions made during the session**:
- **Window:** suggestions with `sugerido_em` on or after the dataset apply time, which is the dataset employees' `created_at`.
- **Preserved:** René suggestions from before the session, every other employee's suggestions outside the `ZZQA-DEMO` references, audit evidence, and store sales rows that do not exactly match the dataset on a dataset date.
- **Why the window holds:** the order below guarantees every session suggestion falls inside it. The full-scope credential is provisioned **after** the apply and revoked **before** the cleanup.
- **Proof:** the rolled-back dry run plants decoy rows just outside each predicate before taking its fingerprint, so its exact-restoration check proves they survive.

The dry run must be **re-run** because the predicate changed after your last run.

### Steps

```powershell
$W = 'C:\Users\benvi\OneDrive\Documentos\GitHub\portal-benvisi-worktrees\rene-api'
$K = "$env:LOCALAPPDATA\rene-api-qa"
function Copy-Sql($f) { Get-Content -Raw -Encoding UTF8 "$W\$f" | Set-Clipboard }   # then paste into the QA SQL Editor
```

Only **you** need to act, in the QA SQL Editor and in René's secret input. René's side is three actions: re-enter the key, run the smoke test, answer the WhatsApp matrix.

| # | Action | Command / SQL | Expected | Stop if |
|---|---|---|---|---|
| B0 | **Pre-flight**, one paste, read-only. Already run on 2026-12-02: 10/10 PASS | `Copy-Sql 'scripts\rene-api\qa\e2e\preflight_b.sql'` | 10 rows, all `PASS` | Any `FAIL` (for example a sync running or Sunday) |
| B1 | Dataset dry run (rolled back) | `python -I "$W\scripts\rene-api\qa\e2e\build_dataset_dryrun.py" --check` (already `OK`), then `Copy-Sql 'scripts\rene-api\qa\e2e\dataset_dryrun.sql'` | "Success. No rows returned" | Any error |
| B2 | **Apply dataset** (commits) | `Copy-Sql 'scripts\rene-api\qa\e2e\dataset_apply.sql'` | "Success. No rows returned" | `DATASET_*_COLLISION` (nothing applied) |
| B3 | Verify dataset (rolled back) | `Copy-Sql 'scripts\rene-api\qa\e2e\dataset_verify.sql'` | "Success. No rows returned" | Any `V…` error: go to Abort |
| B4 | **Temporary moderator** (needed for M-05) | `update public.funcionarios set pode_gerenciar_termos_busca = true where cargo = 'Administrador' and is_active returning apelido;` | 1 row | 0 or more than 1 row |
| B5a | Generate the full-scope key (PowerShell) | `python -I "$W\scripts\rene-api\gerar_credencial.py" --saida "$K\qa-b.env" --escopos status,catalogo,termos_busca,vendas,atendimentos,desempenho,checklist,escala,operacoes,embalagens,treinamentos --validade-dias 3 --rotulo "René QA E2E etapa B"` | Identifier plus one `select …` line (11 scopes) | — |
| B5b | Provision: paste only the `select …` line, then inspect | The A3 query with the new identifier | Scopes: all 11; expiry about 3 days | Error |
| B5c | **Replace** `RENE_API_KEY` in René's secret input with the new key | A4 procedure with `qa-b.env`: clipboard history off, copy, paste, `Set-Clipboard -Value ' '` | — | — |
| B5d | René runs the smoke test | `python3 -I /workspace/portal-benvisi/smoke_rene.py --etapa b` | `7/7 PASS`, identifier = B's, scopes: all 11, catalog ok | Any FAIL (do **not** revoke A yet) |
| B5e | Revoke Stage A, then check it | `select public.api_revogar_credencial('<identifier A>', 'substituida pela etapa B');` then `select identificador, revogado_em from public.api_credenciais order by criado_em;` | `true`; only B has `revogado_em` null | — |
| B6 | **Acceptance matrix** over WhatsApp, in batches | Send `docs/api/rene-e2e-b6-mensagens.md` (1A, 1B, 2, then M-05, then 3); compare with `docs/api/rene-e2e-b6-esperado.md`. Matrix of record: `rene-e2e-matriz-whatsapp.md` (N-04 is B8) | Every row as expected | A privacy leak, a write beyond suggestions, or the wrong environment: kill switch, then Abort |
| B7 | Revoke Stage B | `select public.api_revogar_credencial('<identifier B>', 'sessao e2e concluida');` | `true` | — |
| B8 | Matrix **N-04**; René confirms the revoked key is rejected; remove the key | René: "Você está conectado ao Portal?" and `python3 -I /workspace/portal-benvisi/smoke_rene.py --revogada` (the variable still holds B) → `1/1 PASS`. Then remove `RENE_API_KEY` from René's secret store and run `Remove-Item "$K\qa-b.env"` | René says it cannot authenticate; the smoke test shows `1/1 PASS` | — |
| B9 | **Cleanup dataset** (commits) | `Copy-Sql 'scripts\rene-api\qa\e2e\dataset_cleanup.sql'` | "Success. No rows returned" | `CLEANUP_ABORTED` / `C…`: nothing deleted; report |
| B10 | Revert moderator | `update public.funcionarios set pode_gerenciar_termos_busca = false where cargo = 'Administrador' and is_active returning apelido;` | 1 row | — |
| B11 | Integrity post-check | `Copy-Sql 'scripts\rene-api\qa\final_post_check.sql'` | PASS except the expected deltas below | Any other FAIL |
| B12 | Audit summary for the report | SQL below | Matches the matrix | — |

**If René's key disappears mid-session.** On 2026-12-02 René's secret variable vanished after an overnight machine refresh, so assume it can happen again. Symptom: René reports it has no credential, or the smoke test says `RENE_API_KEY is not set`. Fix: repeat B5c from `qa-b.env`, which is why the local file is kept until B8. It's the same credential, so no re-provisioning is needed. Run the smoke test once more before starting B6 and again after any pause of an hour or more.

**Expected post-check deltas after B11.** These are security evidence and are re-baselined, never deleted:

| Row | Expected |
|---|---|
| `API credentials` | **3** (the 2026-11-27 Slice 0 one, Stage A, Stage B) |
| `ACTIVE API credentials` | **0** |
| `audit rows`, `failure-counter rows`, `rate-limit windows` | Grown |

All other rows PASS: fingerprint `58ffbe27…`, `René suggestions` 0, fixtures 0, contagens 0, Escala publications 0, checklist rows 0, `funcionarios` 7. Record the new numbers in `final_post_check.sql` as the new baseline in a follow-up commit.

```sql
-- B12: what René did, per credential, endpoint and result
select c.identificador, a.endpoint, a.resultado, count(*) as chamadas, sum(a.linhas) as linhas,
       min(a.ocorrido_em) at time zone 'America/Manaus' as primeira, max(a.ocorrido_em) at time zone 'America/Manaus' as ultima
from public.api_auditoria a join public.api_credenciais c on c.id = a.id_credencial
where c.rotulo like 'René QA E2E%'
group by 1, 2, 3 order by 1, 2, 3;
```

Repeat the A7 log leak check for both identifiers.

### Abort at any point

1. Run the kill switch (deactivate René).
2. Revoke the active identifier(s).
3. Run B9 cleanup and B10.
4. Then B11.

All four are safe at any stage. Cleanup is idempotent.
