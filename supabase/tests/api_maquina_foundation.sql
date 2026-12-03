-- Post-apply verification for 20261127_101_add_api_maquina_foundation.sql
-- and 20261130_201_exclude_assistente_from_escala_periodo.sql
-- (Portal Benvisi API — Slice 0). Run manually AFTER the migration, as the
-- postgres role in the QA SQL editor. Everything runs in one transaction that
-- is rolled back. Only fictional employees and fictional credentials are
-- used; the test tokens below are valid only inside this transaction.
--
-- Re-run whenever a table gains a foreign key to funcionarios: section B4
-- fails if the new column is not covered by trg_bloquear_identidade_maquina.
begin;

-- Calls rene_status with the given credential in the X-Rene-Api-Key header
-- (null = no header), exactly as PostgREST would expose it.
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
  c_tok1 constant text := 'rene_qa_0000aaaa.' || repeat('A', 43);
  c_tok2 constant text := 'rene_qa_0000bbbb.' || repeat('B', 43);
  c_tok3 constant text := 'rene_qa_0000cccc.' || repeat('C', 43);
  c_tok4 constant text := 'rene_qa_0000dddd.' || repeat('D', 43);
  c_desconhecido constant text := 'rene_qa_0000eeee.' || repeat('E', 43);
  v_rene uuid;
  v_vend uuid;
  v_obs uuid;
  v_sess text;
  v_cred1 uuid;
  v_cred2 uuid;
  v_cred3 uuid;
  v_cred4 uuid;
  v_r jsonb;
  v_n int;
  v_m int;
  v_txt text;
  v_obs_antes int;
  r record;
