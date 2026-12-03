-- Verification for 20261130_501_add_rene_vendas_desempenho.sql (René API —
-- Slice 3, sales, conversion and individual performance). Run AFTER the
-- migration, as postgres in the QA SQL Editor. One transaction, rolled back.
-- (pecas_liquidas is a generated column.) Fictional data only: two fictional sellers (legal names deliberately
-- different from apelidos), fictional daily sales and atendimentos.
-- Expected SQL Editor result: "Success. No rows returned".
begin;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

-- One concluded (or other status) atendimento on a Manaus day, with outcomes.
create function pg_temp.atend(p_func uuid, p_dia date, p_status text, p_motivos text[], p_detalhe text default null)
returns uuid language plpgsql as $f$
declare
  v_id uuid;
  v_ts timestamptz := (p_dia::timestamp + time '15:00') at time zone 'America/Manaus';
  m text;
begin
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em, cancelado_em)
  values (p_func, p_func, false, p_status, v_ts - interval '20 minutes',
          case when p_status = 'concluido' then v_ts end, case when p_status = 'cancelado' then v_ts end)
  returning id into v_id;
  foreach m in array coalesce(p_motivos, '{}') loop
    insert into public.atendimento_clientes (id_atendimento, id_motivo, categoria, motivo_rotulo, detalhe)
    select v_id, am.id, am.categoria, am.rotulo, p_detalhe from public.atendimento_motivos am where am.codigo = m;
  end loop;
  return v_id;
