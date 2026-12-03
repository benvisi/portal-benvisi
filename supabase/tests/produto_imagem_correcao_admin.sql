-- Behaviour tests for 20261201_002_add_produto_imagem_correcao_admin.
-- Rollback-safe: one DO block that ends by raising 'ALL_TESTS_PASSED_ROLLBACK',
-- so no synthetic row persists; any failed assertion raises a different error.
-- Run as postgres on an ISOLATED database (supabase/tests/harness). Synthetic data only.
do $$
declare
  v_exec uuid;
  v_gestor uuid; v_admin uuid; v_comum uuid; v_so_corretor uuid;
  t_gestor text; t_admin text; t_comum text; t_so_corretor text;
  c_a uuid; c_b uuid; c_c uuid; c_d uuid; c_e uuid; c_f uuid; c_id uuid; c_nova uuid;
  n1 uuid; n2 uuid; r1 uuid;
  v_pub_a uuid; v_pub_d uuid; v_pub_f uuid; v_pub_n2 uuid;
  v_evento uuid; v_t uuid; v_n integer;
  v_snap_a jsonb; v_snap_pub_a jsonb; v_snap_d jsonb;
  v_row record;
  v_txt text;
  fn text;
  v_gal jsonb := '[
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dw01/TST_C_24.jpg","type":"image"},
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dw02/TST_C_20.jpg","type":"image"},
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dw03/TST_C_31.jpg","type":"image"},
    {"desktopUrl":"//evil.example.com/x.jpg","type":"image"},
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dw05/TST_C_L1.jpg","type":"look"},
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dw06/TST_C_32.jpg","type":"image"},
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dw07/TST_C_33.jpg","type":"image"}
  ]';
  -- 0 eligible full product, 1 person, 2 eligible detail, 5 no evaluation,
  -- 6 ambiguous (neither person nor product-only). Verdict: auto_approve.
  v_ok jsonb := '{"confidence":"high","primary_index":0,"secondary_index":2,
    "images":[
      {"index":0,"has_person":false,"product_only_still":true,"shows_full_product":true,"is_crop_or_detail":false},
      {"index":1,"has_person":true,"product_only_still":false,"shows_full_product":true,"is_crop_or_detail":false},
      {"index":2,"has_person":false,"product_only_still":true,"shows_full_product":false,"is_crop_or_detail":true},
      {"index":6,"has_person":false,"product_only_still":false,"shows_full_product":true,"is_crop_or_detail":false}],
    "policy":{"version":"2026-11-27","decision":"auto_approve","category":"polo","reasons":[],"advisories":[]}}';
  v_pessoas jsonb := '{"confidence":"high","images":[
      {"index":0,"has_person":true,"product_only_still":false},
      {"index":2,"has_person":true,"product_only_still":false}],
    "policy":{"version":"2026-11-27","decision":"human_review","category":"polo","reasons":["x"],"advisories":[]}}';
  u0 text := 'https://imagesa1.lacoste.com/dw/image/v2/X/dw01/TST_C_24.jpg';
  u2 text := 'https://imagesa1.lacoste.com/dw/image/v2/X/dw03/TST_C_31.jpg';
  u6 text := 'https://imagesa1.lacoste.com/dw/image/v2/X/dw07/TST_C_33.jpg';
