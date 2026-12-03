-- Verification for 20261201_101_add_rene_checklist.sql (René API — Slice 4,
-- checklist compliance). Run AFTER the migration, as postgres in the QA SQL
-- Editor. One transaction, rolled back. Fictional data only: two fictional
-- sellers, one fictional manager, ten fictional atendimentos covering every
-- category. Expected SQL Editor result: "Success. No rows returned".
begin;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

create function pg_temp.atend(p_func uuid, p_dia date, p_obrigatorio boolean default null, p_motivo text default null, p_status text default 'concluido')
returns uuid language plpgsql as $f$
declare
  v_id uuid;
  v_ts timestamptz := (p_dia::timestamp + time '15:00') at time zone 'America/Manaus';
begin
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em, cancelado_em,
                                   checklist_obrigatorio, checklist_decisao_motivo, checklist_decisao_em, checklist_politica_no_momento)
  values (p_func, p_func, false, p_status, v_ts - interval '20 minutes',
          case when p_status = 'concluido' then v_ts end, case when p_status = 'cancelado' then v_ts end,
          p_obrigatorio, p_motivo, case when p_obrigatorio is not null then v_ts - interval '5 minutes' end,
          case when p_obrigatorio is not null then 'periodic_verification' end)
  returning id into v_id;
  return v_id;
end;
$f$;

create function pg_temp.ck(p_atend uuid, p_func uuid, p_ator uuid, p_validado boolean, p_respostas jsonb default null)
returns void language sql as $f$
  insert into public.atendimento_checklists (id_atendimento, id_funcionario, versao, respostas, id_funcionario_ator, checklist_validado)
  values (p_atend, p_func, 2, coalesce(p_respostas,
    '[{"codigo":"conferir_provador","concluido":true},{"codigo":"arrumar_devolver_pecas","concluido":true},{"codigo":"verificar_loja","concluido":true}]'::jsonb),
    p_ator, p_validado);
$f$;

create function pg_temp.pend(p_atend uuid, p_func uuid, p_adiado timestamptz, p_resolvido timestamptz, p_tipo text)
returns void language sql as $f$
  insert into public.checklist_pendencias (id_atendimento, id_funcionario, checklist_versao, politica_no_momento, status, adiado_em, resolvido_em, tipo_resolucao)
  values (p_atend, p_func, 2, 'defer_allowed', case when p_resolvido is null then 'pending' else 'resolved' end, p_adiado, p_resolvido, p_tipo);
