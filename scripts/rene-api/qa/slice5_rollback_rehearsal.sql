-- REHEARSAL of supabase/rollback/20261201_201_rene_operacoes_ROLLBACK.sql (QA ONLY). Ends with ROLLBACK.
-- Expected: "Success. No rows returned".
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then raise exception 'REHEARSAL_QA_ONLY'; end if;
end $$;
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
    and f.cargo <> 'Assistente'
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;

create or replace function public.get_lista_vez_estado(
  p_session_token text
)
returns table (
  id_funcionario uuid,
  nome text,
  status text,
  ordem int,
  iniciado_em timestamptz,
  id_atendimento uuid,
  id_funcionario_iniciador uuid,
  prazo_provisorio_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_dia date;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_dia := (now() at time zone 'America/Manaus')::date;

  return query
    select
      f.id_funcionario,
      coalesce(nullif(btrim(fu.apelido::text), ''), fu.nome::text) as nome,
      case
        when f.disponivel then 'disponivel'
        when a.status = 'finalizando' then 'finalizando'
        else 'em_atendimento'
      end as status,
      case
        when f.disponivel then
          row_number() over (partition by f.disponivel order by f.posicao asc)::int
        else null
      end as ordem,
      case when a.status = 'ativo' then a.iniciado_em else null end as iniciado_em,
      case when a.status in ('ativo', 'finalizando') then a.id else null end as id_atendimento,
      case when a.status = 'ativo' then a.id_funcionario_iniciador else null end
        as id_funcionario_iniciador,
      case
        when a.status = 'ativo' then
          a.iniciado_em + make_interval(
            secs => case when a.id_funcionario_iniciador <> a.id_funcionario then 60 else 20 end
          )
        else null
      end as prazo_provisorio_em
    from public.lista_vez_fila f
    join public.funcionarios fu on fu.id = f.id_funcionario
    left join public.atendimentos a
      on a.id_funcionario = f.id_funcionario and a.status in ('ativo', 'finalizando')
    where f.dia_manaus = v_dia
      and f.na_fila = true
    order by f.disponivel desc, f.posicao asc;
end;
$$;

drop function if exists public.rene_escala(date, date);
drop function if exists public.rene_presenca(date, date);
drop function if exists public.rene_lista_vez(date);
drop function if exists public.rene_limpeza(date, date);
drop function if exists public.rene_organizacao(date);
drop function if exists public.rene_operacoes_controles();
drop function if exists public.api_janela_valida(date, date, integer, integer);
drop function if exists public.escala_periodo_dados(date, date, boolean);
drop function if exists public.lista_vez_estado_dados();

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('escala', 'operacoes'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('escala', 'operacoes'));
delete from public.api_credencial_escopos where escopo in ('escala', 'operacoes');
delete from public.api_endpoints where escopo in ('escala', 'operacoes');
delete from public.api_escopos where codigo in ('escala', 'operacoes');
do $$ begin
  assert not exists (select 1 from pg_proc where proname in ('rene_escala', 'rene_presenca', 'rene_lista_vez', 'rene_limpeza', 'rene_organizacao',
                     'rene_operacoes_controles', 'api_janela_valida', 'escala_periodo_dados', 'lista_vez_estado_dados')), 'R1 Slice 5 functions left';
  assert not exists (select 1 from public.api_escopos where codigo in ('escala', 'operacoes')), 'R2 scopes left';
  assert (select md5(regexp_replace(regexp_replace(prosrc, '--[^\n]*', '', 'g'), '\s+', '', 'g')) from pg_proc where oid = 'public.get_lista_vez_estado(text)'::regprocedure)
         = '834db0ec2071cb2e0bef59499aba9586', 'R3 get_lista_vez_estado not restored to the Production body';
  assert (select prosrc like '%f.cargo <> ''Assistente''%' and prosrc like '%from generate_series%' from pg_proc where oid = 'public.get_escala_periodo(text,date,date)'::regprocedure),
         'R4 get_escala_periodo not restored to the 20261130_201 body';
  assert (select proacl::text = '{postgres=X/postgres,anon=X/postgres}' and provolatile = 's' and prosecdef from pg_proc where oid = 'public.get_escala_periodo(text,date,date)'::regprocedure)
     and (select proacl::text = '{postgres=X/postgres,anon=X/postgres}' and provolatile = 's' and prosecdef from pg_proc where oid = 'public.get_lista_vez_estado(text)'::regprocedure), 'R5 contracts';
  assert exists (select 1 from pg_proc where proname = 'rene_checklist_conformidade'), 'R6 earlier slices affected';
end $$;
rollback;
