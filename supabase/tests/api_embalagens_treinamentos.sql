-- Verification for 20261201_301_add_rene_embalagens_treinamentos.sql (René API
-- — Slice 6, packaging counts and training). Run AFTER the migration, as
-- postgres in the QA SQL Editor. One transaction, rolled back. Fictional
-- data only. Expected SQL Editor result: "Success. No rows returned".
begin;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000a601.' || repeat('V', 43);
  c_tok_e constant text := 'rene_qa_0000a602.' || repeat('W', 43);
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_v1 uuid; v_v2 uuid; v_g uuid; v_obs uuid; v_c uuid; v_mod uuid; v_ver uuid; v_cred uuid;
  v_i1 uuid; v_i2 uuid; v_u1 int; v_u2 int;
  v_r jsonb; v_x jsonb; v_emp int;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '0 not the René QA environment';
  assert not exists (select 1 from public.contagens), '0 QA has contagens';
  assert not exists (select 1 from public.treinamento_modulos), '0 QA has training modules';

  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio E1', 'QA Emb V1', '5101', 'Vendedor') returning id into v_v1;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio E2', 'QA Emb V2', '5102', 'Caixa') returning id into v_v2;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio EG', 'QA Emb G', '5103', 'Administrador') returning id into v_g;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio EO', 'QA Emb Obs', '5104', 'Observador') returning id into v_obs;

  -- Packaging: two catalogue items.
  select id, unidades_por_pacote into v_i1, v_u1 from public.contagem_embalagem_itens order by ordem_exibicao, rotulo limit 1;
  select id, unidades_por_pacote into v_i2, v_u2 from public.contagem_embalagem_itens order by ordem_exibicao, rotulo offset 1 limit 1;
  insert into public.contagens (iniciado_por, submetido_por, submetido_em, status, observacao, revisada_por, revisada_em)
  values (v_v1, v_v1, now() - interval '1 day', 'revisada', 'observacao ficticia secreta', v_g, now() - interval '20 hours') returning id into v_c;
  insert into public.contagem_itens (id_contagem, id_item, pacotes_fechados, unidades_avulsas) values (v_c, v_i1, 3, 2), (v_c, v_i2, 0, 7);
  insert into public.contagens (iniciado_por, submetido_por, submetido_em, status, revisada_por, revisada_em)
  values (v_v1, v_v1, now() - interval '400 days', 'revisada', v_g, now() - interval '400 days');
  insert into public.contagens (iniciado_por, submetido_por, submetido_em, status) values (v_v2, v_v2, now(), 'pendente_revisao');

  -- Training: one module with one published version.
  insert into public.treinamento_modulos (slug, ordem_exibicao, criado_por) values ('qa-modulo-ficticio', 1, v_g) returning id into v_mod;
  insert into public.treinamento_versoes (id_modulo, versao, status, titulo, criado_por, publicado_por, publicado_em, duracao_estimada_min)
  values (v_mod, 1, 'publicada', 'Modulo ficticio QA', v_g, v_g, now() - interval '10 days', 15) returning id into v_ver;
  insert into public.treinamento_progresso (id_funcionario, id_modulo, id_versao, tentativa, status, iniciado_em, concluido_em) values
    (v_v1, v_mod, v_ver, 1, 'concluido', now() - interval '5 days', now() - interval '4 days'),
    (v_v2, v_mod, v_ver, 1, 'em_andamento', now() - interval '1 day', null);

  v_cred := public.api_provisionar_credencial('rene_qa_0000a601', public.hash_session_token(c_tok), array['embalagens', 'treinamentos'], 'teste s6');
  perform public.api_provisionar_credencial('rene_qa_0000a602', public.hash_session_token(c_tok_e), array['embalagens'], 'teste emb');

  -- A. Grants / scopes
  assert has_function_privilege('anon', 'public.rene_embalagens(date,date)', 'execute') and has_function_privilege('anon', 'public.rene_treinamentos()', 'execute')
     and not has_function_privilege('authenticated', 'public.rene_treinamentos()', 'execute'), 'A1 grants';
  perform pg_temp.hdr(c_tok_e);
  assert public.rene_treinamentos() ->> 'erro' = 'ESCOPO_NEGADO', 'A2 scope';
  perform pg_temp.hdr(c_tok);

  -- B. Packaging
  v_r := public.rene_embalagens(v_hoje - 7, v_hoje);
  assert (v_r ->> 'ok')::boolean, 'B1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'contagens,data_fim,data_inicio,pendentes_revisao,quantidade', 'B1 keys';
  assert (v_r #>> '{dados,quantidade}')::int = 1 and (v_r #>> '{dados,pendentes_revisao}')::int = 1, 'B2 counts';
  v_x := v_r #> '{dados,contagens,0}';
  assert pg_temp.chaves(v_x) = 'itens,revisada_em,revisada_por,submetido_em,submetido_por', 'B3 keys (no observacao)';
  assert v_x ->> 'submetido_por' = 'QA Emb V1' and v_x ->> 'revisada_por' = 'QA Emb G', 'B4 apelidos';
  assert jsonb_array_length(v_x -> 'itens') = 2
     and (v_x #>> '{itens,0,total_unidades}')::bigint = 3 * v_u1 + 2
     and (v_x #>> '{itens,1,total_unidades}')::bigint = 7, 'B5 totals (Portal formula)';
  assert v_r::text not like '%secreta%' and v_r::text not like '%Nome Legal%', 'B6 free text / legal name exposed';
  assert (public.rene_embalagens(v_hoje - 366, v_hoje - 367) ->> 'erro') = 'PARAMETRO_INVALIDO', 'B7 inverted';
  assert (public.rene_embalagens(v_hoje - 366, v_hoje) ->> 'erro') = 'PARAMETRO_INVALIDO', 'B7 367 days';

  -- C. Training
  select count(*) into v_emp from public.funcionarios where is_active and cargo not in ('Observador', 'Assistente');
  v_r := public.rene_treinamentos();
  assert (v_r ->> 'ok')::boolean, 'C1 ' || v_r::text;
  assert jsonb_array_length(v_r #> '{dados,modulos}') = 1, 'C2 modules';
  v_x := v_r #> '{dados,modulos,0}';
  assert v_x ->> 'modulo' = 'qa-modulo-ficticio' and v_x ->> 'titulo' = 'Modulo ficticio QA' and (v_x ->> 'versao_publicada')::int = 1
     and (v_x ->> 'concluidos')::int = 1 and (v_x ->> 'em_andamento')::int = 1 and (v_x ->> 'nao_iniciados')::int = v_emp - 2, 'C3 module summary';
  assert jsonb_array_length(v_r #> '{dados,progresso}') = v_emp, 'C4 one entry per active employee';
  assert not exists (select 1 from jsonb_array_elements(v_r #> '{dados,progresso}') e where e ->> 'vendedor' in ('QA Emb Obs', 'René')), 'C5 Observador/Assistente listed';
  select e into v_x from jsonb_array_elements(v_r #> '{dados,progresso}') e where e ->> 'vendedor' = 'QA Emb V1';
  assert v_x #>> '{modulos,0,status}' = 'concluido' and (v_x #>> '{modulos,0,versao_atual}')::boolean and (v_x #>> '{modulos,0,tentativa}')::int = 1, 'C6 V1 completed';
  assert pg_temp.chaves(v_x #> '{modulos,0}') = 'concluido_em,iniciado_em,modulo,status,tentativa,versao,versao_atual', 'C6 keys';
  select e into v_x from jsonb_array_elements(v_r #> '{dados,progresso}') e where e ->> 'vendedor' = 'QA Emb G';
  assert v_x #>> '{modulos,0,status}' = 'nao_iniciado' and v_x #> '{modulos,0,versao_atual}' = 'null'::jsonb, 'C7 not started';
  assert v_r::text not like '%Nome Legal%' and v_r::text not like '%' || v_v1::text || '%', 'C8 legal name / id exposed';

  -- D. Audit
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'embalagens' and resultado = 'ok' and linhas = 1), 'D1 audit embalagens';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'treinamentos' and resultado = 'ok' and parametros = '{}'::jsonb), 'D2 audit treinamentos';
end;
$$;

rollback;
