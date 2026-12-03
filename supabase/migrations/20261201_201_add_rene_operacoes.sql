begin;

-- =============================================================================
-- Portal Benvisi API — Slice 5: operations (read-only): Escala, attendance
-- check-ins, Lista da Vez, Limpeza, Organização de Estoque and an
-- operational-controls overview.
--
-- Reuse without duplication (same pattern as Slice 1):
--   get_escala_periodo   -> escala_periodo_dados(inicio, fim, pode_ver_gestao)
--   get_lista_vez_estado -> lista_vez_estado_dados()
-- Bodies move VERBATIM minus the employee-session check (the Escala caller
-- now passes the Gestão-visibility decision in). The employee RPCs keep
-- their exact signatures, attributes, grants and behaviour (equivalence
-- asserted in supabase/tests/api_operacoes.sql against verbatim copies).
-- Organização reuses the existing internal estoque_organizacao_linhas_semana.
-- Limpeza mirrors the one-line "requires attention" rule of
-- get_limpeza_gerencial_mes (conflito / sem_candidato / bloqueada /
-- pending on a past day = atrasada).
--
-- René sees Escala with Administrador-equivalent visibility (Gestão group
-- included, approved). Gestão members' shift hours stay withheld exactly as
-- in the Portal. Observador and Assistente never appear (existing predicates).
-- Apelido only; no legal names, employee ids, atendimento ids, actors.
--
-- Endpoints:
--   rene_escala                 scope 'escala'
--   rene_presenca               scope 'escala'
--   rene_lista_vez              scope 'operacoes'
--   rene_limpeza                scope 'operacoes'
--   rene_organizacao            scope 'operacoes'
--   rene_operacoes_controles    scope 'operacoes'
-- Depends on 20261127_101, 20261130_201 (current get_escala_periodo body).
-- Rollback: supabase/rollback/20261201_201_rene_operacoes_ROLLBACK.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Internal data functions (SECURITY INVOKER, no grants).
-- -----------------------------------------------------------------------------
create or replace function public.escala_periodo_dados(p_data_inicio date, p_data_fim date, p_pode_ver_gestao boolean)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable
 set search_path to 'public'
as $function$
declare
  v_pode_ver_gestao boolean := coalesce(p_pode_ver_gestao, false);
begin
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

create or replace function public.lista_vez_estado_dados()
 returns table(id_funcionario uuid, nome text, status text, ordem integer, iniciado_em timestamp with time zone, id_atendimento uuid, id_funcionario_iniciador uuid, prazo_provisorio_em timestamp with time zone)
 language plpgsql
 stable
 set search_path to 'public'
as $function$
declare
  v_dia date;
begin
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
    case when f.disponivel then row_number() over (partition by f.disponivel order by f.posicao asc)::int else null end as ordem,
    case when a.status = 'ativo' then a.iniciado_em else null end as iniciado_em,
    case when a.status in ('ativo', 'finalizando') then a.id else null end as id_atendimento,
    case when a.status = 'ativo' then a.id_funcionario_iniciador else null end as id_funcionario_iniciador,
    case when a.status = 'ativo' then a.iniciado_em + make_interval(
      secs => case when a.id_funcionario_iniciador <> a.id_funcionario then 60 else 20 end
    ) else null end as prazo_provisorio_em
  from public.lista_vez_fila f
  join public.funcionarios fu on fu.id = f.id_funcionario
  left join public.atendimentos a on a.id_funcionario = f.id_funcionario and a.status in ('ativo', 'finalizando')
  where f.dia_manaus = v_dia and f.na_fila = true
  order by f.disponivel desc, f.posicao asc;
end;
$function$;

revoke all on function public.escala_periodo_dados(date, date, boolean) from public, anon, authenticated, service_role;
revoke all on function public.lista_vez_estado_dados() from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 2. Employee RPCs: same signatures/attributes/grants; session check and
--    Gestão-visibility rule unchanged.
-- -----------------------------------------------------------------------------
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
  select d.data, d.id_funcionario, d.nome, d.apelido, d.secao, d.hora_inicio, d.hora_fim, d.feriado_nome, d.feriado_abrangencia
  from public.escala_periodo_dados(p_data_inicio, p_data_fim, v_pode_ver_gestao) with ordinality as d
  order by d.ordinality;
end;
$function$;

