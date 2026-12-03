-- Verification for 20261201_201_add_rene_operacoes.sql (René API — Slice 5,
-- operations). Run AFTER the migration, as postgres in the QA SQL Editor.
-- One transaction, rolled back. Fictional data only (fictional employees,
-- Escala publication for the current month, Lista da Vez, check-ins,
-- Limpeza, Organização). Includes verbatim pre-refactor copies of
-- get_escala_periodo (20261130_201) and get_lista_vez_estado (20260923_001)
-- for old-vs-new equivalence. Expected: "Success. No rows returned".
begin;

create function pg_temp.old_get_escala_periodo(p_session_token text, p_data_inicio date, p_data_fim date)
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

create function pg_temp.old_get_lista_vez_estado(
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

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

create function pg_temp.erro_de(p_sql text)
returns text language plpgsql as $f$
begin
  execute p_sql;
  return null;
exception when others then
  return sqlerrm;
end;
$f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000a501.' || repeat('T', 43);
  c_tok_e constant text := 'rene_qa_0000a502.' || repeat('U', 43);
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_mes date := date_trunc('month', (now() at time zone 'America/Manaus')::date)::date;
  v_dom date := (now() at time zone 'America/Manaus')::date - extract(dow from (now() at time zone 'America/Manaus')::date)::integer;
  v_v1 uuid; v_v2 uuid; v_v3 uuid; v_g uuid; v_obs uuid; v_rene uuid; v_pub uuid;
  v_s1 text; v_sg text; v_cred uuid;
  v_r jsonb; v_a text[]; v_b text[]; r record; v_ini date; v_fim date;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '0 not the René QA environment';
  assert not exists (select 1 from public.escala_publicacoes where ativa and mes_referencia = v_mes), '0 QA already has an active Escala for this month';
  assert not exists (select 1 from public.lista_vez_fila where dia_manaus = v_hoje), '0 QA Lista da Vez not empty today';
  assert not exists (select 1 from public.limpeza_atribuicoes where data between v_hoje - 1 and v_hoje), '0 QA has Limpeza assignments';
  assert not exists (select 1 from public.estoque_organizacao_atribuicoes where semana_inicio = v_dom), '0 QA has Organização this week';
  select id into v_rene from public.funcionarios where cargo = 'Assistente';

  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio V1', 'QA Op V1', '4101', 'Vendedor') returning id into v_v1;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, escala_grupo_gestao) values ('Nome Legal Ficticio V2', 'QA Op V2', '4102', 'Vendedor', true) returning id into v_v2;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio V3', 'QA Op V3', '4103', 'Caixa') returning id into v_v3;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, escala_grupo_gestao) values ('Nome Legal Ficticio G', 'QA Op G', '4104', 'Gerente', true) returning id into v_g;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio Obs', 'QA Op Obs', '4105', 'Observador') returning id into v_obs;
  select session_token into v_s1 from public.verify_pin(v_v1, '4101') where success;
  select session_token into v_sg from public.verify_pin(v_g, '4104') where success;

  -- Escala: current month published; V1 works / folga, V2 (Gestão) works.
  insert into public.escala_publicacoes (mes_referencia, publicado_por, ativa, publicado_em) values (v_mes, v_g, true, now()) returning id into v_pub;
  insert into public.escala_entradas (id_publicacao, id_funcionario, data, status, hora_inicio, hora_fim) values
    (v_pub, v_v1, v_hoje, 'trabalho', '10:00', '18:00'),
    (v_pub, v_v2, v_hoje, 'trabalho', '12:00', '20:00'),
    (v_pub, v_v3, v_hoje, 'ferias', null, null);

  -- Lista da Vez today: V1 available #1, V3 available #2, V2 in an active atendimento.
  insert into public.lista_vez_fila (id_funcionario, dia_manaus, posicao, disponivel, na_fila) values
    (v_v1, v_hoje, 1, true, true), (v_v3, v_hoje, 2, true, true), (v_v2, v_hoje, 3, false, true);
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em)
  values (v_v2, v_v2, false, 'ativo', now() - interval '5 minutes');
  insert into public.lista_vez_eventos (id_funcionario, dia_manaus, tipo, id_funcionario_ator) values (v_v3, v_hoje, 'remocao_admin', v_g);

  -- Check-ins (one per employee per Manaus day).
  insert into public.turno_presenca (id_funcionario, checked_in_at) values
    (v_v1, now()), (v_v2, now() - interval '1 day'), (v_obs, now());

  -- Limpeza: yesterday pending (late) + conflict; today done + no candidate.
  insert into public.limpeza_atribuicoes (data, turno, tarefa, funcionario_id, origem, bloqueada, status, conflito_motivo, concluido_por, concluido_em) values
    (v_hoje - 1, 'manha', 'varrer', v_v1, 'automatica', false, 'pendente', null, null, null),
    (v_hoje - 1, 'tarde', 'varrer', v_v2, 'automatica', false, 'conflito', 'motivo ficticio', null, null),
    (v_hoje, 'manha', 'varrer', v_v1, 'manual', false, 'concluida', null, v_v1, now()),
    (v_hoje, 'tarde', 'passar_pano', null, 'automatica', false, 'sem_candidato', null, null, null);

  -- Organização this week.
  insert into public.estoque_organizacao_atribuicoes (semana_inicio, funcionario_id, numero_estante, prateleiras_concluidas, origem, concluido_por, concluido_em) values
    (v_dom, v_v1, 1, 5, 'automatica', v_v1, now()), (v_dom, v_v2, 2, 2, 'automatica', null, null);

  v_cred := public.api_provisionar_credencial('rene_qa_0000a501', public.hash_session_token(c_tok), array['escala', 'operacoes'], 'teste s5');
  perform public.api_provisionar_credencial('rene_qa_0000a502', public.hash_session_token(c_tok_e), array['escala'], 'teste escala');

  -- Q. Refactored employee RPCs identical to verbatim pre-refactor copies.
  for r in select * from (values (v_s1), (v_sg)) v(s) loop
    for v_ini, v_fim in select x, y from (values (v_hoje - 3, v_hoje + 3), (v_mes, v_mes + 31), (v_hoje, v_hoje), (v_hoje - 40, v_hoje - 20)) w(x, y) loop
      select coalesce(array_agg(o::text order by o.ordinality), '{}') into v_a from pg_temp.old_get_escala_periodo(r.s, v_ini, v_fim) with ordinality o;
      select coalesce(array_agg(o::text order by o.ordinality), '{}') into v_b from public.get_escala_periodo(r.s, v_ini, v_fim) with ordinality o;
      assert v_a = v_b and cardinality(v_a) > 0, format('Q1 get_escala_periodo differs %s..%s', v_ini, v_fim);
    end loop;
    select coalesce(array_agg(o::text order by o.ordinality), '{}') into v_a from pg_temp.old_get_lista_vez_estado(r.s) with ordinality o;
    select coalesce(array_agg(o::text order by o.ordinality), '{}') into v_b from public.get_lista_vez_estado(r.s) with ordinality o;
    assert v_a = v_b and cardinality(v_a) = 3, 'Q2 get_lista_vez_estado differs';
  end loop;
  assert pg_temp.erro_de(format('select * from public.get_escala_periodo(%L, %L, %L)', v_s1, v_hoje, v_hoje + 40)) = 'INTERVALO_INVALIDO', 'Q3 interval rule';
  assert pg_temp.erro_de('select * from public.get_escala_periodo(''x'', current_date, current_date)') = 'INVALID_SESSION', 'Q3 session';
  assert pg_temp.erro_de('select * from public.get_lista_vez_estado(''x'')') = 'INVALID_SESSION', 'Q3 session lista';
  -- Non-Gestão session does not see the Gestão group; René does.
  assert not exists (select 1 from public.get_escala_periodo(v_s1, v_hoje, v_hoje) where id_funcionario = v_v2), 'Q4 Gestão visible to non-Gestão';
  assert (select prosecdef and provolatile = 's' and array_to_string(proconfig, ',') = 'search_path=public' and proacl::text = '{postgres=X/postgres,anon=X/postgres}'
          from pg_proc where oid = 'public.get_lista_vez_estado(text)'::regprocedure), 'Q5 get_lista_vez_estado contract';
  assert (select prosecdef and provolatile = 's' and array_to_string(proconfig, ',') = 'search_path=public' and proacl::text = '{postgres=X/postgres,anon=X/postgres}'
          from pg_proc where oid = 'public.get_escala_periodo(text,date,date)'::regprocedure), 'Q5 get_escala_periodo contract';

  -- A. Grants and scopes
  for r in select unnest(array['public.rene_escala(date,date)', 'public.rene_presenca(date,date)', 'public.rene_lista_vez(date)',
                               'public.rene_limpeza(date,date)', 'public.rene_organizacao(date)', 'public.rene_operacoes_controles()']) f loop
    assert has_function_privilege('anon', r.f, 'execute') and not has_function_privilege('authenticated', r.f, 'execute'), 'A1 ' || r.f;
  end loop;
  assert not has_function_privilege('anon', 'public.escala_periodo_dados(date,date,boolean)', 'execute')
     and not has_function_privilege('anon', 'public.lista_vez_estado_dados()', 'execute'), 'A1 internal executable';
  perform pg_temp.hdr(c_tok_e);
  assert public.rene_limpeza(v_hoje - 1, v_hoje) ->> 'erro' = 'ESCOPO_NEGADO', 'A2 escala-only reached operacoes';
  perform pg_temp.hdr(c_tok);

  -- B. Escala
  v_r := public.rene_escala(v_hoje, v_hoje);
  assert (v_r ->> 'ok')::boolean, 'B1 ' || v_r::text;
  assert pg_temp.chaves(v_r #> '{dados,itens,0}') = 'data,feriado,hora_fim,hora_inicio,secao,vendedor', 'B1 keys';
  assert exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'vendedor' = 'QA Op V1' and i ->> 'hora_inicio' = '10:00:00'
                 and i ->> 'secao' = (select e.secao from public.escala_periodo_dados(v_hoje, v_hoje, true) e where e.id_funcionario = v_v1)), 'B2 V1 shift';
  assert exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'vendedor' = 'QA Op V2' and i -> 'hora_inicio' = 'null'::jsonb), 'B3 Gestão included, hours withheld';
  assert exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'vendedor' = 'QA Op V3' and i ->> 'secao' = 'ferias'), 'B4 ferias';
  assert not exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'vendedor' in ('QA Op Obs', 'René')), 'B5 Observador/Assistente listed';
  assert v_r::text not like '%Nome Legal%' and v_r::text not like '%' || v_v1::text || '%', 'B6 legal name / id exposed';
  assert jsonb_array_length(v_r #> '{dados,meses_publicados}') = 1, 'B7 published month';
  assert (select array_agg(i ->> 'vendedor' order by n) from jsonb_array_elements(v_r #> '{dados,itens}') with ordinality e(i, n)) =
         (select array_agg(x order by x) from (select i ->> 'vendedor' x from jsonb_array_elements(v_r #> '{dados,itens}') i) s), 'B8 apelido order';
  assert public.rene_escala(v_hoje, v_hoje + 31) ->> 'erro' = 'PARAMETRO_INVALIDO', 'B9 32 days';
  assert public.rene_escala(v_hoje + 60, v_hoje + 63) ->> 'erro' = 'PARAMETRO_INVALIDO', 'B9 too far ahead';
  assert (public.rene_escala(v_hoje + 30, v_hoje + 31) ->> 'ok')::boolean, 'B9 future month allowed';

  -- C. Attendance check-ins
  v_r := public.rene_presenca(v_hoje - 1, v_hoje);
  assert (v_r ->> 'ok')::boolean and jsonb_array_length(v_r #> '{dados,itens}') = 2, 'C1 ' || v_r::text;
  assert pg_temp.chaves(v_r #> '{dados,itens,0}') = 'data,primeiro_registro_em,registros,ultimo_registro_em,vendedor', 'C2 keys';
  assert not exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'vendedor' = 'QA Op Obs'), 'C3 Observador listed';
  assert public.rene_presenca(v_hoje, v_hoje + 1) ->> 'erro' = 'PARAMETRO_INVALIDO', 'C4 future';

  -- D. Lista da Vez
  v_r := public.rene_lista_vez(null);
  assert (v_r ->> 'ok')::boolean, 'D1 ' || v_r::text;
  assert (select array_agg(i ->> 'vendedor' order by n) from jsonb_array_elements(v_r #> '{dados,estado_atual}') with ordinality e(i, n)) = array['QA Op V1', 'QA Op V3', 'QA Op V2'], 'D2 order';
  assert v_r #>> '{dados,estado_atual,0,status}' = 'disponivel' and (v_r #>> '{dados,estado_atual,1,ordem}')::int = 2
     and v_r #>> '{dados,estado_atual,2,status}' = 'em_atendimento' and v_r #> '{dados,estado_atual,2,em_atendimento_desde}' <> 'null'::jsonb, 'D3 status';
  assert pg_temp.chaves(v_r #> '{dados,estado_atual,0}') = 'em_atendimento_desde,ordem,status,vendedor', 'D4 keys (no atendimento ids)';
  assert jsonb_array_length(v_r #> '{dados,eventos}') = 1 and v_r #>> '{dados,eventos,0,tipo}' = 'remocao_admin'
     and pg_temp.chaves(v_r #> '{dados,eventos,0}') = 'em,tipo,vendedor', 'D5 events without actor';
  assert v_r::text not like '%QA Op G%', 'D5 actor exposed';
  v_r := public.rene_lista_vez(v_hoje - 1);
  assert v_r #> '{dados,estado_atual}' = 'null'::jsonb and v_r #> '{dados,eventos}' = '[]'::jsonb, 'D6 past day';
  assert public.rene_lista_vez(v_hoje + 1) ->> 'erro' = 'PARAMETRO_INVALIDO', 'D7 future';

  -- E. Limpeza
  v_r := public.rene_limpeza(v_hoje - 1, v_hoje);
  assert (v_r ->> 'ok')::boolean, 'E1 ' || v_r::text;
  assert v_r #> '{dados,resumo}' = '{"total":4,"concluidas":1,"pendentes":1,"atrasadas":1,"conflitos":1,"sem_candidato":1,"requer_atencao":3}'::jsonb, 'E2 summary ' || (v_r #> '{dados,resumo}')::text;
  assert v_r #>> '{dados,itens,0,vendedor}' = 'QA Op V1' and (v_r #>> '{dados,itens,0,atrasada}')::boolean, 'E3 late item first';
  assert exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'status' = 'concluida' and i ->> 'concluido_por' = 'QA Op V1'), 'E4 completion';
  assert v_r::text not like '%motivo ficticio%' and v_r::text not like '%Nome Legal%', 'E5 conflict free text / legal name exposed';
  assert public.rene_limpeza(v_hoje - 62, v_hoje) ->> 'erro' = 'PARAMETRO_INVALIDO', 'E6 63 days';

  -- F. Organização
  v_r := public.rene_organizacao(v_dom);
  assert (v_r ->> 'ok')::boolean, 'F1 ' || v_r::text;
  assert v_r #> '{dados,resumo}' = '{"estantes":2,"estantes_concluidas":1,"prateleiras_concluidas":7,"prateleiras_total":10}'::jsonb, 'F2 summary';
  assert v_r #>> '{dados,itens,0,vendedor}' = 'QA Op V1' and (v_r #>> '{dados,itens,0,concluida}')::boolean and (v_r #>> '{dados,itens,1,estante}')::int = 2, 'F3 rows';
  assert public.rene_organizacao(v_dom + 1) ->> 'erro' = 'PARAMETRO_INVALIDO', 'F4 not Sunday';

  -- G. Controls
  v_r := public.rene_operacoes_controles();
  assert (v_r ->> 'ok')::boolean, 'G1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'checklist,data,escala,estoque_atualizado_em,falhas_sincronizacao_abertas,limpeza_hoje,lista_vez,presenca_hoje', 'G1 keys';
  assert (v_r #>> '{dados,escala,mes_atual_publicado}')::boolean and (v_r #>> '{dados,lista_vez,na_fila}')::int = 3
     and (v_r #>> '{dados,lista_vez,disponiveis}')::int = 2 and (v_r #>> '{dados,presenca_hoje}')::int = 1
     and (v_r #>> '{dados,limpeza_hoje,total}')::int = 2 and (v_r #>> '{dados,limpeza_hoje,requer_atencao}')::int = 3, 'G2 values';

  -- H. Audit
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'organizacao' and resultado = 'ok'
                 and parametros = jsonb_build_object('semana_inicio', v_dom) and linhas = 2), 'H1 audit';
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred
                     and exists (select 1 from jsonb_object_keys(parametros) k where k not in ('data_inicio', 'data_fim', 'data', 'semana_inicio'))), 'H2 audit keys';
end;
$$;

rollback;
