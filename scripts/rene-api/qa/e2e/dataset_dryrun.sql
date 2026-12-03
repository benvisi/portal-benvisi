-- GENERATED FILE — do not edit. Rebuild: python -I scripts/rene-api/qa/e2e/build_dataset_dryrun.py
-- René end-to-end QA dataset: DRY RUN (apply + verify + cleanup, then exact-restoration
-- check). One transaction, ROLLED BACK: nothing persists. QA project only.
-- Expected: "Success. No rows returned".
begin;

-- ===== DECOYS (unrelated rows cleanup must preserve): dataset_dryrun_decoys.sql =====
do $$
declare
  v_d0 date := (now() at time zone 'America/Manaus')::date;
  v_fil text;
  v_rene uuid;
  v_vend uuid;
  v_ger uuid;
  v_pub_mes date;
  v_x uuid;
begin
  if (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception 'DECOYS_QA_ONLY';
  end if;
  select codigo_filial into v_fil from public.api_config where id = 1;
  select id into v_rene from public.funcionarios where cargo = 'Assistente';
  select id into v_vend from public.funcionarios
  where cargo = 'Vendedor' and is_active and apelido::text not ilike 'QA Demo %' order by created_at limit 1;
  select id into v_ger from public.funcionarios
  where cargo in ('Gerente', 'Administrador') and is_active and apelido::text not ilike 'QA Demo %' order by created_at limit 1;
  if v_vend is null or v_ger is null then
    raise exception 'DECOYS_PREREQ: QA needs one active Vendedor and one active Gerente/Administrador';
  end if;

  -- René suggestion from BEFORE the session (sugerido_em 2 days ago): must survive.
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por, sugerido_em)
  values ('ZZQA-PRESERVA-R', 'termo anterior rene', 'termo anterior rene', 'pendente', 'sugestao', v_rene, now() - interval '2 days');
  -- An employee's suggestion on another reference: must survive.
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por)
  values ('ZZQA-PRESERVA-E', 'termo de funcionario', 'termo de funcionario', 'pendente', 'sugestao', v_vend);
  -- Store sales row with the dataset's EXACT D-2 values but on D-3 (no dataset seller rows that day): must survive.
  insert into public.vendas_diarias_loja (codigo_filial, data_venda, venda_liquida, tickets, pecas_brutas, pecas_troca)
  values (v_fil, v_d0 - 3, 2390.00, 14, 33, 1);
  -- Real employee's operational rows outside the dataset's dates: must survive.
  insert into public.limpeza_atribuicoes (data, turno, tarefa, funcionario_id, origem, status)
  values (v_d0 - 5, 'manha', 'varrer', v_vend, 'automatica', 'pendente');
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em)
  values (v_vend, v_vend, false, 'concluido', ((v_d0 - 3) + time '15:00') at time zone 'America/Manaus', ((v_d0 - 3) + time '15:20') at time zone 'America/Manaus')
  returning id into v_x;
  insert into public.atendimento_clientes (id_atendimento, id_motivo, categoria, motivo_rotulo)
  select v_x, m.id, m.categoria, m.rotulo from public.atendimento_motivos m where m.codigo = 'compra_pessoal';
  insert into public.lista_vez_eventos (id_funcionario, dia_manaus, tipo, id_funcionario_ator, criado_em)
  values (v_vend, v_d0 - 3, 'saida_voluntaria', v_vend, ((v_d0 - 3) + time '16:00') at time zone 'America/Manaus');
  insert into public.turno_presenca (id_funcionario, checked_in_at)
  values (v_vend, ((v_d0 - 3) + time '09:00') at time zone 'America/Manaus');
  insert into public.contagens (iniciado_por, iniciado_em, submetido_por, submetido_em, status, revisada_por, revisada_em)
  values (v_vend, now() - interval '10 days', v_vend, now() - interval '10 days', 'revisada', v_ger, now() - interval '10 days');
  -- Escala publication by a real manager for another month (2 months ahead): must survive.
  v_pub_mes := (date_trunc('month', v_d0) + interval '2 months')::date;
  insert into public.escala_publicacoes (mes_referencia, publicado_por, ativa, nome_arquivo)
  values (v_pub_mes, v_ger, true, 'decoy-preservar.xlsx');
end;
$$;