create or replace function public.get_lista_vez_estado(p_session_token text)
 returns table(id_funcionario uuid, nome text, status text, ordem integer, iniciado_em timestamp with time zone, id_atendimento uuid, id_funcionario_iniciador uuid, prazo_provisorio_em timestamp with time zone)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  return query
  select d.id_funcionario, d.nome, d.status, d.ordem, d.iniciado_em, d.id_atendimento, d.id_funcionario_iniciador, d.prazo_provisorio_em
  from public.lista_vez_estado_dados() with ordinality as d
  order by d.ordinality;
end;
$function$;

-- -----------------------------------------------------------------------------
-- 3. API catalog.
-- -----------------------------------------------------------------------------
insert into public.api_escopos (codigo, descricao) values
  ('escala', 'Escala (incluindo o grupo Gestão) e registros de início de atividades'),
  ('operacoes', 'Lista da Vez, Limpeza, Organização de Estoque e controles operacionais');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('escala', 'escala', array['data_inicio', 'data_fim']),
  ('presenca', 'escala', array['data_inicio', 'data_fim']),
  ('lista_vez', 'operacoes', array['data']),
  ('limpeza', 'operacoes', array['data_inicio', 'data_fim']),
  ('organizacao', 'operacoes', array['semana_inicio']),
  ('operacoes_controles', 'operacoes', '{}');

-- Internal: explicit Manaus date window, inicio <= fim <= today + p_futuro_dias,
-- at most p_max_dias days. Returns false when invalid.
create or replace function public.api_janela_valida(p_inicio date, p_fim date, p_max_dias integer, p_futuro_dias integer default 0)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select p_inicio is not null and p_fim is not null and p_inicio <= p_fim
     and p_fim <= (now() at time zone 'America/Manaus')::date + p_futuro_dias
     and p_fim - p_inicio + 1 <= p_max_dias;
$$;

revoke all on function public.api_janela_valida(date, date, integer, integer) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 4. Endpoints.
-- -----------------------------------------------------------------------------

-- Escala: up to 31 days, may extend up to 62 days into the future (published
-- schedules). One row per day per employee, ordered by day then apelido.
create or replace function public.rene_escala(p_data_inicio date default null, p_data_fim date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_itens jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('escala');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  if not public.api_janela_valida(p_data_inicio, p_data_fim, 31, 62) then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'escala', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'data', e.data,
           'vendedor', e.apelido,
           'secao', e.secao,
           'hora_inicio', e.hora_inicio,
           'hora_fim', e.hora_fim,
           'feriado', e.feriado_nome
         ) order by e.data, e.apelido), '[]'::jsonb), count(*)::integer
  into v_itens, v_n
  from public.escala_periodo_dados(p_data_inicio, p_data_fim, true) e;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'escala', 'ok', v_n, v_params);
  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'data_inicio', p_data_inicio, 'data_fim', p_data_fim, 'itens', v_itens,
      'meses_publicados', (select coalesce(jsonb_agg(jsonb_build_object('mes', ep.mes_referencia, 'publicado_em', ep.publicado_em)
                                                     order by ep.mes_referencia), '[]'::jsonb)
                           from public.escala_publicacoes ep
                           where ep.ativa and ep.mes_referencia between date_trunc('month', p_data_inicio)::date and p_data_fim)
    ),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1)
  );
end;
$$;

-- Attendance check-ins ("Iniciar atividades" / turno_presenca): first and
-- last check-in per employee per Manaus day. Up to 31 days, not future.
create or replace function public.rene_presenca(p_data_inicio date default null, p_data_fim date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_itens jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('presenca');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  if not public.api_janela_valida(p_data_inicio, p_data_fim, 31, 0) then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'presenca', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'data', x.dia, 'vendedor', x.apelido, 'primeiro_registro_em', x.primeiro, 'ultimo_registro_em', x.ultimo, 'registros', x.n
         ) order by x.dia, x.apelido), '[]'::jsonb), count(*)::integer
  into v_itens, v_n
  from (
    select (t.checked_in_at at time zone 'America/Manaus')::date as dia, f.apelido::text as apelido,
           min(t.checked_in_at) as primeiro, max(t.checked_in_at) as ultimo, count(*)::integer as n
    from public.turno_presenca t
    join public.funcionarios f on f.id = t.id_funcionario
    where f.cargo not in ('Observador', 'Assistente')
      and (t.checked_in_at at time zone 'America/Manaus')::date between p_data_inicio and p_data_fim
    group by 1, 2
  ) x;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'presenca', 'ok', v_n, v_params);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim, 'itens', v_itens),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

