# René API: phased rollout and recipient authorization (architecture review, no implementation)

> **Update 2026-12-03:** the owner decided on a **full-scope Production release (all 11 scopes, all 19 endpoints) without a phased functional release**. The phases in §3 are retained as analysis and as an emergency fallback (the endpoint switch still works), not as the plan. §4 is unchanged and now matters more: technical recipient enforcement does not exist, no additional infrastructure is authorised, and the owner's explicit risk acceptance is pending. René's standing operating rules (portal data only in the owner's authorised private WhatsApp conversations and direct authenticated Grok Bot conversations; supplier, quote and authorised team-group messaging unaffected) are behavioural, not enforcement.

Prepared 2026-12-03. Review only: nothing here was implemented, and nothing was run against Production. It answers two questions: can the current architecture support a phased Production rollout that withholds identifiable employee data, and what could genuinely enforce who may receive employee-level answers.

## 1. What the API authenticates today

The API authenticates the **machine** (René's credential), not the **person** asking René. The database cannot know who is on the other end of the WhatsApp conversation. Everything below follows from that.

## 2. Endpoints and employee-level data

Verified from the migrations (field names in each response), not from the scope names.

| Scope | Endpoint | Employee-level? | What identifies employees |
|---|---|---|---|
| `status` | `status` | No | — |
| `catalogo` | `catalogo_buscar`, `catalogo_produto`, `catalogo_codigo_barra` | No | — |
| `termos_busca` | `termos_busca_minhas` | No | René's own suggestions only |
| `termos_busca` | `termos_busca_sugerir` | No (the only **write**) | Adds a pending suggestion for moderation |
| `vendas` | `vendas_comparativo` | **No** (store-level windows, no seller field; confirmed against a QA response) | — |
| `vendas` | `vendas_periodo` | **Yes** | One row per seller (`vendedor`), plus the store total |
| `atendimentos` | `atendimentos_resumo` | **Yes** | `por_vendedor` |
| `desempenho` | `desempenho_individual` | **Yes** | `vendedores` |
| `checklist` | `checklist_conformidade` | **Yes** | `vendedor` |
| `escala` | `escala`, `presenca` | **Yes** (both) | `vendedor`, times |
| `operacoes` | `lista_vez`, `limpeza`, `organizacao` | **Yes** | `vendedor`, `concluido_por` |
| `operacoes` | `operacoes_controles` | **No** (aggregate counts only, no identifiers) | — |
| `embalagens` | `embalagens` | **Yes** | `submetido_por`, `revisada_por` |
| `treinamentos` | `treinamentos` | **Yes** | `vendedor` |

**Apparently lower-risk scopes that still expose employee-level data:**
- `vendas` (store sales sounds harmless): `vendas_periodo` lists every seller's results.
- `atendimentos`: `atendimentos_resumo` breaks results down per seller.
- `escala` (a schedule sounds neutral): `escala` and `presenca` list who works when and who checked in.
- `operacoes` (reads like store-level controls): three of its four endpoints are per employee. Only `operacoes_controles` is aggregate.

Scopes with no employee-level endpoint at all: `status`, `catalogo`, `termos_busca`.

## 3. Can the current architecture support a phased rollout without implementation changes?

**Yes, with two existing controls, both enforced in the database and both already tested:**

1. **Scopes per credential.** A credential only reaches endpoints of its scopes. Scope changes happen by rotation. This alone supports a first phase of `status`, `catalogo` and `termos_busca`, which has no employee-level data.
2. **Endpoint switch (`api_endpoints.ativo`).** A single endpoint can be disabled without touching its scope siblings. The call then returns `ENDPOINT_INDISPONIVEL` and is audited as `endpoint_indisponivel`. This splits the scopes that mix levels:
   - Grant `vendas`, disable `vendas_periodo`: René keeps `vendas_comparativo` (store-level, yearly comparison).
   - Grant `operacoes`, disable `lista_vez`, `limpeza` and `organizacao`: René keeps `operacoes_controles` (aggregate counts).
   - Verified on QA in a rolled-back rehearsal (`scripts/rene-api/qa/prod_rehearsals.sql`, section D): the disabled endpoint is refused and audited, and its sibling still works.

**What this does not give you, and the caveats:**
- The switch is catalogue-wide (all credentials), set by a one-line Production update, and reversible. It is a Production write you perform, as part of the rotation step.
- `atendimentos`, `escala`, `checklist`, `desempenho`, `embalagens` and `treinamentos` are employee-level in every endpoint. In phase one, simply do not grant them.
- Store-level aggregates (sales totals, counts) are still business data going to an external provider. That is a business decision, separate from employee privacy, and still needs your approval.
- `prod_03_ativar.sql` requires all 19 endpoints active at activation. That fits the sequence: activate, prove `status`, then disable the chosen endpoints, then widen. The post-check reports disabled endpoints as information.

**Suggested phases (each a rotation, so each is a deliberate step):**

| Phase | Credential scopes | Endpoints disabled | Employee-level data |
|---|---|---|---|
| 0 | `status` | — | None |
| 1 | `status`, `catalogo`, `termos_busca` | — | None |
| 1b (optional) | add `vendas`, `operacoes` | `vendas_periodo`, `lista_vez`, `limpeza`, `organizacao` | None (store-level only) |
| 2 | add per-employee scopes | none | Yes. **Only after privacy approval and an enforceable recipient control (section 4)** |

Phases 0 and 1 need no recipient authorization, because anyone able to message René may legitimately see a catalogue lookup.

## 4. Recipient authorization: what is enforcement and what is not

The question is who may receive employee-level answers. The facts: WhatsApp sender identity is available to René; no platform-enforced sender allowlist has been identified (provider answer, 2026-12-03).

**Not enforcement (do not rely on these for employee-level data):**
- **Prompt instructions** ("only answer the owner"). The model decides, and it can be argued out of the rule or manipulated by message content (prompt injection).
- **A phone number or name the caller supplies**, in the message or as an API parameter. It is unauthenticated input. Adding a `p_telefone` parameter to the API would only look like control, because the model would fill it in.
- **René asking the person to state who they are**, or inferring identity from the style of a message.

**Genuine enforcement, in increasing order of effort:**

| Option | Enforced by | Genuine? | Notes |
|---|---|---|---|
| A. Channel allowlist at the messaging platform or gateway | The provider's platform drops non-allowlisted senders before René sees them | Yes, if it exists and is code-level | The provider has not identified one. Ask specifically: allowlist by sender number, per chat or group, enforced before the model |
| B. Deterministic sender check in René's host code, with the credential held only by that tool code, never in the model's context | Code in the host, using the platform-asserted sender | Partly | Real against chat users, but it trusts René's host, where the OS user is shared (accepted risk). Needs the provider to confirm the check is code, not prompt |
| C. Two credentials, two runtimes | Possession of the secret plus database scopes | Yes | Works **today** without code changes: several credentials per identity with different scopes are supported. A broad-scope credential lives only in a runtime reachable by authorised people (for example an owner-only private channel or a separate bot and number); the shared or group-facing René holds only the phase-1 credential. Weak if both runtimes share an OS user or secret store |
| D. Trusted intermediary service (new infrastructure) | A small service verifies the messaging platform's signed webhook, maps sender to role from an allowlist table, holds the broad credential itself and exposes only approved queries to the model | Yes | The model never holds the broad credential. Not implemented, and it is a real project |
| E. Out-of-band owner approval per sensitive request | A human, on a separate channel | Yes | Friction on every employee-level question |

**Do not use** Portal employee PINs or sessions for this: relaying a PIN through René would expose it.

**Practical position today:** the only enforcement available without building anything is **C** (and **A** if the provider offers it). Until one of them is in place, keep René to phases 0 to 1b, where every answer is safe for any sender. Phase 2 stays blocked on this, and on the privacy approval.

## 5. Open questions for the provider (recipient control)

1. Can a sender allowlist be enforced by the platform before messages reach the model, per chat and per group?
2. Is the sender identity an authenticated, platform-signed value, or text the model can influence?
3. Can a tool or credential be bound to specific senders in code, outside the model's context?
4. Can two agent identities (two numbers, two secret stores) run side by side on the host without sharing an OS user?
