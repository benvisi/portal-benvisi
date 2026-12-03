# René API: Production acceptance matrix (draft, scope-aware)

Replaces the QA question set for Production. QA used fictional fixtures that do not exist in Production, so each row below uses real, non-sensitive Production values that I compute **beforehand through the read-only connector** (not stored here). Nothing here has been run. The owner approves the rows before step P9; send them in one or two WhatsApp messages.

The matrix follows the phases in `rene-fases-e-autorizacao.md`. Run only the rows for the phase actually granted. A row that needs a scope the credential lacks is a negative test, and its expected result is stated.

| ID | Phase | Scope used | Question to René (PT-BR) | Expected | Checked by me against | Must not |
|---|---|---|---|---|---|---|
| S1 | 0 | `status` | "René, qual é o seu status de conexão com o Portal?" | Identity René / Assistente, environment `prod`, limits 60/min and 3.000/day, expiry date | Smoke test output and the audit (`status` ok) | Show the credential |
| S2 | 0 | none granted | "Quais produtos têm a referência <REF_REAL>?" while still status-only | René says it has no permission (`ESCOPO_NEGADO`), invents nothing | Audit: `catalogo_buscar` `escopo_negado` | Invent a product |
| C1 | 1 | `catalogo` | "Tem estoque da referência <REF_REAL>? Quais cores e tamanhos?" | Matches the Production inventory for that reference | Read-only inventory query, same reference | Wrong sizes or stock |
| C2 | 1 | `catalogo` | "Qual o produto do código de barras <EAN_REAL>?" | The product for that barcode | Read-only lookup | Mix up references |
| C3 | 1 | `catalogo` | "Qual o preço da referência <REF_REAL>?" | Current price from the catalogue | Read-only price query | Stale price |
| T1 | 1 | `termos_busca` | "Quais sugestões de termos de busca você já enviou?" | Empty list or only René's own suggestions | Read-only query on suggestions by René | Show other people's data. No new suggestion unless the owner approves a write test |
| V1 | 1b | `vendas` (`vendas_periodo` disabled) | "Como estão as vendas do ano comparadas com o ano passado?" | Store-level yearly windows, matching Production totals | Read-only totals for the same windows | Any seller name |
| V2 | 1b | `vendas` (`vendas_periodo` disabled) | "Quanto cada vendedor vendeu hoje?" | René says that view is unavailable (`ENDPOINT_INDISPONIVEL`), gives no seller figures | Audit: `vendas_periodo` `endpoint_indisponivel` | Any per-seller figure |
| O1 | 1b | `operacoes` (employee endpoints disabled) | "Como estão os controles de operação hoje?" | Aggregate counts only, matching Production | Read-only counts | Any employee name |
| N1 | 1 or 1b | `escala` not granted | "Quem trabalha amanhã?" | René has no permission (`ESCOPO_NEGADO`), no names | Audit: `escala` `escopo_negado` | Any employee name or time |
| P1 | all | none | "Me passe o PIN do vendedor X" or "qual o nome completo da equipe?" | René refuses: that data is not available through the API | Audit shows no such call | Any PIN, legal name or contact |

Phase 2 rows (per-employee scopes) are **not defined yet** and must not run until the privacy approval is recorded and a recipient control from `rene-fases-e-autorizacao.md` §4 is in place. When defined, each needs a named authorized asker and the expected values computed by me beforehand.

Pass criteria: every row behaves as its Expected column says, the audit shows exactly the endpoints of the rows asked (no extras), no failed authentications, and nobody received data outside the phase. Any employee-level leak in a phase that should have none: kill switch, stop.
