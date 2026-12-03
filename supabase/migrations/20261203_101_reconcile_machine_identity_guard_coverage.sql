-- =============================================================================
-- René API: reconcile machine-identity guard coverage (20261203_101)
-- Requires 20261127_101 (the guard function api_bloquear_identidade_maquina and
-- the trg_bloquear_identidade_maquina triggers). Idempotent; changes no data.
--
-- Why. 20261127_101 installs trg_bloquear_identidade_maquina on every table that
-- has a foreign key to funcionarios, discovered from the catalog AT INSTALL TIME.
-- A table created later (for example produto_imagem_eventos_admin from
-- 20261201_002, when the migrations are built in filename order) is therefore not
-- covered, and the foundation test (B4) reports it. In Production the table
-- already exists when 20261127_101 runs, so it is covered there and this migration
-- changes nothing; it exists so that every installation order ends in the same,
-- fully covered state, and so that a later release can be reconciled by re-running it.
--
-- What it does. For every funcionarios foreign-key column (same selection as the
-- foundation and as supabase/tests/api_maquina_foundation.sql B4: the reserved
-- estoque_termos_busca.sugerido_por and the credential owner api_credenciais are
-- excluded) it makes sure the table's guard trigger names that column. A table
-- without the trigger gets it; a trigger that misses a column is replaced by one
-- that names the union of its columns and the foreign-key columns (never narrower);
-- a table that is already fully covered is left untouched. It ends by failing the
-- migration if any column is still uncovered.
--
-- Rollback: supabase/rollback/20261203_101_reconcile_machine_identity_guard_coverage_ROLLBACK.sql
-- (removes the marker comment only; the guards themselves are a safety property and
-- 20261127_101's rollback removes every one of them).
-- =============================================================================

begin;

do $$
declare
  r record;
  v_existentes text[];
  v_colunas text[];
  v_restantes int;
begin
  if to_regprocedure('public.api_bloquear_identidade_maquina()') is null then
    raise exception 'ABORTADO: 20261127_101 (api_bloquear_identidade_maquina) is not installed';
  end if;

  for r in
    select c.conrelid as oid_tabela,
           c.conrelid::regclass::text as tabela,
           array_agg(distinct a.attname::text) as colunas
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
    where c.contype = 'f'
      and c.confrelid = 'public.funcionarios'::regclass
      and c.conrelid <> 'public.funcionarios'::regclass
      and c.conrelid is distinct from to_regclass('public.api_credenciais')::oid
      and not (c.conrelid is not distinct from to_regclass('public.estoque_termos_busca')::oid and a.attname = 'sugerido_por')
    group by c.conrelid
  loop
    select string_to_array(rtrim(encode(t.tgargs, 'escape'), '\000'), '\000')
      into v_existentes
    from pg_trigger t
    where t.tgrelid = r.oid_tabela and t.tgname = 'trg_bloquear_identidade_maquina' and not t.tgisinternal;

    if v_existentes is not null and r.colunas <@ v_existentes then
      continue;  -- already fully covered
    end if;

    select array_agg(distinct x order by x) into v_colunas
    from unnest(r.colunas || coalesce(v_existentes, '{}'::text[])) x;

    if v_existentes is not null then
      execute format('drop trigger trg_bloquear_identidade_maquina on %s', r.tabela);
    end if;
    execute format(
      'create trigger trg_bloquear_identidade_maquina before insert or update of %s on %s '
      'for each row execute function public.api_bloquear_identidade_maquina(%s)',
      (select string_agg(quote_ident(x), ', ' order by x) from unnest(v_colunas) x),
      r.tabela,
      (select string_agg(quote_literal(x), ', ' order by x) from unnest(v_colunas) x)
    );
  end loop;

  select count(*) into v_restantes
  from pg_constraint c
  join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
  where c.contype = 'f'
    and c.confrelid = 'public.funcionarios'::regclass
    and c.conrelid <> 'public.funcionarios'::regclass
    and c.conrelid is distinct from to_regclass('public.api_credenciais')::oid
    and not (c.conrelid is not distinct from to_regclass('public.estoque_termos_busca')::oid and a.attname = 'sugerido_por')
    and not exists (
      select 1 from pg_trigger t
      where t.tgrelid = c.conrelid and t.tgname = 'trg_bloquear_identidade_maquina'
        and a.attname::text = any(string_to_array(rtrim(encode(t.tgargs, 'escape'), '\000'), '\000'))
    );
  if v_restantes > 0 then
    raise exception 'ABORTADO: % funcionarios foreign-key column(s) remain uncovered by the machine-identity guard', v_restantes;
  end if;
end;
$$;

-- Marker for the recovery report: the only effect that proves this migration ran (the coverage
-- itself is already complete in Production before it runs, so it cannot be probed).
comment on function public.api_bloquear_identidade_maquina()
  is 'Machine-identity guard. funcionarios foreign-key coverage reconciled by 20261203_101.';

commit;
