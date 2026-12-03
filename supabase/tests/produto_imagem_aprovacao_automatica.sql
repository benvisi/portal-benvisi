-- Behaviour tests for 20261201_001_add_produto_imagem_aprovacao_automatica.
-- Rollback-safe: everything runs inside one DO block that ends by raising
-- 'ALL_TESTS_PASSED_ROLLBACK', so no synthetic row (and no config change)
-- ever persists. Any failed assertion raises a different error (also rolling
-- back). Run as postgres on an ISOLATED database. Synthetic data only.
do $$
declare
  v_exec uuid;
  v_gestor uuid;
  v_tok text;
  v_a uuid; v_b uuid; v_c uuid; v_d uuid; v_e uuid; v_f uuid; v_h uuid; v_x uuid;
  v_pub uuid; v_pub2 uuid; v_t uuid; v_t2 uuid;
  v_n integer;
  v_err text;
  v_row record;
  v_gal jsonb := '[
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dwaaaa1111/TST_A01_24.jpg","type":"image"},
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dwbbbb2222/TST_A01_20.jpg","type":"image"},
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dwcccc3333/TST_A01_31.jpg","type":"image"},
    {"desktopUrl":"//evil.example.com/x.jpg","type":"image"},
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dwdddd4444/TST_A01_L1.jpg","type":"look"}
  ]';
  -- 0: eligible full product. 1: person. 2: eligible detail close-up (cropped).
  v_ok jsonb := '{"confidence":"high","primary_index":0,"secondary_index":2,
    "images":[
      {"index":0,"has_person":false,"product_only_still":true,"shows_full_product":true,"is_crop_or_detail":false},
      {"index":1,"has_person":true,"product_only_still":false,"shows_full_product":true,"is_crop_or_detail":false},
      {"index":2,"has_person":false,"product_only_still":true,"shows_full_product":false,"is_crop_or_detail":true},
      {"index":3,"has_person":false,"product_only_still":true,"shows_full_product":true,"is_crop_or_detail":false},
      {"index":4,"has_person":false,"product_only_still":true,"shows_full_product":true,"is_crop_or_detail":false}],
    "policy":{"version":"2026-11-27","decision":"auto_approve","category":"polo","reasons":[],"advisories":[]}}';
  u0 text := 'https://imagesa1.lacoste.com/dw/image/v2/X/dwaaaa1111/TST_A01_24.jpg';
  u1 text := 'https://imagesa1.lacoste.com/dw/image/v2/X/dwbbbb2222/TST_A01_20.jpg';
  u2 text := 'https://imagesa1.lacoste.com/dw/image/v2/X/dwcccc3333/TST_A01_31.jpg';
  u3 text := 'https://evil.example.com/x.jpg';
  u4 text := 'https://imagesa1.lacoste.com/dw/image/v2/X/dwdddd4444/TST_A01_L1.jpg';
  fn text;
