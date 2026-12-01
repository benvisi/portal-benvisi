-- René API — fictional QA dataset for the first end-to-end integration: APPLY.
-- QA project fupdeihsucacsprunljk ONLY. This script COMMITS. Prepared
-- 2026-12-01; do not run until the QA package passed and the product owner
-- scheduled the end-to-end session (see docs/api/rene-e2e-qa-dataset.md).
--
-- Anchor: D0 = the Manaus date when this script runs. All records are placed
-- relative to D0 (D-2, D-1, D0), so "today" views (Lista da Vez, check-ins,
-- operational controls) are meaningful ON D0 ONLY. Apply on the morning of
-- the end-to-end session.
--
-- Everything is fictional and identifiable for cleanup:
--   employees  apelido 'QA Demo …', nome 'Nome Legal Demo …', Linx codes QAD0x
--   catalog    references ZZQA-DEMO1 / ZZQA-DEMO2, colour codes 0QD / 1QD,
--              barcodes 29900000000xx
--   other rows hang off the dataset employees (or carry them as criado_por).
-- Dataset employees cannot log in: their token_pin is not a 4-digit PIN.
-- Training is deliberately NOT seeded (published training content is
-- immutable and undeletable by design, so it could not be cleaned up).
--
-- Expected: "Success. No rows returned". Any ERROR aborts with nothing applied.
begin;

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

commit;