-- Lista da Vez: live state (today only, Portal rules) and the day's
-- membership events (who left/re-entered/was removed — no actor).
create or replace function public.rene_lista_vez(p_data date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_dia date := coalesce(p_data, (now() at time zone 'America/Manaus')::date);
  v_params jsonb := jsonb_build_object('data', p_data);
  v_estado jsonb;
  v_eventos jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('lista_vez');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  if v_dia > v_hoje or v_dia < v_hoje - 366 then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'lista_vez', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  if v_dia = v_hoje then
    select coalesce(jsonb_agg(jsonb_build_object(
             'vendedor', fu.apelido::text, 'status', s.status, 'ordem', s.ordem,
             'em_atendimento_desde', s.iniciado_em
           ) order by s.ordinality), '[]'::jsonb)
    into v_estado
    from public.lista_vez_estado_dados() with ordinality as s
    join public.funcionarios fu on fu.id = s.id_funcionario;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('em', e.criado_em, 'vendedor', f.apelido::text, 'tipo', e.tipo)
                            order by e.criado_em, e.id), '[]'::jsonb), count(*)::integer
  into v_eventos, v_n
  from public.lista_vez_eventos e
  join public.funcionarios f on f.id = e.id_funcionario
  where e.dia_manaus = v_dia;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'lista_vez', 'ok', coalesce(jsonb_array_length(v_estado), 0) + v_n, v_params);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('data', v_dia, 'estado_atual', v_estado, 'eventos', v_eventos),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

-- Limpeza: assignments and completion in a window (up to 62 days, may
-- include up to 31 future days), summary and open sync failures.
create or replace function public.rene_limpeza(p_data_inicio date default null, p_data_fim date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_itens jsonb;
  v_resumo jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('limpeza');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  if not public.api_janela_valida(p_data_inicio, p_data_fim, 62, 31) then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'limpeza', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  with a as (
    select l.*, f.apelido::text as apelido, fc.apelido::text as concluido_por_apelido,
           (l.data < v_hoje and l.status = 'pendente') as atrasada
    from public.limpeza_atribuicoes l
    left join public.funcionarios f on f.id = l.funcionario_id
    left join public.funcionarios fc on fc.id = l.concluido_por
    where l.data between p_data_inicio and p_data_fim
  )
  select
    coalesce(jsonb_agg(jsonb_build_object(
      'data', a.data, 'turno', a.turno, 'tarefa', a.tarefa, 'vendedor', a.apelido, 'origem', a.origem,
      'status', a.status, 'bloqueada', a.bloqueada, 'atrasada', a.atrasada,
      'requer_atencao', (a.status in ('conflito', 'sem_candidato') or a.bloqueada or a.atrasada),
      'concluido_por', a.concluido_por_apelido, 'concluido_em', a.concluido_em
    ) order by a.data, case a.turno when 'manha' then 0 else 1 end, a.tarefa), '[]'::jsonb),
    jsonb_build_object(
      'total', count(*),
      'concluidas', count(*) filter (where a.status = 'concluida'),
      'pendentes', count(*) filter (where a.status = 'pendente'),
      'atrasadas', count(*) filter (where a.atrasada),
      'conflitos', count(*) filter (where a.status = 'conflito'),
      'sem_candidato', count(*) filter (where a.status = 'sem_candidato'),
      'requer_atencao', count(*) filter (where a.status in ('conflito', 'sem_candidato') or a.bloqueada or a.atrasada)
    ),
    count(*)::integer
  into v_itens, v_resumo, v_n
  from a;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'limpeza', 'ok', v_n, v_params);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim, 'resumo', v_resumo, 'itens', v_itens,
      'falhas_sincronizacao_abertas', (select count(*) from public.limpeza_sync_falhas s where s.resolvido_em is null)),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

