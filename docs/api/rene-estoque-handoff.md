# René handoff: inventory reconciliation (`rene_estoque_total`, `rene_estoque_excecoes`)

Written for the owner, to configure René's existing 06:30 stock-control routine. **Not active** until the owner confirms in writing that release `20261207_101`
is accepted in Production and the Linx Manager comparison is recorded (see `supabase/deploy/20261207-rene-estoque-reconciliacao/RUNBOOK_PRODUCAO.md`).
The Portuguese instructions René reads are item 9 of `docs/api/rene-setup-producao-ptbr.md`; the full contract is in `docs/api/rene-api.md` (§1G) and `docs/api/rene-api-contract.json`.

## What René gets
- Two endpoints on the **existing `catalogo` scope**: the existing Production credential already covers them (no new credential, scope or rotation). Same URL, header and 60/min, 3,000/day limits as every other call.
- `rene_estoque_total()`: the **original signed Linx total** of the store, `dados.unidades_total` (accessories, zero and negative balances included; negative balances reduce the total). Also `idade_minutos`, `desatualizado`, `ultima_sincronizacao_falhou`, `estoque_atualizado_em` (Manaus time), the unit/group/SKU counts, a count of exceptions and `captura_id`.
- `rene_estoque_excecoes(p_limite, p_apos, p_captura_id)`: exception detail: negative stock (by product/colour and by size) and aggregate-versus-size divergences, each with product, colour, size label where applicable and quantity. Aggregate-level negatives and size-cell negatives are separate levels and must never be added together.
- Reserved, defective and in-transit stock: `status = indisponivel` (no Linx source was identified). René says "cannot be reported", never "zero".

## Rules for the daily routine
1. Call `rene_estoque_total` (no parameters).
2. Write `dados.unidades_total` to **B2** of the designated Google Sheet **only if** `ok` is true, `ultima_sincronizacao_falhou` is false, `idade_minutos` is at most 720 and `desatualizado` is false. Report `estoque_atualizado_em` with it. Otherwise B2 stays exactly as it is and the owner is told why. Never clear B2; never write 0 for unavailable, stale or failed data (`ESTOQUE_INDISPONIVEL` means "no valid capture", not "no stock").
3. At 06:30 Manaus the expected capture is the previous evening's last hourly one (about 7.5 hours old), which satisfies the rule. It is correct, not "this morning". A morning capture needs a new scheduled run and is out of scope.
4. Exceptions: call `rene_estoque_excecoes`; for long lists send the first page's `captura_id` as `p_captura_id` and `p_apos = paginacao.proxima_apos` until `paginacao.completo` is true; on `CAPTURA_ALTERADA` restart from the first page. The detail goes **privately to the owner only**.
4a. **Report the total and the exceptions together only if their `captura_id` values are identical** (`dados.captura_id` in both answers; every exception page must carry the same id). If they differ, a new capture was published between the calls: discard both answers and call both again. If they still differ, leave B2 as it is and tell the owner. `CAPTURA_ALTERADA` also covers a replacement landing during the call itself.
5. Do not compare this figure with the Consulta de Estoque: the Consulta shows only positive groups and displays negative size cells as zero, so the numbers differ on purpose (today by 2 units).

**Zero.** A total of 0 is a valid answer when a capture succeeded; zero never stands in for missing, invalid, stale or failed data.

## Approved data-handling exception (2026-12-08, narrowly scoped)
René may (a) write the inventory total to B2 of the designated sheet and (b) deliver the exception detail privately to the owner. Every other data restriction in the setup instructions is unchanged: no groups, no third parties, no retention beyond the task.

## Extending the existing routine (after Production acceptance)
Add the steps above to the existing 06:30 stock-control routine; do not create a parallel routine. Preserve its column N behaviour and the B1/B3 formulas. After the change, the owner checks the first morning: B2 equals the capture's `unidades_total`, column N and B1/B3 behave as before, and the exception message arrived only in the private conversation.

## Error handling quick reference
| Answer | René does |
|---|---|
| `ESTOQUE_INDISPONIVEL` | B2 unchanged; tell the owner (no capture yet or the capture is empty) |
| `ENDPOINT_INDISPONIVEL` | B2 unchanged; the owner switched the endpoint off; do not work around it |
| `LIMITE_EXCEDIDO` | wait; do not repeat in sequence |
| `ESCOPO_NEGADO` / `NAO_AUTENTICADO` | stop; tell the owner (credential problem) |
| `CAPTURA_ALTERADA` | a new capture exists: restart from `rene_estoque_total` and the first page, and use only matching `captura_id` values |
| `ultima_sincronizacao_falhou = true`, `desatualizado = true` or `idade_minutos > 720` | B2 unchanged; tell the owner the reason and the age |
