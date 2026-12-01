begin;

-- =============================================================================
-- Observador (Card #48): keep Observador out of the store-wide Escala.
--
-- get_escala_periodo builds its rows from `funcionarios cross join` the date
-- range, filtered only by is_active, cargo <> 'Administrador' and the Gestão
-- visibility rule. Observador rows are active and not Administrador, so
-- without this change every employee would see Benjamin and Daniel listed as
-- "A confirmar" on every day, even though they can never hold an Escala
-- entry (no escala_nome_planilha, see 20261127_001).
--
-- Body: the live production definition captured after
-- 20261130_001_escala_feriado_fechado_e_configuracao_dezembro_2026
-- (functionally identical to that migration; comments were stripped when it
-- was applied), with exactly one added predicate:
--     and f.cargo <> 'Observador'
-- Observadores can still call this function and consult the Escala (the
-- caller only needs a valid session); they just never appear as rows.
--
-- Ordering: must sort after 20261130_001, which also redefines this
-- function; otherwise a replay in filename order would drop the exclusion.
-- Rollback: supabase/rollback/20261127_001_add_observador_role_ROLLBACK.sql
-- (section 5) restores the pre-change body.
-- =============================================================================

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

-- Unchanged grants (CREATE OR REPLACE keeps them; restated to match
-- 20261130_001 exactly).
revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;

commit;