create temp table dryrun_antes on commit drop as
  select 'funcionarios', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.funcionarios x), ''))
  union all select 'estoque_atual', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_atual x), ''))
  union all select 'estoque_barcodes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_barcodes x), ''))
  union all select 'estoque_precos_atual', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_precos_atual x), ''))
  union all select 'estoque_cores_mapeamento', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_cores_mapeamento x), ''))
  union all select 'estoque_termos_busca', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_termos_busca x), ''))
  union all select 'vendas_diarias_loja', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.vendas_diarias_loja x), ''))
  union all select 'vendas_diarias_vendedor', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.vendas_diarias_vendedor x), ''))
  union all select 'atendimentos', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.atendimentos x), ''))
  union all select 'atendimento_clientes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.atendimento_clientes x), ''))
  union all select 'atendimento_checklists', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.atendimento_checklists x), ''))
  union all select 'checklist_pendencias', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.checklist_pendencias x), ''))
  union all select 'checklist_pendencia_resolucoes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.checklist_pendencia_resolucoes x), ''))
  union all select 'checklist_conclusoes_avulsas', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.checklist_conclusoes_avulsas x), ''))
  union all select 'escala_publicacoes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.escala_publicacoes x), ''))
  union all select 'escala_entradas', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.escala_entradas x), ''))
  union all select 'turno_presenca', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.turno_presenca x), ''))
  union all select 'lista_vez_fila', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.lista_vez_fila x), ''))
  union all select 'lista_vez_eventos', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.lista_vez_eventos x), ''))
  union all select 'limpeza_atribuicoes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.limpeza_atribuicoes x), ''))
  union all select 'estoque_organizacao_atribuicoes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_organizacao_atribuicoes x), ''))
  union all select 'contagens', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.contagens x), ''))
  union all select 'contagem_itens', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.contagem_itens x), ''));

-- ===== APPLY: dataset_apply.sql =====
do $$
declare
  v_d0 date := (now() at time zone 'America/Manaus')::date;
  v_d1 date;  -- D-1
  v_d2 date;  -- D-2
  v_dom date; -- Sunday of D0's week
  v_fil text;
  v_a uuid; v_b uuid; v_c uuid; v_g uuid;
  v_pub uuid;
  v_x uuid;
  v_ck uuid;
  v_pend uuid;
  v_res uuid;
  v_cont uuid;
  m date;