begin
  -- Helpers ------------------------------------------------------------------
  create function pg_temp.mk(p_cor text, p_notes jsonb, p_prim text, p_sec text,
                             p_ok boolean default true, p_produto text default 'TSTAUTO1')
  returns uuid language plpgsql as $f$
  declare v uuid; v_exec uuid;
  begin
    select id into v_exec from public.produto_imagem_execucoes order by created_at desc limit 1;
    insert into public.produto_imagem_candidatos (execucao_id, produto, cor_codigo, lacoste_pid,
      lacoste_color_id, lacoste_color_label, lacoste_product_name, resolved_url, verification_ok,
      gallery_json, primary_candidate_url, primary_candidate_reason, secondary_candidate_url,
      secondary_candidate_reason, scoring_notes)
    values (v_exec, p_produto, p_cor, p_produto, p_cor, 'Teste', 'Polo Teste',
      'https://www.lacoste.com/br/x.html', p_ok,
      (select gallery from pg_temp.fx), p_prim, case when p_prim is null then null else 'r' end,
      p_sec, case when p_sec is null then null else 'r' end, p_notes)
    returning id into v;
    return v;
  end $f$;

  create function pg_temp.erro(p_id uuid) returns text language plpgsql as $f$
  begin
    perform public.aprovar_candidato_imagem_automatico(p_id);
    return 'OK';
  exception when others then
    return sqlerrm;
  end $f$;

  create function pg_temp.erro_tentativa(p_id uuid) returns text language plpgsql as $f$
  begin
    perform public.iniciar_tentativa_pontuacao(p_id);
    return 'OK';
  exception when others then
    return sqlerrm;
  end $f$;

  create function pg_temp.encerrar(p_id uuid, p_t uuid, p_res text, p_erro text default 'x')
  returns text language plpgsql as $f$
  begin
    perform public.encerrar_tentativa_pontuacao(p_id, p_t, p_res, p_erro);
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

  create temp table fx as select v_gal as gallery;

  -- 1. Privileges ---------------------------------------------------------------
  foreach fn in array array[
    'public.aprovar_candidato_imagem_automatico(uuid)',
    'public.get_aprovacao_automatica_status()',
    'public.iniciar_tentativa_pontuacao(uuid)',
    'public.encerrar_tentativa_pontuacao(uuid, uuid, text, text)',
    'public.redefinir_tentativas_pontuacao(uuid)',
    'public.registrar_pontuacao_candidato(uuid, uuid, text, text, text, text, jsonb, text[])'] loop
    if has_function_privilege('anon', fn, 'execute')
       or has_function_privilege('authenticated', fn, 'execute') then
      raise exception 'FAIL privileges: browser role can execute %', fn;
    end if;
    if not has_function_privilege('service_role', fn, 'execute') then
      raise exception 'FAIL privileges: service_role cannot execute %', fn;
    end if;
  end loop;
  foreach fn in array array['public.produto_imagem_inicio_dia_operacional()', 'public.produto_imagem_aprovacao_automatica_ativa()',
                            'public.produto_imagem_aprovacao_config_touch()'] loop
    if has_function_privilege('anon', fn, 'execute') or has_function_privilege('service_role', fn, 'execute') then
      raise exception 'FAIL privileges: internal helper executable: %', fn;
    end if;
  end loop;
  if has_table_privilege('anon', 'public.produto_imagem_aprovacao_automatica_config', 'select')
     or has_table_privilege('authenticated', 'public.produto_imagem_aprovacao_automatica_config', 'select')
     or has_table_privilege('service_role', 'public.produto_imagem_aprovacao_automatica_config', 'select')
     or has_table_privilege('service_role', 'public.produto_imagem_aprovacao_automatica_config', 'update') then
    raise exception 'FAIL privileges: config table is reachable by an API role';
  end if;
  if has_table_privilege('service_role', 'public.produto_imagem_candidatos', 'update') then
    raise exception 'FAIL privileges: service_role gained UPDATE on candidates';
  end if;

  -- Fixtures ----------------------------------------------------------------------
  insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_gerenciar_imagens_produto)
  values ('Teste Gestor Auto', 'tst-gestor-auto', 'x', 'Gerente', true) returning id into v_gestor;
  v_tok := public.issue_employee_session(v_gestor);
  insert into public.produto_imagem_execucoes (modo, status) values ('aquisicao', 'executando') returning id into v_exec;

  -- 2. Disabled by default ----------------------------------------------------------
  select * into v_row from public.get_aprovacao_automatica_status();
  if v_row.habilitada or v_row.limite_diario <> 0 or v_row.categorias_permitidas <> '{}'
     or v_row.versoes_politica_aceitas <> '{}' or v_row.usadas_hoje <> 0 then
    raise exception 'FAIL defaults: %', row_to_json(v_row);
  end if;
  v_a := pg_temp.mk('A1', v_ok, u0, u2);
  perform pg_temp.expect('disabled', pg_temp.erro(v_a), 'APROVACAO_AUTOMATICA_DESATIVADA');
  perform pg_temp.expect('disabled leaves pending',
    (select status from public.produto_imagem_candidatos where id = v_a), 'pendente');

  -- Enabled but with an empty allowlist/versions still approves nothing.
  update public.produto_imagem_aprovacao_automatica_config set habilitada = true, limite_diario = 5;
  perform pg_temp.expect('no versions accepted', pg_temp.erro(v_a), 'VERSAO_POLITICA_NAO_ACEITA');
  update public.produto_imagem_aprovacao_automatica_config set versoes_politica_aceitas = '{2026-11-27}';
  perform pg_temp.expect('no category allowed', pg_temp.erro(v_a), 'CATEGORIA_NAO_HABILITADA');
  update public.produto_imagem_aprovacao_automatica_config
     set categorias_permitidas = '{polo}', limite_diario = 2;

  -- 3. Invalid or outdated verdicts ----------------------------------------------------
  perform pg_temp.expect('not scored', pg_temp.erro(pg_temp.mk('B1', null, null, null)), 'SEM_PONTUACAO');
  perform pg_temp.expect('human_review verdict',
    pg_temp.erro(pg_temp.mk('B2', jsonb_set(v_ok, '{policy,decision}', '"human_review"'), u0, u2)),
    'VEREDITO_NAO_AUTOMATICO');
  perform pg_temp.expect('no policy',
    pg_temp.erro(pg_temp.mk('B3', v_ok - 'policy', u0, u2)), 'VEREDITO_NAO_AUTOMATICO');
  perform pg_temp.expect('verdict with reasons',
    pg_temp.erro(pg_temp.mk('B4', jsonb_set(v_ok, '{policy,reasons}', '["confidence-not-high"]'), u0, u2)),
    'VEREDITO_COM_RESSALVAS');
  perform pg_temp.expect('outdated policy version',
    pg_temp.erro(pg_temp.mk('B5', jsonb_set(v_ok, '{policy,version}', '"2026-11-19"'), u0, u2)),
    'VERSAO_POLITICA_NAO_ACEITA');
  perform pg_temp.expect('category not allowed',
    pg_temp.erro(pg_temp.mk('B6', jsonb_set(v_ok, '{policy,category}', '"sneaker"'), u0, u2)),
    'CATEGORIA_NAO_HABILITADA');
  perform pg_temp.expect('medium confidence',
    pg_temp.erro(pg_temp.mk('B7', jsonb_set(v_ok, '{confidence}', '"medium"'), u0, u2)),
    'CONFIANCA_INSUFICIENTE');

  -- 4. Eligibility violations ------------------------------------------------------------
  perform pg_temp.expect('primary with a person',
    pg_temp.erro(pg_temp.mk('C1', jsonb_set(v_ok - 'secondary_index', '{primary_index}', '1'), u1, null)),
    'IMAGEM_NAO_ELEGIVEL_PESSOA_OU_AVALIACAO_AUSENTE');
  perform pg_temp.expect('secondary with a person',
    pg_temp.erro(pg_temp.mk('C2', jsonb_set(v_ok, '{secondary_index}', '1'), u0, u1)),
    'IMAGEM_NAO_ELEGIVEL_PESSOA_OU_AVALIACAO_AUSENTE');
  perform pg_temp.expect('cropped primary',
    pg_temp.erro(pg_temp.mk('C3', jsonb_set(v_ok - 'secondary_index', '{primary_index}', '2'), u2, null)),
    'PRINCIPAL_RECORTADA_OU_INCOMPLETA');
  perform pg_temp.expect('close-up primary flagged only as crop',
    pg_temp.erro(pg_temp.mk('C3B', jsonb_set(jsonb_set(v_ok - 'secondary_index', '{primary_index}', '2'),
                                              '{images,2,shows_full_product}', 'true'), u2, null)),
    'PRINCIPAL_RECORTADA_OU_INCOMPLETA');
  perform pg_temp.expect('primary missing full-product flag',
    pg_temp.erro(pg_temp.mk('C3C', v_ok #- '{images,0,shows_full_product}', u0, u2)),
    'PRINCIPAL_RECORTADA_OU_INCOMPLETA');
  perform pg_temp.expect('index does not match stored URL',
    pg_temp.erro(pg_temp.mk('C4', jsonb_set(v_ok, '{primary_index}', '1'), u0, u2)),
    'SELECAO_INCONSISTENTE');
  perform pg_temp.expect('secondary index missing',
    pg_temp.erro(pg_temp.mk('C5', v_ok - 'secondary_index', u0, u2)), 'SELECAO_INCONSISTENTE');
  perform pg_temp.expect('secondary index without URL',
    pg_temp.erro(pg_temp.mk('C6', v_ok, u0, null)), 'SELECAO_INCONSISTENTE');
  perform pg_temp.expect('foreign host',
    pg_temp.erro(pg_temp.mk('C7', jsonb_set(v_ok - 'secondary_index', '{primary_index}', '3'), u3, null)),
    'URL_NAO_PERMITIDA');
  perform pg_temp.expect('look entry',
    pg_temp.erro(pg_temp.mk('C8', jsonb_set(v_ok - 'secondary_index', '{primary_index}', '4'), u4, null)),
    'IMAGEM_NAO_ELEGIVEL');
  perform pg_temp.expect('negative index',
    pg_temp.erro(pg_temp.mk('C9', jsonb_set(v_ok - 'secondary_index', '{primary_index}', '-5'), u0, null)),
    'INDICE_INVALIDO');
  perform pg_temp.expect('missing evaluation',
    pg_temp.erro(pg_temp.mk('CA', jsonb_set(v_ok, '{images}', '[]'), u0, u2)),
    'IMAGEM_NAO_ELEGIVEL_PESSOA_OU_AVALIACAO_AUSENTE');
  perform pg_temp.expect('identity not verified',
    pg_temp.erro(pg_temp.mk('CB', v_ok, u0, u2, false)), 'IDENTIDADE_NAO_VERIFICADA');
  perform pg_temp.expect('unknown candidate',
    pg_temp.erro(gen_random_uuid()), 'CANDIDATO_NAO_ENCONTRADO');
  select count(*) into v_n from public.produto_imagem_candidatos
   where produto = 'TSTAUTO1' and status <> 'pendente';
  perform pg_temp.expect('refusals change nothing', v_n::text, '0');
  select count(*) into v_n from public.produto_imagem_publicacoes where produto = 'TSTAUTO1';
  perform pg_temp.expect('refusals queue nothing', v_n::text, '0');

  -- 5. Success: audit trail and the existing publication queue ----------------------------
  v_pub := public.aprovar_candidato_imagem_automatico(v_a);
  select * into v_row from public.produto_imagem_candidatos where id = v_a;
  if v_row.status <> 'aprovado' or not v_row.aprovacao_automatica or v_row.revisado_por is not null
     or v_row.revisado_em is null or v_row.revisao_observacao is not null
     or v_row.aprovacao_politica_versao <> '2026-11-27'
     or v_row.aprovacao_motivo not like 'Política 2026-11-27: aprovação automática (categoria polo%'
     or v_row.final_primary_url <> u0 or v_row.final_secondary_url <> u2 then
    raise exception 'FAIL success audit: %', row_to_json(v_row);
  end if;
  select count(*) into v_n from public.produto_imagem_publicacao_arquivos where publicacao_id = v_pub;
  perform pg_temp.expect('two files queued', v_n::text, '2');
  select count(*) into v_n from public.listar_publicacoes_imagem_pendentes(20) where publicacao_id = v_pub;
  perform pg_temp.expect('publication worker sees it', v_n::text, '1');

  -- 6. Idempotency -------------------------------------------------------------------------
  v_pub2 := public.aprovar_candidato_imagem_automatico(v_a);
  perform pg_temp.expect('idempotent id', v_pub2::text, v_pub::text);
  select count(*) into v_n from public.produto_imagem_publicacoes where candidato_id = v_a;
  perform pg_temp.expect('idempotent: one publication', v_n::text, '1');
  perform pg_temp.expect('idempotent: cap unchanged',
    (select usadas_hoje from public.get_aprovacao_automatica_status())::text, '1');

  -- 7. Existing publication for the colour is never replaced automatically --------------------
  v_b := pg_temp.mk('A1', v_ok, u0, u2);
  -- 20261201_002: a later candidate of a colour always needs a human decision.
  perform pg_temp.expect('later candidate needs a human', pg_temp.erro(v_b), 'APROVACAO_HUMANA_EXIGIDA');
  -- A legacy row without that flag still meets the publication guard.
  update public.produto_imagem_candidatos set exige_aprovacao_humana = false where id = v_b;
  perform pg_temp.expect('pending publication exists', pg_temp.erro(v_b), 'PUBLICACAO_EXISTENTE');

  -- 8. Daily cap (2) ------------------------------------------------------------------------
  v_c := pg_temp.mk('D1', v_ok, u0, u2);
  perform public.aprovar_candidato_imagem_automatico(v_c);
  v_d := pg_temp.mk('D2', v_ok, u0, u2);
  perform pg_temp.expect('cap reached', pg_temp.erro(v_d), 'LIMITE_DIARIO_ATINGIDO');
  perform pg_temp.expect('cap leaves pending',
    (select status from public.produto_imagem_candidatos where id = v_d), 'pendente');
  -- Approvals from a previous operational day do not count.
  update public.produto_imagem_candidatos set revisado_em = revisado_em - interval '1 day' where id = v_c;
  perform pg_temp.expect('new day frees one slot', pg_temp.erro(v_d), 'OK');
  perform pg_temp.expect('cap reached again', pg_temp.erro(pg_temp.mk('D3', v_ok, u0, u2)),
    'LIMITE_DIARIO_ATINGIDO');
  -- Lowering the cap below today's count blocks further approvals.
  update public.produto_imagem_aprovacao_automatica_config set limite_diario = 0;
  perform pg_temp.expect('cap zero', pg_temp.erro(pg_temp.mk('D4', v_ok, u0, u2)), 'LIMITE_DIARIO_ATINGIDO');
  update public.produto_imagem_aprovacao_automatica_config set limite_diario = 10;

  -- 9. Human decisions are never overridden --------------------------------------------------
  v_h := pg_temp.mk('E1', v_ok, u0, u2);
  perform public.aprovar_candidato_imagem(v_tok, v_h, 0, 2, null, false);
  perform pg_temp.expect('human-approved', pg_temp.erro(v_h), 'TRANSICAO_INVALIDA');
  select * into v_row from public.produto_imagem_candidatos where id = v_h;
  if v_row.aprovacao_automatica or v_row.revisado_por is distinct from v_gestor then
    raise exception 'FAIL human approval audit: %', row_to_json(v_row);
  end if;
  v_x := pg_temp.mk('E2', v_ok, u0, u2);
  perform public.rejeitar_candidato_imagem(v_tok, v_x, 'teste');
  perform pg_temp.expect('human-rejected', pg_temp.erro(v_x), 'TRANSICAO_INVALIDA');

  -- 10. Kill switch ---------------------------------------------------------------------------
  update public.produto_imagem_aprovacao_automatica_config set habilitada = false;
  v_e := pg_temp.mk('F1', v_ok, u0, u2);
  perform pg_temp.expect('kill switch', pg_temp.erro(v_e), 'APROVACAO_AUTOMATICA_DESATIVADA');
  perform pg_temp.expect('kill switch also stops idempotent replays', pg_temp.erro(v_a),
    'APROVACAO_AUTOMATICA_DESATIVADA');
  -- Queued automatic publications are held; human ones are not.
  select count(*) into v_n from public.listar_publicacoes_imagem_pendentes(20) l
    join public.produto_imagem_candidatos c on c.id = l.candidato_id where c.aprovacao_automatica;
  perform pg_temp.expect('automatic publications held', v_n::text, '0');
  select count(*) into v_n from public.listar_publicacoes_imagem_pendentes(20) where candidato_id = v_h;
  perform pg_temp.expect('human publication still listed', v_n::text, '1');
  perform pg_temp.expect('held publications counted',
    (select publicacoes_automaticas_pendentes from public.get_aprovacao_automatica_status())::text, '3');
  v_err := null;
  begin
    perform public.ativar_publicacao_imagem(v_pub);
  exception when others then v_err := sqlerrm;
  end;
  perform pg_temp.expect('activation refuses held publication', v_err, 'APROVACAO_AUTOMATICA_DESATIVADA');
  update public.produto_imagem_aprovacao_automatica_config set habilitada = true;
  select count(*) into v_n from public.listar_publicacoes_imagem_pendentes(20) where publicacao_id = v_pub;
  perform pg_temp.expect('re-enabled: released', v_n::text, '1');
  v_err := null;
  begin
    perform public.ativar_publicacao_imagem(v_pub);
  exception when others then v_err := sqlerrm;
  end;
  perform pg_temp.expect('re-enabled: normal activation rules apply', v_err, 'ARQUIVOS_INCOMPLETOS');

  -- 11. Administrator revocation still works on automatic publications ---------------------------
  perform public.revogar_publicacao_imagem(v_tok, v_pub, 'Revisão administrativa');
  perform pg_temp.expect('revoked',
    (select status from public.produto_imagem_publicacoes where id = v_pub), 'revogada');

  -- 12. Table constraints back the audit rules ----------------------------------------------------
  v_err := null;
  begin
    update public.produto_imagem_candidatos set status = 'aprovado', revisado_em = now(),
           final_primary_url = u0 where id = v_e;
  exception when check_violation then v_err := 'check';
  end;
  perform pg_temp.expect('approval without reviewer or automatic flag', v_err, 'check');
  v_err := null;
  begin
    update public.produto_imagem_candidatos set revisao_observacao = 'nota' where id = v_a;
  exception when check_violation then v_err := 'check';
  end;
  perform pg_temp.expect('automatic approval keeps observation blank', v_err, 'check');
  v_err := null;
  begin
    update public.produto_imagem_candidatos set revisado_por = v_gestor where id = v_a;
  exception when check_violation then v_err := 'check';
  end;
  perform pg_temp.expect('automatic approval has no reviewer', v_err, 'check');
  v_err := null;
  begin
    update public.produto_imagem_aprovacao_automatica_config set categorias_permitidas = '{bermuda}';
  exception when check_violation then v_err := 'check';
  end;
  perform pg_temp.expect('unknown category rejected', v_err, 'check');
  v_err := null;
  begin
    insert into public.produto_imagem_aprovacao_automatica_config (id) values (false);
  exception when check_violation then v_err := 'check';
  end;
  perform pg_temp.expect('single config row', v_err, 'check');

  -- 13. Durable scoring retry limit ----------------------------------------------------------------
  v_f := pg_temp.mk('G1', null, null, null);
  select tentativa, tentativa_id into v_n, v_t from public.iniciar_tentativa_pontuacao(v_f);
  perform pg_temp.expect('attempt 1', v_n::text, '1');
  -- Lease: a second (concurrent) run cannot score the same candidate.
  perform pg_temp.expect('no duplicate concurrent scoring', pg_temp.erro_tentativa(v_f),
    'PONTUACAO_EM_ANDAMENTO');
  v_err := null;
  begin
    perform public.redefinir_tentativas_pontuacao(v_f);
  exception when others then v_err := sqlerrm;
  end;
  perform pg_temp.expect('no reset during an open attempt', v_err, 'PONTUACAO_EM_ANDAMENTO');
  perform pg_temp.expect('close with a foreign id', pg_temp.encerrar(v_f, gen_random_uuid(), 'falha'),
    'TENTATIVA_NAO_ABERTA');
  perform pg_temp.expect('close with a null id', pg_temp.encerrar(v_f, null, 'falha_sistemica'),
    'TENTATIVA_NAO_ABERTA');
  perform pg_temp.expect('close attempt 1', pg_temp.encerrar(v_f, v_t, 'falha'), 'OK');
  perform pg_temp.expect('close twice', pg_temp.encerrar(v_f, v_t, 'falha'), 'TENTATIVA_NAO_ABERTA');
  perform pg_temp.expect('refund a closed attempt', pg_temp.encerrar(v_f, v_t, 'falha_sistemica'),
    'TENTATIVA_NAO_ABERTA');
  perform pg_temp.expect('closed failure stays counted',
    (select pontuacao_tentativas from public.produto_imagem_candidatos where id = v_f)::text, '1');

  -- Systemic outage is refunded exactly once.
  select tentativa, tentativa_id into v_n, v_t from public.iniciar_tentativa_pontuacao(v_f);
  perform pg_temp.expect('attempt 2', v_n::text, '2');
  perform pg_temp.expect('refund', pg_temp.encerrar(v_f, v_t, 'falha_sistemica', 'credit balance is too low'), 'OK');
  perform pg_temp.expect('refund twice', pg_temp.encerrar(v_f, v_t, 'falha_sistemica'), 'TENTATIVA_NAO_ABERTA');
  perform pg_temp.expect('refunded once',
    (select pontuacao_tentativas from public.produto_imagem_candidatos where id = v_f)::text, '1');

  -- An interrupted run never closes its lease: once expired it stays counted
  -- and its stale id can no longer close (or refund) anything.
  select tentativa, tentativa_id into v_n, v_t from public.iniciar_tentativa_pontuacao(v_f);
  perform pg_temp.expect('attempt 2 again', v_n::text, '2');
  update public.produto_imagem_candidatos
     set pontuacao_tentativa_expira_em = now() - interval '1 second' where id = v_f;
  select tentativa, tentativa_id into v_n, v_t2 from public.iniciar_tentativa_pontuacao(v_f);
  perform pg_temp.expect('expired lease counted, attempt 3', v_n::text, '3');
  perform pg_temp.expect('stale id cannot refund', pg_temp.encerrar(v_f, v_t, 'falha_sistemica'),
    'TENTATIVA_NAO_ABERTA');
  perform pg_temp.expect('close attempt 3', pg_temp.encerrar(v_f, v_t2, 'falha'), 'OK');
  perform pg_temp.expect('exhausted', pg_temp.erro_tentativa(v_f), 'TENTATIVAS_PONTUACAO_ESGOTADAS');
  select * into v_row from public.produto_imagem_candidatos where id = v_f;
  if v_row.status <> 'pendente' or v_row.pontuacao_tentativas <> 3 or v_row.pontuacao_tentativa_id is not null then
    raise exception 'FAIL exhausted state: %', row_to_json(v_row);
  end if;
  select count(*) into v_n from public.get_candidatos_imagem_pendentes(v_tok) where id = v_f;
  perform pg_temp.expect('exhausted stays in the human queue', v_n::text, '1');
  v_err := null;
  begin
    update public.produto_imagem_candidatos set pontuacao_tentativas = 4 where id = v_f;
  exception when check_violation then v_err := 'check';
  end;
  perform pg_temp.expect('counter cannot exceed 3', v_err, 'check');
  v_err := null;
  begin
    update public.produto_imagem_candidatos set pontuacao_tentativa_id = gen_random_uuid() where id = v_f;
  exception when check_violation then v_err := 'check';
  end;
  perform pg_temp.expect('lease id needs an expiry', v_err, 'check');

  -- Controlled recovery.
  perform public.redefinir_tentativas_pontuacao(v_f);
  select tentativa, tentativa_id into v_n, v_t from public.iniciar_tentativa_pontuacao(v_f);
  perform pg_temp.expect('reset', v_n::text, '1');
  -- Success resets the counter and the lease and closes the door to re-scoring.
  perform public.registrar_pontuacao_candidato(v_f, v_t, u0, 'r', null, null, v_ok - 'secondary_index', '{}');
  select * into v_row from public.produto_imagem_candidatos where id = v_f;
  if v_row.pontuacao_tentativas <> 0 or v_row.pontuacao_tentativa_id is not null then
    raise exception 'FAIL success reset: %', row_to_json(v_row);
  end if;
  perform pg_temp.expect('already scored', pg_temp.erro_tentativa(v_f), 'JA_PONTUADO');
  perform pg_temp.expect('cannot close after success', pg_temp.encerrar(v_f, v_t, 'falha'),
    'TENTATIVA_NAO_ABERTA');
  perform pg_temp.expect('invalid result', pg_temp.encerrar(v_f, v_t, 'sucesso'), 'RESULTADO_INVALIDO');
  perform pg_temp.expect('non-pending candidate', pg_temp.erro_tentativa(v_a), 'TRANSICAO_INVALIDA');

  raise exception 'ALL_TESTS_PASSED_ROLLBACK';
end;
$$;
