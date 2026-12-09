# Portal Benvisi API — René

Status:

- **Slice 0 (foundation): CLOSED 2026-11-30, QA only.** Verification record in §8.
- **Slice 1 (catalog and inventory, read-only): CLOSED 2026-11-30, QA only.** Verification record in §8; endpoints in §1A.
- **Slices 2–6 (search-term suggestions, sales/conversion/performance, checklist, operations, packaging/training): CLOSED 2026-12-01, QA only.** Every suite and rollback rehearsal passed (§8). Endpoints are in §1B–§1F.
- **Database QA implementation phase: CLOSED 2026-12-01.** The consolidated runner passed 15/15 steps (all suites, every per-slice rollback rehearsal, and the full-chain rollback to the exact pre-René state), and the final integrity post-check passed 27/27. All business decisions are confirmed (ADR-026). Production remains untouched and gated on §6.
- **Production environment: CONFIGURADO (final Production validation 2026-12-09).** Release `20261207_101` (PR #44) is deployed. All 7 mandatory `verify.sql` checks passed, with 21 active endpoints, 21 `rene_*` functions and 11 scopes. The public Production URL is in `rene-api-contract.json` and the credential prefix is `rene_prod_` (the credential itself is never documented). Infrastructure acceptance is complete; operational acceptance remains pending René's first automated run on 2026-12-10 (06:15–06:45 Manaus). Record: `rene-producao-aceitacao.md`.
- **Inventory reconciliation endpoints (`rene_estoque_total`, `rene_estoque_excecoes`, release `20261207_101`): applied to QA and, after acceptance, to Production (2026-12-09).** Endpoints in §1G; deployment package `supabase/deploy/20261207-rene-estoque-reconciliacao/`.
- **Next phase: first end-to-end integration with René on QA.** It runs in two stages (A connectivity, B functional); runbook `docs/api/rene-e2e-integracao.md`. The machine-readable contract is `docs/api/rene-api-contract.json`, and the WhatsApp acceptance matrix is `docs/api/rene-e2e-matriz-whatsapp.md`. The fictional dataset (`docs/api/rene-e2e-qa-dataset.md`) is prepared, not applied; its dry run passed once, and must be re-run because the cleanup predicate was narrowed afterwards.

### Endpoint inventory

All endpoints are `POST /rest/v1/rpc/<name>` with the `X-Rene-Api-Key` header. One credential can hold several scopes.

| Scope | Endpoints | Writes? |
|---|---|---|
| `status` | `rene_status` | no |
| `catalogo` | `rene_catalogo_buscar`, `rene_catalogo_produto`, `rene_catalogo_codigo_barra`, `rene_estoque_total`, `rene_estoque_excecoes` | no |
| `termos_busca` | `rene_termos_busca_sugerir`, `rene_termos_busca_minhas_sugestoes` | **only** `rene_termos_busca_sugerir` (pending suggestion, moderated) |
| `vendas` | `rene_vendas_periodo`, `rene_vendas_comparativo` | no |
| `atendimentos` | `rene_atendimentos_resumo` | no |
| `desempenho` | `rene_desempenho_individual` | no |
| `checklist` | `rene_checklist_conformidade` | no |
| `escala` | `rene_escala`, `rene_presenca` | no |
| `operacoes` | `rene_lista_vez`, `rene_limpeza`, `rene_organizacao`, `rene_operacoes_controles` | no |
| `embalagens` | `rene_embalagens` | no |
| `treinamentos` | `rene_treinamentos` | no |

### Business decisions (all confirmed 2026-12-01)

| Id | Decision | Status | Implementation |
|---|---|---|---|
| D2.1 | Which references may René suggest terms for? | **Corrected and approved** | Any **known catalog reference**, even when out of stock: present in current inventory (`estoque_atual`) **or** in the Linx barcode catalog (`estoque_barcodes`). Unknown references are rejected with `PRODUTO_NAO_ENCONTRADO`. Employees keep having no such check. See §1B. |
| D3.1 | Conversion over a period | **Approved as implemented** | Approved Card #36 "today" definition applied per window; includes every employee with concluded atendimentos, not only today's active Vendedor roster |
| D5.1 | Escala `ferias`/`folga` | **Approved as implemented** | Exposed as scheduling categories; no sensitive absence reasons exist in the data. If a reason for days off is ever recorded, it must stay excluded. |
| D5.2 | Meaning of "operational controls" | **Approved as implemented** | Cross-module health overview (`rene_operacoes_controles`) |
| D6.1 | Training progress on older module versions | **Approved as implemented** | Latest attempt per module, flagged `versao_atual = false` |

### Security considerations (Slices 2–6)

- **One write path.** `rene_termos_busca_sugerir` only inserts `pendente` suggestions attributed to René, using the existing helpers. It is limited per Manaus day under an advisory lock. Every other endpoint is read-only, and the database triggers still block René from every operational table.
- **Employee RPCs were refactored.** Six employee RPCs now call shared internal `*_dados` functions: `buscar_produtos_estoque`, `get_produto_estoque_detalhe`, `get_estoque_por_codigo_barra`, `get_produto_imagens_publicadas`, `get_escala_periodo` and `get_lista_vez_estado`. Their bodies were verified identical to Production and their behaviour identical to verbatim copies. Deploying Slices 1 and 5 to Production therefore changes these employee functions; that is behaviour-neutral, but part of the release.
- **Entry points.** All `rene_*` entry points are SECURITY DEFINER with a pinned `search_path`, executable by `anon` only, and every one authorizes first and audits. Internal helpers and `*_dados` functions have no grants.
- **Request load.** Some endpoints aggregate over windows of up to 366 days. They are bounded, but each is a heavier query; the 3 s anon timeout and the rate limits cap them.

The only business write is search-term suggestions (§1B).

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

## 1A. Catalog and inventory endpoints (Slice 1)

Scope **`catalogo`**, which a credential must hold explicitly; `status` does not imply it. Migration: `20261130_301_add_rene_catalogo.sql`.

All three endpoints are read-only and audited, and count toward the rate limits. Every successful response includes inventory freshness in `meta`:

```json
"meta": { "gerado_em": "2026-11-30T14:05:12.481+00:00", "versao_api": 1, "estoque_atualizado_em": "2026-11-30T14:00:31.902+00:00" }
```

`estoque_atualizado_em` is when the **last successful** inventory sync finished; a partial sync never counts (ADR-022). It is `null` if no sync has ever succeeded.

**Same business logic as the Portal.** Search, stock, colour names, prices, barcode outcomes and image rules come from the same internal functions the employee Consulta de Estoque uses. The employee RPCs were refactored to call those functions too, with behaviour verified identical, so René and employees always see the same answers.

| Topic | Rule |
|---|---|
| Price | `preco` is the Linx R3 full/list price per product + colour, in BRL (ADR-024). No promotions or discounts. `null` when the colour has no price; never invented. |
| Colour names | `cor_nome` / `cor_familia` are the curated PT-BR names. `null` when a colour is not mapped yet; use `cor_codigo` then. |
| Stock | `quantidade` per size, for the labelled sizes of the product's grade only, exactly as the Portal stock matrix shows it. |
| Images | Only **published** (active) images. A colour lists images only when it has a primary image, as in the Portal. Paths are relative to the project URL: `GET {RENE_API_URL}{path}`, a public file that needs no headers. |
| Not exposed | Cost, sync identifiers, raw Linx colour descriptions, unpublished or candidate images, image source URLs, and any employee data (for example who suggested or approved a search term). |

### `rene_catalogo_buscar` — product search

`POST /rest/v1/rpc/rene_catalogo_buscar`

| Parameter | Type | Rule |
|---|---|---|
| `p_termo` | string | Required. 2–100 characters after whitespace normalisation. |
| `p_limite` | integer | Optional, 1–50, default 20. |

Matching and ranking are identical to the Portal search:

1. Exact reference.
2. Reference prefix (hyphens ignored).
3. All words (accent-insensitive, stop-words dropped) found in the reference, description, type, line, PT-BR colour names or **approved** search terms. Pending or rejected terms never match.

Ties are ordered by reference. At most 50 matches are considered. `truncado` is `true` when more matches exist than `p_limite`.

```json
// request body
{ "p_termo": "polo verde", "p_limite": 2 }
// response
{ "ok": true,
  "dados": {
    "termo": "polo verde",
    "itens": [
      { "produto": "ZZQA-TESTE1", "descricao": "CAMISA POLO FICTICIA QA", "tipo": "POLO", "linha": "MASCULINO",
        "cores_disponiveis": 3, "unidades_total": 11 }
    ],
    "quantidade": 1,
    "truncado": false },
  "meta": { "gerado_em": "...", "versao_api": 1, "estoque_atualizado_em": "..." } }
```

### `rene_catalogo_produto` — stock, colours, sizes, price, images

`POST /rest/v1/rpc/rene_catalogo_produto`

| Parameter | Type | Rule |
|---|---|---|
| `p_produto` | string | Required. Reference, 1–30 printable characters; case-insensitive, trimmed. |

Colours are ordered by `cor_codigo`, and sizes by grade position (`tamanho_key`). An unknown reference returns `ok: true` with `{"encontrado": false, "produto": "<ref>"}`.

```json
// request body
{ "p_produto": "zzqa-teste1" }
// response
{ "ok": true,
  "dados": {
    "encontrado": true, "produto": "ZZQA-TESTE1", "descricao": "CAMISA POLO FICTICIA QA",
    "tipo": "POLO", "linha": "MASCULINO", "grade": "P-M-G", "unidades_total": 11,
    "cores": [
      { "cor_codigo": "0QA", "cor_nome": "Verde Fictício", "cor_familia": "Verde", "preco": 499.90, "unidades_total": 7,
        "tamanhos": [ { "tamanho_key": 1, "tamanho": "P", "quantidade": 2 },
                      { "tamanho_key": 2, "tamanho": "M", "quantidade": 0 },
                      { "tamanho_key": 3, "tamanho": "G", "quantidade": 5 } ],
        "imagens": { "principal": "/storage/v1/object/public/produto-imagens-publicadas/<path>/principal.webp",
                     "secundaria": "/storage/v1/object/public/produto-imagens-publicadas/<path>/secundaria.webp" } },
      { "cor_codigo": "1QA", "cor_nome": null, "cor_familia": null, "preco": null, "unidades_total": 1,
        "tamanhos": [ { "tamanho_key": 1, "tamanho": "P", "quantidade": 1 } ],
        "imagens": null }
    ] },
  "meta": { "...": "..." } }
```

`imagens.secundaria` may be `null`. `imagens` is `null` when the colour has no published primary image.

### `rene_catalogo_codigo_barra` — exact barcode lookup

`POST /rest/v1/rpc/rene_catalogo_codigo_barra`

| Parameter | Type | Rule |
|---|---|---|
| `p_codigo_barra` | **string** | Required. 1–64 printable characters. Compared exactly after trimming outer whitespace: **leading zeros and internal spaces are significant.** Always send a JSON string, never a number (`"0001234500017"`, not `1234500017`). |

`resultado` uses the Portal scanner's values:

| `resultado` | Meaning |
|---|---|
| `NAO_ENCONTRADO` | Unknown code. Other fields are `null`. |
| `DISPONIVEL` | This size has stock. |
| `TAMANHO_ESGOTADO` | This size is at 0, but the colour has stock. |
| `COR_ESGOTADA` | This colour is at 0, but the reference has stock. `outras_cores_disponiveis` counts the colours with stock. |
| `REFERENCIA_ESGOTADA` | Recognised, but nothing in stock. |

```json
// request body
{ "p_codigo_barra": "0001234500017" }
// response
{ "ok": true,
  "dados": {
    "resultado": "DISPONIVEL", "codigo_barra": "0001234500017", "produto": "ZZQA-TESTE1",
    "descricao": "CAMISA POLO FICTICIA QA", "cor_codigo": "0QA", "cor_nome": "Verde Fictício", "cor_familia": "Verde",
    "tamanho_key": 1, "tamanho": "P", "quantidade": 2, "outras_cores_disponiveis": 2, "preco": 499.90 },
  "meta": { "...": "..." } }
```

### Errors (in addition to §1)

| `erro` | When |
|---|---|
| `PARAMETRO_INVALIDO` | A parameter is outside the rules above. The request is audited as `parametro_invalido` and counts toward the rate limit. |
| `ESCOPO_NEGADO` | The credential lacks `catalogo`. |

Unknown or extra parameter names are rejected by PostgREST with `404 PGRST202`.

### Python

```python
def buscar(termo, limite=20):        return chamar("rene_catalogo_buscar", p_termo=termo, p_limite=limite)
def produto(ref):                     return chamar("rene_catalogo_produto", p_produto=ref)
def codigo_barra(codigo: str):        return chamar("rene_catalogo_codigo_barra", p_codigo_barra=str(codigo))

def baixar_imagem(path: str) -> bytes:   # path from dados.cores[].imagens
    r = requests.get(URL + path, timeout=30)   # public object: no API headers needed
    r.raise_for_status()
    return r.content
```

Audit parameters (allowlisted): `termo` (truncated to 100 characters) and `limite`; `produto`; `codigo_barra`. `linhas` records how many items, detail rows or barcode matches were returned.

---

## 1B. Search-term suggestions (Slice 2) — the only business write

Scope **`termos_busca`**. Migration: `20261130_401_add_rene_termos_busca.sql`.

A suggestion enters the **existing moderation queue** exactly like an employee's. Specifically:

- status `pendente`, origem `sugestao`, `sugerido_por` = René, so moderators see "René" as the author;
- the existing canonicalisation and duplicate-prevention helpers are used unchanged;
- a pending term never affects search; only an approved one does, after a manager approves it in the Portal.

René cannot moderate: the database rejects René in every moderator column.

**Known catalog reference (decision D2.1, 2026-12-01).** Portal Benvisi has no permanent product table. `estoque_atual` holds only references currently in stock: a sold-out reference disappears from it entirely at the next sync. `estoque_barcodes`, the Linx barcode catalog, keeps out-of-stock references (in Production on 2026-12-01: 2,568 references against 615 in stock; every in-stock reference and every existing search-term reference is in it). A reference is therefore *known* when it appears in either table. Search-term history alone does not make a reference known. The employee RPC `sugerir_termo_busca` deliberately has no catalog check (terms outlive stock); René gets this input guard against invented references because it is a machine client.

| Rule | Value |
|---|---|
| Daily limit | **20 successful** suggestions per **Manaus calendar day**. Configurable in `api_config.limite_sugestoes_dia` (0–200; 0 disables). Rejected attempts don't count. Concurrent requests are serialized, so the limit cannot be overshot. |
| Term | 3–30 characters; letters (including accented), digits, spaces, hyphens. Normalised to lower case with single spaces. |
| Reference | 1–30 characters, case-insensitive, and must be a **known catalog reference** (decision D2.1): in current inventory **or** in the Linx barcode catalog. Out-of-stock references are accepted; unknown references are rejected. |

### `rene_termos_busca_sugerir`

`POST /rest/v1/rpc/rene_termos_busca_sugerir` — `{ "p_produto": "<ref>", "p_termo": "<term>" }`

```json
// request
{ "p_produto": "zzqa-t2", "p_termo": "Camiseta Básica Verde" }
// response
{ "ok": true,
  "dados": { "id": "8b0c…", "produto": "ZZQA-T2", "termo": "camiseta básica verde", "status": "pendente",
             "sugestoes_hoje": 1, "limite_dia": 20 },
  "meta": { "gerado_em": "…", "versao_api": 1 } }
```

| `erro` | Meaning | Audit `resultado` |
|---|---|---|
| `TERMO_INVALIDO` / `PRODUTO_INVALIDO` | Fails the rules above | `parametro_invalido` |
| `PRODUTO_NAO_ENCONTRADO` | Unknown reference: neither in current inventory nor in the barcode catalog | `parametro_invalido` |
| `TERMO_JA_PENDENTE` / `TERMO_JA_APROVADO` | Same normalised term already pending or approved for this reference | `conflito` |
| `TERMO_DESATIVADO_PELA_GESTAO` | Management deactivated this term for this reference; do not resubmit | `conflito` |
| `LIMITE_SUGESTOES_EXCEDIDO` | Daily limit reached; try the next Manaus day | `limite_negocio_excedido` |

### `rene_termos_busca_minhas_sugestoes`

`POST /rest/v1/rpc/rene_termos_busca_minhas_sugestoes` — `{ "p_desde": "2026-11-01", "p_limite": 50 }`. Both are optional:

- `p_desde`: a Manaus date, default 30 days ago; at most 366 days back and not in the future.
- `p_limite`: 1–200, default 50.

Newest first. Returns René's own suggestions with their moderation outcome. The moderator's identity is never returned.

```json
{ "ok": true,
  "dados": { "desde": "2026-10-31", "quantidade": 1, "sugestoes_hoje": 1, "limite_dia": 20,
             "itens": [ { "id": "8b0c…", "produto": "ZZQA-T2", "termo_sugerido": "camiseta básica verde",
                          "termo": "camiseta básica verde", "status": "pendente",
                          "sugerido_em": "…", "moderado_em": null } ] },
  "meta": { "gerado_em": "…", "versao_api": 1 } }
```

`status` is one of `pendente`, `aprovado`, `rejeitado`, `desativado`. `termo` may differ from `termo_sugerido` when the moderator edited it.

Audit parameters: `produto`, `termo`; `desde`, `limite`.

---

## 1C. Sales, conversion and individual performance (Slice 3)

Migration: `20261130_501_add_rene_vendas_desempenho.sql`. All endpoints are read-only.

Sales figures come from the same internal helpers as the Portal's Gerente/Administrador "Relatório de vendas", unchanged: `resolver_periodo_vendas`, `resolver_janelas_comparativo` and `vendas_metricas_intervalo`. The store branch is `api_config.codigo_filial` (default `060420`).

- `meta.vendas_atualizado_em` is when the most recent sales data in the window was loaded.
- Employees are identified by **apelido only**.
- Never returned: legal names, employee ids, Linx seller codes, and customer free text (`atendimento_clientes.detalhe`).

**Reporting window.** Either `p_periodo`, or `p_data_inicio` + `p_data_fim`, never both:

- `p_periodo` is one of `hoje`, `mes`, `ano`, `ultimos_12_meses`, with the Portal's definitions. It applies to `rene_vendas_periodo` only.
- Explicit dates are Manaus dates: `inicio ≤ fim ≤ today`, at most 366 days.

Anything else returns `PARAMETRO_INVALIDO`.

| Endpoint | Scope | Parameters | Returns |
|---|---|---|---|
| `rene_vendas_periodo` | `vendas` | `p_periodo` **or** `p_data_inicio`, `p_data_fim` | `linhas`: one per mapped seller, then `Outros` (unmapped sales), then `Total da loja`. Each has `vendedor`, `tipo` (`vendedor`/`outros`/`total`), `venda_liquida`, `tickets`, `pecas_brutas`, `pecas_troca`, `pecas_liquidas`, `ticket_medio`, `pa`, `pm`. Sellers are ordered by `venda_liquida` desc, as in the Portal. |
| `rene_vendas_comparativo` | `vendas` | `p_periodo` (required), `p_incluir_hoje` (default `true`), `p_anos` 1–10 (default 4) | `janelas`: the same window in previous years (the `hoje` window is weekday-aligned, as in the Portal), oldest first, with store totals. |
| `rene_atendimentos_resumo` | `atendimentos` | `p_data_inicio`, `p_data_fim` | `loja` totals: `atendimentos`, `clientes`, `convertidos`, `nao_convertidos`, `conversao_percentual`. `por_vendedor` (apelido ascending; not a ranking). `resultados`: count per category (`convertido`/`nao_convertido`) and motive label. |
| `rene_desempenho_individual` | `desempenho` | `p_data_inicio`, `p_data_fim` | `vendedores` (apelido ascending): sales metrics side by side with atendimentos, clientes, convertidos and `conversao_percentual`. Excludes `Outros`/total, Observador and Assistente. |

**Conversion definition.** This is the approved Card #36 definition, generalised from "today" to a window (decision D3.1, approved 2026-12-01):

- Only **concluded** atendimentos count, by the Manaus date of `concluido_em`, attributed to the responsible employee.
- `conversao_percentual = round(100 × convertido outcomes ÷ all customer outcomes)`. It is `null` when there are no outcomes.
- An atendimento can have several customers (outcomes) or none. Cancelled and in-progress atendimentos are excluded.
- For today, the store total matches the Portal's "Resumo de hoje" exactly; this is tested.

```json
// rene_atendimentos_resumo request
{ "p_data_inicio": "2026-11-28", "p_data_fim": "2026-11-29" }
// response
{ "ok": true,
  "dados": { "data_inicio": "2026-11-28", "data_fim": "2026-11-29",
    "loja": { "atendimentos": 4, "clientes": 4, "convertidos": 2, "nao_convertidos": 2, "conversao_percentual": 50 },
    "por_vendedor": [ { "vendedor": "Ana", "atendimentos": 3, "clientes": 3, "convertidos": 2, "conversao_percentual": 67 },
                      { "vendedor": "Bia", "atendimentos": 1, "clientes": 1, "convertidos": 0, "conversao_percentual": 0 } ],
    "resultados": [ { "categoria": "convertido", "motivo": "Compra pessoal", "quantidade": 1 }, "…" ] },
  "meta": { "gerado_em": "…", "versao_api": 1 } }

// rene_vendas_periodo request
{ "p_periodo": "mes" }
// response (abridged)
{ "ok": true,
  "dados": { "data_inicio": "2026-11-01", "data_fim": "2026-11-29",
    "linhas": [ { "vendedor": "Ana", "tipo": "vendedor", "venda_liquida": 900.00, "tickets": 9, "pecas_brutas": 21, "pecas_troca": 1,
                  "pecas_liquidas": 20, "ticket_medio": 100.00, "pa": 2.22, "pm": 45.00 },
                { "vendedor": "Outros", "tipo": "outros", "…": "…" },
                { "vendedor": "Total da loja", "tipo": "total", "…": "…" } ] },
  "meta": { "gerado_em": "…", "versao_api": 1, "vendas_atualizado_em": "…" } }
```

---

## 1D. Post-atendimento checklist compliance (Slice 4)

Scope **`checklist`**. Migration: `20261201_101_add_rene_checklist.sql`. Read-only.

As approved, there is **no single compliance percentage**. Instead there are complementary metrics, all derived from recorded data only.

### `rene_checklist_conformidade`

Parameters: `p_data_inicio`, `p_data_fim` (Manaus dates, at most 366 days, not in the future).

Every **concluded** atendimento in the window (Manaus date of conclusion, responsible employee) falls into exactly one category:

| Category | Recorded evidence |
|---|---|
| `concluido_no_fechamento` | Checklist completed and validated at close by the responsible employee. Rows from before the actor was recorded (2026-09-24) count as self-completed. |
| `concluido_pela_gestao` | Completed and validated at close by a manager on the employee's behalf. |
| `excecao_gestao_sem_validacao` | Closed by a manager **without** validating the items (`checklist_validado = false`). |
| `adiado_resolvido_no_fechamento` | Deferred ("Farei depois"), later resolved by a checklist at the close of another atendimento. |
| `adiado_resolvido_avulso` | Deferred, later resolved by a standalone checklist. |
| `adiado_pendente` | Deferred and still pending. |
| `dispensado_verificacao_periodica` | Sampled as **not mandatory** under "Verificação periódica", and no checklist recorded. |
| `sem_registro` | None of the above: no checklist, deferral or exemption is recorded (for example, history from before the checklist existed). |

Complementary metrics in `dados.loja`:

- `verificacao_periodica`: counts per sampling reason (`sorteio`, `gap_maximo`, `pos_obrigatorio`, `nao_selecionado`).
- `adiamentos_resolvidos`: number resolved, plus median and maximum hours from deferral to resolution.
- `pendencias_abertas_agora`: deferrals still open now, across all dates, plus the age in hours of the oldest.
- `checklists_avulsos`: standalone completions in the window.

Elsewhere in `dados`:

- `por_vendedor` (apelido ascending): the same categories per employee, plus open deferrals and standalone completions.
- `itens_nao_confirmados_em_excecoes`: the checklist items (version, code, title) that managers left unconfirmed in management exceptions.
- `politica_atual` and `mudancas_politica`: the current policy and the policy changes in the window, without who made them.

```json
{ "ok": true,
  "dados": { "data_inicio": "2026-11-30", "data_fim": "2026-11-30", "politica_atual": "defer_allowed",
    "mudancas_politica": [ { "em": "…", "anterior": "required", "nova": "periodic_verification" } ],
    "loja": { "atendimentos_concluidos": 10,
      "categorias": { "concluido_no_fechamento": 3, "concluido_pela_gestao": 1, "excecao_gestao_sem_validacao": 1,
                      "adiado_resolvido_no_fechamento": 1, "adiado_resolvido_avulso": 1, "adiado_pendente": 1,
                      "dispensado_verificacao_periodica": 1, "sem_registro": 1 },
      "verificacao_periodica": { "sorteio": 1, "gap_maximo": 0, "pos_obrigatorio": 0, "nao_selecionado": 1 },
      "adiamentos_resolvidos": { "quantidade": 2, "horas_mediana": 4.0, "horas_maximo": 5.0 },
      "pendencias_abertas_agora": { "quantidade": 1, "horas_mais_antiga": 9.5 },
      "checklists_avulsos": 1 },
    "por_vendedor": [ { "vendedor": "Ana", "atendimentos_concluidos": 5, "categorias": { "…": 0 },
                        "pendencias_abertas_agora": 0, "checklists_avulsos": 0 } ],
    "itens_nao_confirmados_em_excecoes": [ { "versao": 2, "codigo": "verificar_loja", "titulo": "…", "quantidade": 1 } ] },
  "meta": { "gerado_em": "…", "versao_api": 1 } }
```

**What the data cannot show (needs new capture).** Checklist ticks are self-attested. Recorded data cannot prove the actions actually happened, cannot give per-item timing, and cannot cross-check against external systems.

---

## 1E. Operations: Escala, attendance, Lista da Vez, Limpeza, Organização (Slice 5)

Migration: `20261201_201_add_rene_operacoes.sql`. All endpoints are read-only.

**Same logic as the Portal.** Escala and Lista da Vez use the same internal functions as the Portal (`escala_periodo_dados`, `lista_vez_estado_dados`). The employee RPCs were refactored to call them, with behaviour verified identical. Organização uses the existing internal `estoque_organizacao_linhas_semana`.

**Privacy.** Apelido only. Never returned: legal names, employee ids, atendimento ids, who performed administrative actions, and Limpeza conflict free text.

| Endpoint | Scope | Parameters | Returns |
|---|---|---|---|
| `rene_escala` | `escala` | `p_data_inicio`, `p_data_fim` (≤ 31 days; may extend up to 62 days ahead) | One row per day per employee: `data`, `vendedor`, `secao`, `hora_inicio`, `hora_fim`, `feriado`. Ordered by day, then apelido. Also `meses_publicados`. |
| `rene_presenca` | `escala` | `p_data_inicio`, `p_data_fim` (≤ 31 days, not in the future) | "Iniciar atividades" check-ins per employee per day: `primeiro_registro_em`, `ultimo_registro_em`, `registros`. |
| `rene_lista_vez` | `operacoes` | `p_data` (default today, up to 366 days back) | `estado_atual` (today only, Portal rules): `vendedor`, `status` (`disponivel`/`em_atendimento`/`finalizando`), `ordem`, `em_atendimento_desde`. Also `eventos` of the day: `em`, `vendedor`, `tipo`, without the actor. |
| `rene_limpeza` | `operacoes` | `p_data_inicio`, `p_data_fim` (≤ 62 days; up to 31 days ahead) | Assignments (`data`, `turno`, `tarefa`, `vendedor`, `origem`, `status`, `bloqueada`, `atrasada`, `requer_atencao`, `concluido_por`, `concluido_em`), plus a `resumo` and the count of open sync failures. |
| `rene_organizacao` | `operacoes` | `p_semana_inicio` (a **Sunday**, from 371 days back to 7 days ahead) | Per shelf unit: `estante`, `vendedor`, `prateleiras_concluidas` of 5, `concluida`, `concluido_por`, `concluido_em`. Plus a `resumo` and open sync failures. |
| `rene_operacoes_controles` | `operacoes` | none | A health overview for today: inventory freshness; whether the current and next month's Escala are published; Lista da Vez counts; check-ins today; Limpeza today and items needing attention (last 30 days); checklist policy and open deferrals; open sync failures (Limpeza, Organização). |

Rules carried over from the Portal:

- **Escala:** René sees the **Gestão group** (approved). Gestão members' shift hours stay withheld exactly as in the Portal. Observador and Assistente never appear. `secao` values: shift sections, `folga`, `ferias`, `feriado`, `a_confirmar`.
- **Limpeza:** `requer_atencao` mirrors the Portal's management view: a conflict, no candidate, blocked, or (`atrasada`) still pending on a past day.

```json
// rene_limpeza { "p_data_inicio": "2026-11-30", "p_data_fim": "2026-12-01" }
{ "ok": true,
  "dados": { "data_inicio": "2026-11-30", "data_fim": "2026-12-01",
    "resumo": { "total": 4, "concluidas": 1, "pendentes": 1, "atrasadas": 1, "conflitos": 1, "sem_candidato": 1, "requer_atencao": 3 },
    "itens": [ { "data": "2026-11-30", "turno": "manha", "tarefa": "varrer", "vendedor": "Ana", "origem": "automatica",
                 "status": "pendente", "bloqueada": false, "atrasada": true, "requer_atencao": true,
                 "concluido_por": null, "concluido_em": null }, "…" ],
    "falhas_sincronizacao_abertas": 0 },
  "meta": { "gerado_em": "…", "versao_api": 1 } }
```

Decision D5.1 (approved 2026-12-01): Escala `ferias` and `folga` are exposed as scheduling categories, because the Escala holds no medical or other sensitive absence reasons today. If a reason for days off is ever recorded, it must stay excluded. Decision D5.2 (approved 2026-12-01): "operational controls" means the health overview above.

---

## 1F. Packaging counts and training (Slice 6)

Migration: `20261201_301_add_rene_embalagens_treinamentos.sql`. Both endpoints are read-only.

| Endpoint | Scope | Parameters | Returns |
|---|---|---|---|
| `rene_embalagens` | `embalagens` | `p_data_inicio`, `p_data_fim` (Manaus dates of review, ≤ 366 days) | Reviewed packaging counts, newest first, at most 100. Each has `submetido_em`, `submetido_por`, `revisada_em`, `revisada_por`, and `itens` (`familia`, `tamanho`, `rotulo`, `unidades_por_pacote`, `pacotes_fechados`, `unidades_avulsas`, `total_unidades`). Also `pendentes_revisao`. |
| `rene_treinamentos` | `treinamentos` | none | `modulos`: published modules (current published version, title, estimated duration), with how many employees completed it, are in progress, or haven't started. `progresso`: per active employee and module, `status` (`concluido`/`em_andamento`/`nao_iniciado`), `versao`, `versao_atual`, `tentativa`, `iniciado_em`, `concluido_em`. |

How the figures are defined:

- **Packaging:** `total_unidades = pacotes_fechados × unidades_por_pacote + unidades_avulsas`, the Portal's own formula (as in the Administrador count detail). Only **reviewed** counts appear, as in the Portal history. The employee's free-text note is not returned.
- **Training:** each employee's most recent attempt per module. `versao_atual = false` means the attempt was on an older published version (decision D6.1, approved 2026-12-01). Scenario answers are not returned. Observador and Assistente are excluded.

```json
// rene_treinamentos
{ "ok": true,
  "dados": {
    "modulos": [ { "modulo": "atendimento-basico", "titulo": "…", "versao_publicada": 2, "publicado_em": "…",
                   "duracao_estimada_min": 15, "concluidos": 3, "em_andamento": 1, "nao_iniciados": 2 } ],
    "progresso": [ { "vendedor": "Ana", "modulos": [ { "modulo": "atendimento-basico", "status": "concluido", "versao": 2,
                     "versao_atual": true, "tentativa": 1, "iniciado_em": "…", "concluido_em": "…" } ] } ] },
  "meta": { "gerado_em": "…", "versao_api": 1 } }
```

---

## 1G. Store inventory reconciliation (release `20261207_101`)

Scope **`catalogo`** (no new scope, credential or authentication path). Migration: `20261207_101_add_rene_estoque_reconciliacao.sql`. Two read-only, audited endpoints that count toward the rate limits. They serve René's daily reconciliation of the **original Linx inventory balance** of the Manaus store.

### Why this is not the Consulta de Estoque

The Portal's Consulta de Estoque (`estoque_atual`, and `rene_catalogo_*`) is deliberately *normalized*: it keeps only product/colours whose aggregate balance is greater than zero, only size positions the grade has a label for, and shows negative size cells as 0. That behaviour is unchanged. The reconciliation figure is the **signed Linx aggregate before any of that**, stored in its own small snapshot (`estoque_linx_captura`, `estoque_linx_excecoes`, one current generation, no history) that the hourly sync fills from a separate Linx read. The snapshot tables have no API-role privileges; only the two endpoints read them.

| Topic | Rule |
|---|---|
| Source | Linx `ESTOQUE_PRODUTOS`, exclusively `FILIAL = 'LACOSTE SHOPPING  MANAUS'` (two spaces before `MANAUS`). No other branch contributes. |
| `unidades_total` | Signed sum of the aggregate `ESTOQUE` column over **every** product/colour row of the store: accessories, groups whose aggregate is zero, and groups whose aggregate is negative. Negatives reduce the total. `unidades_total = unidades_positivas + unidades_negativas`. |
| Aggregate-level negative | A product/colour whose aggregate `ESTOQUE` is below zero. Counted once (`nivel = "agregado"`) and **already inside** `unidades_total`. |
| Negative size cell | One size position (`ES1`..`ES48`) below zero. Listed (`nivel = "sku"`) but **not** added to the aggregate figures: the size cells of a group do not necessarily add up to its aggregate. The Consulta shows these as 0. |
| Aggregate vs size cells | A group whose aggregate differs from the sum of its cells is reported in a separate informational list (`categoria = "divergencia_agregado_tamanhos"`, `quantidade = agregado - soma_celulas`). It is never summed with the negatives. |
| `referencias_com_estoque`, `skus_com_estoque` | Product references and (reference, colour, size) cells with a positive quantity on a labelled position, counted in groups whose aggregate is positive: the same definition the Consulta uses. |
| Categories | `estoque_negativo`: detected from Linx. `estoque_reservado`, `estoque_defeituoso`, `estoque_em_transito`: **`indisponivel`**. No Linx source for them was identified (see below), so they are reported as unavailable (unknown) and are **never** reported as zero. `status` is one of `detectado` (occurrences found), `zero` (the source supports the category and found none) or `indisponivel` (no source; `ocorrencias` is `null`). |
| Freshness | `dados.estoque_atualizado_em` and `meta.estoque_atualizado_em` are the same value: the instant just **before** the Linx statement for **this** capture was issued (the statement reads one snapshot taken at or after it, so the stamp can understate the freshness of the data by the length of the read, never overstate it). It is not the Consulta sync time. `idade_minutos` and `desatualizado` (older than 24 h) are derived from it. A capture is never re-stamped: an older read can never be published as fresh. |
| Failure | `ultima_sincronizacao_falhou` is `true` when a capture attempt or an inventory sync failed **after** the capture currently held. The totals shown are then the last good capture (see its age). |
| Consistency | Totals, exception details, categories and freshness come from one capture (`captura_id`); the capture and its exception rows are replaced in one transaction. |

When to expect fresh data: the sync runs hourly from 09:55 to 22:55 (Manaus). A call at 06:30 therefore sees the previous evening's capture (about 7.5 hours old, `desatualizado` still `false`). Read `estoque_atualizado_em` and report it with the figure; see the rule below for when the sheet may be updated.

**What was verified about the unavailable categories.** On 2026-12-07 a read-only name search of the Linx database schema (`INFORMATION_SCHEMA`, columns and tables) found no table or column about reserved, defective or in-transit stock; `ESTOQUE_PRODUTOS` holds only the per-size balances and the aggregate. That is all that is claimed. It does not establish that such quantities are zero (a Linx module outside what was inspected could hold them), so the three categories are `indisponivel`, never `zero`. The owner's statement that the store does not use those features is a business fact, not something this capture verifies.

Zero balances: a store total of 0 is a valid figure when a capture succeeded on a genuinely empty or fully-zero source (an empty Linx result is refused as `EMPTY_SOURCE` unless explicitly allowed, so an empty read normally fails instead of becoming 0). What is never allowed is zero standing in for missing, invalid, stale or failed data: `ESTOQUE_INDISPONIVEL`, an error, `indisponivel` categories and a failed or too-old capture are "cannot be reported", never 0.

### Using the figure: when René may update the sheet (B2)

René updates the reconciliation sheet cell B2 with `dados.unidades_total` **only when all four conditions hold**:

1. the call returned `ok: true` (not `ESTOQUE_INDISPONIVEL`, `ENDPOINT_INDISPONIVEL`, `LIMITE_EXCEDIDO` or any other error);
2. `dados.ultima_sincronizacao_falhou` is `false`;
3. `dados.idade_minutos` is at most **720** (12 hours: "sufficiently fresh"; the 24-hour `desatualizado` flag is only an outer backstop);
4. `dados.desatualizado` is `false`.

**Report the total and the exceptions together only when their capture ids match.** `rene_estoque_total` returns `dados.captura_id` (and `meta.captura_id`); every `rene_estoque_excecoes` page returns the same fields. If the ids differ (a new capture was published between the two calls), discard both answers and call both endpoints again; if they differ again, B2 stays and the owner is told. A `CAPTURA_ALTERADA` answer to `rene_estoque_excecoes` also means a new capture exists: it is returned when the id passed as `p_captura_id` is no longer current, and also when a capture replacement lands in the middle of the call itself (the page is never returned as a successful, empty page of the old capture).

Otherwise René **leaves B2 exactly as it was** and notifies the owner with the reason (the error code, or the flag and the age). René never clears B2 and never writes 0 in place of unavailable, stale or failed data: a zero in B2 would mean "the store has no stock".

At 06:30 Manaus the expected capture is the previous evening's last successful one (hourly sync, last run at 22:55, so about 7.5 hours old): that satisfies the rule. If the evening runs were missed and the latest capture is older than 12 hours, or any run failed afterwards, B2 stays and the owner is told. A skipped run (another sync in progress) produces no new capture, only a growing age; a failed capture attempt or a failed inventory sync **after** the held capture sets `ultima_sincronizacao_falhou`. A sync failure earlier in the same run is not reported against a capture that was read afterwards, because that capture is a fresh, independent read.

Owner decisions (2026-12-08). The single-space branch `LACOSTE SHOPPING MANAUS` is a deprecated, inactive store; the two-space `LACOSTE SHOPPING  MANAUS` is the active store and the filter stays exact. The owner approved a narrowly scoped data-handling exception: René may write the inventory total to B2 of the designated Google Sheet and deliver inventory exception details privately to the owner; every other data restriction is unchanged. After Production acceptance this is added to René's existing 06:30 stock-control routine (no parallel routine), preserving its column N behaviour and the B1/B3 formulas.

### `rene_estoque_total`

No parameters. Audit code `estoque_total`.

```json
{
  "ok": true,
  "dados": {
    "unidades_total": 0,
    "unidades_positivas": 0,
    "unidades_negativas": 0,
    "referencias_com_estoque": 0,
    "skus_com_estoque": 0,
    "estoque_atualizado_em": "2026-12-07T18:55:12+00:00",
    "idade_minutos": 0,
    "desatualizado": false,
    "ultima_sincronizacao_falhou": false,
    "captura_id": "uuid",
    "fonte": { "sistema": "linx", "tabela": "ESTOQUE_PRODUTOS", "filial": "LACOSTE SHOPPING  MANAUS", "versao_consulta": "v1" },
    "grupos": { "total": 0, "positivos": 0, "negativos": 0, "zero": 0 },
    "excecoes": {
      "total_ocorrencias": 0,
      "categorias": [
        { "codigo": "estoque_negativo", "status": "detectado", "ocorrencias": 0,
          "niveis": { "agregado": { "ocorrencias": 0, "unidades": 0 }, "sku": { "ocorrencias": 0, "unidades": 0 } }, "motivo": null },
        { "codigo": "estoque_reservado", "status": "indisponivel", "ocorrencias": null, "niveis": null, "motivo": "sem fonte identificada no Linx: quantidade desconhecida, nunca zero" },
        { "codigo": "estoque_defeituoso", "status": "indisponivel", "ocorrencias": null, "niveis": null, "motivo": "sem fonte identificada no Linx: quantidade desconhecida, nunca zero" },
        { "codigo": "estoque_em_transito", "status": "indisponivel", "ocorrencias": null, "niveis": null, "motivo": "sem fonte identificada no Linx: quantidade desconhecida, nunca zero" }
      ],
      "divergencias_agregado_tamanhos": { "status": "zero", "ocorrencias": 0, "diferenca_liquida": 0 }
    }
  },
  "meta": { "gerado_em": "...", "versao_api": 1, "estoque_atualizado_em": "...", "captura_id": "uuid" }
}
```

(The numbers above are placeholders.) `total_ocorrencias` is the number of rows `rene_estoque_excecoes` lists (aggregate negatives + negative cells + divergences). Use `dados.unidades_total` for the daily sheet.

Errors: `ESTOQUE_INDISPONIVEL` when no valid capture exists yet (before the first capture after the release, or after the new sync script has never succeeded). It is **not** zero; do not fill the sheet. A genuinely empty inventory that was captured successfully returns `unidades_total = 0` with a fresh timestamp. `ESCOPO_NEGADO`, `LIMITE_EXCEDIDO`, `ENDPOINT_INDISPONIVEL` as in §1. Audit parameters: none; `linhas` is 1.

### `rene_estoque_excecoes`

| Parameter | Type | Default | Rule |
|---|---|---|---|
| `p_limite` | integer | 100 | 1-200 |
| `p_apos` | integer | `null` | The previous page's `paginacao.proxima_apos`; `null` for the first page |
| `p_captura_id` | uuid | `null` | The `captura_id` of the first page; makes a capture published mid-pagination fail with `CAPTURA_ALTERADA` instead of mixing generations |

Audit code `estoque_excecoes`; audited parameters `limite`, `apos`, `captura_id`. The response carries the same freshness block, `categorias` and `divergencias_agregado_tamanhos` as `rene_estoque_total`, plus:

```json
"paginacao": { "limite": 100, "apos": 0, "quantidade": 100, "total": 230, "proxima_apos": 100, "completo": false },
"itens": [
  { "ordem": 1, "categoria": "estoque_negativo", "nivel": "agregado",
    "produto": "...", "descricao": "...", "tipo": "...", "linha": "...", "grade": "...",
    "cor_codigo": "...", "cor_descricao_linx": "...", "cor_nome": "... or null", "cor_familia": "... or null",
    "tamanho_key": null, "tamanho": null, "posicao_rotulada": null,
    "quantidade": -1, "quantidade_agregada": null, "soma_celulas": null, "codigos_barra": null }
]
```

- `categoria`: `estoque_negativo` or `divergencia_agregado_tamanhos` (the other three standard categories have no items because they are `indisponivel`).
- `nivel`: `agregado` (one row per product/colour) or `sku` (one row per size position; `tamanho_key` 1-48, `tamanho` is the sales label, `codigos_barra` the barcodes known for that SKU). `posicao_rotulada = false` marks a negative cell on a position the grade has no label for (the Consulta never shows such positions at all).
- `quantidade` is signed; for a divergence it is the aggregate minus the sum of the size cells (`quantidade_agregada`, `soma_celulas`).
- Order is deterministic: category, level, reference, colour code, size position. Fetch the next page with `p_apos = proxima_apos` and the same `p_captura_id`; stop when `completo` is `true`. `paginacao.total` is the full count; nothing is silently truncated.
- The capture is refused (and the previous one kept, `ultima_sincronizacao_falhou = true`) if it would hold more than 10,000 exceptions; there is no partial list.

Errors: `ESTOQUE_INDISPONIVEL` (no valid capture), `CAPTURA_ALTERADA` (a newer capture was published since `p_captura_id`: restart from the first page), `PARAMETRO_INVALIDO` (limit outside 1-200 or negative `p_apos`; counts toward the rate limit and is audited), plus the global errors.

### Capture (sync side)

`scripts/sync-estoque/sync-estoque.mjs` runs the existing inventory sync unchanged and then, in the same run, one extra read (`linx-reconciliacao-query.sql`, a single statement: one consistent Linx snapshot) published by `estoque_reconciliacao_publicar`. That function validates the payload (recomputes the exception counts and signed sums), serializes captures, accepts only a newer source time inside a plausible window, and replaces the capture and its exceptions atomically; failed attempts are logged (last 500) and only raise `ultima_sincronizacao_falhou`. A failure of this step never affects the inventory sync or its exit code. Flags: `--skip-reconciliation`, `--allow-empty-capture`. See `scripts/sync-estoque/README.md`.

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
| Environment guard | A credential works only when its `ambiente` equals `api_config.ambiente`. Production was `nao_configurado` after migration and was deliberately configured (`CONFIGURADO`) during Production activation; the guard still rejects any credential whose `ambiente` differs from `api_config.ambiente`. |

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

## 6. Production prerequisites (historical: Slice 0 gate; Production now CONFIGURADO, see Status)

Production provisioning was blocked in the database in Slice 0 (`PROVISIONAMENTO_SOMENTE_QA`). Migration `20261202_101` lifts the guard in code, but it stays inert: `api_config.ambiente` remains `nao_configurado` (nothing can be provisioned or authenticate) until the guarded `scripts/rene-api/prod/prod_03_ativar.sql` is run. Production is only to be activated after all of these:

1. **LGPD basis documented.** Legitimate-interest assessment (or other basis) for processing employee performance data with an external AI provider. Employees informed per internal policy.
2. **Data processing terms** reviewed for René's AI provider and hosting: where data is processed, retention, no training on submitted data.
3. **Retention decided** for the API audit (default 180 days) and failure counters (default 30 days). Supabase log retention acknowledged.
4. **Production logging re-verified** as in §4: the same Postgres settings, and the custom header not logged.
5. **Card #48** (Observador, `20261127_001`) released to production first. This migration depends on it.
6. **Credential custody.** A named person owns provisioning, rotation (at most 90 days) and revocation. The incident runbook is tested, including the kill switch.
7. **Business endpoints approved slice by slice** against §5, with field allowlists reviewed.
8. **Secret persistence on René's host: accepted operational risk (2026-12-02).** René's native secure environment variable disappeared once after an overnight machine refresh. The owner accepts this, pending provider confirmation of a permanent fix. Meanwhile René fails closed (no credential, no calls, no retry loops) and the owner restores or rotates the credential through masked secret input (`rene-producao-runbook.md` §3). It is no longer a release blocker. The shared OS user across the owner's bots is also an accepted risk (2026-12-01).
9. `api_config.ambiente` set to `'prod'` deliberately, as the last step, through `prod_03_ativar.sql` (it refuses to run without the privacy and backup confirmations). The first Production credential is `status`-only and at most 7 days; the database refuses anything wider until `status` has authenticated in Production.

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

### Slice 1 verification record

- `supabase/tests/api_catalogo.sql` is the Slice 1 database suite (92 assertion statements, several in loops; one transaction, rolled back). Fixtures are fictional; existing QA inventory, barcodes and image publications are only read. It covers:
  - **P:** grants and attributes of the new and refactored functions, including the employee RPC contracts (result type, SECURITY DEFINER, search_path, ACL) matching Production.
  - **Q:** old-vs-new equivalence of the four employee RPCs against verbatim pre-refactor copies: same rows in the same order, across all fixtures and all QA inventory, barcodes and publications; employee session enforcement unchanged.
  - **R:** authorization: no credential, a `status`-only credential, a `catalogo`-only credential.
  - **S:** search: approved vs pending terms, description tokens, PT-BR colour names, ranking equal to the Portal, limit/truncation, parameter bounds, injection-shaped input.
  - **T:** product detail: field allowlists, colour order, PT-BR names, prices, sizes, image publication rules, unmapped colour and missing price as `null`, nothing exposed that shouldn't be, not found, parameter bounds.
  - **U:** barcode: leading zeros, internal spaces, outer whitespace, outcomes, price, not found, bounds, and parity with the Portal scanner on 300 QA barcodes.
  - **V:** audit: allowlisted parameters, truncation, invalid-parameter auditing.
  - **W:** the shared gate: rate limit and revocation apply to catalog endpoints.

| Check | Date | Result |
|---|---|---|
| Pre-refactor bodies of the four employee RPCs identical in repository, QA and Production (comment/whitespace-normalised md5) | 2026-11-30 | **PASS** |
| Internal `*_dados` functions identical to the original RPC bodies minus the session check (static diff) | 2026-11-30 | **PASS** |
| Rollback restores bodies matching the Production hashes (static) | 2026-11-30 | **PASS** |
| Migration applied to QA; all 13 created or replaced function bodies match the file | 2026-11-30 | **PASS** |
| Untouched-object fingerprint before and after applying (279 objects): `c85447822696b41aa0e3329eace2105d`; total objects 283 → 292 (+9 new functions) | 2026-11-30 | **PASS** |
| Database suite `api_catalogo.sql` (92 assertion statements) | 2026-11-30 (manual, SQL Editor) | **PASS** |
| Slice 0 suite re-run as regression (A2/A4 generalised to all `rene_*` entry points) | 2026-11-30 (manual) | **PASS** |
| Rollback rehearsal for `20261130_301` (10 end-state checks), rolled back | 2026-11-30 (manual) | **PASS** |
| Post-check after all suites (34 checks) | 2026-11-30 (manual) | **34/34 PASS** + 1 INFO (37 employee sessions). 279 untouched objects preserved (`c85447822696b41aa0e3329eace2105d`), 292 total; employee RPC grants unchanged; 0 active credentials; 0 residual test data |

**Slice 1 known limitations (carried forward):**

- Published-image end-to-end download is not verified, because QA has no published images; image paths are proven only with test fixtures.
- Search performance at production scale has not been benchmarked. The search scans the full inventory on every call, as the Portal does, within anon's 3 s statement timeout.
- QA inventory is small (4 real references, 454 barcodes).
- Prices are list prices only; at most 50 matches per search; unmapped colours return `cor_nome: null`; stock is as fresh as the hourly sync.


### Slices 2–6 verification record (QA, fictional data, rolled back)

| Check | Date | Result |
|---|---|---|
| Slice 2 suite `api_termos_busca.sql` (48 assertion statements) | 2026-11-30 (MCP) | **PASS** |
| Slice 3 suite `api_vendas_desempenho.sql` (52) | 2026-12-01 (MCP) | **PASS** (after fixing two fixture issues: a generated column and a required column) |
| Slice 4 suite `api_checklist.sql` (32) | 2026-12-01 (MCP) | **PASS** |
| Slice 5 suite `api_operacoes.sql` (55, including old-vs-new equivalence of `get_escala_periodo` and `get_lista_vez_estado`) | 2026-12-01 (MCP) | **PASS** |
| Slice 6 suite `api_embalagens_treinamentos.sql` (25) | 2026-12-01 (MCP) | **PASS** (after fixing a fixture issue: a required column) |
| Consolidated regression `api_regressao_consolidada.sql`: all 19 endpoints, grants, attributes, catalogue, authentication and scope denial on every endpoint, audit, rate limit, table privileges, employee RPC contracts, operational exclusion, René and Observador exclusions | 2026-12-01 (MCP) | **PASS** |
| Inventory reconciliation (`api_estoque_reconciliacao.sql`, 17th QA step): privileges, registry, authentication, scope denial, disabled endpoint, rate limit, audit allowlist, no-capture and empty-inventory behaviour, mixed positive/negative/zero fixture, aggregate vs size discrepancy, pagination and generation change, failure indicator, rejected payloads change nothing, Consulta outputs untouched | 2026-12-07 (PGlite harness) | **PASS**; live QA run **pending** (see the deployment README) |
| Static checks: moved bodies identical to the originals; rollbacks restore the Production hashes | 2026-11-30/12-01 | **PASS** |
| Final post-check `final_post_check.sql` (27 checks): 314 objects, fingerprint `244bab123e2c288724859ddaa14ede58`, 0 active credentials, 0 residual fixtures | 2026-12-01 (MCP) | **27/27 PASS** (superseded by the D2.1 baseline below) |
| **D2.1 correction:** `rene_termos_busca_sugerir` accepts known out-of-stock references (`estoque_barcodes`) and still rejects unknown ones; function body on QA matches the migration file (source md5 `2743cae078b674ef2d16d4427f0462d0`), grants unchanged | 2026-12-01 (MCP) | **PASS** |
| Slice 2 suite re-run with new section I (60 assertion statements): out-of-stock known reference accepted and moderated; duplicate on it detected; unknown reference and term-history-only reference rejected and audited; employee path still has no catalog check | 2026-12-01 (MCP) | **PASS** |
| Post-check baseline after D2.1: 314 objects, fingerprint `58ffbe27b320d4a702fb7181d1d6207d` (only `rene_termos_busca_sugerir` changed); audit, failure-counter and rate-limit rows unchanged (62/3/3) | 2026-12-01 (MCP) | **PASS** |
| Consolidated runner, first manual run: S01–S08 (all suites, including the Slice 0/1 re-runs and D2.1) and S09–S13 (rollback rehearsals, Slices 6 → 2) | 2026-12-01 (manual, SQL Editor) | **PASS** |
| S14 Slice 1 rollback rehearsal | 2026-12-01 (manual) | **FAILED on a stale assertion; fixed.** R3 assumed only Slices 0–1 were installed ("only `status` remains"). The rollback itself is independent of Slices 2–6 and correct. R3 now snapshots and compares all 258 objects outside Slice 1. QA was verified identical to the baseline after the failed run. |
| Consolidated runner re-run after the S14 fix (`rene_api_qa_runner.sql`; `--check` OK): S01–S15, including the fixed S14 and the S15 full-chain rollback 6 → 0 with hash-checked return to the pre-René Production state | 2026-12-01 (manual, SQL Editor) | **PASS 15/15** |
| Final integrity post-check after the runner | 2026-12-01 (manual) | **27 PASS + 1 INFO** (314 objects, fingerprint `58ffbe27…`, 0 active credentials, 0 residue) |
| End-to-end dataset dry run (`dataset_dryrun.sql`: apply + verify V0–V16 + cleanup + exact restoration, rolled back) | 2026-12-01 (manual) | **PASS**. Re-run required: the cleanup was narrowed afterwards (René suggestions limited to the session window), and decoy rows that cleanup must preserve were added |
| **Database QA implementation phase** | 2026-12-01 | **CLOSED** |
