-- Behaviour tests for 20261201_004_add_cancelamento_reaquisicao_imagem.
-- Rollback-safe: one DO block that ends by raising 'ALL_TESTS_PASSED_ROLLBACK',
-- so no synthetic row persists; any failed assertion raises a different error.
-- Run as postgres on an ISOLATED database (supabase/tests/harness). Synthetic data only.
do $$
declare
  v_exec uuid;
  v_gestor uuid; v_admin uuid; v_comum uuid;
  t_gestor text; t_admin text; t_comum text;
  c_a uuid; c_b uuid; c_c uuid; c_d uuid; c_e uuid; c_nova uuid;
  r1 uuid; r2 uuid; r3 uuid; k1 uuid;
  v_row record;
  v_n integer;
  fn text;
  v_gal jsonb := '[
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dw01/TST_C_24.jpg","type":"image"},
    {"desktopUrl":"//imagesa1.lacoste.com/dw/image/v2/X/dw03/TST_C_31.jpg","type":"image"}]';
  v_ok jsonb := '{"confidence":"high","primary_index":0,"secondary_index":1,
    "images":[
      {"index":0,"has_person":false,"product_only_still":true,"shows_full_product":true,"is_crop_or_detail":false},
      {"index":1,"has_person":false,"product_only_still":true,"shows_full_product":false,"is_crop_or_detail":true}],
    "policy":{"version":"2026-11-27","decision":"auto_approve","category":"polo","reasons":[],"advisories":[]}}';