end;
$f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000e001.' || repeat('P', 43);
  c_tok_v constant text := 'rene_qa_0000e002.' || repeat('Q', 43);
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_d1 date := (now() at time zone 'America/Manaus')::date - 1;
  v_d2 date := (now() at time zone 'America/Manaus')::date - 2;
  v_fil text := (select codigo_filial from public.api_config where id = 1);
  v_a uuid; v_b uuid; v_sess text; v_cred uuid;
  v_r jsonb; v_x jsonb; r record; v_i int; v_n int;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '0 not the René QA environment';
  assert not exists (select 1 from public.atendimentos where status = 'concluido' and concluido_em > now() - interval '60 days'), '0 QA already has recent atendimentos; expectations assume none';
  assert not exists (select 1 from public.vendas_diarias_loja where data_venda > v_hoje - 60), '0 QA already has recent sales; expectations assume none';

  insert into public.funcionarios (nome, apelido, token_pin, cargo, codigo_vendedor_linx)
  values ('Nome Legal Ficticio A', 'QA Ficticio Vend A', '1357', 'Vendedor', 'QA901') returning id into v_a;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, codigo_vendedor_linx)
  values ('Nome Legal Ficticio B', 'QA Ficticio Vend B', '2468', 'Vendedor', 'QA902') returning id into v_b;
  select session_token into v_sess from public.verify_pin(v_a, '1357') where success;

  insert into public.vendas_diarias_loja (codigo_filial, data_venda, venda_liquida, tickets, pecas_brutas, pecas_troca, atualizado_em) values
    (v_fil, v_d1, 1000, 10, 25, 1, now()), (v_fil, v_d2, 500, 5, 10, 0, now());
  insert into public.vendas_diarias_vendedor (codigo_filial, data_venda, funcionario_id, codigo_vendedor_linx, venda_liquida, tickets, pecas_brutas, pecas_troca, atualizado_em) values
    (v_fil, v_d1, v_a, 'QA901', 600, 6, 15, 1, now()), (v_fil, v_d2, v_a, 'QA901', 300, 3, 6, 0, now()),
    (v_fil, v_d1, v_b, 'QA902', 200, 2, 5, 0, now());

  perform pg_temp.atend(v_a, v_d1, 'concluido', array['compra_pessoal', 'preco']);
  perform pg_temp.atend(v_a, v_d1, 'concluido', array['compra_presente']);
  perform pg_temp.atend(v_a, v_d2, 'concluido', array[]::text[]);
  perform pg_temp.atend(v_b, v_d2, 'concluido', array['so_olhando'], 'cliente ficticia telefone 0000-QA');
  perform pg_temp.atend(v_b, v_d1, 'cancelado', array[]::text[]);
  perform pg_temp.atend(v_a, v_hoje - 40, 'concluido', array['compra_pessoal']);
  perform pg_temp.atend(v_b, v_hoje, 'concluido', array['compra_pessoal']);

  v_cred := public.api_provisionar_credencial('rene_qa_0000e001', public.hash_session_token(c_tok), array['vendas', 'atendimentos', 'desempenho'], 'teste s3');
  perform public.api_provisionar_credencial('rene_qa_0000e002', public.hash_session_token(c_tok_v), array['vendas'], 'teste vendas');

  -- A. Scopes / grants
  for r in select unnest(array['public.rene_vendas_periodo(text,date,date)', 'public.rene_vendas_comparativo(text,boolean,integer)',
                               'public.rene_atendimentos_resumo(date,date)', 'public.rene_desempenho_individual(date,date)']) f loop
    assert has_function_privilege('anon', r.f, 'execute') and not has_function_privilege('authenticated', r.f, 'execute')
       and not has_function_privilege('service_role', r.f, 'execute'), 'A1 grants ' || r.f;
  end loop;
  perform pg_temp.hdr(c_tok_v);
  assert public.rene_atendimentos_resumo(v_d2, v_d1) ->> 'erro' = 'ESCOPO_NEGADO', 'A2 vendas-only reached atendimentos';
  assert public.rene_desempenho_individual(v_d2, v_d1) ->> 'erro' = 'ESCOPO_NEGADO', 'A2 vendas-only reached desempenho';
  perform pg_temp.hdr(null);
  assert public.rene_vendas_periodo('mes') ->> 'erro' = 'NAO_AUTENTICADO', 'A3 no credential';
  perform pg_temp.hdr(c_tok);

  -- B. Sales per period: identical to the Portal helper, apelido only
  v_r := public.rene_vendas_periodo(null, v_d2, v_d1);
  assert (v_r ->> 'ok')::boolean, 'B1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'data_fim,data_inicio,linhas', 'B1 keys';
  assert pg_temp.chaves(v_r -> 'meta') = 'gerado_em,vendas_atualizado_em,versao_api' and v_r #> '{meta,vendas_atualizado_em}' <> 'null'::jsonb, 'B1 meta';
  assert jsonb_array_length(v_r #> '{dados,linhas}') = 4, 'B2 rows';
  assert pg_temp.chaves(v_r #> '{dados,linhas,0}') = 'pa,pecas_brutas,pecas_liquidas,pecas_troca,pm,ticket_medio,tickets,tipo,venda_liquida,vendedor', 'B2 row keys';
  v_i := 0;
  for r in select m.*, f.apelido from public.vendas_metricas_intervalo(v_fil, v_d2, v_d1) with ordinality m left join public.funcionarios f on f.id = m.funcionario_id order by m.ordinality loop
    v_x := v_r #> array['dados', 'linhas', v_i::text];
    assert (v_x ->> 'venda_liquida')::numeric = r.venda_liquida and (v_x ->> 'tickets')::int = r.tickets
       and (v_x ->> 'pecas_liquidas')::int = r.pecas_liquidas and (v_x ->> 'ticket_medio')::numeric is not distinct from r.ticket_medio
       and (v_x ->> 'pa')::numeric is not distinct from r.pa and (v_x ->> 'pm')::numeric is not distinct from r.pm, format('B3 row %s differs from helper', v_i);
    assert v_x ->> 'vendedor' = case when r.eh_total then 'Total da loja' when r.eh_outros then 'Outros' else r.apelido::text end, 'B3 vendedor label';
    v_i := v_i + 1;
  end loop;
  assert (v_r #>> '{dados,linhas,0,vendedor}') = 'QA Ficticio Vend A' and (v_r #>> '{dados,linhas,0,venda_liquida}')::numeric = 900, 'B4 top seller';
  assert (v_r #>> '{dados,linhas,3,tipo}') = 'total' and (v_r #>> '{dados,linhas,3,venda_liquida}')::numeric = 1500, 'B4 store total';
  assert (v_r #>> '{dados,linhas,2,tipo}') = 'outros' and (v_r #>> '{dados,linhas,2,venda_liquida}')::numeric = 400, 'B4 Outros';
  assert v_r::text not like '%Nome Legal%' and v_r::text not like '%' || v_a::text || '%' and v_r::text not like '%QA901%', 'B5 legal name/id/linx code exposed';

  v_r := public.rene_vendas_periodo('mes');
  assert (v_r ->> 'ok')::boolean and (v_r #>> '{dados,data_inicio}')::date = date_trunc('month', v_hoje)::date and (v_r #>> '{dados,data_fim}')::date = v_hoje, 'B6 preset mes';
  assert public.rene_vendas_periodo('semana') ->> 'erro' = 'PARAMETRO_INVALIDO', 'B7 unknown preset';
  assert public.rene_vendas_periodo('mes', v_d2, v_d1) ->> 'erro' = 'PARAMETRO_INVALIDO', 'B7 preset + dates';
  assert public.rene_vendas_periodo(null, v_d1, v_d2) ->> 'erro' = 'PARAMETRO_INVALIDO', 'B7 inverted';
  assert public.rene_vendas_periodo(null, v_hoje, v_hoje + 1) ->> 'erro' = 'PARAMETRO_INVALIDO', 'B7 future';
  assert public.rene_vendas_periodo(null, v_hoje - 366, v_hoje) ->> 'erro' = 'PARAMETRO_INVALIDO', 'B7 367 days';
  assert (public.rene_vendas_periodo(null, v_hoje - 365, v_hoje) ->> 'ok')::boolean, 'B7 366 days allowed';
  assert public.rene_vendas_periodo(null, null, v_d1) ->> 'erro' = 'PARAMETRO_INVALIDO', 'B7 half range';

  -- C. Year-over-year comparison: Portal windows, store totals
  v_r := public.rene_vendas_comparativo('mes', true, 2);
  assert (v_r ->> 'ok')::boolean and jsonb_array_length(v_r #> '{dados,janelas}') = 2, 'C1 ' || v_r::text;
  assert (v_r #>> '{dados,janelas,0,anos_atras}')::int = 1 and (v_r #>> '{dados,janelas,1,anos_atras}')::int = 0, 'C2 order';
  select j.data_inicio, j.data_fim into r from public.resolver_janelas_comparativo('mes', true, v_hoje, 2) j where j.anos_atras = 0;
  assert (v_r #>> '{dados,janelas,1,data_inicio}')::date = r.data_inicio and (v_r #>> '{dados,janelas,1,data_fim}')::date = r.data_fim, 'C3 window';
  assert (v_r #>> '{dados,janelas,1,venda_liquida}')::numeric is not distinct from
         (select m.venda_liquida from public.vendas_metricas_intervalo(v_fil, r.data_inicio, r.data_fim) m where m.eh_total), 'C4 value';
  assert public.rene_vendas_comparativo('mes', true, 11) ->> 'erro' = 'PARAMETRO_INVALIDO', 'C5 anos 11';
  assert public.rene_vendas_comparativo(null) ->> 'erro' = 'PARAMETRO_INVALIDO', 'C5 null periodo';
  assert public.rene_vendas_comparativo('mes', null) ->> 'erro' = 'PARAMETRO_INVALIDO', 'C5 null incluir_hoje';

  -- D. Atendimento volumes, outcomes, conversion (approved Card #36 definition)
  v_r := public.rene_atendimentos_resumo(v_d2, v_d1);
  assert (v_r ->> 'ok')::boolean, 'D1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'data_fim,data_inicio,loja,por_vendedor,resultados', 'D1 keys';
  assert v_r #> '{dados,loja}' = '{"atendimentos":4,"clientes":4,"convertidos":2,"nao_convertidos":2,"conversao_percentual":50}'::jsonb, 'D2 store ' || (v_r #> '{dados,loja}')::text;
  assert v_r #> '{dados,por_vendedor}' = jsonb_build_array(
      jsonb_build_object('vendedor', 'QA Ficticio Vend A', 'atendimentos', 3, 'clientes', 3, 'convertidos', 2, 'conversao_percentual', 67),
      jsonb_build_object('vendedor', 'QA Ficticio Vend B', 'atendimentos', 1, 'clientes', 1, 'convertidos', 0, 'conversao_percentual', 0)), 'D3 per seller';
  assert jsonb_array_length(v_r #> '{dados,resultados}') = 4
     and (select sum((e ->> 'quantidade')::int) from jsonb_array_elements(v_r #> '{dados,resultados}') e) = 4
     and v_r #>> '{dados,resultados,0,categoria}' = 'convertido', 'D4 outcomes';
  assert v_r::text not like '%telefone%' and v_r::text not like '%Nome Legal%' and v_r::text not like '%' || v_b::text || '%', 'D5 customer free text / legal name exposed';
  assert (public.rene_atendimentos_resumo(v_hoje - 50, v_hoje) #>> '{dados,loja,atendimentos}')::int = 6, 'D6 wider window (cancelled excluded)';
  assert (public.rene_atendimentos_resumo(v_hoje - 30, v_hoje - 30) #>> '{dados,loja,conversao_percentual}') is null
     and public.rene_atendimentos_resumo(v_hoje - 30, v_hoje - 30) #> '{dados,por_vendedor}' = '[]'::jsonb, 'D7 empty window';
  -- Equivalence with the employee "today" summary + frontend formula.
  select count(distinct x.id_atendimento) as n_at, count(x.id_atendimento_cliente) as n_cl, count(*) filter (where x.categoria = 'convertido') as n_conv
    into r from public.get_atendimento_resumo_hoje(v_sess) x;
  v_r := public.rene_atendimentos_resumo(v_hoje, v_hoje);
  assert (v_r #>> '{dados,loja,atendimentos}')::bigint = r.n_at and (v_r #>> '{dados,loja,clientes}')::bigint = r.n_cl and r.n_conv = 1
     and (v_r #>> '{dados,loja,conversao_percentual}')::int = 100, 'D8 differs from Portal today summary';
  assert public.rene_atendimentos_resumo(null, v_d1) ->> 'erro' = 'PARAMETRO_INVALIDO', 'D9 missing date';

  -- E. Individual performance
  v_r := public.rene_desempenho_individual(v_d2, v_d1);
  assert (v_r ->> 'ok')::boolean, 'E1 ' || v_r::text;
  assert jsonb_array_length(v_r #> '{dados,vendedores}') = 2, 'E2 two sellers';
  v_x := v_r #> '{dados,vendedores,0}';
  assert pg_temp.chaves(v_x) = 'atendimentos,clientes,conversao_percentual,convertidos,pa,pecas_liquidas,pm,ticket_medio,tickets,venda_liquida,vendedor', 'E3 keys';
  assert v_x ->> 'vendedor' = 'QA Ficticio Vend A' and (v_x ->> 'venda_liquida')::numeric = 900 and (v_x ->> 'atendimentos')::int = 3
     and (v_x ->> 'conversao_percentual')::int = 67, 'E4 seller A';
  assert v_r #>> '{dados,vendedores,1,vendedor}' = 'QA Ficticio Vend B' and (v_r #>> '{dados,vendedores,1,venda_liquida}')::numeric = 200
     and (v_r #>> '{dados,vendedores,1,conversao_percentual}')::int = 0, 'E5 seller B';
  assert v_r::text not like '%Outros%' and v_r::text not like '%Total da loja%' and v_r::text not like '%Nome Legal%', 'E6 non-individual rows / legal names';

  -- F. Audit
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'vendas_periodo' and resultado = 'ok'
                 and parametros = jsonb_build_object('periodo', null, 'data_inicio', v_d2, 'data_fim', v_d1) and linhas = 4), 'F1 audit vendas';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'vendas_periodo' and resultado = 'parametro_invalido'
                 and parametros ->> 'periodo' = 'semana'), 'F2 invalid audited';
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred
                     and exists (select 1 from jsonb_object_keys(parametros) k where k not in ('periodo', 'data_inicio', 'data_fim', 'incluir_hoje', 'anos'))), 'F3 audit keys';
end;
$$;

rollback;
