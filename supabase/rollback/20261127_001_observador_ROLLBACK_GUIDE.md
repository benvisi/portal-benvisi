# Observador (Card #48) — rollback guide

Companion to `supabase/migrations/20261127_001_add_observador_role.sql`
and `supabase/migrations/20261130_101_exclude_observador_from_escala_periodo.sql`
(which keeps Observador out of the store-wide Escala).
Nothing in this directory is a migration or is run automatically.

There are two procedures. Which one applies depends on whether the
Observador accounts have generated dependent records.

| | Scenario A — full rollback | Scenario B — deactivation |
|---|---|---|
| File | `20261127_001_add_observador_role_ROLLBACK.sql` | `20261127_001_observador_DEACTIVATE.sql` |
| When | Neither account has dependent records (normally: never logged in) | Any account has dependent records |
| Effect | Removes the accounts and reverts every schema change of both migrations | Disables the accounts; schema and history unchanged |
| Destructive | Deletes the two `funcionarios` rows (cascades their sessions) | Nothing deleted |
| Transaction | Single `begin … commit` | Single `begin … commit` |

## Step 0 — decide which scenario applies (read-only)

```sql
with o as (
  select id from public.funcionarios where cargo = 'Observador'
)
select
  (select count(*) from public.termos_aceite        where id_funcionario in (select id from o)) as termos_aceite,
  (select count(*) from public.estoque_termos_busca where sugerido_por   in (select id from o)) as termos_sugeridos,
  (select count(*) from public.turno_presenca       where id_funcionario in (select id from o)) as turno_presenca,
  (select count(*) from public.sessoes_funcionario  where id_funcionario in (select id from o)) as sessoes;
```

- All of `termos_aceite`, `termos_sugeridos`, `turno_presenca` are 0 →
  Scenario A is possible. (`sessoes` rows cascade and do not block it.)
- Any of them > 0 → use Scenario B. Scenario A would fail on the foreign
  keys `termos_aceite.id_funcionario` (RESTRICT) or
  `estoque_termos_busca.sugerido_por` (NO ACTION); being transactional, it
  would abort without partial changes, but it would not complete.

These are the only tables an Observador can write to: `termos_aceite`
(`accept_termo`, part of the normal login flow) and `estoque_termos_busca`
(`sugerir_termo_busca`, the one permitted mutation), plus their own
`sessoes_funcionario` rows. Every other write RPC rejects Observador with
`OBSERVADOR_SOMENTE_LEITURA`.

## Scenario A — full rollback

1. Re-run the drift check: the 21 RPC bodies in the rollback file (section 4)
   and `get_escala_periodo` (section 5) are the pre-migration snapshot.
   Compare with SQL comments stripped: production stores some bodies
   without the comments present in the repository files. If any later
   migration changed one of those RPCs, the rollback must be regenerated
   first or it would revert that later change.
2. Run the file in one transaction (`psql -X -v ON_ERROR_STOP=1 -f …`, or
   as one batch in the SQL editor / MCP).
3. Verify: no `Observador` rows, the 4-value `funcionarios_cargo_check`,
   `get_escala_periodo` without the `cargo <> 'Observador'` predicate,
   no `assert_not_observador` / `list_observadores`.

Then revert the frontend (the `/observador` route) in a normal deploy.

## Scenario B — deactivation

1. Edit only the `v_alvos` array in the script if a single account is the
   target (default: both).
2. Run the file in one transaction (as above). It aborts unless every
   listed account exists exactly once with `cargo = 'Observador'`, and it
   asserts its own end state before committing.
3. Result:
   - `is_active = false` on the target accounts.
   - All their open sessions get `revogado_em = now()`.
   - Already-issued tokens stop working immediately: every session RPC
     authorizes through `get_valid_employee_session_context`, which
     requires both `revogado_em is null` and `f.is_active = true`.
   - New logins fail (`verify_pin` requires `is_active`), and the accounts
     disappear from `list_observadores` and `list_active_employees`.
   - All history is kept; the Observador guard and schema stay in place.
- `get_escala_periodo` keeps its Observador exclusion; deactivated accounts
  are also filtered out by `is_active`, so Scenario B needs no Escala step.

The frontend can stay deployed; `/observador` simply shows no accounts.
A browser that still holds a revoked token gets no data from any RPC:
RPCs raise `INVALID_SESSION` (and `useSessionErrorHandler` clears the
local session and returns to login) or return nothing for an invalid
session.

Reactivation is a separate, deliberate decision:
`update public.funcionarios set is_active = true where id = '<uuid>';`

## Verification status (2026-11-30)

- Step 0 and Scenario A sections 1–2 were exercised in QA inside a
  rolled-back transaction: with existing Observador history, section 1 is
  refused by the `estoque_termos_busca.sugerido_por` foreign key and no row
  is deleted, i.e. the documented safe-failure path into Scenario B.
- Sections 3–5 (function drops and the 22 restored bodies) have **not been
  executed** in any environment. They are verified by hash only: every
  restored body matches the live production snapshot (whitespace-normalized
  md5; `get_escala_periodo` compared with SQL comments stripped).
- QA is not a valid target for an exact rollback rehearsal: it also carries
  `20261127_101_add_api_maquina_foundation` (cargo `Assistente`, a 6-value
  cargo constraint, an Assistente exclusion in `list_active_employees`).
  There, section 2 fails on the Assistente row and section 4 would drop the
  Assistente exclusion. Production has none of this.
- Scenario B (deactivation) was executed end to end in QA inside a
  rolled-back transaction and passed.
