-- Post-apply verification for 20261202_101_enable_rene_prod_provisioning.sql
-- (Portal Benvisi API, Production enablement). Run manually as postgres in the
-- QA SQL editor ONLY. One transaction, always rolled back: the simulated
-- 'prod' setting of api_config and every fictional credential below exist only
-- inside it. Production is never touched and the live QA configuration is
-- never committed as 'prod'.
begin;

create function pg_temp.chamar(p_token text)
returns jsonb
language sql
as $f$
  select set_config(
    'request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end,
    true);
  select public.rene_status();
$f$;

create function pg_temp.erro_de(p_sql text)
returns text
language plpgsql
as $f$
begin
  execute p_sql;
  return null;
exception when others then
  return sqlerrm;
end;
$f$;

do $$
declare
  c_h constant text := repeat('a', 64);
  c_tp1 constant text := 'rene_prod_0000aaa1.' || repeat('P', 43);
  c_tp2 constant text := 'rene_prod_0000aaa2.' || repeat('Q', 43);
  c_tq1 constant text := 'rene_qa_0000aaa3.' || repeat('R', 43);
  v_amb_original text;
  v_p1 uuid;
  v_p2 uuid;
  v_q1 uuid;
  v_r jsonb;
begin
  select ambiente into v_amb_original from public.api_config where id = 1;
  assert v_amb_original = 'qa', 'P0 not the QA environment (refusing to run)';

  -- A. Unconfigured environment: nothing can be provisioned.
  update public.api_config set ambiente = 'nao_configurado' where id = 1;
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''status''], ''t'', 3)', c_h)) = 'AMBIENTE_NAO_CONFIGURADO', 'A1 prod id accepted while unconfigured';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_qa_0000aaa3'', %L, array[''status''], ''t'', 3)', c_h)) = 'AMBIENTE_NAO_CONFIGURADO', 'A1 qa id accepted while unconfigured';

  -- B. QA: behaviour preserved; a prod identifier is refused.
  update public.api_config set ambiente = 'qa' where id = 1;
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''status''], ''t'', 3)', c_h)) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', 'B1 prod id accepted in QA';
  v_q1 := public.api_provisionar_credencial('rene_qa_0000aaa3', public.hash_session_token(c_tq1), array['status','catalogo','vendas'], 'qa amplo', 90);
  assert (select ambiente = 'qa' and expira_em > now() + interval '89 days' from public.api_credenciais where id = v_q1), 'B2 qa credential shape';
  assert (select count(*) from public.api_credencial_escopos where id_credencial = v_q1) = 3, 'B2 qa scopes not unrestricted';

  -- C. Production (simulated): identifier validation.
  update public.api_config set ambiente = 'prod' where id = 1;
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_qa_0000aaa9'', %L, array[''status''], ''t'', 3)', c_h)) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', 'C1 qa id accepted in prod';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000AAAA'', %L, array[''status''], ''t'', 3)', c_h)) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', 'C1 uppercase hex accepted';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1x'', %L, array[''status''], ''t'', 3)', c_h)) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', 'C1 trailing char accepted';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(null, %L, array[''status''], ''t'', 3)', c_h)) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', 'C1 null id accepted';
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', ''abc'', array[''status''], ''t'', 3)') = 'HASH_INVALIDO', 'C2 bad hash';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[]::text[], ''t'', 3)', c_h)) = 'ESCOPOS_OBRIGATORIOS', 'C2 empty scopes';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''status''], ''t'', 91)', c_h)) = 'VALIDADE_INVALIDA', 'C2 91 days';

  -- D. Initial stage: status-only and at most 7 days until proven.
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''status''], ''t'', 8)', c_h)) = 'PRODUCAO_ESTAGIO_INICIAL', 'D1 8-day first credential';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''status'',''catalogo''], ''t'', 3)', c_h)) = 'PRODUCAO_ESTAGIO_INICIAL', 'D1 widened first credential';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''catalogo''], ''t'', 3)', c_h)) = 'PRODUCAO_ESTAGIO_INICIAL', 'D1 non-status first credential';
  assert not exists (select 1 from public.api_credenciais where ambiente = 'prod'), 'D1 rejected call left a row';

  v_p1 := public.api_provisionar_credencial('rene_prod_0000aaa1', public.hash_session_token(c_tp1), array['status'], 'prod inicial', 3);
  assert (select ambiente = 'prod' and expira_em <= now() + interval '3 days' + interval '1 minute' and token_hash = encode(extensions.digest(c_tp1, 'sha256'), 'hex') from public.api_credenciais where id = v_p1), 'D2 prod credential shape or hash';
  assert not exists (select 1 from public.api_credenciais c where c::text like '%' || repeat('P', 43) || '%'), 'D2 plaintext stored';

  -- Unproven: a second, widened credential is still refused.
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa2'', %L, array[''status'',''vendas''], ''t'', 7)', c_h)) = 'PRODUCAO_ESTAGIO_INICIAL', 'D3 widened before proof';

  -- E. Authentication isolation between environments.
  assert pg_temp.chamar(c_tq1) ->> 'erro' = 'NAO_AUTENTICADO', 'E1 qa credential accepted in prod';
  v_r := pg_temp.chamar(c_tp1);
  assert (v_r ->> 'ok')::boolean and v_r #>> '{dados,credencial,ambiente}' = 'prod' and v_r #>> '{dados,credencial,identificador}' = 'rene_prod_0000aaa1', 'E2 prod credential rejected in prod: ' || v_r::text;
  assert v_r::text not like '%' || repeat('P', 43) || '%', 'E2 credential echoed';

  -- A denied call does not count as proof; the successful status call above does.
  assert exists (select 1 from public.api_auditoria where id_credencial = v_p1 and endpoint = 'status' and resultado = 'ok'), 'E3 status ok not audited';

  -- F. Proven: widening and longer validity are now allowed (the rotation step).
  v_p2 := public.api_provisionar_credencial('rene_prod_0000aaa2', public.hash_session_token(c_tp2), array['status','vendas'], 'prod ampliada', 90);
  assert (select count(*) = 2 and bool_and(ambiente = 'prod') from public.api_credencial_escopos s join public.api_credenciais c on c.id = s.id_credencial where c.id = v_p2), 'F1 widened prod scopes';
  assert (pg_temp.chamar(c_tp2) ->> 'ok')::boolean, 'F1 widened credential rejected';

  -- G. Revocation and kill switch unchanged.
  assert public.api_revogar_credencial('rene_prod_0000aaa1', 'rotacao'), 'G1 revoke';
  assert pg_temp.chamar(c_tp1) ->> 'erro' = 'NAO_AUTENTICADO', 'G1 revoked credential accepted';
  update public.api_config set ambiente = 'qa' where id = 1;
  assert pg_temp.chamar(c_tp2) ->> 'erro' = 'NAO_AUTENTICADO', 'G2 prod credential accepted in qa';
  assert exists (select 1 from public.api_falhas_autenticacao where motivo = 'ambiente_incompativel' and id_credencial = v_p2), 'G2 mismatch not recorded';

  -- H. Privileges: only the owner role may call the provisioning function.
  assert not has_function_privilege('anon', 'public.api_provisionar_credencial(text,text,text[],text,int,text)', 'execute'), 'H1 anon can provision';
  assert not has_function_privilege('authenticated', 'public.api_provisionar_credencial(text,text,text[],text,int,text)', 'execute'), 'H1 authenticated can provision';
  assert not has_function_privilege('service_role', 'public.api_provisionar_credencial(text,text,text[],text,int,text)', 'execute'), 'H1 service_role can provision';

  update public.api_config set ambiente = v_amb_original where id = 1;
  raise notice 'api_producao_provisionamento: ALL CHECKS PASSED';
end;
$$;

rollback;
