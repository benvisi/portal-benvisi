# Portal Benvisi API — René

Status: **Slice 0 (foundation) — CLOSED 2026-11-30, QA only** (verification record in §8). Only `rene_status` exists. No business data is exposed and no business write is enabled.

René is an external AI management assistant running on a Linux machine outside our infrastructure. It calls Portal Benvisi through Supabase PostgREST using a dedicated machine identity and a revocable API credential.

Migrations:

- `supabase/migrations/20261127_101_add_api_maquina_foundation.sql` depends on `20261127_001_add_observador_role.sql` (Card #48, released 2026-11-30). Its base definitions (`funcionarios_cargo_check`, `list_active_employees`) were verified equal to Production on 2026-11-30.
- `supabase/migrations/20261130_201_exclude_assistente_from_escala_periodo.sql` must sort after `20261130_101` (Card #48's Escala exclusion), whose body it extends. That body was verified equal to Production on 2026-11-30.

---

## 1. Calling the API

| | |
|---|---|
| Method | `POST` only (endpoints are volatile; `GET` returns 405) |
| URL | `https://<project-ref>.supabase.co/rest/v1/rpc/<endpoint>` |
| Headers | `apikey: <publishable key>`, `Content-Type: application/json`, **`X-Rene-Api-Key: <credential>`** |
| Body | JSON object of endpoint parameters (`{}` for `rene_status`). **Never** the credential. |

The credential goes **only** in `X-Rene-Api-Key`. Endpoints have no credential parameter, so sending it in the body fails with `404 PGRST202`. Never put it in a URL or in `Authorization` (see §4).

Every response is HTTP 200 with an envelope:

```json
{ "ok": true,  "dados": { ... }, "meta": { "gerado_em": "...", "versao_api": 1 } }
{ "ok": false, "erro": "NAO_AUTENTICADO", "meta": { ... } }
```

| `erro` | Meaning |
|---|---|
| `NAO_AUTENTICADO` | Missing, malformed, unknown, expired or revoked credential; identity deactivated; or wrong environment. Deliberately undifferentiated. |
| `LIMITE_EXCEDIDO` | Rate limit reached (per minute or per Manaus day). Back off until the next window. |
| `ESCOPO_NEGADO` | Credential lacks the endpoint's scope. |
| `ENDPOINT_INDISPONIVEL` | Endpoint disabled by an administrator. |

Gateway errors (wrong publishable key, invalid `Authorization`) come back as non-200 PostgREST/gateway errors.

### Minimal Python client

```python
import os, requests

URL = os.environ["RENE_API_URL"].rstrip("/")
HEADERS = {
    "apikey": os.environ["RENE_API_ANON_KEY"],
    "Content-Type": "application/json",
    "X-Rene-Api-Key": os.environ["RENE_API_KEY"],
}

def chamar(endpoint: str, **parametros) -> dict:
    r = requests.post(f"{URL}/rest/v1/rpc/{endpoint}", json=parametros, headers=HEADERS, timeout=30)
    r.raise_for_status()
    corpo = r.json()
    if not corpo.get("ok"):
        raise RuntimeError(corpo.get("erro"))
    return corpo["dados"]

print(chamar("rene_status"))
```

Never log `HEADERS`, request objects or exceptions that include them.

### `rene_status`

Scope `status`. No parameters. Response `dados`:

```json
{
  "identidade": { "apelido": "René", "cargo": "Assistente" },
  "credencial": { "identificador": "rene_qa_1a2b3c4d", "ambiente": "qa", "expira_em": "...", "escopos": ["status"] },
  "limites": { "por_minuto": 60, "por_dia": 3000, "usados_minuto": 1, "usados_dia": 1 }
}
```

---

## 2. Identity and credentials

**Identity.** René is a `funcionarios` row with `cargo = 'Assistente'`. A real row is needed because future attributed writes (search-term suggestions) have foreign keys to `funcionarios`. Database guarantees:

- **Login:** excluded from `list_active_employees`, and from `list_observadores` by cargo.
- **Store-wide Escala:** excluded from `get_escala_periodo` (`20261130_201`). That function cross-joins every active `funcionarios` row, so without the predicate René would appear to every employee as "A confirmar". A full scan of function bodies (2026-11-30) found no other employee-facing listing of all active `funcionarios` that lacks a filter excluding René: the others require an Escala sheet name, Escala entries, assignment rows, a Linx seller code or `cargo = 'Vendedor'`.
- **PIN:** `token_pin` can never be a valid 4-digit PIN (enforced by a check constraint), so `verify_pin` cannot succeed.
- **Sessions:** a trigger on `sessoes_funcionario` blocks session issuance, so no employee session can exist even if `verify_pin` were bypassed.
- **No human attributes:** no Escala sheet name, Linx seller code, Gestão membership, moderation permissions or personal data (check constraint).
- **Cargo is immutable:** an Assistente cannot become a human cargo, and no human can become Assistente (trigger).
- **No operational participation:** a trigger on every table with a foreign key to `funcionarios` rejects any row referencing an Assistente. That covers sessions, Lista da Vez, atendimentos, checklists, Escala, Limpeza, Organização Semanal, contagens, treinamentos, vendas and every moderator/actor column. The one exception is `estoque_termos_busca.sugerido_por`, reserved for Slice 7. Re-run `supabase/tests/api_maquina_foundation.sql` whenever a table gains a foreign key to `funcionarios`.

Benjamin and Daniel (Observador) are unaffected. The migration changes no existing function except `list_active_employees`, which only adds the Assistente exclusion. This was verified by a before/after fingerprint of every function, grant, constraint, policy and trigger on QA.

**Credential format.** `rene_<env>_<8 hex id>.<43 url-safe chars>`. That is 256 bits of randomness from `secrets.token_urlsafe(32)`. The part before the dot is a non-secret identifier, safe to log and show.

**Storage.** Only `sha256(credential)` is stored, computed with the existing `hash_session_token`. The plaintext is generated on the operator's machine by `scripts/rene-api/gerar_credencial.py`, written only to a file outside any Git repository, and never printed. Provisioning SQL receives only the hash.

**Lifecycle.** All operations are owner-only functions run as `postgres`. See `scripts/rene-api/qa_operacoes.sql`.

| Operation | How |
|---|---|
| Provision | `api_provisionar_credencial(identificador, hash, escopos, rotulo, validade_dias)`. Validity is 1–90 days and at least one scope is required. **Slice 0: QA only.** |
| Rotate | Provision a new credential, switch René to it, then revoke the old one. Both work during the overlap. |
| Revoke | `api_revogar_credencial(identificador, motivo)`. Takes effect on the next request; idempotent. |
| Expire | Automatic at `expira_em`. |
| Kill switch | `update funcionarios set is_active = false where cargo = 'Assistente'` stops every credential at once. |
| Environment guard | A credential works only when its `ambiente` equals `api_config.ambiente`. Production stays `nao_configurado` after migration, so nothing authenticates there until it is deliberately configured. |

---

## 3. Authorization, rate limits, audit

- **Explicit endpoint permissions.** `api_endpoints` maps each endpoint to exactly one scope (`api_escopos`), and credentials hold scopes (`api_credencial_escopos`). Every endpoint calls `api_autorizar(<endpoint>)` first. René never calls employee RPCs and receives no employee cargo, so employee authorization is unchanged.
- **Grants.** Only `rene_*` entry points are executable, and only by `anon`. All `api_*` tables have RLS enabled, no policies, and no privileges for `anon`, `authenticated` or `service_role`. Internal helpers are `SECURITY INVOKER` with no grants. Every function pins `search_path = public, pg_temp`.
- **Rate limits.** Defaults are **60 per minute** (UTC minute) and **3,000 per day** (Manaus calendar day), configurable per credential. Limits are enforced by atomic conditional upserts. The window row lock serializes concurrent requests from one credential, so a limit cannot be overshot. A QA burst of 80 concurrent HTTP requests admitted exactly 60. Denied requests do not consume quota.
- **Audit (`api_auditoria`).** One row per authenticated request, holding credential, endpoint, result, row count and parameters. Parameters are filtered to the endpoint's `parametros_auditaveis` allowlist: scalars only, strings truncated to 100 characters, at most 1 KB. The audit never stores the credential or request/response bodies. Errors are returned as envelopes, not raised, so audit rows commit for denied requests too.
- **Bounded growth.**
  - Unauthenticated failures are not audited per request. They increment one counter per minute × reason × credential × endpoint in `api_falhas_autenticacao`.
  - Rate-limit denials produce at most one audit row per credential per minute.
  - Retention is enforced once a day by the first API call: 180 days for audit, 30 days for failure counters, 2 days for rate-limit windows. pg_cron is not installed.

---

## 4. Credential exposure: what is logged (verified on QA, 2026-11-27)

| Location | Logged? | Consequence |
|---|---|---|
| URL query string | **Yes, in full** (`edge_logs` `request.url`/`request.search`) | Never put the credential in a URL. The API has no such parameter. |
| `Authorization` header | **First 10 characters** (`request.sb.apikey.authorization.prefix`) | Not used for the credential. |
| `apikey` header | Hash + prefix only | Publishable key, not secret. |
| Custom `X-Rene-Api-Key` header | **Not logged** (probe with a fictional marker; then the real QA identifier was absent from all log sources after 80+ calls) | Chosen transport. |
| Request body | Not logged by the gateway | Still not used. |
| Postgres statements | `log_statement = ddl`; no slow-statement logging; `log_parameter_max_length_on_error = 0`; `pgaudit.log = none`; `auto_explain` threshold 10 s > anon `statement_timeout` 3 s | Normal API calls produced no Postgres log lines. **Any SQL batch containing DDL is logged in full**, which is why provisioning accepts only a hash. Never paste a plaintext credential into any SQL. |
| `pg_stat_statements` | Normalized query text only | No values. |
| Client metadata | Gateway logs record René's IP, city, ASN and user agent | Supabase log retention applies. |

These are Supabase platform settings, not migration-controlled. Re-verify on production before go-live (§6).

---

## 5. Privacy contract (all future endpoints)

Business endpoints (slices 1–7) must follow these rules. Reviewers should reject an endpoint that doesn't.

1. **Explicit response allowlists.** Each endpoint builds its response with `jsonb_build_object` from named columns. Never `to_jsonb(row)`, `select *` or pass-through of an existing RPC's full output.
2. **Employee identification by `apelido` only.** Never `nome`, `id`, email, birthday, admission date, Linx seller code or Escala sheet name.
3. **Never exposed:** legal names, personal contacts, identification documents, credentials (PINs, session tokens, hashes, API keys), payroll, medical information, sensitive absence reasons (Escala statuses are mapped to neutral categories), customer-identifying information (free-text atendimento/client details are excluded), and any Observador account information.
4. **Permitted:** management-level business data, including individual employee metrics identified by apelido and Escala including the Gestão group, as approved.
5. **Free text is untrusted data.** Employee-entered text (search terms, motives, observations) is returned only as JSON string values, length-capped, never interpolated into SQL or into instructions. René must treat it as data, never as instructions. In the audit log it appears only through the allowlist, truncated.
6. **Single business write:** Slice 7 search-term suggestions (pending moderation, duplicate prevention, 20 successful submissions per Manaus day, configurable). Every other write is prohibited by design, and the database triggers enforce it.
7. **Minimum necessary periods.** Endpoints take bounded date ranges, and each slice defines its maximum range.

**René-side obligations** (operator of the external machine):

- Store the credential only as an environment variable or secret file readable by René's service user.
- Never log request headers.
- Use HTTPS only.
- Don't persist raw API responses beyond what the task needs.
- Report suspected compromise immediately, so the credential can be revoked or the kill switch used.

---

## 6. Production prerequisites (not met in Slice 0)

Production provisioning is blocked in the database (`PROVISIONAMENTO_SOMENTE_QA`). A later migration lifts this only after all of these:

1. **LGPD basis documented.** Legitimate-interest assessment (or other basis) for processing employee performance data with an external AI provider. Employees informed per internal policy.
2. **Data processing terms** reviewed for René's AI provider and hosting: where data is processed, retention, no training on submitted data.
3. **Retention decided** for the API audit (default 180 days) and failure counters (default 30 days). Supabase log retention acknowledged.
4. **Production logging re-verified** as in §4: the same Postgres settings, and the custom header not logged.
5. **Card #48** (Observador, `20261127_001`) released to production first. This migration depends on it.
6. **Credential custody.** A named person owns provisioning, rotation (at most 90 days) and revocation. The incident runbook is tested, including the kill switch.
7. **Business endpoints approved slice by slice** against §5, with field allowlists reviewed.
8. `api_config.ambiente` set to `'prod'` deliberately, as the last step.

---

## 7. Security limitations (accepted for Slice 0)

- **Bearer credential, no IP allowlisting.** René has no stable outbound IP, so anyone holding a valid credential can use it until it expires, is revoked or the identity is deactivated. Mitigations: short validity (max 90 days), scopes, rate limits, audit, kill switch.
- **The publishable key is public.** Anyone can reach `rene_status` and cause failure-counter writes. These are bounded rows (aggregated), but each request is still a small database write. Gateway-level abuse protection is Supabase's.
- **Per-credential serialization.** The rate-limit row lock serializes one credential's concurrent requests for the duration of each request. That's acceptable for one agent, but slow future endpoints should stay well under the 3 s anon `statement_timeout`.
- **Opportunistic retention.** If the API receives no calls at all, purges wait until the next call. Growth is bounded by the same lack of traffic.
- **Coverage of future tables.** The operational-exclusion triggers were attached to the tables that existed at migration time. A new table with a foreign key to `funcionarios` needs the trigger; the test suite (B4) detects the gap.
- **Platform logging is outside our control.** Supabase could change what its gateway logs. Re-verify periodically and before go-live.

---

## 8. Tests

- `supabase/tests/api_maquina_foundation.sql` is the database suite (rolled back; fictional data only). It covers:
  - privileges and function hardening
  - identity exclusion and employee-login rejection
  - Observador and employee behavior unchanged
  - provisioning guards
  - invalid, expired, revoked, deactivated and cross-environment credentials
  - scope enforcement and disabled endpoints
  - minute and day rate limits
  - audit allowlisting and bounded growth
  - retention
- `scripts/rene-api/teste_http_qa.py` is the end-to-end suite over HTTP against QA: concurrent burst, transport rules and gateway behavior.

### Slice 0 verification record — CLOSED 2026-11-30

All runs on QA (`fupdeihsucacsprunljk`), with fictional data only. Transactional runs were rolled back.

| Check | Date | Result |
|---|---|---|
| Database suite `api_maquina_foundation.sql`: 104 assertions, including B7 (Escala exclusion) and the minute-scoped failure-counter checks | 2026-11-30 (manual, SQL Editor) | **PASS** ("Success. No rows returned") |
| Rollback rehearsal: committed rollback plus 14 end-state checks (including the `get_escala_periodo` restore to the Production `20261130_101` body), rolled back | 2026-11-30 (manual, SQL Editor) | **PASS** |
| Post-check against the pre-run baseline | 2026-11-30 | **19/19 PASS** + 1 INFO (37 employee sessions) |
| Schema fingerprint before and after both suites (283 objects) | 2026-11-30 | Unchanged: `443eacc6099d78f9390840877946f50d` |
| Residual state after both suites | 2026-11-30 | 0 fictional rows, 0 active API credentials, catalogs unchanged |
| HTTP suite: 80 concurrent requests → exactly 60 admitted and 20 rate-limited; transport rules; gateway behavior | 2026-11-27 | **PASS** (not repeated: no authentication, rate-limit or permission code changed since) |
| Credential log exposure: identifier absent from edge, PostgREST and Postgres logs after 80+ calls | 2026-11-27 | **PASS** |
| Before/after fingerprint of existing objects at first application (only `list_active_employees` changed among existing functions) | 2026-11-27 | **PASS** |

QA state at close: `20261127_101` and `20261130_201` applied, `api_config.ambiente = 'qa'`, one credential on record (revoked), René identity present. Production has no René objects.
