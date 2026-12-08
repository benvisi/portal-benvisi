-- Consolidated regression across ALL René API endpoints (Slices 0–6 plus the
-- inventory reconciliation endpoints: 21 endpoints, 11 scopes). Run as
-- postgres in the QA SQL Editor after all migrations. One transaction,
-- rolled back; fictional credentials/employees only. Generic: it discovers
-- every rene_* entry point from the catalog, so new endpoints are covered
-- automatically. Expected SQL Editor result: "Success. No rows returned".
begin;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chamar(p_fn text)
returns jsonb language plpgsql as $f$
declare v jsonb;
begin
  execute format('select public.%I()', p_fn) into v;
  return v;
end;
$f$;

do $$
declare
  c_tok_status constant text := 'rene_qa_0000b001.' || repeat('X', 43);
  c_tok_all constant text := 'rene_qa_0000b002.' || repeat('Y', 43);
  v_cred_status uuid; v_cred_all uuid; v_rene uuid; v_vend uuid; v_obs uuid; v_sess text;
  v_r jsonb; v_n int; v_txt text; v_codigo text; v_esc text[];
  r record;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '0 not the René QA environment';
  select id into v_rene from public.funcionarios where cargo = 'Assistente';

  -- 1. Every rene_* entry point: anon-only, SECURITY DEFINER, volatile, pinned
  --    search_path, calls api_autorizar with a catalogued, active endpoint.
  v_n := 0;
  for r in select p.oid, p.proname, p.prosrc from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'rene\_%' loop
    v_n := v_n + 1;
    assert has_function_privilege('anon', r.oid, 'execute') and not has_function_privilege('authenticated', r.oid, 'execute')
       and not has_function_privilege('service_role', r.oid, 'execute'), '1 grants ' || r.proname;
    assert (select prosecdef and provolatile = 'v' and array_to_string(proconfig, ',') = 'search_path=public, pg_temp' from pg_proc where oid = r.oid), '1 attributes ' || r.proname;
    v_codigo := substring(r.prosrc from 'api_autorizar\(''([a-z0-9_]+)''\)');
    assert v_codigo is not null and exists (select 1 from public.api_endpoints e where e.codigo = v_codigo and e.ativo), '1 endpoint not catalogued ' || r.proname;
    assert r.prosrc ~ 'api_registrar_auditoria', '1 endpoint never audits ' || r.proname;
  end loop;
  assert v_n = 21, '1 unexpected number of rene_* endpoints: ' || v_n;
  assert (select count(*) from public.api_endpoints) = 21 and (select count(*) from public.api_escopos) = 11, '1 catalogue size';

  -- 2. Internal api_* helpers: nobody may execute; only the trigger is definer.
  for r in select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'api\_%' loop
    assert not has_function_privilege('anon', r.oid, 'execute') and not has_function_privilege('authenticated', r.oid, 'execute')
       and not has_function_privilege('service_role', r.oid, 'execute'), '2 internal executable ' || r.proname;
    assert (select prosecdef = (proname = 'api_bloquear_identidade_maquina') from pg_proc where oid = r.oid), '2 definer ' || r.proname;
  end loop;
  for r in select unnest(array['estoque_buscar_produtos_dados', 'estoque_produto_detalhe_dados', 'estoque_codigo_barra_dados',
                               'produto_imagens_publicadas_dados', 'escala_periodo_dados', 'lista_vez_estado_dados']) f loop
    assert (select bool_and(not prosecdef and not has_function_privilege('anon', oid, 'execute') and not has_function_privilege('service_role', oid, 'execute'))
            from pg_proc where proname = r.f), '2 shared *_dados ' || r.f;
  end loop;

  -- 3. API tables: RLS, no policies, no privileges for API roles.
  for r in select c.oid, c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'r' and c.relname like 'api\_%' loop
    assert (select relrowsecurity from pg_class where oid = r.oid) and not exists (select 1 from pg_policy where polrelid = r.oid), '3 RLS ' || r.relname;
    assert not has_table_privilege('anon', r.oid, 'select,insert,update,delete')
       and not has_table_privilege('authenticated', r.oid, 'select,insert,update,delete')
       and not has_table_privilege('service_role', r.oid, 'select,insert,update,delete'), '3 privileges ' || r.relname;
  end loop;

  -- 4. Refactored employee RPCs keep their Production contracts.
  for r in select * from (values
      ('public.buscar_produtos_estoque(text,text)', 'search_path=public'), ('public.get_produto_estoque_detalhe(text,text)', 'search_path=public'),
      ('public.get_estoque_por_codigo_barra(text,text)', 'search_path=public'), ('public.get_produto_imagens_publicadas(text,text)', 'search_path=""'),
      ('public.get_escala_periodo(text,date,date)', 'search_path=public'), ('public.get_lista_vez_estado(text)', 'search_path=public')) v(f, cfg) loop
    assert (select prosecdef and provolatile = 's' and array_to_string(proconfig, ',') = r.cfg and proacl::text = '{postgres=X/postgres,anon=X/postgres}'
            from pg_proc where oid = r.f::regprocedure), '4 employee RPC contract ' || r.f;
  end loop;

  -- 5. Authentication and scope enforcement on EVERY endpoint (dynamic).
  v_cred_status := public.api_provisionar_credencial('rene_qa_0000b001', public.hash_session_token(c_tok_status), array['status'], 'regressao status');
  select array_agg(codigo) into v_esc from public.api_escopos;
  v_cred_all := public.api_provisionar_credencial('rene_qa_0000b002', public.hash_session_token(c_tok_all), v_esc, 'regressao todos');
  perform public.api_definir_limites('rene_qa_0000b002', 600, 100000);
  perform public.api_definir_limites('rene_qa_0000b001', 600, 100000);
  for r in select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'rene\_%' loop
    perform pg_temp.hdr(null);
    assert pg_temp.chamar(r.proname) ->> 'erro' = 'NAO_AUTENTICADO', '5 no credential reached ' || r.proname;
    perform pg_temp.hdr('rene_qa_0000b003.' || repeat('Z', 43));
    assert pg_temp.chamar(r.proname) ->> 'erro' = 'NAO_AUTENTICADO', '5 unknown credential reached ' || r.proname;
    perform pg_temp.hdr(c_tok_status);
    v_r := pg_temp.chamar(r.proname);
    if r.proname = 'rene_status' then
      assert (v_r ->> 'ok')::boolean, '5 status credential rejected by rene_status';
    else
      assert v_r ->> 'erro' = 'ESCOPO_NEGADO', '5 status-only credential reached ' || r.proname || ': ' || v_r::text;
    end if;
    -- With every scope: never an authorization error (parameter errors are fine).
    perform pg_temp.hdr(c_tok_all);
    v_r := pg_temp.chamar(r.proname);
    assert coalesce(v_r ->> 'erro', '') not in ('NAO_AUTENTICADO', 'ESCOPO_NEGADO', 'LIMITE_EXCEDIDO', 'ENDPOINT_INDISPONIVEL'), '5 full credential rejected by ' || r.proname || ': ' || v_r::text;
    assert jsonb_typeof(v_r -> 'meta') = 'object' and (v_r ? 'ok'), '5 envelope ' || r.proname;
    assert v_r::text !~* '(token_pin|token_hash|session|x-rene-api-key)', '5 secret-like field in ' || r.proname;
  end loop;
  -- Scope denials are audited, bounded and allowlisted.
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred_status and resultado = 'escopo_negado') = 20, '5 scope denials audited';
  assert not exists (select 1 from public.api_falhas_autenticacao f where f::text like '%' || repeat('Z', 43) || '%'), '5 plaintext in failures';
  assert not exists (select 1 from public.api_auditoria a where a::text like '%' || repeat('X', 43) || '%' or a::text like '%' || repeat('Y', 43) || '%'), '5 plaintext in audit';

  -- 6. Rate limit applies to every endpoint family.
  select solicitacoes into v_n from public.api_uso_janelas where id_credencial = v_cred_all and tipo = 'minuto' and janela_inicio = date_trunc('minute', now());
  perform public.api_definir_limites('rene_qa_0000b002', v_n, 100000);
  perform pg_temp.hdr(c_tok_all);
  assert pg_temp.chamar('rene_vendas_comparativo') ->> 'erro' = 'LIMITE_EXCEDIDO', '6 rate limit';
  assert pg_temp.chamar('rene_operacoes_controles') ->> 'erro' = 'LIMITE_EXCEDIDO', '6 rate limit (2)';

  -- 7. Operational exclusion: every funcionarios FK column (except the
  --    reserved sugerido_por and the credential owner) is covered.
  select string_agg(format('%s.%s', c.conrelid::regclass, a.attname), ', ') into v_txt
  from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
  where c.contype = 'f' and c.confrelid = 'public.funcionarios'::regclass and c.conrelid <> 'public.funcionarios'::regclass
    and not (c.conrelid = 'public.estoque_termos_busca'::regclass and a.attname = 'sugerido_por')
    and c.conrelid <> 'public.api_credenciais'::regclass
    and not exists (select 1 from pg_trigger t where t.tgrelid = c.conrelid and t.tgname = 'trg_bloquear_identidade_maquina'
                    and a.attname::text = any(string_to_array(rtrim(encode(t.tgargs, 'escape'), '\000'), '\000')));
  assert v_txt is null, '7 uncovered funcionarios FK columns: ' || v_txt;

  -- 8. René: no login, no session, not in selectors, not on the Escala.
  assert not exists (select 1 from public.list_active_employees() where funcionario_id = v_rene)
     and not exists (select 1 from public.list_observadores() where funcionario_id = v_rene), '8 selectors';
  assert (select not success from public.verify_pin(v_rene, '0000')), '8 verify_pin';
  assert not exists (select 1 from public.escala_periodo_dados(current_date, current_date, true) where id_funcionario = v_rene), '8 escala';

  -- 9. Employee and Observador behaviour unchanged (fictional rows).
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('QA Regressao Vend', 'QA Regressao Vend', '9191', 'Vendedor') returning id into v_vend;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('QA Regressao Obs', 'QA Regressao Obs', '9292', 'Observador') returning id into v_obs;
  select session_token into v_sess from public.verify_pin(v_vend, '9191') where success;
  assert v_sess is not null and (select cargo from public.get_valid_employee_session_context(v_sess)) = 'Vendedor', '9 employee login';
  assert exists (select 1 from public.get_escala_periodo(v_sess, current_date, current_date) where id_funcionario = v_vend), '9 employee escala';
  perform * from public.get_lista_vez_estado(v_sess);
  perform * from public.buscar_produtos_estoque(v_sess, 'polo');
  select session_token into v_sess from public.verify_pin(v_obs, '9292') where success;
  begin
    perform public.iniciar_atendimento(v_sess);
    assert false, '9 Observador wrote';
  exception when sqlstate 'P0001' then
    assert sqlerrm = 'OBSERVADOR_SOMENTE_LEITURA', '9 Observador guard: ' || sqlerrm;
  end;
  assert not exists (select 1 from public.get_escala_periodo(v_sess, current_date, current_date) where id_funcionario = v_obs), '9 Observador on Escala';
end;
$$;

rollback;
