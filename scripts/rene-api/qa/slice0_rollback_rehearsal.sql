-- REHEARSAL of supabase/rollback/20261127_101_api_maquina_ROLLBACK.sql (QA ONLY).
-- Identical to the committed rollback except: a QA-only guard, the NOTIFY and
-- COMMIT are replaced by end-state assertions and ROLLBACK. Nothing persists.
-- Expected result in the SQL Editor: "Success. No rows returned".
-- Rollback for 20261127_101_add_api_maquina_foundation.sql and
-- 20261130_201_exclude_assistente_from_escala_periodo.sql (René API, Slice 0).
--
-- Prefer the non-destructive kill switch first (see scripts/rene-api/qa_operacoes.sql):
--   update public.funcionarios set is_active = false where cargo = 'Assistente';
-- which stops every credential immediately and keeps the audit trail.
--
-- This full rollback DELETES the API audit trail and the René identity. It
-- aborts if René is referenced by any business row (e.g. a Slice 7 search-term
-- suggestion), so attributed history is never silently lost. Run as postgres.
begin;

do $$
begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception 'REHEARSAL_QA_ONLY: this project is not the configured René QA environment';
  end if;
end;
$$;

do $$
begin
  if exists (
    select 1 from public.estoque_termos_busca t
    join public.funcionarios f on f.id = t.sugerido_por
    where f.cargo = 'Assistente'
  ) then
    raise exception 'ROLLBACK_ABORTADO: Assistente identity is referenced by estoque_termos_busca; deactivate instead';
  end if;
end;
$$;

drop function if exists public.rene_status();
drop function if exists public.api_provisionar_credencial(text, text, text[], text, int, text);
drop function if exists public.api_revogar_credencial(text, text);
drop function if exists public.api_definir_limites(text, int, int);
drop function if exists public.api_autorizar(text);
drop function if exists public.api_registrar_auditoria(uuid, text, text, int, jsonb);
drop function if exists public.api_resposta_erro(text);
drop function if exists public.api_limpeza_oportunista();
drop function if exists public.api_token_da_requisicao();

drop table if exists public.api_auditoria;
drop table if exists public.api_falhas_autenticacao;
drop table if exists public.api_uso_janelas;
drop table if exists public.api_credencial_escopos;
drop table if exists public.api_credenciais;
drop table if exists public.api_endpoints;
drop table if exists public.api_escopos;
drop table if exists public.api_config;

-- Operational-exclusion triggers, wherever they were attached.
do $$
declare
  r record;
begin
  for r in
    select t.tgrelid::regclass as tabela
    from pg_trigger t
    where t.tgname = 'trg_bloquear_identidade_maquina' and not t.tgisinternal
  loop
    execute format('drop trigger trg_bloquear_identidade_maquina on %s', r.tabela);
  end loop;
end;
$$;
drop function if exists public.api_bloquear_identidade_maquina();

drop trigger if exists trg_assistente_sem_permissoes on public.funcionarios;
drop function if exists public.api_assistente_sem_permissoes();

drop trigger if exists trg_cargo_assistente_imutavel on public.funcionarios;
drop function if exists public.api_cargo_assistente_imutavel();

delete from public.funcionarios where cargo = 'Assistente';

alter table public.funcionarios drop constraint if exists funcionarios_assistente_sem_atributos_humanos;
alter table public.funcionarios drop constraint funcionarios_cargo_check;
alter table public.funcionarios
  add constraint funcionarios_cargo_check
  check (cargo in ('Vendedor', 'Caixa', 'Gerente', 'Administrador', 'Observador'));

-- list_active_employees back to its 20261127_001 (Observador) definition.
create or replace function public.list_active_employees()
returns table(funcionario_id uuid, nome text)
language sql
stable
security definer
set search_path to 'public'
as $$
    select
        f.id as funcionario_id,
        f.nome::text as nome
    from public.funcionarios f
    where f.is_active = true
      and f.cargo <> 'Observador'
    order by f.nome;
$$;