$f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000f001.' || repeat('R', 43);
  c_tok_s constant text := 'rene_qa_0000f002.' || repeat('S', 43);
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_d1 date := (now() at time zone 'America/Manaus')::date - 1;
  v_t0 timestamptz := ((now() at time zone 'America/Manaus')::date - 1 + time '15:00') at time zone 'America/Manaus';
  v_a uuid; v_b uuid; v_g uuid; v_x uuid; v_cred uuid;
  v_r jsonb;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '0 not the René QA environment';
  assert not exists (select 1 from public.atendimentos where status = 'concluido' and concluido_em > now() - interval '60 days'), '0 QA has recent atendimentos';
  assert not exists (select 1 from public.checklist_pendencias where status = 'pending'), '0 QA has open pendencias';

  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio A', 'QA Ficticio Ck A', '1111', 'Vendedor') returning id into v_a;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio B', 'QA Ficticio Ck B', '2222', 'Vendedor') returning id into v_b;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio G', 'QA Ficticio Ck G', '3333', 'Gerente') returning id into v_g;

  -- Seller A
  v_x := pg_temp.atend(v_a, v_d1); perform pg_temp.ck(v_x, v_a, v_a, true);                       -- concluido_no_fechamento
  v_x := pg_temp.atend(v_a, v_d1); perform pg_temp.ck(v_x, v_a, null, true);                      -- concluido_no_fechamento (historical actor null)
  v_x := pg_temp.atend(v_a, v_d1); perform pg_temp.ck(v_x, v_a, v_g, true);                       -- concluido_pela_gestao
  v_x := pg_temp.atend(v_a, v_d1); perform pg_temp.ck(v_x, v_a, v_g, false,
    '[{"codigo":"conferir_provador","concluido":true},{"codigo":"arrumar_devolver_pecas","concluido":false},{"codigo":"verificar_loja","concluido":false}]');  -- excecao
  v_x := pg_temp.atend(v_a, v_d1); perform pg_temp.pend(v_x, v_a, v_t0, v_t0 + interval '3 hours', 'fechamento_atendimento');
  -- Seller B
  v_x := pg_temp.atend(v_b, v_d1); perform pg_temp.pend(v_x, v_b, v_t0, v_t0 + interval '5 hours', 'checklist_avulso');
  v_x := pg_temp.atend(v_b, v_d1); perform pg_temp.pend(v_x, v_b, v_t0, null, null);              -- adiado_pendente
  perform pg_temp.atend(v_b, v_d1, false, 'nao_selecionado');                                     -- dispensado
  perform pg_temp.atend(v_b, v_d1);                                                               -- sem_registro
  v_x := pg_temp.atend(v_b, v_d1, true, 'sorteio'); perform pg_temp.ck(v_x, v_b, v_b, true);      -- concluido_no_fechamento (sampled)
  -- Outside the window / not concluded
  perform pg_temp.atend(v_a, v_hoje - 20);
  perform pg_temp.atend(v_b, v_d1, null, null, 'cancelado');

  insert into public.checklist_conclusoes_avulsas (id_funcionario, id_funcionario_ator, versao, respostas, completado_em)
  values (v_b, v_b, 2, '[]'::jsonb, v_t0 + interval '5 hours');
  insert into public.checklist_policy_eventos (politica_anterior, politica_nova, id_funcionario_ator, criado_em)
  values ('required', 'periodic_verification', v_g, v_t0);

  v_cred := public.api_provisionar_credencial('rene_qa_0000f001', public.hash_session_token(c_tok), array['checklist'], 'teste checklist');
  perform public.api_provisionar_credencial('rene_qa_0000f002', public.hash_session_token(c_tok_s), array['status'], 'teste status');

  -- A. Grants / scope
  assert has_function_privilege('anon', 'public.rene_checklist_conformidade(date,date)', 'execute')
     and not has_function_privilege('authenticated', 'public.rene_checklist_conformidade(date,date)', 'execute')
     and not has_function_privilege('anon', 'public.api_checklist_classificacao(date,date)', 'execute'), 'A1 grants';
  perform pg_temp.hdr(c_tok_s);
  assert public.rene_checklist_conformidade(v_d1, v_d1) ->> 'erro' = 'ESCOPO_NEGADO', 'A2 scope';
  perform pg_temp.hdr(c_tok);

  -- B. Store metrics
  v_r := public.rene_checklist_conformidade(v_d1, v_d1);
  assert (v_r ->> 'ok')::boolean, 'B1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'data_fim,data_inicio,itens_nao_confirmados_em_excecoes,loja,mudancas_politica,politica_atual,por_vendedor', 'B1 keys';
  assert (v_r #>> '{dados,loja,atendimentos_concluidos}')::int = 10, 'B2 concluded count';
  assert v_r #> '{dados,loja,categorias}' = '{"concluido_no_fechamento":3,"concluido_pela_gestao":1,"excecao_gestao_sem_validacao":1,
      "adiado_resolvido_no_fechamento":1,"adiado_resolvido_avulso":1,"adiado_pendente":1,"dispensado_verificacao_periodica":1,"sem_registro":1}'::jsonb,
      'B3 categories ' || (v_r #> '{dados,loja,categorias}')::text;
  assert v_r #> '{dados,loja,verificacao_periodica}' = '{"sorteio":1,"gap_maximo":0,"pos_obrigatorio":0,"nao_selecionado":1}'::jsonb, 'B4 sampling';
  assert (v_r #>> '{dados,loja,adiamentos_resolvidos,quantidade}')::int = 2
     and (v_r #>> '{dados,loja,adiamentos_resolvidos,horas_mediana}')::numeric = 4.0
     and (v_r #>> '{dados,loja,adiamentos_resolvidos,horas_maximo}')::numeric = 5.0, 'B5 deferral latency';
  assert (v_r #>> '{dados,loja,pendencias_abertas_agora,quantidade}')::int = 1
     and (v_r #>> '{dados,loja,pendencias_abertas_agora,horas_mais_antiga}')::numeric >= 0, 'B6 open pendencias';
  assert (v_r #>> '{dados,loja,checklists_avulsos}')::int = 1, 'B7 standalone completions';
  assert not exists (select 1 from jsonb_each(v_r #> '{dados,loja}') e where e.key in ('conformidade', 'conformidade_percentual', 'compliance')), 'B8 single compliance score';

  -- C. Per employee
  assert jsonb_array_length(v_r #> '{dados,por_vendedor}') = 2, 'C1 employees';
  assert v_r #>> '{dados,por_vendedor,0,vendedor}' = 'QA Ficticio Ck A' and (v_r #>> '{dados,por_vendedor,0,atendimentos_concluidos}')::int = 5
     and (v_r #>> '{dados,por_vendedor,0,categorias,concluido_no_fechamento}')::int = 2
     and (v_r #>> '{dados,por_vendedor,0,categorias,excecao_gestao_sem_validacao}')::int = 1
     and (v_r #>> '{dados,por_vendedor,0,pendencias_abertas_agora}')::int = 0, 'C2 seller A';
  assert v_r #>> '{dados,por_vendedor,1,vendedor}' = 'QA Ficticio Ck B' and (v_r #>> '{dados,por_vendedor,1,atendimentos_concluidos}')::int = 5
     and (v_r #>> '{dados,por_vendedor,1,categorias,sem_registro}')::int = 1
     and (v_r #>> '{dados,por_vendedor,1,pendencias_abertas_agora}')::int = 1
     and (v_r #>> '{dados,por_vendedor,1,checklists_avulsos}')::int = 1, 'C3 seller B';
  assert pg_temp.chaves(v_r #> '{dados,por_vendedor,0}') = 'atendimentos_concluidos,categorias,checklists_avulsos,pendencias_abertas_agora,vendedor', 'C4 keys';

  -- D. Items, policy, privacy
  assert v_r #> '{dados,itens_nao_confirmados_em_excecoes}' @> jsonb_build_array(
           jsonb_build_object('versao', 2, 'codigo', 'arrumar_devolver_pecas', 'quantidade', 1),
           jsonb_build_object('versao', 2, 'codigo', 'verificar_loja', 'quantidade', 1))
     and jsonb_array_length(v_r #> '{dados,itens_nao_confirmados_em_excecoes}') = 2
     and v_r #>> '{dados,itens_nao_confirmados_em_excecoes,0,titulo}' is not null, 'D1 unconfirmed items';
  assert jsonb_array_length(v_r #> '{dados,mudancas_politica}') = 1
     and v_r #>> '{dados,mudancas_politica,0,anterior}' = 'required' and v_r #>> '{dados,mudancas_politica,0,nova}' = 'periodic_verification'
     and pg_temp.chaves(v_r #> '{dados,mudancas_politica,0}') = 'anterior,em,nova', 'D2 policy changes (no actor)';
  assert v_r #>> '{dados,politica_atual}' = (select policy from public.checklist_config where id = 1), 'D3 current policy';
  assert v_r::text not like '%Nome Legal%' and v_r::text not like '%' || v_g::text || '%' and v_r::text not like '%Ck G%', 'D4 manager identity / legal names exposed';

  -- E. Windows and validation
  assert (public.rene_checklist_conformidade(v_hoje - 30, v_hoje) #>> '{dados,loja,atendimentos_concluidos}')::int = 11, 'E1 wider window';
  assert (public.rene_checklist_conformidade(v_hoje - 5, v_hoje - 5) #>> '{dados,loja,atendimentos_concluidos}')::int = 0, 'E2 empty window';
  assert public.rene_checklist_conformidade(v_d1, null) ->> 'erro' = 'PARAMETRO_INVALIDO', 'E3 half range';
  assert public.rene_checklist_conformidade(v_hoje, v_hoje + 1) ->> 'erro' = 'PARAMETRO_INVALIDO', 'E3 future';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'checklist_conformidade' and resultado = 'ok' and linhas = 10), 'E4 audit';
end;
$$;

rollback;
