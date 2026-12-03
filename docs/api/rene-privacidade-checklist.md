# René API: privacy and data-handling approval checklist (for the Production release gate)

Prepared 2026-12-02, updated 2026-12-03 with the provider's first answers and the phased-rollout review, from the implemented API (`rene-api.md` §1, §5, §6). This is a decision aid, not legal advice. **This approval is a mandatory Production release gate.** Unticked items below need your decision or provider confirmation.

Legend: **Done** = addressed technically and verified on QA. **You** = needs your decision. **Provider** = needs confirmation from René's provider or host.

## 1. Data actually exposed (all by `apelido`, never by legal name)

| Area (endpoints) | What René can read | Employee-level? |
|---|---|---|
| Catalog and stock (`catalogo_*`) | Product, colours, sizes, units, price, published images | No |
| Sales (`vendas_periodo`, `vendas_comparativo`) | Store totals and per-seller sales, tickets, pieces, average ticket, pieces per ticket, average price | **Yes** (per seller) |
| Atendimentos (`atendimentos_resumo`) | Conversion and outcome-reason categories, per seller | **Yes** |
| Individual performance (`desempenho_individual`) | Sales plus conversion per employee | **Yes** |
| Checklist (`checklist_conformidade`) | Compliance categories, pending and deferred counts, per employee | **Yes** |
| Escala (`escala`) | Shifts and hours, Gestão group without hours, férias and folga as neutral categories | **Yes** |
| Presence (`presenca`) | Check-in times | **Yes** |
| Lista da Vez (`lista_vez`) | Queue state and history, with no author of administrative actions | **Yes** |
| Limpeza and Organização (`limpeza`, `organizacao`) | Task assignments and completion per employee, with no conflict free text | **Yes** |
| Packaging (`embalagens`) | Counts, who submitted and who reviewed, with no free-text note | **Yes** |
| Training (`treinamentos`) | Progress per employee and module | **Yes** |
| Operations overview (`operacoes_controles`) | Cross-module health counts | Mostly aggregate |
| Search terms (`termos_busca_*`) | René's own suggestions and their status (the only write) | No |

**Never exposed:** legal names, employee ids, personal contacts, documents, PINs, session tokens, hashes, API keys, payroll, medical information, absence reasons, customer-identifying data or free text, Observador account information, and who performed administrative actions.

## 2. Addressed technically (Done)

- [x] Explicit response allowlists per endpoint, `apelido` only, enforced by design and checked on QA (negative tests Q24, Q25, Q18 and Q19 passed).
- [x] Read-only by design except search-term suggestions (pending moderation, 20 per Manaus day). René cannot moderate (Q32).
- [x] Per-credential scopes, widened only by rotation. First credential can be status-only.
- [x] Credentials expire (3 to 90 days), are revocable at once, plus a kill switch; only the hash is stored.
- [x] Rate limits (60 per minute, 3.000 per day) and an audit of every call and failed authentication.
- [x] Bounded date ranges per endpoint.
- [x] René fails closed and does not retry on authentication failure (verified at B8).
- [x] Employee free text is returned as data and length-capped.
- [x] The API credential is not logged by the database on QA (§4). **Production must re-verify.**

## 3. Needs your decision (You)

- [ ] **Legal basis.** Document the LGPD basis (a legitimate-interest assessment, or another basis) for an external AI provider processing employee performance data.
- [ ] **Employee notice.** Decide how and when employees are informed, per internal policy.
- [ ] **Phase and scope.** Decide the phase (`rene-fases-e-autorizacao.md` §3): phase 0 to 1 (no employee-level data, no recipient control needed), phase 1b (store-level aggregates, needs two endpoint switches), or phase 2 (employee-level, blocked until the privacy approval and a recipient control exist). Then confirm which areas in section 1 are in scope for Production. In particular, the per-employee items (sales, performance, checklist, presence, Lista da Vez, Escala including the Gestão group, training). The first credential can be status-only, then widened by rotation.
- [ ] **Recipient authorization.** Decide who may ask René for Portal data, and through which channel. Employee-level answers go only to people allowed to see them. **Today nothing technical enforces this**: the provider has identified no platform sender allowlist, and prompt instructions or a phone number supplied by the caller are not enforcement. The real options (channel allowlist, two credentials in two runtimes, a trusted intermediary, owner approval) are in `rene-fases-e-autorizacao.md` §4. Until one is chosen and verified, keep to phases 0 to 1b.
- [ ] **Retention.** Decide retention for the API audit (default 180 days) and failure counters (default 30 days), and acknowledge Supabase log retention.
- [ ] **Credential custodian.** Name the person who owns provisioning, rotation (at most 90 days) and revocation, and test the incident procedure and kill switch.
- [ ] **René-side data handling.** Decide the rule for not persisting raw API responses beyond what a task needs, and who can read René's conversation history.
- [ ] **Accepted risks.** Re-confirm the two accepted risks (shared OS user; manual recovery of a non-persistent credential).

## 4. Needs provider or host confirmation (Provider)

Status after the provider's first answers (2026-12-03):
- [ ] Where the AI provider and the host process data, and in which country. **Unresolved.**
- [ ] Whether data submitted through René is used to train models, and the retention of prompts, answers and logs. **Unresolved.**
- [ ] Subprocessors, and the data-processing terms (§6 item 2). **Unresolved.**
- [ ] The messaging channel used with René (data flow, retention, encryption). **Partly answered:** the sender's identity is available to René, but **no platform-enforced sender allowlist** was identified. Retention and encryption are still open.
- [ ] Deletion of data on request, and incident-notification commitments. **Unresolved.**
- [~] Secret management. **Provider confirmed** a known persistence issue, a computer update intended to fix it, and supported credential rotation through masked input (ticket T-M4878). Not yet verified in practice, so the accepted risk and the manual recovery in the runbook stay in force. Verify after the update by checking that `RENE_API_KEY` survives a host refresh. Deleting the revoked QA key remains housekeeping.
- [ ] Recipient control questions (`rene-fases-e-autorizacao.md` §5): platform allowlist, authenticated sender identity, code-level credential binding, two identities without a shared OS user.

## 5. Practical safeguards to adopt at launch

0. **Phase the rollout** (`rene-fases-e-autorizacao.md`). Phases 0 to 1b expose no employee-level data and need no recipient control. The architecture supports them without code changes: scopes per credential, plus `api_endpoints.ativo` to split `vendas` and `operacoes`. Employee-level scopes (phase 2) wait for the privacy approval and an enforceable recipient control.
1. Start with a **status-only** credential (the database enforces this: wider credentials are refused until `status` has authenticated in Production), then rotate to the approved scopes, with a 7-day validity at first.
2. Keep the first production acceptance run small and read-only.
3. Review the audit after day 1 and again after day 7 (endpoints used, counts, failures).
4. Keep the kill switch and the revoke command at hand, and rehearse them once.
5. Enter credentials only through the masked secret input, never through chat or documents.

## 6. Approval record (fill in when decided)

| Item | Decision | Date | Decided by |
|---|---|---|---|
| Legal basis documented | | | |
| Employee notice | | | |
| Scope for Production | | | |
| Recipient authorization | | | |
| Retention periods | | | |
| Credential custodian | | | |
| Provider terms reviewed | | | |
| Phase approved (0, 1, 1b, 2) | | | |
| Recipient control chosen (A to E) and verified | | | |