-- get_escala_periodo back to its 20261130_101 (Observador Escala exclusion)
-- definition, i.e. without the `f.cargo <> 'Assistente'` predicate added by
-- 20261130_201. Drift check first: if a later migration changed this
-- function, regenerate this section from the live definition instead.
create or replace function public.get_escala_periodo(p_session_token text, p_data_inicio date, p_data_fim date)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_caller_gestao boolean;
  v_pode_ver_gestao boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_data_fim < p_data_inicio or p_data_fim - p_data_inicio > 31 then
    raise exception using errcode = 'P0001', message = 'INTERVALO_INVALIDO';
  end if;

  select f.escala_grupo_gestao into v_caller_gestao
  from public.funcionarios f
  where f.id = v_ctx.id_funcionario;

  v_pode_ver_gestao := (v_ctx.cargo = 'Administrador' or coalesce(v_caller_gestao, false));

  return query
  select
    d.dia::date,
    f.id,
    f.nome::text,
    f.apelido::text,
    case
      when e.status = 'folga' then 'folga'
      when e.status = 'ferias' then 'ferias'
      when e.status = 'trabalho'
        then public.escala_classificar_turno(e.hora_inicio, e.hora_fim, h.abertura, h.fechamento)
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_inicio end as hora_inicio,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_fim end as hora_fim,
    fer.nome as feriado_nome,
    fer.abrangencia as feriado_abrangencia
  from generate_series(p_data_inicio, p_data_fim, interval '1 day') as d(dia)
  cross join public.funcionarios f
  cross join lateral public.loja_horario_do_dia(d.dia::date) h
  left join public.feriados fer on fer.data = d.dia::date
  left join public.escala_publicacoes ep
    on ep.mes_referencia = date_trunc('month', d.dia)::date and ep.ativa = true
  left join public.escala_entradas e
    on e.id_publicacao = ep.id and e.id_funcionario = f.id and e.data = d.dia::date
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.cargo <> 'Observador'
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;

-- Rehearsal end-state assertions (instead of NOTIFY/COMMIT).
do $$
declare
  v_src text;
begin
  assert not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                     where n.nspname = 'public' and (p.proname like 'api\_%' or p.proname like 'rene\_%')), 'R1 api_/rene_ functions left';
  assert not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                     where n.nspname = 'public' and c.relkind = 'r' and c.relname like 'api\_%'), 'R2 api_ tables left';
  assert not exists (select 1 from pg_trigger where tgname in ('trg_bloquear_identidade_maquina', 'trg_cargo_assistente_imutavel', 'trg_assistente_sem_permissoes')), 'R3 triggers left';
  assert not exists (select 1 from public.funcionarios where cargo = 'Assistente'), 'R4 Assistente row left';
  assert not exists (select 1 from pg_constraint where conname = 'funcionarios_assistente_sem_atributos_humanos'), 'R5 shape constraint left';
  assert (select pg_get_constraintdef(oid) from pg_constraint where conname = 'funcionarios_cargo_check') not like '%Assistente%'
     and (select pg_get_constraintdef(oid) from pg_constraint where conname = 'funcionarios_cargo_check') like '%Observador%', 'R6 cargo check not restored to the Card #48 definition';
  select prosrc into v_src from pg_proc where oid = 'public.list_active_employees()'::regprocedure;
  assert v_src like '%f.cargo <> ''Observador''%' and v_src not like '%Assistente%', 'R7 list_active_employees not restored';
  assert has_function_privilege('anon', 'public.list_active_employees()', 'execute'), 'R7 list_active_employees grant lost';
  select prosrc into v_src from pg_proc where oid = 'public.get_escala_periodo(text,date,date)'::regprocedure;
  assert md5(regexp_replace(v_src, '\s+', '', 'g')) = '86c757ef03d3c84fb7aad66f8c28949d', 'R8 get_escala_periodo not restored to the 20261130_101 (Production) body';
  assert has_function_privilege('anon', 'public.get_escala_periodo(text,date,date)', 'execute'), 'R8 get_escala_periodo grant lost';
  assert (select count(*) from public.list_observadores()) = 2, 'R9 Observador accounts affected';
  assert exists (select 1 from pg_proc where proname = 'assert_not_observador'), 'R9 Observador guard affected';
end;
$$;

rollback;
