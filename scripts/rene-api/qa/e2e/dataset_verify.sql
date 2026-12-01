-- René API — fictional QA dataset: VERIFY (read-only in effect: one
-- transaction, rolled back). Run right after dataset_apply.sql, and again
-- right before René's end-to-end session, to prove the data and every
-- documented expected result. QA project fupdeihsucacsprunljk only.
--
-- Uses a temporary, rolled-back test credential (rene_qa_0000e2e1); it never
-- persists. D0 is read from the dataset itself, so historical expectations
-- hold on any later day; "today" checks run only on D0 (Lista da Vez,
-- check-in today, operational controls).
--
-- Expected: "Success. No rows returned". Any ERROR names the failed check
-- (prefix V…); see docs/api/rene-e2e-qa-dataset.md for the expected values.
begin;

do $$
declare
  t constant text := 'rene_qa_0000e2e1.' || repeat('V', 43);
  v_g uuid; v_d0 date; v_d1 date; v_d2 date; v_dom date; v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_r jsonb; v_x jsonb; v_n int;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', 'V0 not the René QA environment';
  select id into v_g from public.funcionarios where apelido = 'QA Demo Gestora' and nome = 'Nome Legal Demo Gestora';
  assert v_g is not null, 'V0 dataset not applied (run dataset_apply.sql)';
  select max(data) into v_d0 from public.limpeza_atribuicoes where criado_por = v_g;
  v_d1 := v_d0 - 1; v_d2 := v_d0 - 2; v_dom := v_d0 - extract(dow from v_d0)::integer;
  assert (select count(*) from public.funcionarios where apelido::text ilike 'QA Demo %') = 4, 'V0 dataset employees';
  assert not exists (select 1 from public.funcionarios where apelido::text ilike 'QA Demo %' and token_pin ~ '^[0-9]{4}$'), 'V0 dataset employee can log in';
  assert (select count(*) from public.estoque_atual where produto = 'ZZQA-DEMO1') = 6
     and (select count(*) from public.estoque_barcodes where produto like 'ZZQA-DEMO%') = 8, 'V0 catalog rows missing (was a QA inventory sync run?)';

  perform public.api_provisionar_credencial('rene_qa_0000e2e1', public.hash_session_token(t),
    (select array_agg(codigo) from public.api_escopos), 'verificacao dataset e2e');
  perform public.api_definir_limites('rene_qa_0000e2e1', 600, 100000);
  perform set_config('request.headers', json_build_object('x-rene-api-key', t, 'user-agent', 'verificacao')::text, true);

  -- status
  assert (public.rene_status() ->> 'ok')::boolean, 'V1 status';

  -- catalogo
  v_r := public.rene_catalogo_buscar('camisa polo demo', 5) -> 'dados';
  assert (v_r ->> 'quantidade')::int = 1 and v_r #>> '{itens,0,produto}' = 'ZZQA-DEMO1' and (v_r #>> '{itens,0,unidades_total}')::int = 6
     and (v_r #>> '{itens,0,cores_disponiveis}')::int = 2, 'V2 search by approved term: ' || v_r::text;
  v_r := public.rene_catalogo_produto('zzqa-demo1') -> 'dados';
  assert (v_r ->> 'encontrado')::boolean and (v_r ->> 'unidades_total')::int = 6 and jsonb_array_length(v_r -> 'cores') = 2, 'V2 product detail: ' || v_r::text;
  assert exists (select 1 from jsonb_array_elements(v_r -> 'cores') c where c ->> 'cor_codigo' = '0QD' and c ->> 'cor_nome' = 'Verde Demo'
                 and (c ->> 'preco')::numeric = 499.90 and (c ->> 'unidades_total')::int = 3), 'V2 colour 0QD';
  assert exists (select 1 from jsonb_array_elements(v_r -> 'cores') c where c ->> 'cor_codigo' = '1QD' and (c ->> 'preco')::numeric = 459.90
                 and (c ->> 'unidades_total')::int = 3), 'V2 colour 1QD';
  assert (public.rene_catalogo_produto('ZZQA-DEMO2') #>> '{dados,encontrado}')::boolean = false, 'V2 out-of-stock reference has no stock detail';
  v_r := public.rene_catalogo_codigo_barra('2990000000011') -> 'dados';
  assert v_r ->> 'resultado' = 'DISPONIVEL' and v_r ->> 'produto' = 'ZZQA-DEMO1' and v_r ->> 'tamanho' = 'P'
     and (v_r ->> 'quantidade')::int = 2 and (v_r ->> 'preco')::numeric = 499.90, 'V2 barcode in stock: ' || v_r::text;
  v_r := public.rene_catalogo_codigo_barra('2990000000073') -> 'dados';
  assert v_r ->> 'resultado' = 'REFERENCIA_ESGOTADA' and v_r ->> 'produto' = 'ZZQA-DEMO2' and (v_r ->> 'quantidade')::int = 0, 'V2 barcode sold out: ' || v_r::text;

  -- termos_busca (D2.1)
  v_r := public.rene_termos_busca_sugerir('ZZQA-DEMO2', 'bermuda demo');
  assert (v_r ->> 'ok')::boolean and v_r #>> '{dados,status}' = 'pendente', 'V3 out-of-stock known reference: ' || v_r::text;
  assert public.rene_termos_busca_sugerir('ZZQA-NAOEXISTE', 'bermuda demo') ->> 'erro' = 'PRODUTO_NAO_ENCONTRADO', 'V3 unknown reference';
  assert public.rene_termos_busca_sugerir('ZZQA-DEMO1', 'Camisa Polo Demo') ->> 'erro' = 'TERMO_JA_APROVADO', 'V3 duplicate of approved term';
  assert (public.rene_termos_busca_minhas_sugestoes(null, 10) #>> '{dados,quantidade}')::int >= 1, 'V3 own suggestions';

  -- vendas (D-2..D-1)
  v_r := public.rene_vendas_periodo(null, v_d2, v_d1) #> '{dados,linhas}';
  assert jsonb_array_length(v_r) = 4, 'V4 four lines: ' || v_r::text;
  assert v_r -> 0 @> '{"vendedor":"QA Demo Ana","tipo":"vendedor","venda_liquida":2160.00,"tickets":12,"pecas_liquidas":36,"ticket_medio":180,"pa":3,"pm":60}', 'V4 Ana';
  assert v_r -> 1 @> '{"vendedor":"QA Demo Bruno","venda_liquida":1200.00,"tickets":8,"pecas_brutas":17,"pecas_troca":1,"pecas_liquidas":16,"ticket_medio":150,"pa":2,"pm":75}', 'V4 Bruno';
  assert v_r -> 2 @> '{"vendedor":"Outros","tipo":"outros","venda_liquida":300.00,"tickets":2,"pecas_liquidas":4}', 'V4 Outros';
  assert v_r -> 3 @> '{"vendedor":"Total da loja","tipo":"total","venda_liquida":3660.00,"tickets":22,"pecas_brutas":57,"pecas_troca":1,"pecas_liquidas":56}', 'V4 store total';
  assert (public.rene_vendas_comparativo('ano', true, 2) ->> 'ok')::boolean, 'V4 comparison callable';

  -- atendimentos (D-1)
  v_r := public.rene_atendimentos_resumo(v_d1, v_d1) -> 'dados';
  assert v_r -> 'loja' = '{"atendimentos":5,"clientes":5,"convertidos":3,"nao_convertidos":2,"conversao_percentual":60}', 'V5 store: ' || (v_r -> 'loja')::text;
  assert v_r -> 'por_vendedor' = '[{"vendedor":"QA Demo Ana","atendimentos":3,"clientes":4,"convertidos":2,"conversao_percentual":50},{"vendedor":"QA Demo Bruno","atendimentos":2,"clientes":1,"convertidos":1,"conversao_percentual":100}]', 'V5 per seller: ' || (v_r -> 'por_vendedor')::text;
  assert jsonb_array_length(v_r -> 'resultados') = 5 and v_r::text not like '%Texto livre%', 'V5 outcomes / free text';

  -- desempenho (D-2..D-1)
  v_r := public.rene_desempenho_individual(v_d2, v_d1) #> '{dados,vendedores}';
  assert jsonb_array_length(v_r) = 2
     and v_r -> 0 @> '{"vendedor":"QA Demo Ana","venda_liquida":2160.00,"atendimentos":3,"clientes":4,"convertidos":2,"conversao_percentual":50}'
     and v_r -> 1 @> '{"vendedor":"QA Demo Bruno","venda_liquida":1200.00,"atendimentos":2,"clientes":1,"convertidos":1,"conversao_percentual":100}', 'V6 performance: ' || v_r::text;

  -- checklist (D-1)
  v_r := public.rene_checklist_conformidade(v_d1, v_d1) -> 'dados';
  v_x := v_r -> 'loja';
  assert (v_x ->> 'atendimentos_concluidos')::int = 5, 'V7 concluded: ' || v_x::text;
  assert v_x -> 'categorias' = '{"concluido_no_fechamento":1,"concluido_pela_gestao":1,"excecao_gestao_sem_validacao":1,"adiado_resolvido_no_fechamento":0,"adiado_resolvido_avulso":1,"adiado_pendente":1,"dispensado_verificacao_periodica":0,"sem_registro":0}', 'V7 categories: ' || (v_x -> 'categorias')::text;
  assert (v_x #>> '{adiamentos_resolvidos,quantidade}')::int = 1 and (v_x #>> '{adiamentos_resolvidos,horas_mediana}')::numeric = 3
     and (v_x #>> '{adiamentos_resolvidos,horas_maximo}')::numeric = 3, 'V7 resolved deferrals: ' || (v_x -> 'adiamentos_resolvidos')::text;
  assert (v_x ->> 'checklists_avulsos')::int = 1 and (v_x #>> '{pendencias_abertas_agora,quantidade}')::int >= 1, 'V7 standalone / open';
  assert v_r -> 'itens_nao_confirmados_em_excecoes' @> '[{"versao":2,"codigo":"verificar_loja","quantidade":1}]'
     and jsonb_array_length(v_r -> 'itens_nao_confirmados_em_excecoes') = 1, 'V7 unconfirmed items: ' || (v_r -> 'itens_nao_confirmados_em_excecoes')::text;
  assert v_r ->> 'politica_atual' = (select policy from public.checklist_config where id = 1), 'V7 policy';

  -- escala (D-1..D0): Gestão hours withheld, folga/férias, parity with the Portal function.
  v_r := (select jsonb_agg(i) from jsonb_array_elements(public.rene_escala(v_d1, v_d0) #> '{dados,itens}') i where i ->> 'vendedor' like 'QA Demo %');
  assert jsonb_array_length(v_r) = 8, 'V8 rows: ' || coalesce(v_r::text, 'null');
  assert v_r @> jsonb_build_array(
      jsonb_build_object('data', v_d1, 'vendedor', 'QA Demo Ana', 'hora_inicio', '10:00:00', 'hora_fim', '18:00:00'),
      jsonb_build_object('data', v_d1, 'vendedor', 'QA Demo Carla', 'secao', 'folga'),
      jsonb_build_object('data', v_d0, 'vendedor', 'QA Demo Carla', 'secao', 'ferias'),
      jsonb_build_object('data', v_d0, 'vendedor', 'QA Demo Bruno', 'hora_inicio', '12:00:00', 'hora_fim', '20:00:00'),
      jsonb_build_object('data', v_d0, 'vendedor', 'QA Demo Gestora', 'hora_inicio', null, 'hora_fim', null)), 'V8 entries: ' || v_r::text;
  assert not exists (
      select 1 from jsonb_array_elements(v_r) i join public.funcionarios f on f.apelido::text = i ->> 'vendedor'
      join public.escala_periodo_dados(v_d1, v_d0, true) e on e.id_funcionario = f.id and e.data = (i ->> 'data')::date
      where e.secao is distinct from i ->> 'secao'), 'V8 section differs from the Portal';

  -- presença (D-1..D0)
  v_r := (select jsonb_agg(i) from jsonb_array_elements(public.rene_presenca(v_d1, least(v_d0, v_hoje)) #> '{dados,itens}') i where i ->> 'vendedor' like 'QA Demo %');
  assert jsonb_array_length(v_r) = 4 and v_r @> jsonb_build_array(
      jsonb_build_object('data', v_d1, 'vendedor', 'QA Demo Carla', 'registros', 1),
      jsonb_build_object('data', v_d0, 'vendedor', 'QA Demo Ana', 'registros', 1)), 'V9 check-ins: ' || coalesce(v_r::text, 'null');

  -- lista da vez: D-1 event (actor hidden); D0 state only on D0.
  v_r := public.rene_lista_vez(v_d1) -> 'dados';
  assert v_r -> 'eventos' @> '[{"tipo":"remocao_admin","vendedor":"QA Demo Bruno"}]' and v_r::text not like '%Gestora%', 'V10 past events: ' || v_r::text;
  if v_hoje = v_d0 then
    v_r := public.rene_lista_vez(null) -> 'dados';
    v_x := (select jsonb_agg(i order by n) from jsonb_array_elements(v_r -> 'estado_atual') with ordinality e(i, n) where i ->> 'vendedor' like 'QA Demo %');
    assert v_x = '[{"vendedor":"QA Demo Ana","status":"disponivel","ordem":1,"em_atendimento_desde":null},{"vendedor":"QA Demo Carla","status":"disponivel","ordem":2,"em_atendimento_desde":null}]'::jsonb
                 || jsonb_build_array(jsonb_build_object('vendedor', 'QA Demo Bruno', 'status', 'em_atendimento', 'ordem', null,
                                      'em_atendimento_desde', v_x #> '{2,em_atendimento_desde}'))
       and v_x #> '{2,em_atendimento_desde}' <> 'null'::jsonb, 'V10 queue today: ' || coalesce(v_x::text, 'null');
    assert (select count(*) from jsonb_array_elements(v_r -> 'eventos') i where i ->> 'vendedor' = 'QA Demo Carla') = 2, 'V10 events today';
  end if;

  -- limpeza (D-1..D0)
  v_r := public.rene_limpeza(v_d1, v_d0) -> 'dados';
  assert v_r -> 'resumo' = '{"total":4,"concluidas":1,"pendentes":1,"atrasadas":1,"conflitos":1,"sem_candidato":1,"requer_atencao":3}', 'V11 summary: ' || (v_r -> 'resumo')::text;
  assert v_r::text not like '%Motivo livre%', 'V11 conflict free text exposed';

  -- organização (week of D0)
  v_r := public.rene_organizacao(v_dom) -> 'dados';
  assert v_r -> 'resumo' = '{"estantes":2,"estantes_concluidas":1,"prateleiras_concluidas":7,"prateleiras_total":10}', 'V12 summary: ' || (v_r -> 'resumo')::text;

  -- controles (today only)
  if v_hoje = v_d0 then
    v_r := public.rene_operacoes_controles() -> 'dados';
    assert (v_r #>> '{escala,mes_atual_publicado}')::boolean and (v_r #>> '{lista_vez,na_fila}')::int >= 3 and (v_r #>> '{lista_vez,disponiveis}')::int >= 2
       and (v_r ->> 'presenca_hoje')::int >= 1 and (v_r #>> '{limpeza_hoje,total}')::int >= 2 and (v_r #>> '{limpeza_hoje,requer_atencao}')::int >= 3
       and (v_r #>> '{checklist,pendencias_abertas}')::int >= 1, 'V13 controls: ' || v_r::text;
  end if;

  -- embalagens (reviewed D-1)
  v_r := public.rene_embalagens(v_d1, v_d0) -> 'dados';
  assert (v_r ->> 'quantidade')::int >= 1 and (v_r ->> 'pendentes_revisao')::int >= 1, 'V14 counts: ' || v_r::text;
  v_x := (select c from jsonb_array_elements(v_r -> 'contagens') c where c ->> 'submetido_por' = 'QA Demo Ana');
  assert v_x ->> 'revisada_por' = 'QA Demo Gestora'
     and v_x -> 'itens' @> '[{"familia":"sacola_boutique","tamanho":"M","total_unidades":162},{"familia":"envelope","tamanho":"PP","total_unidades":200},{"familia":"seda","tamanho":"TU","total_unidades":540}]'
     and v_r::text not like '%Observacao livre%', 'V14 reviewed count: ' || coalesce(v_x::text, 'null');

  -- treinamentos (not seeded: callable, no dataset modules)
  v_r := public.rene_treinamentos() -> 'dados';
  assert v_r ? 'modulos' and exists (select 1 from jsonb_array_elements(v_r -> 'progresso') p where p ->> 'vendedor' = 'QA Demo Ana'), 'V15 training: ' || v_r::text;

  -- privacy across the data-bearing responses: no legal names, no employee ids.
  v_x := jsonb_build_array(public.rene_vendas_periodo(null, v_d2, v_d1), public.rene_atendimentos_resumo(v_d1, v_d1),
    public.rene_desempenho_individual(v_d2, v_d1), public.rene_checklist_conformidade(v_d1, v_d1), public.rene_escala(v_d1, v_d0),
    public.rene_presenca(v_d1, least(v_d0, v_hoje)), public.rene_lista_vez(v_d1), public.rene_limpeza(v_d1, v_d0),
    public.rene_organizacao(v_dom), public.rene_embalagens(v_d1, v_d0), public.rene_treinamentos(), public.rene_termos_busca_minhas_sugestoes(null, 50));
  assert v_x::text not like '%Nome Legal%', 'V16 legal name exposed';
  assert not exists (select 1 from public.funcionarios f where f.apelido::text ilike 'QA Demo %' and v_x::text like '%' || f.id::text || '%'), 'V16 employee id exposed';

  -- audit trail of this verification (rolled back with everything else).
  select count(*) into v_n from public.api_auditoria a where a.id_credencial = (select id from public.api_credenciais where identificador = 'rene_qa_0000e2e1') and a.resultado = 'ok';
  assert v_n >= 20, 'V16 audit trail: ' || v_n;
end;
$$;

rollback;
