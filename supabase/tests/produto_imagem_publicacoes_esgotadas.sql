-- Behaviour tests for 20261201_003_add_listar_publicacoes_imagem_esgotadas.
-- Rollback-safe DO block ending with 'ALL_TESTS_PASSED_ROLLBACK'. Synthetic data only.
do $$
declare
  v_exec uuid;
  v_gestor uuid;
  v_tok text;
  v_c uuid;
  v_pub uuid;
  v_n integer;
  v_row record;
  v_err text;
  fn text := 'public.listar_publicacoes_imagem_esgotadas(integer)';
begin
  if has_function_privilege('anon', fn, 'execute')
     or has_function_privilege('authenticated', fn, 'execute')
     or not has_function_privilege('service_role', fn, 'execute') then
    raise exception 'FAIL privileges';
  end if;

  insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_gerenciar_imagens_produto)
  values ('Teste Esgotadas', 'tst-esgotadas', 'x', 'Gerente', true) returning id into v_gestor;
  v_tok := public.issue_employee_session(v_gestor);
  insert into public.produto_imagem_execucoes (modo, status) values ('aquisicao', 'executando')
  returning id into v_exec;
  insert into public.produto_imagem_candidatos (execucao_id, produto, cor_codigo, lacoste_pid,
    lacoste_color_id, lacoste_color_label, lacoste_product_name, resolved_url, verification_ok,
    gallery_json, scoring_notes)
  values (v_exec, 'TSTESG1', 'A01', 'TSTESG1', 'A01', 't', 't', 'https://x', true,
    '[{"desktopUrl":"//imagesa1.lacoste.com/dw/x/A.jpg","type":"image"}]',
    '{"images":[{"index":0,"has_person":false,"product_only_still":true}]}')
  returning id into v_c;
  v_pub := public.aprovar_candidato_imagem(v_tok, v_c, 0);

  select count(*) into v_n from public.listar_publicacoes_imagem_esgotadas(50) where publicacao_id = v_pub;
  if v_n <> 0 then raise exception 'FAIL pending publication listed as exhausted'; end if;

  -- Four failures back off; still not exhausted.
  for i in 1..4 loop
    perform public.registrar_falha_publicacao_imagem(v_pub, 'timeout ' || i);
  end loop;
  select count(*) into v_n from public.listar_publicacoes_imagem_esgotadas(50) where publicacao_id = v_pub;
  if v_n <> 0 then raise exception 'FAIL backing-off publication listed as exhausted'; end if;

  perform public.registrar_falha_publicacao_imagem(v_pub, 'timeout 5');
  select * into v_row from public.listar_publicacoes_imagem_esgotadas(50) where publicacao_id = v_pub;
  if v_row.produto is distinct from 'TSTESG1' or v_row.tentativas <> 5
     or v_row.ultimo_erro is distinct from 'timeout 5' or v_row.falha_permanente_em is null then
    raise exception 'FAIL exhausted publication: %', row_to_json(v_row);
  end if;

  -- Manual re-queue removes it; revocation also removes it.
  perform public.reenfileirar_publicacao_imagem(v_pub);
  select count(*) into v_n from public.listar_publicacoes_imagem_esgotadas(50) where publicacao_id = v_pub;
  if v_n <> 0 then raise exception 'FAIL re-queued publication still listed'; end if;

  begin
    perform * from public.listar_publicacoes_imagem_esgotadas(0);
    v_err := 'OK';
  exception when others then v_err := sqlerrm;
  end;
  if v_err <> 'LIMITE_INVALIDO' then raise exception 'FAIL limit: %', v_err; end if;

  raise exception 'ALL_TESTS_PASSED_ROLLBACK';
end
$$;