begin
  -- Helpers ------------------------------------------------------------------
  create temp table fx as select v_gal as gallery;

  -- Simulates the acquisition worker's plain insert (acquire.mjs).
  create function pg_temp.mk(p_produto text, p_cor text, p_notes jsonb,
                             p_ok boolean default true, p_cor_lacoste text default null)
  returns uuid language plpgsql as $f$
  declare v uuid; v_exec uuid;
  begin
    select id into v_exec from public.produto_imagem_execucoes order by created_at desc limit 1;
    insert into public.produto_imagem_candidatos (execucao_id, produto, cor_codigo, lacoste_pid,
      lacoste_color_id, lacoste_color_label, lacoste_product_name, resolved_url, verification_ok,
      gallery_json, primary_candidate_url, primary_candidate_reason, secondary_candidate_url,
      secondary_candidate_reason, scoring_notes)
    values (v_exec, p_produto, p_cor, p_produto, coalesce(p_cor_lacoste, p_cor), 'Teste', 'Polo Teste',
      'https://www.lacoste.com/br/x.html', p_ok, (select gallery from pg_temp.fx),
      case when p_notes ? 'primary_index' then 'https://imagesa1.lacoste.com/dw/image/v2/X/dw01/TST_C_24.jpg' end,
      case when p_notes ? 'primary_index' then 'r' end,
      case when p_notes ? 'primary_index' then 'https://imagesa1.lacoste.com/dw/image/v2/X/dw03/TST_C_31.jpg' end,
      case when p_notes ? 'primary_index' then 'r' end,
      p_notes)
    returning id into v;
    return v;
  end $f$;

  -- Runs one statement; returns 'OK' or the error message.
  create function pg_temp.err(p_sql text) returns text language plpgsql as $f$
  begin
    execute p_sql;
    return 'OK';
  exception when others then
    return sqlerrm;
  end $f$;

  create function pg_temp.expect(p_case text, p_got text, p_want text) returns void
  language plpgsql as $f$
  begin
    if p_got is distinct from p_want then
      raise exception 'FAIL %: expected %, got %', p_case, p_want, p_got;
    end if;
  end $f$;

  create function pg_temp.estado(p_tok text, p_id uuid) returns text language sql as $f$
    select q.estado from public.get_candidatos_imagem_pendentes(p_tok) q where q.id = p_id;
  $f$;

  -- Fixtures -------------------------------------------------------------------
  insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_gerenciar_imagens_produto)
  values ('Teste Gestor', 'tst-corr-gestor', 'x', 'Gerente', true) returning id into v_gestor;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_gerenciar_imagens_produto,
                                   pode_corrigir_imagens_produto)
  values ('Teste Admin', 'tst-corr-admin', 'x', 'Administrador', true, true) returning id into v_admin;
  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('Teste Comum', 'tst-corr-comum', 'x', 'Administrador') returning id into v_comum;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_corrigir_imagens_produto)
  values ('Teste So Corretor', 'tst-corr-so', 'x', 'Administrador', true) returning id into v_so_corretor;
  t_gestor := public.issue_employee_session(v_gestor);
  t_admin := public.issue_employee_session(v_admin);
  t_comum := public.issue_employee_session(v_comum);
  t_so_corretor := public.issue_employee_session(v_so_corretor);

  insert into public.produto_imagem_execucoes (modo, status) values ('aquisicao', 'executando')
  returning id into v_exec;

  c_a := pg_temp.mk('TSTCOR1', 'A01', null);                 -- awaiting AI evaluation
  c_b := pg_temp.mk('TSTCOR1', 'B01', null);                 -- exhausted (set below)
  c_c := pg_temp.mk('TSTCOR1', 'C01', v_pessoas);            -- evaluated, nothing eligible
  c_d := pg_temp.mk('TSTCOR1', 'D01', v_ok);                 -- ready
  c_id := pg_temp.mk('TSTCOR1', 'I01', null, true, 'ZZZ');   -- variant mismatch
  update public.produto_imagem_candidatos set pontuacao_tentativas = 3 where id = c_b;

  -- 1. Privileges ------------------------------------------------------------------
  foreach fn in array array[
    'public.get_produto_imagens_permissao_correcao(text)',
    'public.get_candidatos_imagem_pendentes(text)',
    'public.get_aprovacoes_imagem_auditoria(text, text, date, date, text, text, integer)',
    'public.get_historico_imagem_cor(text, text, text)',
    'public.revogar_publicacao_imagem(text, uuid, text)',
    'public.corrigir_selecao_imagem(text, uuid, text)',
    'public.solicitar_reaquisicao_imagem(text, uuid, text)',
    'public.aprovar_candidato_imagem_excecao(text, uuid, integer, integer, text, boolean)'] loop
    if not has_function_privilege('anon', fn, 'execute') then
      raise exception 'FAIL privileges: anon cannot execute %', fn;
    end if;
    if has_function_privilege('authenticated', fn, 'execute')
       or has_function_privilege('service_role', fn, 'execute') then
      raise exception 'FAIL privileges: unexpected role can execute %', fn;
    end if;
  end loop;
  foreach fn in array array[
    'public.produto_imagens_exigir_corretor(text)', 'public.produto_imagem_motivo(text)',
    'public.produto_imagem_tem_pessoa(jsonb, integer)', 'public.produto_imagem_tem_elegivel(jsonb, jsonb)',
    'public.produto_imagem_reaquisicao_pendente(text, text)',
    'public.produto_imagem_candidato_mais_recente(uuid)', 'public.produto_imagem_candidato_origem()',
    'public.produto_imagem_eventos_somente_insercao()'] loop
    if has_function_privilege('anon', fn, 'execute') or has_function_privilege('authenticated', fn, 'execute')
       or has_function_privilege('service_role', fn, 'execute') then
      raise exception 'FAIL privileges: internal helper executable: %', fn;
    end if;
  end loop;
  foreach fn in array array['anon', 'authenticated', 'service_role'] loop
    if has_table_privilege(fn, 'public.produto_imagem_eventos_admin', 'select')
       or has_table_privilege(fn, 'public.produto_imagem_eventos_admin', 'insert') then
      raise exception 'FAIL privileges: % reaches the event log table', fn;
    end if;
  end loop;
  if not has_function_privilege('service_role', 'public.aprovar_candidato_imagem_automatico(uuid)', 'execute')
     or has_function_privilege('anon', 'public.aprovar_candidato_imagem_automatico(uuid)', 'execute') then
    raise exception 'FAIL privileges: automatic approval grants changed';
  end if;

  -- 2. Administrator permissions ---------------------------------------------------
  perform pg_temp.expect('perm admin', public.get_produto_imagens_permissao_correcao(t_admin)::text, 'true');
  perform pg_temp.expect('perm gestor', public.get_produto_imagens_permissao_correcao(t_gestor)::text, 'false');
  perform pg_temp.expect('perm comum', public.get_produto_imagens_permissao_correcao(t_comum)::text, 'false');
  perform pg_temp.expect('perm needs both capabilities',
    public.get_produto_imagens_permissao_correcao(t_so_corretor)::text, 'false');
  perform pg_temp.expect('perm bad session',
    pg_temp.err('select public.get_produto_imagens_permissao_correcao(''nope'')'), 'INVALID_SESSION');

  foreach v_txt in array array[
    format('select public.corrigir_selecao_imagem(%L, %L, ''m'')', '%s', c_d),
    format('select public.solicitar_reaquisicao_imagem(%L, %L, ''m'')', '%s', c_d),
    format('select public.aprovar_candidato_imagem_excecao(%L, %L, 5, null, ''m'', true)', '%s', c_d)] loop
    perform pg_temp.expect('gestor cannot correct: ' || v_txt,
      pg_temp.err(replace(v_txt, '''%s''', quote_literal(t_gestor))), 'SEM_PERMISSAO_CORRECAO_IMAGENS');
    perform pg_temp.expect('employee without capability: ' || v_txt,
      pg_temp.err(replace(v_txt, '''%s''', quote_literal(t_comum))), 'SEM_PERMISSAO_IMAGENS_PRODUTO');
    perform pg_temp.expect('correction capability alone: ' || v_txt,
      pg_temp.err(replace(v_txt, '''%s''', quote_literal(t_so_corretor))), 'SEM_PERMISSAO_IMAGENS_PRODUTO');
    perform pg_temp.expect('no session: ' || v_txt,
      pg_temp.err(replace(v_txt, '''%s''', 'null')), 'INVALID_SESSION');
  end loop;
  perform pg_temp.expect('audit needs capability',
    pg_temp.err(format('select * from public.get_aprovacoes_imagem_auditoria(%L)', t_comum)),
    'SEM_PERMISSAO_IMAGENS_PRODUTO');
  perform pg_temp.expect('history needs capability',
    pg_temp.err(format('select * from public.get_historico_imagem_cor(%L, ''TSTCOR1'', ''A01'')', t_comum)),
    'SEM_PERMISSAO_IMAGENS_PRODUTO');
  perform pg_temp.expect('gestor reads audit',
    pg_temp.err(format('select * from public.get_aprovacoes_imagem_auditoria(%L)', t_gestor)), 'OK');

  -- 3. Candidate states (missing evaluation is never a rejection) ----------------
  perform pg_temp.expect('state awaiting', pg_temp.estado(t_gestor, c_a), 'aguardando_avaliacao');
  perform pg_temp.expect('state exhausted', pg_temp.estado(t_gestor, c_b), 'avaliacao_esgotada');
  perform pg_temp.expect('state no eligible image', pg_temp.estado(t_gestor, c_c), 'sem_imagem_elegivel');
  perform pg_temp.expect('state ready', pg_temp.estado(t_gestor, c_d), 'pronta');
  perform pg_temp.expect('first candidate of a colour needs no human flag',
    (select exige_aprovacao_humana from public.produto_imagem_candidatos where id = c_a)::text, 'false');

  -- 4. Exception approval: hard rules are never overridable -----------------------
  perform pg_temp.expect('exception: eligible images use normal approval',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 0, 2, ''m'', true)', t_admin, c_d)),
    'EXCECAO_DESNECESSARIA');
  perform pg_temp.expect('exception: person is a hard block',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 1, null, ''m'', true)', t_admin, c_d)),
    'IMAGEM_COM_PESSOA');
  perform pg_temp.expect('exception: person as secondary is a hard block',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 5, 1, ''m'', true)', t_admin, c_d)),
    'IMAGEM_COM_PESSOA');
  perform pg_temp.expect('exception: URL rule',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 3, null, ''m'', true)', t_admin, c_d)),
    'URL_NAO_PERMITIDA');
  perform pg_temp.expect('exception: gallery type rule',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 4, null, ''m'', true)', t_admin, c_d)),
    'IMAGEM_NAO_ELEGIVEL');
  perform pg_temp.expect('exception: index range',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 99, null, ''m'', true)', t_admin, c_d)),
    'INDICE_INVALIDO');
  perform pg_temp.expect('exception: same image twice',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 5, 5, ''m'', true)', t_admin, c_d)),
    'INDICE_INVALIDO');
  perform pg_temp.expect('exception: variant identity rule',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 0, null, ''m'', true)', t_admin, c_id)),
    'IDENTIDADE_NAO_VERIFICADA');
  perform pg_temp.expect('exception: confirmation required',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 5, null, ''m'', false)', t_admin, c_d)),
    'CONFIRMACAO_SOMENTE_PRODUTO_OBRIGATORIA');
  perform pg_temp.expect('exception: reason required',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 5, null, ''  '', true)', t_admin, c_d)),
    'MOTIVO_OBRIGATORIO');
  perform pg_temp.expect('exception: reason length',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 5, null, %L, true)',
                       t_admin, c_d, repeat('x', 501))),
    'MOTIVO_MUITO_LONGO');
  -- An open scoring lease blocks the exception (the worker is scoring it now).
  select tentativa_id into v_t from public.iniciar_tentativa_pontuacao(c_a);
  perform pg_temp.expect('exception: scoring in progress',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 0, null, ''m'', true)', t_admin, c_a)),
    'PONTUACAO_EM_ANDAMENTO');
  perform public.encerrar_tentativa_pontuacao(c_a, v_t, 'falha_sistemica', 'x');

  -- Success on a never-evaluated candidate.
  v_pub_a := public.aprovar_candidato_imagem_excecao(t_admin, c_a, 0, 5, ' Foto conferida na loja ', true);
  select * into v_row from public.produto_imagem_candidatos where id = c_a;
  perform pg_temp.expect('exception: approved', v_row.status, 'aprovado');
  perform pg_temp.expect('exception: flagged', v_row.aprovacao_excecao::text, 'true');
  perform pg_temp.expect('exception: not automatic', v_row.aprovacao_automatica::text, 'false');
  perform pg_temp.expect('exception: administrator recorded', v_row.revisado_por::text, v_admin::text);
  perform pg_temp.expect('exception: reason recorded', v_row.revisao_observacao, 'Foto conferida na loja');
  perform pg_temp.expect('exception: primary', v_row.final_primary_url, u0);
  select count(*) into v_n from public.produto_imagem_publicacao_arquivos where publicacao_id = v_pub_a;
  perform pg_temp.expect('exception: two files queued', v_n::text, '2');
  select * into v_row from public.produto_imagem_eventos_admin
   where acao = 'aprovacao_excecao' and candidato_id = c_a;
  perform pg_temp.expect('exception event: who', v_row.funcionario_id::text, v_admin::text);
  perform pg_temp.expect('exception event: publication', v_row.publicacao_id::text, v_pub_a::text);
  perform pg_temp.expect('exception event: indices without AI clearance',
    (v_row.detalhes -> 'indices_sem_avaliacao_positiva')::text, '[0, 5]');
  -- Not held by the automatic-approval kill switch (config is disabled here).
  select count(*) into v_n from public.listar_publicacoes_imagem_pendentes(20) where publicacao_id = v_pub_a;
  perform pg_temp.expect('exception publication is a human one (not held)', v_n::text, '1');
  perform pg_temp.expect('exception: second decision refused',
    pg_temp.err(format('select public.aprovar_candidato_imagem_excecao(%L, %L, 0, 5, ''m'', true)', t_admin, c_a)),
    'TRANSICAO_INVALIDA');

  -- Mixed: AI-cleared primary plus an ambiguous secondary.
  v_pub_d := public.aprovar_candidato_imagem_excecao(t_admin, c_d, 0, 6, 'Secundária conferida', true);
  perform pg_temp.expect('mixed exception: only the ambiguous image needed it',
    (select (detalhes -> 'indices_sem_avaliacao_positiva')::text from public.produto_imagem_eventos_admin
      where acao = 'aprovacao_excecao' and candidato_id = c_d), '[6]');

  v_snap_a := (select to_jsonb(c) from public.produto_imagem_candidatos c where c.id = c_a);
  v_snap_d := (select to_jsonb(c) from public.produto_imagem_candidatos c where c.id = c_d);

  -- 5. Revocation (existing rule: image managers) ---------------------------------
  perform pg_temp.expect('revocation: reason required',
    pg_temp.err(format('select public.revogar_publicacao_imagem(%L, %L, '' '')', t_gestor, v_pub_a)),
    'MOTIVO_OBRIGATORIO');
  perform pg_temp.expect('revocation: capability required',
    pg_temp.err(format('select public.revogar_publicacao_imagem(%L, %L, ''m'')', t_comum, v_pub_a)),
    'SEM_PERMISSAO_IMAGENS_PRODUTO');
  perform public.revogar_publicacao_imagem(t_gestor, v_pub_a, 'Imagem errada');
  perform pg_temp.expect('revoked',
    (select status from public.produto_imagem_publicacoes where id = v_pub_a), 'revogada');
  select * into v_row from public.produto_imagem_eventos_admin where acao = 'revogacao' and publicacao_id = v_pub_a;
  perform pg_temp.expect('revocation event: who', v_row.funcionario_id::text, v_gestor::text);
  perform pg_temp.expect('revocation event: reason', v_row.motivo, 'Imagem errada');
  perform pg_temp.expect('revocation event: previous status', v_row.detalhes ->> 'status_anterior', 'pendente');
  perform pg_temp.expect('revocation keeps the decision',
    ((select to_jsonb(c) from public.produto_imagem_candidatos c where c.id = c_a) = v_snap_a)::text, 'true');
  perform pg_temp.expect('revocation twice',
    pg_temp.err(format('select public.revogar_publicacao_imagem(%L, %L, ''m'')', t_gestor, v_pub_a)),
    'TRANSICAO_INVALIDA');
  v_snap_pub_a := (select to_jsonb(p) from public.produto_imagem_publicacoes p where p.id = v_pub_a);

  -- 6. Correction of the selection (no paid AI call) -----------------------------
  perform pg_temp.expect('correction: pending candidate is reviewed, not corrected',
    pg_temp.err(format('select public.corrigir_selecao_imagem(%L, %L, ''m'')', t_admin, c_b)),
    'TRANSICAO_INVALIDA');
  perform pg_temp.expect('correction: reason required',
    pg_temp.err(format('select public.corrigir_selecao_imagem(%L, %L, '''')', t_admin, c_a)),
    'MOTIVO_OBRIGATORIO');
  n1 := public.corrigir_selecao_imagem(t_admin, c_a, 'Principal mostra outra cor');
  select * into v_row from public.produto_imagem_candidatos where id = n1;
  perform pg_temp.expect('correction: pending', v_row.status, 'pendente');
  perform pg_temp.expect('correction: origin', v_row.origem, 'correcao');
  perform pg_temp.expect('correction: needs a human', v_row.exige_aprovacao_humana::text, 'true');
  perform pg_temp.expect('correction: linked', v_row.candidato_anterior_id::text, c_a::text);
  perform pg_temp.expect('correction: same acquired images', (v_row.gallery_json = v_gal)::text, 'true');
  perform pg_temp.expect('correction: never scored (no notes, budget at limit)',
    v_row.pontuacao_tentativas::text, '3');
  perform pg_temp.expect('correction: worker cannot score it',
    pg_temp.err(format('select * from public.iniciar_tentativa_pontuacao(%L)', n1)),
    'TENTATIVAS_PONTUACAO_ESGOTADAS');
  perform pg_temp.expect('correction: retry reset refused',
    pg_temp.err(format('select public.redefinir_tentativas_pontuacao(%L)', n1)),
    'CANDIDATO_NAO_PENDENTE_SEM_PONTUACAO');
  perform pg_temp.expect('correction: ready for review', pg_temp.estado(t_gestor, n1), 'pronta');
  perform pg_temp.expect('correction: reason shown in queue',
    (select origem_motivo from public.get_candidatos_imagem_pendentes(t_gestor) where id = n1),
    'Principal mostra outra cor');
  select * into v_row from public.produto_imagem_eventos_admin where acao = 'correcao_selecao' and candidato_id = c_a;
  perform pg_temp.expect('correction event: who', v_row.funcionario_id::text, v_admin::text);
  perform pg_temp.expect('correction event: previous selection', v_row.detalhes ->> 'principal_anterior', u0);
  perform pg_temp.expect('correction event: publication state', v_row.detalhes ->> 'publicacao_status', 'revogada');
  perform pg_temp.expect('correction keeps the original decision',
    ((select to_jsonb(c) from public.produto_imagem_candidatos c where c.id = c_a) = v_snap_a)::text, 'true');
  perform pg_temp.expect('correction: only from the most recent candidate',
    pg_temp.err(format('select public.corrigir_selecao_imagem(%L, %L, ''m'')', t_admin, c_a)),
    'CANDIDATO_NAO_E_O_MAIS_RECENTE');
  perform pg_temp.expect('correction: normal approval still requires AI clearance',
    pg_temp.err(format('select public.aprovar_candidato_imagem(%L, %L, 0)', t_gestor, n1)),
    'IMAGEM_NAO_ELEGIVEL_PESSOA_OU_AVALIACAO_AUSENTE');

  -- A correction of a candidate with an auto_approve verdict is never auto-approved.
  n2 := public.corrigir_selecao_imagem(t_admin, c_d, 'Trocar secundária');
  update public.produto_imagem_aprovacao_automatica_config
     set habilitada = true, limite_diario = 10, versoes_politica_aceitas = '{2026-11-27}',
         categorias_permitidas = '{polo}';
  perform pg_temp.expect('no automatic-approval loop (correction)',
    pg_temp.err(format('select public.aprovar_candidato_imagem_automatico(%L)', n2)),
    'APROVACAO_HUMANA_EXIGIDA');
  perform pg_temp.expect('no automatic-approval loop (constraint)',
    pg_temp.err(format('update public.produto_imagem_candidatos set status = ''aprovado'', revisado_em = now(),
       final_primary_url = %L, aprovacao_automatica = true, aprovacao_politica_versao = ''x'',
       aprovacao_motivo = ''x'' where id = %L', u0, n2)),
    'new row for relation "produto_imagem_candidatos" violates check constraint "produto_imagem_candidatos_aprovacao_humana_check"');
  -- Human approval of the correction supersedes the earlier queued publication.
  v_pub_n2 := public.aprovar_candidato_imagem(t_gestor, n2, 0, 2, null, false);
  perform pg_temp.expect('correction approved by a human',
    (select status from public.produto_imagem_candidatos where id = n2), 'aprovado');
  perform pg_temp.expect('earlier queued publication cancelled',
    (select status from public.produto_imagem_publicacoes where id = v_pub_d), 'cancelada');
  perform pg_temp.expect('original candidate of the correction untouched',
    ((select to_jsonb(c) from public.produto_imagem_candidatos c where c.id = c_d) = v_snap_d)::text, 'true');
  perform pg_temp.expect('correction: superseded by a decided candidate',
    pg_temp.err(format('select public.corrigir_selecao_imagem(%L, %L, ''m'')', t_admin, c_d)),
    'CANDIDATO_NAO_E_O_MAIS_RECENTE');

  -- 7. Reacquisition ------------------------------------------------------------------
  insert into public.estoque_sync_execucoes (status, concluido_em) values ('sucesso', now());
  insert into public.estoque_atual (produto, cor_codigo, tamanho_key, tamanho_venda, quantidade_estoque)
  values ('TSTCOR1', 'Z01', 1, 'P', 50), ('TSTCOR1', 'A01', 1, 'P', 2);

  perform pg_temp.expect('reacquisition: capability',
    pg_temp.err(format('select public.solicitar_reaquisicao_imagem(%L, %L, ''m'')', t_gestor, n1)),
    'SEM_PERMISSAO_CORRECAO_IMAGENS');
  perform pg_temp.expect('reacquisition: only from the most recent candidate',
    pg_temp.err(format('select public.solicitar_reaquisicao_imagem(%L, %L, ''m'')', t_admin, c_a)),
    'CANDIDATO_NAO_E_O_MAIS_RECENTE');
  perform pg_temp.expect('reacquisition: reason required',
    pg_temp.err(format('select public.solicitar_reaquisicao_imagem(%L, %L, null)', t_admin, n1)),
    'MOTIVO_OBRIGATORIO');
  perform pg_temp.expect('colour not listed before the request',
    (select count(*) from public.listar_cores_estoque_sem_imagem(200) where cor_codigo = 'A01')::text, '0');

  r1 := public.solicitar_reaquisicao_imagem(t_admin, n1, 'Imagens do site desatualizadas');
  select * into v_row from public.produto_imagem_candidatos where id = n1;
  perform pg_temp.expect('reacquisition closes the pending candidate', v_row.status, 'rejeitado');
  perform pg_temp.expect('reacquisition records the administrator', v_row.revisado_por::text, v_admin::text);
  perform pg_temp.expect('reacquisition records the reason', v_row.revisao_observacao,
    'Nova aquisição solicitada: Imagens do site desatualizadas');
  perform pg_temp.expect('reacquisition event',
    (select detalhes ->> 'candidato_encerrado' from public.produto_imagem_eventos_admin where id = r1), 'true');
  perform pg_temp.expect('reacquisition: one open request per colour',
    pg_temp.err(format('select public.solicitar_reaquisicao_imagem(%L, %L, ''m'')', t_admin, n1)),
    'REAQUISICAO_PENDENTE');
  perform pg_temp.expect('correction refused while reacquisition is open',
    pg_temp.err(format('select public.corrigir_selecao_imagem(%L, %L, ''m'')', t_admin, n1)),
    'REAQUISICAO_PENDENTE');
  -- The worker sees the request first, ahead of colours with more stock.
  select produto, cor_codigo into v_row from public.listar_cores_estoque_sem_imagem(200) limit 1;
  perform pg_temp.expect('reacquisition listed first', v_row.cor_codigo, 'A01');
  perform pg_temp.expect('normal stock selection still listed',
    (select count(*) from public.listar_cores_estoque_sem_imagem(200) where cor_codigo = 'Z01')::text, '1');

  -- The worker's ordinary insert fulfils the request (trigger, no worker change).
  c_nova := pg_temp.mk('TSTCOR1', 'A01', v_ok);
  select * into v_row from public.produto_imagem_candidatos where id = c_nova;
  perform pg_temp.expect('reacquired: origin', v_row.origem, 'reaquisicao');
  perform pg_temp.expect('reacquired: linked to the request', v_row.evento_origem_id::text, r1::text);
  perform pg_temp.expect('reacquired: linked to the previous candidate', v_row.candidato_anterior_id::text, n1::text);
  perform pg_temp.expect('reacquired: needs a human', v_row.exige_aprovacao_humana::text, 'true');
  perform pg_temp.expect('request fulfilled: not listed again',
    (select count(*) from public.listar_cores_estoque_sem_imagem(200) where cor_codigo = 'A01')::text, '0');
  perform pg_temp.expect('no automatic-approval loop (reacquisition)',
    pg_temp.err(format('select public.aprovar_candidato_imagem_automatico(%L)', c_nova)),
    'APROVACAO_HUMANA_EXIGIDA');
  perform pg_temp.expect('reacquired candidate in the review queue', pg_temp.estado(t_gestor, c_nova), 'pronta');
  perform pg_temp.expect('reacquired: reason shown in queue',
    (select origem_motivo from public.get_candidatos_imagem_pendentes(t_gestor) where id = c_nova),
    'Imagens do site desatualizadas');

  -- Reacquisition refused while the worker is scoring the pending candidate.
  c_e := pg_temp.mk('TSTCOR1', 'E01', null);
  select tentativa_id into v_t from public.iniciar_tentativa_pontuacao(c_e);
  perform pg_temp.expect('reacquisition: scoring in progress',
    pg_temp.err(format('select public.solicitar_reaquisicao_imagem(%L, %L, ''m'')', t_admin, c_e)),
    'PONTUACAO_EM_ANDAMENTO');
  -- Identity values that cannot be passed to the worker are refused.
  c_f := pg_temp.mk('TST COR', 'F01', null);
  perform pg_temp.expect('reacquisition: identity format',
    pg_temp.err(format('select public.solicitar_reaquisicao_imagem(%L, %L, ''m'')', t_admin, c_f)),
    'IDENTIDADE_INVALIDA');
  -- A request on an approved candidate leaves the decision and publication as they are.
  r1 := public.solicitar_reaquisicao_imagem(t_admin, n2, 'Site trocou as fotos');
  perform pg_temp.expect('reacquisition of an approved candidate keeps it',
    (select status from public.produto_imagem_candidatos where id = n2), 'aprovado');
  perform pg_temp.expect('reacquisition of an approved candidate keeps its publication',
    (select status from public.produto_imagem_publicacoes where id = v_pub_n2), 'pendente');
  perform pg_temp.expect('approved colour listed for reacquisition',
    (select count(*) from public.listar_cores_estoque_sem_imagem(200) where cor_codigo = 'D01')::text, '1');

  -- 8. Automatic approval and the audit list ----------------------------------------
  c_f := pg_temp.mk('TSTCOR1', 'G01', v_ok);
  v_pub_f := public.aprovar_candidato_imagem_automatico(c_f);
  perform pg_temp.expect('first candidate of a colour can still be automatic',
    (select aprovacao_automatica from public.produto_imagem_candidatos where id = c_f)::text, 'true');

  select * into v_row from public.get_aprovacoes_imagem_auditoria(t_gestor, 'automatica') where candidato_id = c_f;
  perform pg_temp.expect('audit: automatic origin', v_row.origem_aprovacao, 'automatica');
  perform pg_temp.expect('audit: policy version', v_row.politica_versao, '2026-11-27');
  perform pg_temp.expect('audit: category', v_row.categoria, 'polo');
  perform pg_temp.expect('audit: selected primary', v_row.final_primary_url, u0);
  perform pg_temp.expect('audit: selected secondary', v_row.final_secondary_url, u2);
  perform pg_temp.expect('audit: publication status', v_row.publicacao_status, 'pendente');
  perform pg_temp.expect('audit: most recent', v_row.mais_recente::text, 'true');
  perform pg_temp.expect('audit: no reviewer on automatic', coalesce(v_row.aprovado_por, '-'), '-');

  perform pg_temp.expect('audit filter: exception',
    (select string_agg(cor_codigo, ',' order by cor_codigo)
       from public.get_aprovacoes_imagem_auditoria(t_gestor, 'excecao') where produto = 'TSTCOR1'), 'A01,D01');
  perform pg_temp.expect('audit filter: human',
    (select string_agg(candidato_id::text, ',')
       from public.get_aprovacoes_imagem_auditoria(t_gestor, 'humana') where produto = 'TSTCOR1'), n2::text);
  select * into v_row from public.get_aprovacoes_imagem_auditoria(t_gestor, 'excecao') where candidato_id = c_a;
  perform pg_temp.expect('audit: reviewer name', v_row.aprovado_por, 'tst-corr-admin');
  perform pg_temp.expect('audit: revoked publication', v_row.publicacao_status, 'revogada');
  perform pg_temp.expect('audit: superseded candidate is not the latest', v_row.mais_recente::text, 'false');
  perform pg_temp.expect('audit: colour has work in progress', v_row.correcao_em_andamento::text, 'true');
  perform pg_temp.expect('audit filter: category',
    (select count(*) from public.get_aprovacoes_imagem_auditoria(t_gestor, null, null, null, 'sneaker'))::text, '0');
  perform pg_temp.expect('audit filter: version',
    (select count(*) from public.get_aprovacoes_imagem_auditoria(t_gestor, 'automatica', null, null, null, '2000-01-01'))::text,
    '0');
  perform pg_temp.expect('audit filter: today',
    (select count(*) from public.get_aprovacoes_imagem_auditoria(t_gestor, null,
       (now() at time zone 'America/Manaus')::date, (now() at time zone 'America/Manaus')::date)
      where produto = 'TSTCOR1')::text, '4');
  perform pg_temp.expect('audit filter: future dates',
    (select count(*) from public.get_aprovacoes_imagem_auditoria(t_gestor, null, current_date + 2))::text, '0');
  perform pg_temp.expect('audit filter: invalid origin',
    pg_temp.err(format('select * from public.get_aprovacoes_imagem_auditoria(%L, ''x'')', t_gestor)), 'FILTRO_INVALIDO');
  perform pg_temp.expect('audit filter: inverted dates',
    pg_temp.err(format('select * from public.get_aprovacoes_imagem_auditoria(%L, null, %L, %L)',
                       t_gestor, current_date, current_date - 1)), 'FILTRO_INVALIDO');

  -- 9. Timeline and preserved history ----------------------------------------------
  select string_agg(tipo, ',' order by tipo) into v_txt
    from (select distinct tipo from public.get_historico_imagem_cor(t_gestor, 'TSTCOR1', 'A01')) t;
  perform pg_temp.expect('timeline', v_txt,
    'aprovacao_excecao,candidato_aquisicao,candidato_correcao,candidato_reaquisicao,correcao_selecao,reaquisicao,rejeicao,revogacao');
  perform pg_temp.expect('timeline: revocation by whom',
    (select funcionario from public.get_historico_imagem_cor(t_gestor, 'TSTCOR1', 'A01') where tipo = 'revogacao'),
    'tst-corr-gestor');
  perform pg_temp.expect('original candidate unchanged at the end',
    ((select to_jsonb(c) from public.produto_imagem_candidatos c where c.id = c_a) = v_snap_a)::text, 'true');
  perform pg_temp.expect('revoked publication unchanged at the end',
    ((select to_jsonb(p) from public.produto_imagem_publicacoes p where p.id = v_pub_a) = v_snap_pub_a)::text, 'true');
  select count(*) into v_n from public.produto_imagem_eventos_admin where produto = 'TSTCOR1';
  perform pg_temp.expect('event count', v_n::text, '7');
  perform pg_temp.expect('event log: no update',
    pg_temp.err('update public.produto_imagem_eventos_admin set motivo = ''x'''), 'HISTORICO_IMUTAVEL');
  perform pg_temp.expect('event log: no delete',
    pg_temp.err('delete from public.produto_imagem_eventos_admin'), 'HISTORICO_IMUTAVEL');
  perform pg_temp.expect('event log: no truncate',
    pg_temp.err('truncate public.produto_imagem_eventos_admin cascade'), 'HISTORICO_IMUTAVEL');

  -- 10. Constraints back the origin rules -----------------------------------------
  perform pg_temp.expect('correction origin needs an event',
    pg_temp.err(format('insert into public.produto_imagem_candidatos (execucao_id, produto, cor_codigo,
       lacoste_pid, lacoste_color_id, lacoste_color_label, lacoste_product_name, resolved_url,
       verification_ok, gallery_json, scoring_notes, origem) values (%L, ''TSTCOR1'', ''H01'', ''TSTCOR1'', ''H01'',
       ''t'', ''t'', ''u'', true, ''[]'', ''{}'', ''correcao'')', v_exec)),
    'new row for relation "produto_imagem_candidatos" violates check constraint "produto_imagem_candidatos_origem_check"');
  perform pg_temp.expect('exception flag needs a human approval',
    pg_temp.err(format('update public.produto_imagem_candidatos set aprovacao_excecao = true where id = %L', c_e)),
    'new row for relation "produto_imagem_candidatos" violates check constraint "produto_imagem_candidatos_excecao_check"');

  raise exception 'ALL_TESTS_PASSED_ROLLBACK';
end
$$;
