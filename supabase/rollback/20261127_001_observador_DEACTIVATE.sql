-- =============================================================================
-- DEACTIVATION procedure for Observador accounts
-- (companion to supabase/migrations/20261127_001_add_observador_role.sql)
--
-- NOT a migration. Lives outside supabase/migrations/ and is never picked up
-- by migration tooling. Run manually and deliberately, once, against the
-- intended project. See supabase/rollback/20261127_001_observador_ROLLBACK_GUIDE.md
-- for when to use this script instead of the full rollback.
--
-- Use when: one or both Observador accounts have generated dependent
-- historical records (termos_aceite, estoque_termos_busca suggestions, ...),
-- so the full rollback's DELETE would be rejected by foreign keys.
--
-- What it does (single transaction, all-or-nothing):
--   1. Resolves the target accounts from the explicit list below, requiring
--      every listed account to exist exactly once with cargo = 'Observador'.
--   2. Sets funcionarios.is_active = false for those accounts only.
--   3. Revokes (revogado_em = now()) every still-open session of those
--      accounts only.
--   4. Asserts the end state and aborts the whole transaction otherwise.
--
-- Why this cuts off access, including already-issued tokens:
--   * Every session-taking RPC authorizes through
--     public.get_valid_employee_session_context (directly or via
--     treinamento_exigir_admin / *_exigir_gestor), which requires BOTH
--     s.revogado_em is null AND f.is_active = true. Either change alone
--     invalidates the token; this script applies both.
--   * public.verify_pin requires f.is_active = true, so the PIN can no
--     longer start a new session.
--   * public.list_observadores and public.list_active_employees both filter
--     on is_active = true, so the accounts disappear from both selectors.
--
-- What it deliberately does NOT change:
--   * No row is deleted. All historical records (termos_aceite, suggested
--     search terms, session audit rows, ...) are preserved and keep their
--     foreign keys to the deactivated funcionarios rows.
--   * cargo, token_pin, capability flags, the funcionarios_cargo_check
--     constraint, assert_not_observador, list_observadores and every
--     guarded RPC stay exactly as the migration left them. The Observador
--     guard therefore keeps protecting all write RPCs.
--
-- Reactivation (if ever needed) is a deliberate, separate decision:
--   update public.funcionarios set is_active = true where id = '<uuid>';
-- Revoked sessions stay revoked; the user simply logs in again.
--
-- To target a single account, remove the other name from v_alvos below.
-- =============================================================================

begin;

do $$
declare
  -- Explicit target list. Edit only this line to narrow the scope.
  v_alvos constant text[] := array['Benjamin', 'Daniel'];

  v_ids        uuid[];
  v_encontrados int;
  v_sessoes    int;
  v_restantes  int;
begin
  -- 1. Lock, then resolve, exactly the intended rows. (FOR UPDATE cannot be
  -- combined with an aggregate, so the lock is taken in its own statement.)
  perform 1
    from public.funcionarios f
   where f.cargo = 'Observador'
     and f.nome = any (v_alvos)
     and f.apelido::text = f.nome
   for update;

  select array_agg(f.id order by f.nome), count(*)
    into v_ids, v_encontrados
    from public.funcionarios f
   where f.cargo = 'Observador'
     and f.nome = any (v_alvos)
     and f.apelido::text = f.nome;

  if v_encontrados is distinct from cardinality(v_alvos) then
    raise exception 'OBSERVADOR_DEACTIVATE: expected % Observador account(s) %, found %',
      cardinality(v_alvos), v_alvos, coalesce(v_encontrados, 0);
  end if;

  -- 2. Deactivate (idempotent: already-inactive rows are left as they are).
  update public.funcionarios
     set is_active = false
   where id = any (v_ids)
     and is_active = true;

  -- 3. Revoke every still-open session of the target accounts.
  update public.sessoes_funcionario
     set revogado_em = now()
   where id_funcionario = any (v_ids)
     and revogado_em is null;
  get diagnostics v_sessoes = row_count;

  -- 4. Assert the end state.
  if exists (select 1 from public.funcionarios
              where id = any (v_ids) and is_active) then
    raise exception 'OBSERVADOR_DEACTIVATE: an account is still active';
  end if;

  select count(*) into v_restantes
    from public.sessoes_funcionario
   where id_funcionario = any (v_ids)
     and revogado_em is null;
  if v_restantes <> 0 then
    raise exception 'OBSERVADOR_DEACTIVATE: % session(s) still unrevoked', v_restantes;
  end if;

  if exists (select 1 from public.list_observadores() o
              where o.funcionario_id = any (v_ids))
     or exists (select 1 from public.list_active_employees() e
                 where e.funcionario_id = any (v_ids)) then
    raise exception 'OBSERVADOR_DEACTIVATE: account still listed in a login selector';
  end if;

  raise notice 'OBSERVADOR_DEACTIVATE ok: % account(s) deactivated, % session(s) revoked',
    v_encontrados, v_sessoes;
end;
$$;

commit;