begin
  -- ===========================================================================
  -- A. Privileges and function hardening
  -- ===========================================================================
  assert has_function_privilege('anon', 'public.rene_status()', 'execute'), 'A1 anon cannot execute rene_status';
  assert not has_function_privilege('authenticated', 'public.rene_status()', 'execute'), 'A1 authenticated can execute rene_status';
  assert not has_function_privilege('service_role', 'public.rene_status()', 'execute'), 'A1 service_role can execute rene_status';

  -- rene_* are the API entry points (anon only); api_* are internal (no one).
  for r in
    select p.oid, p.oid::regprocedure::text as nome, p.proname like 'rene\_%' as entrada
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and (p.proname like 'api\_%' or p.proname like 'rene\_%')
  loop
    assert has_function_privilege('anon', r.oid, 'execute') = r.entrada, format('A2 anon execute mismatch on %s', r.nome);
    assert not has_function_privilege('authenticated', r.oid, 'execute'), format('A2 authenticated can execute %s', r.nome);
    assert not has_function_privilege('service_role', r.oid, 'execute'), format('A2 service_role can execute %s', r.nome);
    assert exists (
      select 1 from pg_proc p2
      where p2.oid = r.oid and array_to_string(p2.proconfig, ',') like 'search_path=public, pg_temp%'
    ), format('A3 %s has no pinned search_path', r.nome);
  end loop;

  -- Only the rene_* entry points and the trigger function run as definer.
  select string_agg(p.proname, ',' order by p.proname) into v_txt
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and (p.proname like 'api\_%' or p.proname like 'rene\_%')
    and p.prosecdef is distinct from (p.proname like 'rene\_%' or p.proname = 'api_bloquear_identidade_maquina');
  assert v_txt is null, 'A4 unexpected SECURITY DEFINER setting on: ' || v_txt;
  assert exists (select 1 from pg_proc where proname = 'rene_status' and prosecdef), 'A4 rene_status not definer';

  for r in
    select c.oid, c.relname, c.relrowsecurity
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r' and c.relname like 'api\_%'
  loop
    assert r.relrowsecurity, format('A5 RLS disabled on %s', r.relname);
    assert not exists (select 1 from pg_policy where polrelid = r.oid), format('A5 policy on %s', r.relname);
    assert not has_table_privilege('anon', r.oid, 'select,insert,update,delete,truncate,references,trigger'), format('A6 anon privilege on %s', r.relname);
    assert not has_table_privilege('authenticated', r.oid, 'select,insert,update,delete,truncate,references,trigger'), format('A6 authenticated privilege on %s', r.relname);
    assert not has_table_privilege('service_role', r.oid, 'select,insert,update,delete,truncate,references,trigger'), format('A6 service_role privilege on %s', r.relname);
  end loop;

  -- ===========================================================================
  -- B. Machine identity
  -- ===========================================================================
  select id into v_rene from public.funcionarios where cargo = 'Assistente' and apelido = 'René';
  assert v_rene is not null, 'B1 René identity missing';
  assert (select count(*) from public.funcionarios where cargo = 'Assistente') = 1, 'B1 more than one Assistente';
  assert (select token_pin !~ '^[0-9]{4}$' and escala_nome_planilha is null and codigo_vendedor_linx is null
          from public.funcionarios where id = v_rene), 'B1 René has human attributes';

  assert not exists (select 1 from public.list_active_employees() where funcionario_id = v_rene), 'B2 René in login selector';
  assert not exists (select 1 from public.list_observadores() where funcionario_id = v_rene), 'B2 René in Observador selector';
  assert not exists (select 1 from public.list_active_employees() l join public.funcionarios f on f.id = l.funcionario_id
                     where f.cargo = 'Observador'), 'B2 Observador leaked into login selector';

  -- Employee authentication rejected at every layer.
  assert (select not success and error_code = 'INVALID_CREDENTIALS' from public.verify_pin(v_rene, '0000')), 'B3 verify_pin accepted René';
  assert pg_temp.erro_de(format('select public.issue_employee_session(%L)', v_rene)) = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL', 'B3 session issued to René';
  assert pg_temp.erro_de(format(
    'insert into public.sessoes_funcionario (id_funcionario, token_hash, expira_em) values (%L, repeat(''0'',64), now() + interval ''1 hour'')', v_rene))
    = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL', 'B3 direct session insert accepted';

  -- Cargo is immutable in both directions; human attributes rejected.
  assert pg_temp.erro_de(format('update public.funcionarios set cargo = ''Gerente'' where id = %L', v_rene)) = 'CARGO_ASSISTENTE_IMUTAVEL', 'B4a René promoted';
  assert pg_temp.erro_de(format('update public.funcionarios set escala_nome_planilha = ''X'' where id = %L', v_rene)) like '%funcionarios_assistente_sem_atributos_humanos%', 'B4a René got escala name';
  assert pg_temp.erro_de(format('update public.funcionarios set token_pin = ''1234'' where id = %L', v_rene)) like '%funcionarios_assistente_sem_atributos_humanos%', 'B4a René got a PIN';

  -- B4. Every funcionarios FK column (except the reserved sugerido_por and the
  -- credential owner) is covered by the operational-exclusion trigger.
  select string_agg(format('%s.%s', c.conrelid::regclass, a.attname), ', ') into v_txt
  from pg_constraint c
  join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
  where c.contype = 'f'
    and c.confrelid = 'public.funcionarios'::regclass
    and c.conrelid <> 'public.funcionarios'::regclass
    and not (c.conrelid = 'public.estoque_termos_busca'::regclass and a.attname = 'sugerido_por')
    and c.conrelid <> 'public.api_credenciais'::regclass
    and not exists (
      select 1 from pg_trigger t
      where t.tgrelid = c.conrelid
        and t.tgname = 'trg_bloquear_identidade_maquina'
        and a.attname::text = any(string_to_array(rtrim(encode(t.tgargs, 'escape'), '\000'), '\000'))
    );
  assert v_txt is null, 'B4 uncovered funcionarios FK columns: ' || v_txt;

  -- B5. Concrete operational writes rejected; the reserved suggestion path works.
  assert pg_temp.erro_de(format('insert into public.atendimentos (id_funcionario, fora_de_ordem) values (%L, false)', v_rene))
    = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL', 'B5 atendimento for René accepted';
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por)
  values ('TESTE-API-QA', public.estoque_termo_busca_canonico('termo ficticio'), public.estoque_termo_busca_canonico('termo ficticio'),
          'pendente', 'sugestao', v_rene);
  assert pg_temp.erro_de(format(
    'update public.estoque_termos_busca set status = ''aprovado'', moderado_por = %L, moderado_em = now() where produto = ''TESTE-API-QA''', v_rene))
    = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL', 'B5 René moderated a term';

  -- B6. Existing employee and Observador behaviour unchanged (fictional rows).
  select count(*) into v_obs_antes from public.list_observadores();
  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('QA Ficticio Vendedor API', 'QA Ficticio Vendedor API', '1234', 'Vendedor') returning id into v_vend;
  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('QA Ficticio Observador API', 'QA Ficticio Observador API', '5678', 'Observador') returning id into v_obs;

  assert exists (select 1 from public.list_active_employees() where funcionario_id = v_vend), 'B6 Vendedor missing from login selector';
  assert not exists (select 1 from public.list_active_employees() where funcionario_id = v_obs), 'B6 Observador in login selector';
  assert (select count(*) from public.list_observadores()) = v_obs_antes + 1, 'B6 Observador selector changed';

  -- B6b. Permission flags. René can hold none of them: not the columns that exist today, not a
  -- column added by a later migration (pode_corrigir_imagens_produto arrives with 20261201_002,
  -- which is absent in QA and present in Production), not on insert. Human employees are unaffected.
  assert pg_temp.erro_de(format('update public.funcionarios set pode_gerenciar_termos_busca = true where id = %L', v_rene))
    = 'ASSISTENTE_SEM_PERMISSAO: pode_gerenciar_termos_busca', 'B6b René got termos permission';
  assert pg_temp.erro_de(format('update public.funcionarios set pode_gerenciar_imagens_produto = true where id = %L', v_rene))
    = 'ASSISTENTE_SEM_PERMISSAO: pode_gerenciar_imagens_produto', 'B6b René got imagens permission';
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'funcionarios' and column_name = 'pode_corrigir_imagens_produto') then
    alter table public.funcionarios add column pode_corrigir_imagens_produto boolean not null default false;
  end if;
  assert pg_temp.erro_de(format('update public.funcionarios set pode_corrigir_imagens_produto = true where id = %L', v_rene))
    = 'ASSISTENTE_SEM_PERMISSAO: pode_corrigir_imagens_produto', 'B6b René got the correction permission';
  assert pg_temp.erro_de('insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_corrigir_imagens_produto) values (''QA Ficticio Assistente 2'', ''QA Ficticio Assistente 2'', ''NAOPIN'', ''Assistente'', true)')
    = 'ASSISTENTE_SEM_PERMISSAO: pode_corrigir_imagens_produto', 'B6b a new Assistente was created with a permission';
  assert (select not pode_gerenciar_termos_busca and not pode_gerenciar_imagens_produto and not pode_corrigir_imagens_produto
          from public.funcionarios where id = v_rene), 'B6b René flags changed';
  update public.funcionarios
     set pode_gerenciar_termos_busca = true, pode_gerenciar_imagens_produto = true, pode_corrigir_imagens_produto = true
   where id = v_vend;
  assert (select pode_gerenciar_termos_busca and pode_gerenciar_imagens_produto and pode_corrigir_imagens_produto
          from public.funcionarios where id = v_vend), 'B6b a human employee cannot hold permissions';
  -- Promotion of a human who still holds flags is refused by the permission guard (it fires first, trigger
  -- names sort alphabetically); the cargo must stay unchanged either way.
  assert pg_temp.erro_de(format('update public.funcionarios set cargo = ''Assistente'' where id = %L', v_vend))
    = 'ASSISTENTE_SEM_PERMISSAO: pode_corrigir_imagens_produto', 'B6b a human holding flags became Assistente';
  assert (select cargo from public.funcionarios where id = v_vend) = 'Vendedor', 'B6b cargo changed despite the refusal';
  -- Clear every flag so B6 below exercises the immutability trigger itself, not the permission guard.
  update public.funcionarios
     set pode_gerenciar_termos_busca = false, pode_gerenciar_imagens_produto = false, pode_corrigir_imagens_produto = false
   where id = v_vend;
  assert (select count(*) from public.funcionarios where cargo = 'Assistente'
            and (pode_gerenciar_termos_busca or pode_gerenciar_imagens_produto or pode_corrigir_imagens_produto)) = 0,
         'B6b an Assistente holds a permission';

  select session_token into v_sess from public.verify_pin(v_vend, '1234') where success;
  assert v_sess is not null, 'B6 Vendedor login failed';
  assert (select cargo from public.get_valid_employee_session_context(v_sess)) = 'Vendedor', 'B6 Vendedor session context';

  -- B7. Store-wide Escala (cross-joins every active funcionario): the
  -- fictional Vendedor appears, René and Observadores never do
  -- (20261130_201 / 20261130_101).
  assert exists (select 1 from public.get_escala_periodo(v_sess, current_date, current_date + 6) where id_funcionario = v_vend), 'B7 Vendedor missing from Escala';
  assert not exists (select 1 from public.get_escala_periodo(v_sess, current_date, current_date + 6) where id_funcionario = v_rene), 'B7 René listed on Escala';
  assert not exists (select 1 from public.get_escala_periodo(v_sess, current_date, current_date + 6) e
                     join public.funcionarios f on f.id = e.id_funcionario where f.cargo = 'Observador'), 'B7 Observador listed on Escala';
  assert pg_temp.erro_de(format('update public.funcionarios set cargo = ''Assistente'' where id = %L', v_vend)) = 'CARGO_ASSISTENTE_IMUTAVEL', 'B6 human became Assistente';

  select session_token into v_sess from public.verify_pin(v_obs, '5678') where success;
  assert v_sess is not null, 'B6 Observador login failed';
  assert pg_temp.erro_de(format('select public.iniciar_atendimento(%L)', v_sess)) = 'OBSERVADOR_SOMENTE_LEITURA', 'B6 Observador write guard changed';
  assert public.sugerir_termo_busca(v_sess, 'TESTE-API-QA', 'outro termo ficticio') is not null, 'B6 Observador suggestion path changed';

  -- ===========================================================================
  -- C. Provisioning guards
  -- ===========================================================================
  update public.api_config set ambiente = 'nao_configurado' where id = 1;
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_qa_0000aaaa'', %L, array[''status''], ''t'')',
    public.hash_session_token(c_tok1))) = 'AMBIENTE_NAO_CONFIGURADO', 'C1 provisioned in unconfigured env';

  update public.api_config set ambiente = 'qa' where id = 1;
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_prod_0000aaaa'', repeat(''a'',64), array[''status''], ''t'')')
    = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', 'C1 prod credential provisioned in QA';
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_qa_0000aaaa'', ''abc'', array[''status''], ''t'')')
    = 'HASH_INVALIDO', 'C1 bad hash accepted';
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_qa_0000aaaa'', repeat(''a'',64), array[''status''], ''t'', 91)')
    = 'VALIDADE_INVALIDA', 'C1 91-day validity accepted';
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_qa_0000aaaa'', repeat(''a'',64), array[]::text[], ''t'')')
    = 'ESCOPOS_OBRIGATORIOS', 'C1 empty scopes accepted';
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_qa_0000aaaa'', repeat(''a'',64), array[''admin.tudo''], ''t'')')
    like '%api_credencial_escopos_escopo_fkey%', 'C1 unknown scope accepted';

  v_cred1 := public.api_provisionar_credencial('rene_qa_0000aaaa', public.hash_session_token(c_tok1), array['status'], 'teste 1');

  -- Test-only scope/endpoint (rolled back) to exercise scope denial and the
  -- audit-parameter allowlist.
  insert into public.api_escopos (codigo, descricao) values ('teste_qa', 'teste');
  insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values ('teste_qa', 'teste_qa', array['q']);
  v_cred2 := public.api_provisionar_credencial('rene_qa_0000bbbb', public.hash_session_token(c_tok2), array['teste_qa'], 'teste 2');

  -- No plaintext stored anywhere.
  assert not exists (select 1 from public.api_credenciais c where c::text like '%' || repeat('A', 43) || '%'), 'C2 plaintext stored';
  assert (select token_hash = encode(extensions.digest(c_tok1, 'sha256'), 'hex') from public.api_credenciais where id = v_cred1), 'C2 hash mismatch';

  -- ===========================================================================
  -- D. Authentication outcomes
  -- ===========================================================================
  v_r := pg_temp.chamar(c_tok1);
  assert (v_r ->> 'ok')::boolean, 'D1 valid credential rejected: ' || v_r::text;
  assert (select array_agg(k order by k) from jsonb_object_keys(v_r) k) = array['dados','meta','ok'], 'D1 envelope keys';
  assert (select array_agg(k order by k) from jsonb_object_keys(v_r -> 'dados') k) = array['credencial','identidade','limites'], 'D1 dados keys';
  assert (select array_agg(k order by k) from jsonb_object_keys(v_r -> 'dados' -> 'identidade') k) = array['apelido','cargo'], 'D1 identidade keys';
  assert v_r #>> '{dados,identidade,apelido}' = 'René' and v_r #>> '{dados,identidade,cargo}' = 'Assistente', 'D1 identity payload';
  assert v_r #>> '{dados,credencial,identificador}' = 'rene_qa_0000aaaa', 'D1 identificador';
  assert v_r::text not like '%' || repeat('A', 43) || '%', 'D1 credential echoed';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred1 and resultado = 'ok') = 1, 'D1 ok not audited';

  select coalesce(sum(contagem), 0) into v_m from public.api_falhas_autenticacao;
  select count(*) into v_n from public.api_auditoria;

  assert pg_temp.chamar(null) ->> 'erro' = 'NAO_AUTENTICADO', 'D2 missing header accepted';
  assert pg_temp.chamar('') ->> 'erro' = 'NAO_AUTENTICADO', 'D2 empty header accepted';
  assert pg_temp.chamar('Bearer ' || c_tok1) ->> 'erro' = 'NAO_AUTENTICADO', 'D2 malformed accepted';
  assert pg_temp.chamar(repeat('x', 100000)) ->> 'erro' = 'NAO_AUTENTICADO', 'D2 oversized accepted';
  assert pg_temp.chamar(c_tok1 || ''' or 1=1 --') ->> 'erro' = 'NAO_AUTENTICADO', 'D2 injection-shaped accepted';
  for i in 1..25 loop
    assert pg_temp.chamar(c_desconhecido) ->> 'erro' = 'NAO_AUTENTICADO', 'D3 unknown accepted';
  end loop;

  -- Failures are aggregated counters and never audit rows.
  assert (select count(*) from public.api_auditoria) = v_n, 'D3 auth failures wrote audit rows';
  -- Scoped to this transaction's minute window: committed counters from
  -- earlier runs (e.g. the HTTP suite) may exist in other windows.
  assert (select contagem from public.api_falhas_autenticacao
          where motivo = 'credencial_desconhecida' and id_credencial is null and endpoint = 'status'
            and janela_inicio = date_trunc('minute', now())) = 25, 'D3 unknown not aggregated';
  assert (select count(*) from public.api_falhas_autenticacao
          where motivo = 'credencial_desconhecida' and janela_inicio = date_trunc('minute', now())) = 1, 'D3 one row per window';
  assert (select contagem from public.api_falhas_autenticacao
          where motivo = 'formato_invalido' and id_credencial is null
            and janela_inicio = date_trunc('minute', now())) = 5, 'D3 format failures';
  assert (select sum(contagem) from public.api_falhas_autenticacao) = v_m + 30, 'D3 failure total';
  assert not exists (select 1 from public.api_falhas_autenticacao f where f::text like '%' || repeat('E', 43) || '%'), 'D3 plaintext in failures';

  -- Environment mismatch.
  update public.api_config set ambiente = 'prod' where id = 1;
  assert pg_temp.chamar(c_tok1) ->> 'erro' = 'NAO_AUTENTICADO', 'D4 cross-environment accepted';
  update public.api_config set ambiente = 'qa' where id = 1;
  assert exists (select 1 from public.api_falhas_autenticacao where motivo = 'ambiente_incompativel' and id_credencial = v_cred1), 'D4 not recorded';

  -- Identity deactivation (kill switch) and reactivation.
  update public.funcionarios set is_active = false where id = v_rene;
  assert pg_temp.chamar(c_tok1) ->> 'erro' = 'NAO_AUTENTICADO', 'D5 inactive identity accepted';
  assert exists (select 1 from public.api_falhas_autenticacao where motivo = 'identidade_inativa' and id_credencial = v_cred1), 'D5 not recorded';
  update public.funcionarios set is_active = true where id = v_rene;
  assert (pg_temp.chamar(c_tok1) ->> 'ok')::boolean, 'D5 reactivation failed';

  -- Scope denial is audited.
  assert pg_temp.chamar(c_tok2) ->> 'erro' = 'ESCOPO_NEGADO', 'D6 out-of-scope accepted';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred2 and resultado = 'escopo_negado'), 'D6 scope denial not audited';

  -- Disabled endpoint.
  update public.api_endpoints set ativo = false where codigo = 'status';
  assert pg_temp.chamar(c_tok1) ->> 'erro' = 'ENDPOINT_INDISPONIVEL', 'D7 disabled endpoint served';
  update public.api_endpoints set ativo = true where codigo = 'status';

  -- Expiry.
  update public.api_credenciais set criado_em = now() - interval '2 days', expira_em = now() - interval '1 day' where id = v_cred2;
  assert pg_temp.chamar(c_tok2) ->> 'erro' = 'NAO_AUTENTICADO', 'D8 expired accepted';
  assert exists (select 1 from public.api_falhas_autenticacao where motivo = 'credencial_expirada' and id_credencial = v_cred2), 'D8 not recorded';

  -- Revocation (idempotent) and rotation (new credential works, old does not).
  v_cred3 := public.api_provisionar_credencial('rene_qa_0000cccc', public.hash_session_token(c_tok3), array['status'], 'rotacao');
  assert public.api_revogar_credencial('rene_qa_0000aaaa', 'teste de rotação'), 'D9 revoke failed';
  assert not public.api_revogar_credencial('rene_qa_0000aaaa', 'de novo'), 'D9 revoke not idempotent';
  assert pg_temp.erro_de('select public.api_revogar_credencial(''rene_qa_0000cccc'', '' '')') = 'MOTIVO_OBRIGATORIO', 'D9 blank reason';
  assert pg_temp.chamar(c_tok1) ->> 'erro' = 'NAO_AUTENTICADO', 'D9 revoked accepted';
  assert exists (select 1 from public.api_falhas_autenticacao where motivo = 'credencial_revogada' and id_credencial = v_cred1), 'D9 not recorded';
  assert (pg_temp.chamar(c_tok3) ->> 'ok')::boolean, 'D9 rotated credential rejected';

  -- ===========================================================================
  -- E. Rate limiting (within one transaction now() is fixed, so all calls
  --    share one minute window and one Manaus-day window).
  -- ===========================================================================
  assert public.api_definir_limites('rene_qa_0000cccc', 3, 100), 'E0 set limits';
  delete from public.api_uso_janelas where id_credencial = v_cred3;
  for i in 1..3 loop
    assert (pg_temp.chamar(c_tok3) ->> 'ok')::boolean, format('E1 call %s denied', i);
  end loop;
  for i in 1..4 loop
    assert pg_temp.chamar(c_tok3) ->> 'erro' = 'LIMITE_EXCEDIDO', 'E1 minute limit not enforced';
  end loop;
  assert (select solicitacoes = 3 and negadas = 4 from public.api_uso_janelas where id_credencial = v_cred3 and tipo = 'minuto'), 'E1 minute counters';
  assert (select solicitacoes from public.api_uso_janelas where id_credencial = v_cred3 and tipo = 'dia') = 3, 'E1 day slot not refunded';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred3 and resultado = 'limite_excedido') = 1, 'E1 denial audit not bounded';

  v_cred4 := public.api_provisionar_credencial('rene_qa_0000dddd', public.hash_session_token(c_tok4), array['status'], 'dia');
  assert public.api_definir_limites('rene_qa_0000dddd', 100, 2), 'E2 set limits';
  assert (pg_temp.chamar(c_tok4) ->> 'ok')::boolean and (pg_temp.chamar(c_tok4) ->> 'ok')::boolean, 'E2 under day limit denied';
  assert pg_temp.chamar(c_tok4) ->> 'erro' = 'LIMITE_EXCEDIDO', 'E2 day limit not enforced';
  assert pg_temp.chamar(c_tok4) ->> 'erro' = 'LIMITE_EXCEDIDO', 'E2 day limit not enforced (2)';
  assert (select solicitacoes from public.api_uso_janelas where id_credencial = v_cred4 and tipo = 'dia') = 2, 'E2 day counter';
  assert (select solicitacoes = 2 and negadas = 2 from public.api_uso_janelas where id_credencial = v_cred4 and tipo = 'minuto'), 'E2 minute counters';

  -- ===========================================================================
  -- F. Audit metadata allowlist
  -- ===========================================================================
  perform public.api_registrar_auditoria(v_cred3, 'status', 'ok', 0, '{"q":"x","segredo":"y"}');
  assert (select parametros from public.api_auditoria where id_credencial = v_cred3 and linhas = 0) = '{}'::jsonb, 'F1 non-allowlisted param stored';
  perform public.api_registrar_auditoria(v_cred3, 'teste_qa', 'ok', 7,
    jsonb_build_object('q', repeat('ç', 300), 'z', 1, 'o', jsonb_build_object('a', 1)));
  assert (select parametros = jsonb_build_object('q', repeat('ç', 100)) from public.api_auditoria where id_credencial = v_cred3 and endpoint = 'teste_qa' and linhas = 7), 'F2 allowlist/truncation';
  perform public.api_registrar_auditoria(v_cred3, 'teste_qa', 'ok', 8, '"texto solto"');
  assert (select parametros = '{}'::jsonb from public.api_auditoria where id_credencial = v_cred3 and endpoint = 'teste_qa' and linhas = 8), 'F3 non-object params stored';

  -- ===========================================================================
  -- G. Retention (opportunistic, once per day)
  -- ===========================================================================
  insert into public.api_auditoria (ocorrido_em, id_credencial, endpoint, resultado) values (now() - interval '200 days', v_cred3, 'status', 'ok');
  insert into public.api_falhas_autenticacao (janela_inicio, motivo, endpoint, contagem) values (now() - interval '40 days', 'formato_invalido', 'status', 9);
  insert into public.api_uso_janelas (id_credencial, tipo, janela_inicio, solicitacoes) values (v_cred3, 'minuto', now() - interval '3 days', 1);
  update public.api_config set ultima_limpeza_em = now() - interval '25 hours' where id = 1;
  perform pg_temp.chamar(null);
  assert not exists (select 1 from public.api_auditoria where ocorrido_em < now() - interval '180 days'), 'G1 old audit kept';
  assert not exists (select 1 from public.api_falhas_autenticacao where janela_inicio < now() - interval '30 days'), 'G1 old failures kept';
  assert not exists (select 1 from public.api_uso_janelas where janela_inicio < now() - interval '2 days'), 'G1 old windows kept';
  assert (select ultima_limpeza_em = now() from public.api_config where id = 1), 'G1 cleanup timestamp';
  insert into public.api_auditoria (ocorrido_em, id_credencial, endpoint, resultado) values (now() - interval '200 days', v_cred3, 'status', 'ok');
  perform pg_temp.chamar(null);
  assert exists (select 1 from public.api_auditoria where ocorrido_em < now() - interval '180 days'), 'G2 cleanup ran twice in a day';

  raise notice 'api_maquina_foundation: ALL CHECKS PASSED';
end;
$$;

rollback;