begin
  v_d1 := v_d0 - 1;
  v_d2 := v_d0 - 2;
  v_dom := v_d0 - extract(dow from v_d0)::integer;

  -- 0. Preconditions: right project, nothing to collide with.
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception 'DATASET_QA_ONLY: this project is not the configured René QA environment';
  end if;
  select codigo_filial into v_fil from public.api_config where id = 1;
  if exists (select 1 from public.funcionarios where apelido::text ilike 'QA Demo %' or nome ilike 'Nome Legal Demo %') then
    raise exception 'DATASET_ALREADY_APPLIED: run dataset_cleanup.sql first';
  end if;
  if exists (select 1 from public.estoque_atual where produto like 'ZZQA-DEMO%')
     or exists (select 1 from public.estoque_barcodes where produto like 'ZZQA-DEMO%' or codigo_barra like '29900000000%')
     or exists (select 1 from public.estoque_precos_atual where produto like 'ZZQA-DEMO%')
     or exists (select 1 from public.estoque_termos_busca where produto like 'ZZQA-DEMO%')
     or exists (select 1 from public.estoque_cores_mapeamento where cor_codigo in ('0QD', '1QD')) then
    raise exception 'DATASET_CATALOG_COLLISION: ZZQA-DEMO / 0QD / 1QD / 29900000000xx rows already exist';
  end if;
  if exists (select 1 from public.escala_publicacoes where ativa and mes_referencia in (date_trunc('month', v_d1)::date, date_trunc('month', v_d0)::date)) then
    raise exception 'DATASET_ESCALA_COLLISION: QA already has an active Escala for D-1/D0';
  end if;
  if exists (select 1 from public.limpeza_atribuicoes where data between v_d1 and v_d0) then
    raise exception 'DATASET_LIMPEZA_COLLISION: QA has Limpeza assignments on D-1/D0';
  end if;
  if exists (select 1 from public.estoque_organizacao_atribuicoes where semana_inicio = v_dom) then
    raise exception 'DATASET_ORGANIZACAO_COLLISION: QA has Organização for this week';
  end if;
  if exists (select 1 from public.vendas_diarias_loja where codigo_filial = v_fil and data_venda between v_d2 and v_d1) then
    raise exception 'DATASET_VENDAS_COLLISION: QA has store sales on D-2/D-1';
  end if;
  if exists (select 1 from public.lista_vez_fila where dia_manaus = v_d0) or exists (select 1 from public.lista_vez_eventos where dia_manaus between v_d1 and v_d0) then
    raise exception 'DATASET_LISTA_VEZ_COLLISION: QA Lista da Vez is in use on D-1/D0';
  end if;
  if not exists (select 1 from public.atendimento_checklist_itens where versao = 2 and codigo = 'verificar_loja') then
    raise exception 'DATASET_PREREQ: checklist version 2 item verificar_loja missing';
  end if;

  -- 1. Employees (fictional, non-loginable). G is a Gestão-group manager.
  insert into public.funcionarios (nome, apelido, token_pin, cargo, codigo_vendedor_linx)
  values ('Nome Legal Demo Ana', 'QA Demo Ana', 'nologin-' || md5(random()::text), 'Vendedor', 'QAD01') returning id into v_a;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, codigo_vendedor_linx)
  values ('Nome Legal Demo Bruno', 'QA Demo Bruno', 'nologin-' || md5(random()::text), 'Vendedor', 'QAD02') returning id into v_b;
  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('Nome Legal Demo Carla', 'QA Demo Carla', 'nologin-' || md5(random()::text), 'Caixa') returning id into v_c;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, escala_grupo_gestao)
  values ('Nome Legal Demo Gestora', 'QA Demo Gestora', 'nologin-' || md5(random()::text), 'Gerente', true) returning id into v_g;

  -- 2. Catalog. ZZQA-DEMO1 in stock (2 colours x P/M/G); ZZQA-DEMO2 known to
  --    the barcode catalog only (sold out) — the D2.1 demonstration.
  insert into public.estoque_cores_mapeamento (cor_codigo, cor_descricao_linx, cor_nome_portal, cor_familia) values
    ('0QD', 'VERDE DEMO LINX', 'Verde Demo', 'Verde'),
    ('1QD', 'BRANCO DEMO LINX', 'Branco Demo', 'Branco');
  insert into public.estoque_atual (produto, desc_produto, tipo_produto, linha, cor_codigo, cor_descricao_linx, grade, tamanho_key, tamanho_venda, quantidade_estoque) values
    ('ZZQA-DEMO1', 'CAMISA POLO DEMO FICTICIA', 'POLO', 'MASCULINO', '0QD', 'VERDE DEMO LINX',  'P-M-G', 1, 'P', 2),
    ('ZZQA-DEMO1', 'CAMISA POLO DEMO FICTICIA', 'POLO', 'MASCULINO', '0QD', 'VERDE DEMO LINX',  'P-M-G', 2, 'M', 0),
    ('ZZQA-DEMO1', 'CAMISA POLO DEMO FICTICIA', 'POLO', 'MASCULINO', '0QD', 'VERDE DEMO LINX',  'P-M-G', 3, 'G', 1),
    ('ZZQA-DEMO1', 'CAMISA POLO DEMO FICTICIA', 'POLO', 'MASCULINO', '1QD', 'BRANCO DEMO LINX', 'P-M-G', 1, 'P', 0),
    ('ZZQA-DEMO1', 'CAMISA POLO DEMO FICTICIA', 'POLO', 'MASCULINO', '1QD', 'BRANCO DEMO LINX', 'P-M-G', 2, 'M', 3),
    ('ZZQA-DEMO1', 'CAMISA POLO DEMO FICTICIA', 'POLO', 'MASCULINO', '1QD', 'BRANCO DEMO LINX', 'P-M-G', 3, 'G', 0);
  insert into public.estoque_precos_atual (produto, cor_codigo, preco) values
    ('ZZQA-DEMO1', '0QD', 499.90), ('ZZQA-DEMO1', '1QD', 459.90);
  insert into public.estoque_barcodes (codigo_barra, produto, cor_codigo, tamanho_key, tamanho_venda, desc_produto, cor_descricao_linx) values
    ('2990000000011', 'ZZQA-DEMO1', '0QD', 1, 'P', 'CAMISA POLO DEMO FICTICIA', 'VERDE DEMO LINX'),
    ('2990000000028', 'ZZQA-DEMO1', '0QD', 2, 'M', 'CAMISA POLO DEMO FICTICIA', 'VERDE DEMO LINX'),
    ('2990000000035', 'ZZQA-DEMO1', '0QD', 3, 'G', 'CAMISA POLO DEMO FICTICIA', 'VERDE DEMO LINX'),
    ('2990000000042', 'ZZQA-DEMO1', '1QD', 1, 'P', 'CAMISA POLO DEMO FICTICIA', 'BRANCO DEMO LINX'),
    ('2990000000059', 'ZZQA-DEMO1', '1QD', 2, 'M', 'CAMISA POLO DEMO FICTICIA', 'BRANCO DEMO LINX'),
    ('2990000000066', 'ZZQA-DEMO1', '1QD', 3, 'G', 'CAMISA POLO DEMO FICTICIA', 'BRANCO DEMO LINX'),
    ('2990000000073', 'ZZQA-DEMO2', '0QD', 1, '38', 'BERMUDA DEMO FICTICIA', 'VERDE DEMO LINX'),
    ('2990000000080', 'ZZQA-DEMO2', '0QD', 2, '40', 'BERMUDA DEMO FICTICIA', 'VERDE DEMO LINX');
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por, moderado_por, moderado_em)
  values ('ZZQA-DEMO1', 'camisa polo demo', 'camisa polo demo', 'aprovado', 'admin', v_g, v_g, now());

  -- 3. Daily sales, D-2 and D-1 (store rows = sellers + 'Outros').
  insert into public.vendas_diarias_vendedor (codigo_filial, data_venda, funcionario_id, codigo_vendedor_linx, venda_liquida, tickets, pecas_brutas, pecas_troca) values
    (v_fil, v_d2, v_a, 'QAD01', 1440.00, 8, 20, 0),
    (v_fil, v_d1, v_a, 'QAD01',  720.00, 4, 16, 0),
    (v_fil, v_d2, v_b, 'QAD02',  750.00, 5, 11, 1),
    (v_fil, v_d1, v_b, 'QAD02',  450.00, 3,  6, 0);
  insert into public.vendas_diarias_loja (codigo_filial, data_venda, venda_liquida, tickets, pecas_brutas, pecas_troca) values
    (v_fil, v_d2, 2390.00, 14, 33, 1),
    (v_fil, v_d1, 1270.00,  8, 24, 0);

  -- 4. Atendimentos concluded on D-1 (15:00-16:20 Manaus), with outcomes and
  --    one checklist category each; one cancelled (excluded everywhere).
  -- Ana a1: 1 customer, Pessoal (convertido); checklist by herself.
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em)
  values (v_a, v_a, false, 'concluido', (v_d1 + time '14:40') at time zone 'America/Manaus', (v_d1 + time '15:00') at time zone 'America/Manaus') returning id into v_x;
  insert into public.atendimento_clientes (id_atendimento, id_motivo, categoria, motivo_rotulo)
  select v_x, m.id, m.categoria, m.rotulo from public.atendimento_motivos m where m.codigo = 'compra_pessoal';
  insert into public.atendimento_checklists (id_atendimento, id_funcionario, versao, respostas, id_funcionario_ator, checklist_validado, completado_em)
  values (v_x, v_a, 2, '[{"codigo":"conferir_provador","concluido":true},{"codigo":"arrumar_devolver_pecas","concluido":true},{"codigo":"verificar_loja","concluido":true}]',
          v_a, true, (v_d1 + time '15:00') at time zone 'America/Manaus');
  -- Ana a2: 2 customers, Presente (convertido) + Preço (não convertido); checklist by the manager.
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em)
  values (v_a, v_a, false, 'concluido', (v_d1 + time '15:05') at time zone 'America/Manaus', (v_d1 + time '15:30') at time zone 'America/Manaus') returning id into v_x;
  insert into public.atendimento_clientes (id_atendimento, id_motivo, categoria, motivo_rotulo)
  select v_x, m.id, m.categoria, m.rotulo from public.atendimento_motivos m where m.codigo in ('compra_presente', 'preco');
  insert into public.atendimento_checklists (id_atendimento, id_funcionario, versao, respostas, id_funcionario_ator, checklist_validado, completado_em)
  values (v_x, v_a, 2, '[{"codigo":"conferir_provador","concluido":true},{"codigo":"arrumar_devolver_pecas","concluido":true},{"codigo":"verificar_loja","concluido":true}]',
          v_g, true, (v_d1 + time '15:30') at time zone 'America/Manaus');
  -- Ana a3: 1 customer, Olhando (não convertido) with customer free text; checklist deferred, still pending.
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em)
  values (v_a, v_a, false, 'concluido', (v_d1 + time '15:35') at time zone 'America/Manaus', (v_d1 + time '16:00') at time zone 'America/Manaus') returning id into v_x;
  insert into public.atendimento_clientes (id_atendimento, id_motivo, categoria, motivo_rotulo, detalhe)
  select v_x, m.id, m.categoria, m.rotulo, 'Texto livre ficticio do cliente (nunca exposto)' from public.atendimento_motivos m where m.codigo = 'so_olhando';
  insert into public.checklist_pendencias (id_atendimento, id_funcionario, checklist_versao, politica_no_momento, status, adiado_em)
  values (v_x, v_a, 2, 'defer_allowed', 'pending', (v_d1 + time '16:00') at time zone 'America/Manaus');
  -- Bruno b1: 1 customer, Troca (convertido); deferred, resolved 3 h later by a standalone checklist.
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em)
  values (v_b, v_b, false, 'concluido', (v_d1 + time '14:45') at time zone 'America/Manaus', (v_d1 + time '15:10') at time zone 'America/Manaus') returning id into v_x;
  insert into public.atendimento_clientes (id_atendimento, id_motivo, categoria, motivo_rotulo)
  select v_x, m.id, m.categoria, m.rotulo from public.atendimento_motivos m where m.codigo = 'troca_convertido';
  insert into public.checklist_conclusoes_avulsas (id_funcionario, id_funcionario_ator, versao, respostas, completado_em)
  values (v_b, v_b, 2, '[{"codigo":"conferir_provador","concluido":true},{"codigo":"arrumar_devolver_pecas","concluido":true},{"codigo":"verificar_loja","concluido":true}]',
          (v_d1 + time '18:10') at time zone 'America/Manaus') returning id into v_ck;
  -- Same shape as the Portal's resolution flow: pendência -> resolução row
  -- pointing at the standalone checklist -> pendência linked to it.
  insert into public.checklist_pendencias (id_atendimento, id_funcionario, checklist_versao, politica_no_momento, status, adiado_em, resolvido_em, tipo_resolucao)
  values (v_x, v_b, 2, 'defer_allowed', 'resolved', (v_d1 + time '15:10') at time zone 'America/Manaus', (v_d1 + time '18:10') at time zone 'America/Manaus', 'checklist_avulso')
  returning id into v_pend;
  insert into public.checklist_pendencia_resolucoes (id_pendencia, tipo_resolucao, id_checklist_avulso, versao_resolucao, resolvido_em)
  values (v_pend, 'checklist_avulso', v_ck, 2, (v_d1 + time '18:10') at time zone 'America/Manaus')
  returning id into v_res;
  update public.checklist_pendencias set id_resolucao = v_res where id = v_pend;
  -- Bruno b2: no customer recorded; closed by the manager WITHOUT validating (one item unconfirmed).
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em)
  values (v_b, v_b, false, 'concluido', (v_d1 + time '16:00') at time zone 'America/Manaus', (v_d1 + time '16:20') at time zone 'America/Manaus') returning id into v_x;
  insert into public.atendimento_checklists (id_atendimento, id_funcionario, versao, respostas, id_funcionario_ator, checklist_validado, completado_em)
  values (v_x, v_b, 2, '[{"codigo":"conferir_provador","concluido":true},{"codigo":"arrumar_devolver_pecas","concluido":true},{"codigo":"verificar_loja","concluido":false}]',
          v_g, false, (v_d1 + time '16:20') at time zone 'America/Manaus');
  -- Bruno b3: cancelled on D-1 (excluded from conversion and checklist).
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, cancelado_em, id_funcionario_cancelou)
  values (v_b, v_b, false, 'cancelado', (v_d1 + time '17:00') at time zone 'America/Manaus', (v_d1 + time '17:01') at time zone 'America/Manaus', v_b);

  -- 5. Escala: D-1 and D0 published (Gestora is Gestão: hours withheld).
  for m in select distinct date_trunc('month', d)::date from unnest(array[v_d1, v_d0]) d loop
    insert into public.escala_publicacoes (mes_referencia, publicado_por, ativa, nome_arquivo)
    values (m, v_g, true, 'qa-demo-ficticio.xlsx');
  end loop;
  insert into public.escala_entradas (id_publicacao, id_funcionario, data, status, hora_inicio, hora_fim)
  select p.id, x.f, x.d, x.s, x.hi, x.hf
  from (values
      (v_a, v_d1, 'trabalho', time '10:00', time '18:00'), (v_b, v_d1, 'trabalho', time '12:00', time '20:00'),
      (v_c, v_d1, 'folga', null, null),                    (v_g, v_d1, 'trabalho', time '09:00', time '17:00'),
      (v_a, v_d0, 'trabalho', time '10:00', time '18:00'), (v_b, v_d0, 'trabalho', time '12:00', time '20:00'),
      (v_c, v_d0, 'ferias', null, null),                   (v_g, v_d0, 'trabalho', time '09:00', time '17:00')
    ) x(f, d, s, hi, hf)
  join public.escala_publicacoes p on p.ativa and p.mes_referencia = date_trunc('month', x.d)::date and p.publicado_por = v_g;

  -- 6. "Iniciar atividades" check-ins: D-1 for Ana, Bruno, Carla; D0 for Ana.
  insert into public.turno_presenca (id_funcionario, checked_in_at) values
    (v_a, (v_d1 + time '09:55') at time zone 'America/Manaus'),
    (v_b, (v_d1 + time '11:50') at time zone 'America/Manaus'),
    (v_c, (v_d1 + time '08:58') at time zone 'America/Manaus'),
    (v_a, now());

  -- 7. Lista da Vez on D0: Ana available #1, Carla available #2, Bruno in an
  --    active atendimento #3. Events: Carla left and re-entered on D0; the
  --    manager removed Bruno on D-1 (actor never exposed).
  insert into public.lista_vez_fila (id_funcionario, dia_manaus, posicao, disponivel, na_fila) values
    (v_a, v_d0, 1, true, true), (v_c, v_d0, 2, true, true), (v_b, v_d0, 3, false, true);
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em)
  values (v_b, v_b, false, 'ativo', now() - interval '10 minutes');
  insert into public.lista_vez_eventos (id_funcionario, dia_manaus, tipo, id_funcionario_ator, criado_em) values
    (v_c, v_d0, 'saida_voluntaria', v_c, now() - interval '30 minutes'),
    (v_c, v_d0, 'reingresso', v_c, now() - interval '20 minutes'),
    (v_b, v_d1, 'remocao_admin', v_g, (v_d1 + time '19:00') at time zone 'America/Manaus');

  -- 8. Limpeza D-1/D0: done, late, conflict (free text never exposed), no candidate.
  insert into public.limpeza_atribuicoes (data, turno, tarefa, funcionario_id, origem, bloqueada, status, conflito_motivo, concluido_por, concluido_em, criado_por) values
    (v_d1, 'manha', 'varrer',      v_a,  'automatica', false, 'concluida',     null, v_a, (v_d1 + time '10:30') at time zone 'America/Manaus', v_g),
    (v_d1, 'tarde', 'passar_pano', v_b,  'automatica', false, 'pendente',      null, null, null, v_g),
    (v_d0, 'manha', 'varrer',      v_c,  'manual',     false, 'conflito',      'Motivo livre ficticio (nunca exposto)', null, null, v_g),
    (v_d0, 'tarde', 'passar_pano', null, 'automatica', false, 'sem_candidato', null, null, null, v_g);

  -- 9. Organização, week of D0: shelf 1 done by Ana (5/5), shelf 2 Bruno 2/5.
  insert into public.estoque_organizacao_atribuicoes (semana_inicio, funcionario_id, numero_estante, prateleiras_concluidas, origem, concluido_por, concluido_em) values
    (v_dom, v_a, 1, 5, 'automatica', v_a, now() - interval '1 hour'),
    (v_dom, v_b, 2, 2, 'automatica', null, null);

  -- 10. Packaging: one reviewed count on D-1 (3 items), one pending review.
  insert into public.contagens (iniciado_por, iniciado_em, submetido_por, submetido_em, status, observacao, revisada_por, revisada_em)
  values (v_a, (v_d1 + time '16:00') at time zone 'America/Manaus', v_a, (v_d1 + time '16:30') at time zone 'America/Manaus', 'revisada',
          'Observacao livre ficticia (nunca exposta)', v_g, (v_d1 + time '17:00') at time zone 'America/Manaus')
  returning id into v_cont;
  insert into public.contagem_itens (id_contagem, id_item, pacotes_fechados, unidades_avulsas)
  select v_cont, i.id, x.p, x.u
  from (values ('sacola_boutique', 'M', 3, 12), ('envelope', 'PP', 2, 0), ('seda', 'TU', 1, 40)) x(fam, tam, p, u)
  join public.contagem_embalagem_itens i on i.familia = x.fam and i.tamanho = x.tam;
  insert into public.contagens (iniciado_por, iniciado_em, submetido_por, submetido_em, status)
  values (v_b, now() - interval '50 minutes', v_b, now() - interval '40 minutes', 'pendente_revisao');