-- Organização de Estoque: one week (semana_inicio must be a Sunday), via
-- the existing internal estoque_organizacao_linhas_semana.
create or replace function public.rene_organizacao(p_semana_inicio date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_params jsonb := jsonb_build_object('semana_inicio', p_semana_inicio);
  v_itens jsonb;
  v_resumo jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('organizacao');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  if p_semana_inicio is null or extract(dow from p_semana_inicio) <> 0
     or p_semana_inicio > v_hoje + 7 or p_semana_inicio < v_hoje - 371 then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'organizacao', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select
    coalesce(jsonb_agg(jsonb_build_object(
      'estante', o.numero_estante, 'vendedor', o.funcionario_apelido,
      'prateleiras_concluidas', o.prateleiras_concluidas, 'prateleiras_total', 5,
      'concluida', o.concluido_em is not null, 'concluido_por', o.concluido_por_apelido, 'concluido_em', o.concluido_em
    ) order by o.ordinality), '[]'::jsonb),
    jsonb_build_object(
      'estantes', count(*),
      'estantes_concluidas', count(*) filter (where o.concluido_em is not null),
      'prateleiras_concluidas', coalesce(sum(o.prateleiras_concluidas), 0),
      'prateleiras_total', count(*) * 5
    ),
    count(*)::integer
  into v_itens, v_resumo, v_n
  from public.estoque_organizacao_linhas_semana(p_semana_inicio) with ordinality as o;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'organizacao', 'ok', v_n, v_params);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('semana_inicio', p_semana_inicio, 'resumo', v_resumo, 'itens', v_itens,
      'falhas_sincronizacao_abertas', (select count(*) from public.estoque_organizacao_sync_falhas s where s.resolvido_em is null)),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

-- Operational controls: health/status signals across modules, today.
create or replace function public.rene_operacoes_controles()
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_dados jsonb;
begin
  select * into v_auth from public.api_autorizar('operacoes_controles');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_dados := jsonb_build_object(
    'data', v_hoje,
    'estoque_atualizado_em', (select f.concluido_em from public.estoque_freshness_atual() f),
    'escala', jsonb_build_object(
      'mes_atual_publicado', exists (select 1 from public.escala_publicacoes ep where ep.ativa and ep.mes_referencia = date_trunc('month', v_hoje)::date),
      'proximo_mes_publicado', exists (select 1 from public.escala_publicacoes ep where ep.ativa and ep.mes_referencia = (date_trunc('month', v_hoje) + interval '1 month')::date)
    ),
    'lista_vez', jsonb_build_object(
      'na_fila', (select count(*) from public.lista_vez_fila f where f.dia_manaus = v_hoje and f.na_fila),
      'disponiveis', (select count(*) from public.lista_vez_fila f where f.dia_manaus = v_hoje and f.na_fila and f.disponivel)
    ),
    'presenca_hoje', (select count(distinct t.id_funcionario) from public.turno_presenca t
                      join public.funcionarios fu on fu.id = t.id_funcionario
                      where fu.cargo not in ('Observador', 'Assistente')
                        and (t.checked_in_at at time zone 'America/Manaus')::date = v_hoje),
    'limpeza_hoje', jsonb_build_object(
      'total', (select count(*) from public.limpeza_atribuicoes l where l.data = v_hoje),
      'concluidas', (select count(*) from public.limpeza_atribuicoes l where l.data = v_hoje and l.status = 'concluida'),
      'requer_atencao', (select count(*) from public.limpeza_atribuicoes l where l.data <= v_hoje and l.data >= v_hoje - 30
                         and (l.status in ('conflito', 'sem_candidato') or l.bloqueada or (l.data < v_hoje and l.status = 'pendente')))
    ),
    'checklist', jsonb_build_object(
      'politica_atual', (select c.policy from public.checklist_config c where c.id = 1),
      'pendencias_abertas', (select count(*) from public.checklist_pendencias p where p.status = 'pending')
    ),
    'falhas_sincronizacao_abertas', jsonb_build_object(
      'limpeza', (select count(*) from public.limpeza_sync_falhas s where s.resolvido_em is null),
      'organizacao', (select count(*) from public.estoque_organizacao_sync_falhas s where s.resolvido_em is null)
    )
  );

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'operacoes_controles', 'ok', 1);
  return jsonb_build_object('ok', true, 'dados', v_dados, 'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

revoke all on function public.rene_escala(date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_presenca(date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_lista_vez(date) from public, anon, authenticated, service_role;
revoke all on function public.rene_limpeza(date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_organizacao(date) from public, anon, authenticated, service_role;
revoke all on function public.rene_operacoes_controles() from public, anon, authenticated, service_role;
grant execute on function public.rene_escala(date, date) to anon;
grant execute on function public.rene_presenca(date, date) to anon;
grant execute on function public.rene_lista_vez(date) to anon;
grant execute on function public.rene_limpeza(date, date) to anon;
grant execute on function public.rene_organizacao(date) to anon;
grant execute on function public.rene_operacoes_controles() to anon;

notify pgrst, 'reload schema';

commit;