begin
  create temp table fx as select v_gal as gallery;

  -- Simulates the acquisition worker plain insert.
  create function pg_temp.mk(p_produto text, p_cor text, p_notes jsonb) returns uuid
  language plpgsql as $f$
  declare v uuid; v_exec uuid;
  begin
    select id into v_exec from public.produto_imagem_execucoes order by created_at desc limit 1;
    insert into public.produto_imagem_candidatos (execucao_id, produto, cor_codigo, lacoste_pid,
      lacoste_color_id, lacoste_color_label, lacoste_product_name, resolved_url, verification_ok,
      gallery_json, scoring_notes)
    values (v_exec, p_produto, p_cor, p_produto, p_cor, 'Teste', 'Polo Teste',
      'https://www.lacoste.com/br/x.html', true, (select gallery from pg_temp.fx), p_notes)
    returning id into v;
    return v;
  end $f$;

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

  insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_gerenciar_imagens_produto)
  values ('Teste Gestor', 'tst-can-gestor', 'x', 'Gerente', true) returning id into v_gestor;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_gerenciar_imagens_produto,
                                   pode_corrigir_imagens_produto)
  values ('Teste Admin', 'tst-can-admin', 'x', 'Administrador', true, true) returning id into v_admin;
  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('Teste Comum', 'tst-can-comum', 'x', 'Administrador') returning id into v_comum;
  t_gestor := public.issue_employee_session(v_gestor);
  t_admin := public.issue_employee_session(v_admin);
  t_comum := public.issue_employee_session(v_comum);

  insert into public.produto_imagem_execucoes (modo, status) values ('aquisicao', 'executando')
  returning id into v_exec;
  insert into public.estoque_sync_execucoes (status, concluido_em) values ('sucesso', now());
  insert into public.estoque_atual (produto, cor_codigo, tamanho_key, tamanho_venda, quantidade_estoque)
  values ('TSTCAN1', 'A01', 1, 'P', 5), ('TSTCAN1', 'B01', 1, 'P', 5);

  -- 1. Privileges ---------------------------------------------------------------
  foreach fn in array array[
    'public.cancelar_reaquisicao_imagem(text, uuid, text)',
    'public.get_reaquisicoes_imagem_pendentes(text)',
    'public.get_candidatos_imagem_rejeitados(text, integer)'] loop
    if not has_function_privilege('anon', fn, 'execute')
       or has_function_privilege('authenticated', fn, 'execute')
       or has_function_privilege('service_role', fn, 'execute') then
      raise exception 'FAIL privileges: %', fn;
    end if;
  end loop;
  if not has_function_privilege('service_role', 'public.listar_cores_estoque_sem_imagem(integer)', 'execute')
     or has_function_privilege('anon', 'public.listar_cores_estoque_sem_imagem(integer)', 'execute') then
    raise exception 'FAIL privileges: worker list grants changed';
  end if;

  -- 2. Rejected candidates are exposed for reacquisition ------------------------------
  c_a := pg_temp.mk('TSTCAN1', 'A01', v_ok);          -- rejected by a reviewer
  c_b := pg_temp.mk('TSTCAN1', 'B01', v_ok);          -- pending, then closed by a request
  c_c := pg_temp.mk('TSTCAN1', 'C01', v_ok);          -- rejected, then superseded
  c_d := pg_temp.mk('TSTCAN1', 'D01', v_ok);          -- approved
  perform public.rejeitar_candidato_imagem(t_gestor, c_a, 'Fotos ruins');
  perform public.rejeitar_candidato_imagem(t_gestor, c_c, 'Fotos ruins');
  perform public.aprovar_candidato_imagem(t_gestor, c_d, 0, 1, null, false);
  c_e := pg_temp.mk('TSTCAN1', 'C01', v_ok);          -- newer candidate: c_c is no longer the latest

  perform pg_temp.expect('rejected list needs the capability',
    pg_temp.err(format('select * from public.get_candidatos_imagem_rejeitados(%L)', t_comum)),
    'SEM_PERMISSAO_IMAGENS_PRODUTO');
  perform pg_temp.expect('rejected list: invalid limit',
    pg_temp.err(format('select * from public.get_candidatos_imagem_rejeitados(%L, 0)', t_gestor)),
    'FILTRO_INVALIDO');
  perform pg_temp.expect('rejected list: only the latest rejected candidate of a colour',
    (select string_agg(cor_codigo, ',' order by cor_codigo)
       from public.get_candidatos_imagem_rejeitados(t_gestor) where produto = 'TSTCAN1'), 'A01');
  select * into v_row from public.get_candidatos_imagem_rejeitados(t_gestor) where produto = 'TSTCAN1';
  perform pg_temp.expect('rejected list: reason', v_row.motivo, 'Fotos ruins');
  perform pg_temp.expect('rejected list: reviewer', v_row.rejeitado_por, 'tst-can-gestor');
  perform pg_temp.expect('rejected list: candidate', v_row.candidato_id::text, c_a::text);

  -- The existing reacquisition RPC accepts a rejected candidate.
  r1 := public.solicitar_reaquisicao_imagem(t_admin, c_a, 'Tentar de novo');
  perform pg_temp.expect('reacquisition of a rejected candidate: outstanding',
    (select count(*) from public.get_reaquisicoes_imagem_pendentes(t_gestor) where evento_id = r1)::text, '1');
  perform pg_temp.expect('rejected list hides a colour with an outstanding request',
    (select count(*) from public.get_candidatos_imagem_rejeitados(t_gestor) where produto = 'TSTCAN1')::text, '0');
  perform pg_temp.expect('rejected candidate keeps its decision',
    (select status from public.produto_imagem_candidatos where id = c_a), 'rejeitado');

  -- 3. Outstanding requests list ----------------------------------------------------
  perform pg_temp.expect('requests list needs the capability',
    pg_temp.err(format('select * from public.get_reaquisicoes_imagem_pendentes(%L)', t_comum)),
    'SEM_PERMISSAO_IMAGENS_PRODUTO');
  select * into v_row from public.get_reaquisicoes_imagem_pendentes(t_gestor) where evento_id = r1;
  perform pg_temp.expect('request: colour', v_row.cor_codigo, 'A01');
  perform pg_temp.expect('request: who', v_row.solicitado_por, 'tst-can-admin');
  perform pg_temp.expect('request: why', v_row.motivo, 'Tentar de novo');
  perform pg_temp.expect('request: candidate', v_row.candidato_id::text, c_a::text);
  perform pg_temp.expect('request listed for the worker',
    (select count(*) from public.listar_cores_estoque_sem_imagem(200) where cor_codigo = 'A01')::text, '1');

  -- 4. Cancellation: authorization and validation -----------------------------------
  perform pg_temp.expect('cancel: image manager without the correction capability',
    pg_temp.err(format('select public.cancelar_reaquisicao_imagem(%L, %L, ''m'')', t_gestor, r1)),
    'SEM_PERMISSAO_CORRECAO_IMAGENS');
  perform pg_temp.expect('cancel: no capability at all',
    pg_temp.err(format('select public.cancelar_reaquisicao_imagem(%L, %L, ''m'')', t_comum, r1)),
    'SEM_PERMISSAO_IMAGENS_PRODUTO');
  perform pg_temp.expect('cancel: no session',
    pg_temp.err(format('select public.cancelar_reaquisicao_imagem(null, %L, ''m'')', r1)), 'INVALID_SESSION');
  perform pg_temp.expect('cancel: reason required',
    pg_temp.err(format('select public.cancelar_reaquisicao_imagem(%L, %L, null)', t_admin, r1)),
    'MOTIVO_OBRIGATORIO');
  perform pg_temp.expect('cancel: unknown request',
    pg_temp.err(format('select public.cancelar_reaquisicao_imagem(%L, gen_random_uuid(), ''m'')', t_admin)),
    'REAQUISICAO_NAO_ENCONTRADA');
  perform pg_temp.expect('nothing changed by refused attempts',
    (select count(*) from public.produto_imagem_eventos_admin where acao = 'cancelamento_reaquisicao')::text, '0');

  -- 5. Cancellation --------------------------------------------------------------------
  k1 := public.cancelar_reaquisicao_imagem(t_admin, r1, 'Não é mais necessário');
  select * into v_row from public.produto_imagem_eventos_admin where id = k1;
  perform pg_temp.expect('cancel event: action', v_row.acao, 'cancelamento_reaquisicao');
  perform pg_temp.expect('cancel event: points at the request', v_row.cancela_evento_id::text, r1::text);
  perform pg_temp.expect('cancel event: administrator', v_row.funcionario_id::text, v_admin::text);
  perform pg_temp.expect('cancel event: reason', v_row.motivo, 'Não é mais necessário');
  perform pg_temp.expect('cancel event: colour', v_row.cor_codigo, 'A01');
  perform pg_temp.expect('cancel: only reacquisition events can be cancelled',
    pg_temp.err(format('select public.cancelar_reaquisicao_imagem(%L, %L, ''m'')', t_admin, k1)),
    'REAQUISICAO_NAO_ENCONTRADA');
  perform pg_temp.expect('original request preserved',
    (select acao from public.produto_imagem_eventos_admin where id = r1), 'reaquisicao');
  perform pg_temp.expect('cancelled request no longer outstanding',
    (select count(*) from public.get_reaquisicoes_imagem_pendentes(t_gestor))::text, '0');
  perform pg_temp.expect('cancelled request not offered to the worker',
    (select count(*) from public.listar_cores_estoque_sem_imagem(200) where cor_codigo = 'A01')::text, '0');
  perform pg_temp.expect('helper agrees',
    coalesce(public.produto_imagem_reaquisicao_pendente('TSTCAN1', 'A01')::text, 'none'), 'none');
  perform pg_temp.expect('cancel: twice is refused',
    pg_temp.err(format('select public.cancelar_reaquisicao_imagem(%L, %L, ''m'')', t_admin, r1)),
    'REAQUISICAO_NAO_PENDENTE');
  perform pg_temp.expect('cancel: at most one cancellation per request (index)',
    pg_temp.err(format('insert into public.produto_imagem_eventos_admin
      (funcionario_id, acao, produto, cor_codigo, motivo, cancela_evento_id)
      values (%L, ''cancelamento_reaquisicao'', ''TSTCAN1'', ''A01'', ''m'', %L)', v_admin, r1)),
    'duplicate key value violates unique constraint "produto_imagem_eventos_admin_cancelamento_uidx"');
  perform pg_temp.expect('cancellation event needs its request',
    pg_temp.err(format('insert into public.produto_imagem_eventos_admin
      (funcionario_id, acao, produto, cor_codigo, motivo)
      values (%L, ''cancelamento_reaquisicao'', ''TSTCAN1'', ''A01'', ''m'')', v_admin)),
    'new row for relation "produto_imagem_eventos_admin" violates check constraint "produto_imagem_eventos_admin_cancelamento_check"');
  perform pg_temp.expect('event log stays immutable',
    pg_temp.err('update public.produto_imagem_eventos_admin set motivo = ''x'''), 'HISTORICO_IMUTAVEL');
  perform pg_temp.expect('history shows the cancellation',
    (select funcionario from public.get_historico_imagem_cor(t_gestor, 'TSTCAN1', 'A01')
      where tipo = 'cancelamento_reaquisicao'), 'tst-can-admin');
  perform pg_temp.expect('history keeps the request',
    (select count(*) from public.get_historico_imagem_cor(t_gestor, 'TSTCAN1', 'A01')
      where tipo = 'reaquisicao')::text, '1');

  -- The rejected candidate is available again; it can be requested once more.
  perform pg_temp.expect('rejected candidate listed again after the cancellation',
    (select candidato_id::text from public.get_candidatos_imagem_rejeitados(t_gestor) where produto = 'TSTCAN1'),
    c_a::text);
  r2 := public.solicitar_reaquisicao_imagem(t_admin, c_a, 'Agora sim');
  perform pg_temp.expect('new request after a cancellation',
    (select count(*) from public.get_reaquisicoes_imagem_pendentes(t_gestor) where evento_id = r2)::text, '1');
  perform pg_temp.expect('the new request can be cancelled too',
    pg_temp.err(format('select public.cancelar_reaquisicao_imagem(%L, %L, ''m2'')', t_admin, r2)), 'OK');

  -- 6. A pending candidate closed by a request; cancel; the worker acquires anyway ----
  r3 := public.solicitar_reaquisicao_imagem(t_admin, c_b, 'Trocar fotos');
  perform pg_temp.expect('request closed the pending candidate',
    (select status from public.produto_imagem_candidatos where id = c_b), 'rejeitado');
  perform public.cancelar_reaquisicao_imagem(t_admin, r3, 'Desistência');
  perform pg_temp.expect('closed candidate stays rejected after the cancellation',
    (select status from public.produto_imagem_candidatos where id = c_b), 'rejeitado');
  perform pg_temp.expect('closed candidate offered for reacquisition again',
    (select count(*) from public.get_candidatos_imagem_rejeitados(t_gestor) where candidato_id = c_b)::text, '1');
  -- A later acquisition is an ordinary one: not linked to the request, human only.
  c_nova := pg_temp.mk('TSTCAN1', 'B01', v_ok);
  select * into v_row from public.produto_imagem_candidatos where id = c_nova;
  perform pg_temp.expect('post-cancellation candidate: origin', v_row.origem, 'aquisicao');
  perform pg_temp.expect('post-cancellation candidate: not linked', coalesce(v_row.evento_origem_id::text, 'none'), 'none');
  perform pg_temp.expect('post-cancellation candidate: needs a human', v_row.exige_aprovacao_humana::text, 'true');
  update public.produto_imagem_aprovacao_automatica_config
     set habilitada = true, limite_diario = 10, versoes_politica_aceitas = '{2026-11-27}',
         categorias_permitidas = '{polo}';
  perform pg_temp.expect('post-cancellation candidate: no automatic approval',
    pg_temp.err(format('select public.aprovar_candidato_imagem_automatico(%L)', c_nova)),
    'APROVACAO_HUMANA_EXIGIDA');

  -- 7. A fulfilled request cannot be cancelled --------------------------------------------
  r2 := public.solicitar_reaquisicao_imagem(t_admin, c_a, 'Mais uma vez');
  c_nova := pg_temp.mk('TSTCAN1', 'A01', v_ok);
  perform pg_temp.expect('fulfilled: linked to the request',
    (select evento_origem_id::text from public.produto_imagem_candidatos where id = c_nova), r2::text);
  perform pg_temp.expect('fulfilled request cannot be cancelled',
    pg_temp.err(format('select public.cancelar_reaquisicao_imagem(%L, %L, ''m'')', t_admin, r2)),
    'REAQUISICAO_NAO_PENDENTE');
  perform pg_temp.expect('fulfilled request is not outstanding',
    (select count(*) from public.get_reaquisicoes_imagem_pendentes(t_gestor))::text, '0');

  raise exception 'ALL_TESTS_PASSED_ROLLBACK';
end
$$;