end;
$$;

-- ===== VERIFY: dataset_verify.sql =====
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

-- ===== CLEANUP: dataset_cleanup.sql =====
do $$
declare
  v_ids uuid[];
  v_rene uuid;
  v_fil text;
  v_n int;
  v_desde timestamptz;
begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception 'CLEANUP_QA_ONLY: this project is not the configured René QA environment';
  end if;
  select codigo_filial into v_fil from public.api_config where id = 1;
  select id into v_rene from public.funcionarios where cargo = 'Assistente';
  select coalesce(array_agg(id), '{}') into v_ids from public.funcionarios
  where apelido::text ilike 'QA Demo %' and nome ilike 'Nome Legal Demo %';
  if (select count(*) from public.funcionarios where apelido::text ilike 'QA Demo %') <> cardinality(v_ids) then
    raise exception 'CLEANUP_ABORTED: a ''QA Demo'' employee does not carry the dataset legal-name marker; inspect manually';
  end if;

  -- 1. Search terms: the dataset's own rows, and René's suggestions made
  --    DURING the session only (on or after the moment the dataset was
  --    applied = the dataset employees' created_at). René suggestions from
  --    before the session are preserved. The full-scope credential is only
  --    provisioned after the apply (runbook Stage B), and it is revoked
  --    BEFORE this cleanup, so no session suggestion can fall outside the
  --    window. If the dataset is already gone, no René row is deleted.
  select min(created_at) into v_desde from public.funcionarios where id = any(v_ids);
  delete from public.estoque_termos_busca
  where produto like 'ZZQA-DEMO%'
     or (sugerido_por = v_rene and v_desde is not null and sugerido_em >= v_desde)
     or sugerido_por = any(v_ids) or moderado_por = any(v_ids) or desativado_por = any(v_ids) or reativado_por = any(v_ids);

  -- 2. Store sales rows: only where the dataset's exact values sit on a date
  --    that also carries dataset seller rows. Must run before step 3.
  delete from public.vendas_diarias_loja l
  using (values (2390.00::numeric, 14, 33, 1), (1270.00::numeric, 8, 24, 0)) x(venda, tk, br, tr)
  where l.codigo_filial = v_fil
    and (l.venda_liquida, l.tickets, l.pecas_brutas, l.pecas_troca) = (x.venda, x.tk, x.br, x.tr)
    and exists (select 1 from public.vendas_diarias_vendedor v
                where v.funcionario_id = any(v_ids) and v.codigo_filial = l.codigo_filial and v.data_venda = l.data_venda);
  delete from public.vendas_diarias_vendedor where funcionario_id = any(v_ids);

  -- 3. Atendimentos and checklist records (deferrals cascade to resolutions;
  --    atendimentos cascade to customers, checklists and deferrals).
  delete from public.checklist_pendencias where id_funcionario = any(v_ids);
  delete from public.atendimentos
  where id_funcionario = any(v_ids) or id_funcionario_iniciador = any(v_ids) or id_funcionario_cancelou = any(v_ids)
     or id_funcionario_concluiu = any(v_ids) or id_funcionario_iniciou_fechamento = any(v_ids);
  delete from public.checklist_conclusoes_avulsas where id_funcionario = any(v_ids) or id_funcionario_ator = any(v_ids);

  -- 4. Escala, check-ins, Lista da Vez.
  delete from public.escala_entradas where id_funcionario = any(v_ids);
  delete from public.escala_publicacoes p
  where p.publicado_por = any(v_ids)
    and not exists (select 1 from public.escala_entradas e where e.id_publicacao = p.id);
  delete from public.turno_presenca where id_funcionario = any(v_ids);
  delete from public.lista_vez_fila where id_funcionario = any(v_ids);
  delete from public.lista_vez_eventos where id_funcionario = any(v_ids) or id_funcionario_ator = any(v_ids);

  -- 5. Limpeza and Organização.
  delete from public.limpeza_atribuicoes
  where criado_por = any(v_ids) or funcionario_id = any(v_ids) or concluido_por = any(v_ids) or atualizado_por = any(v_ids);
  delete from public.estoque_organizacao_atribuicoes
  where funcionario_id = any(v_ids) or concluido_por = any(v_ids) or criado_por = any(v_ids) or atualizado_por = any(v_ids);

  -- 6. Packaging counts (items cascade).
  delete from public.contagens where iniciado_por = any(v_ids) or submetido_por = any(v_ids) or revisada_por = any(v_ids);

  -- 7. Catalog.
  delete from public.estoque_barcodes where produto like 'ZZQA-DEMO%';
  delete from public.estoque_precos_atual where produto like 'ZZQA-DEMO%';
  delete from public.estoque_atual where produto like 'ZZQA-DEMO%';
  delete from public.estoque_cores_mapeamento where cor_codigo in ('0QD', '1QD');

  -- 8. Employees last: any reference left anywhere makes this fail.
  delete from public.funcionarios where id = any(v_ids);

  -- 9. Residual checks.
  assert not exists (select 1 from public.funcionarios where apelido::text ilike 'QA Demo %' or nome ilike 'Nome Legal Demo %'), 'C1 employees left';
  assert not exists (select 1 from public.estoque_atual where produto like 'ZZQA-DEMO%')
     and not exists (select 1 from public.estoque_barcodes where produto like 'ZZQA-DEMO%' or codigo_barra like '29900000000%')
     and not exists (select 1 from public.estoque_precos_atual where produto like 'ZZQA-DEMO%')
     and not exists (select 1 from public.estoque_cores_mapeamento where cor_codigo in ('0QD', '1QD')), 'C2 catalog rows left';
  assert not exists (select 1 from public.estoque_termos_busca
                     where produto like 'ZZQA-DEMO%' or (sugerido_por = v_rene and v_desde is not null and sugerido_em >= v_desde)), 'C3 search terms left';
  select count(*) into v_n from public.escala_publicacoes where nome_arquivo = 'qa-demo-ficticio.xlsx';
  assert v_n = 0, 'C4 Escala publications left: ' || v_n;
end;
$$;

-- ===== Exact restoration =====
do $$
declare v_dif text;
begin
  select string_agg(a.t, ', ') into v_dif
  from dryrun_antes a(t, h)
  join (
  select 'funcionarios', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.funcionarios x), ''))
  union all select 'estoque_atual', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_atual x), ''))
  union all select 'estoque_barcodes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_barcodes x), ''))
  union all select 'estoque_precos_atual', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_precos_atual x), ''))
  union all select 'estoque_cores_mapeamento', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_cores_mapeamento x), ''))
  union all select 'estoque_termos_busca', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_termos_busca x), ''))
  union all select 'vendas_diarias_loja', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.vendas_diarias_loja x), ''))
  union all select 'vendas_diarias_vendedor', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.vendas_diarias_vendedor x), ''))
  union all select 'atendimentos', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.atendimentos x), ''))
  union all select 'atendimento_clientes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.atendimento_clientes x), ''))
  union all select 'atendimento_checklists', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.atendimento_checklists x), ''))
  union all select 'checklist_pendencias', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.checklist_pendencias x), ''))
  union all select 'checklist_pendencia_resolucoes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.checklist_pendencia_resolucoes x), ''))
  union all select 'checklist_conclusoes_avulsas', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.checklist_conclusoes_avulsas x), ''))
  union all select 'escala_publicacoes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.escala_publicacoes x), ''))
  union all select 'escala_entradas', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.escala_entradas x), ''))
  union all select 'turno_presenca', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.turno_presenca x), ''))
  union all select 'lista_vez_fila', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.lista_vez_fila x), ''))
  union all select 'lista_vez_eventos', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.lista_vez_eventos x), ''))
  union all select 'limpeza_atribuicoes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.limpeza_atribuicoes x), ''))
  union all select 'estoque_organizacao_atribuicoes', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.estoque_organizacao_atribuicoes x), ''))
  union all select 'contagens', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.contagens x), ''))
  union all select 'contagem_itens', md5(coalesce((select string_agg(x::text, '|' order by x::text) from public.contagem_itens x), ''))
  ) d(t, h) using (t)
  where a.h is distinct from d.h;
  assert v_dif is null, 'DRYRUN tables not restored exactly: ' || v_dif;
end;
$$;

rollback;
