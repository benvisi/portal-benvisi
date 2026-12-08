-- GENERATED FILE — do not edit. Rebuild: python -I scripts/rene-api/qa/build_qa_runner.py
-- René API consolidated QA runner: 17 steps, ONE SQL Editor execution, QA project only.
--
-- Each step is its own transaction (begin ... rollback). PostgreSQL stops the
-- whole script at the first error, so later steps never run after a failure,
-- and nothing is ever committed. Every assertion message carries its step
-- tag, e.g. '[QA-S03 api_termos_busca] B3 ...'.
--
-- Expected result: ONE row, resultado = PASS, etapas = 17.
-- Any ERROR: stop, record the [QA-Snn ...] tag and assertion id.
--
-- Steps:
--   S01  Slice 0 suite                              supabase/tests/api_maquina_foundation.sql  (sha256 603a303ba0b2518d, 114 asserts)
--   S02  Slice 1 suite                              supabase/tests/api_catalogo.sql  (sha256 7a8e3c32ffe7a129, 92 asserts)
--   S03  Slice 2 suite                              supabase/tests/api_termos_busca.sql  (sha256 a8bfccf25e2843e5, 60 asserts)
--   S04  Slice 3 suite                              supabase/tests/api_vendas_desempenho.sql  (sha256 74d50d86d8c9c69d, 52 asserts)
--   S05  Slice 4 suite                              supabase/tests/api_checklist.sql  (sha256 a3aeb3ab8194930e, 27 asserts)
--   S06  Slice 5 suite                              supabase/tests/api_operacoes.sql  (sha256 6da52b5a5ca25f03, 55 asserts)
--   S07  Slice 6 suite                              supabase/tests/api_embalagens_treinamentos.sql  (sha256 6669b23d63bf4cd3, 25 asserts)
--   S08  Consolidated regression (all endpoints)    supabase/tests/api_regressao_consolidada.sql  (sha256 1482275ce09fc27c, 34 asserts)
--   S09  Slice 6 rollback rehearsal                 scripts/rene-api/qa/slice6_rollback_rehearsal.sql  (sha256 22bb5d88d1a5f0a0, 3 asserts)
--   S10  Slice 5 rollback rehearsal                 scripts/rene-api/qa/slice5_rollback_rehearsal.sql  (sha256 e2cd4838d773f0ef, 6 asserts)
--   S11  Slice 4 rollback rehearsal                 scripts/rene-api/qa/slice4_rollback_rehearsal.sql  (sha256 c1c2e3b4dc5ca50a, 4 asserts)
--   S12  Slice 3 rollback rehearsal                 scripts/rene-api/qa/slice3_rollback_rehearsal.sql  (sha256 b40ee9cd27cfb6ba, 6 asserts)
--   S13  Slice 2 rollback rehearsal                 scripts/rene-api/qa/slice2_rollback_rehearsal.sql  (sha256 b8d5d985610ec3ac, 6 asserts)
--   S14  Slice 1 rollback rehearsal                 scripts/rene-api/qa/slice1_rollback_rehearsal.sql  (sha256 79ce353a4dea5257, 8 asserts)
--   S15  Full-chain rollback rehearsal (20261207_101 reconciliation first, then 6 -> 0) scripts/rene-api/qa/full_chain_rollback_rehearsal.sql  (sha256 513379606eeef831, 13 asserts)
--   S16  Production provisioning guards (simulated prod, rolled back) supabase/tests/api_producao_provisionamento.sql  (sha256 8b085e79eb525343, 33 asserts)
--   S17  Inventory reconciliation endpoints (rene_estoque_total / rene_estoque_excecoes) supabase/tests/api_estoque_reconciliacao.sql  (sha256 926f09906142023a, 115 asserts)

-- =============================================================================
-- S01 — Slice 0 suite
-- Source: supabase/tests/api_maquina_foundation.sql (sha256 603a303ba0b2518d)
-- =============================================================================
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
  assert has_function_privilege('anon', 'public.rene_status()', 'execute'), '[QA-S01 api_maquina_foundation] A1 anon cannot execute rene_status';
  assert not has_function_privilege('authenticated', 'public.rene_status()', 'execute'), '[QA-S01 api_maquina_foundation] A1 authenticated can execute rene_status';
  assert not has_function_privilege('service_role', 'public.rene_status()', 'execute'), '[QA-S01 api_maquina_foundation] A1 service_role can execute rene_status';

  -- rene_* are the API entry points (anon only); api_* are internal (no one).
  for r in
    select p.oid, p.oid::regprocedure::text as nome, p.proname like 'rene\_%' as entrada
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and (p.proname like 'api\_%' or p.proname like 'rene\_%')
  loop
    assert has_function_privilege('anon', r.oid, 'execute') = r.entrada, '[QA-S01 api_maquina_foundation] ' || (format('A2 anon execute mismatch on %s', r.nome));
    assert not has_function_privilege('authenticated', r.oid, 'execute'), '[QA-S01 api_maquina_foundation] ' || (format('A2 authenticated can execute %s', r.nome));
    assert not has_function_privilege('service_role', r.oid, 'execute'), '[QA-S01 api_maquina_foundation] ' || (format('A2 service_role can execute %s', r.nome));
    assert exists (
      select 1 from pg_proc p2
      where p2.oid = r.oid and array_to_string(p2.proconfig, ',') like 'search_path=public, pg_temp%'
    ), '[QA-S01 api_maquina_foundation] ' || (format('A3 %s has no pinned search_path', r.nome));
  end loop;

  -- Only the rene_* entry points and the trigger function run as definer.
  select string_agg(p.proname, ',' order by p.proname) into v_txt
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and (p.proname like 'api\_%' or p.proname like 'rene\_%')
    and p.prosecdef is distinct from (p.proname like 'rene\_%' or p.proname = 'api_bloquear_identidade_maquina');
  assert v_txt is null, '[QA-S01 api_maquina_foundation] A4 unexpected SECURITY DEFINER setting on: ' || v_txt;
  assert exists (select 1 from pg_proc where proname = 'rene_status' and prosecdef), '[QA-S01 api_maquina_foundation] A4 rene_status not definer';

  for r in
    select c.oid, c.relname, c.relrowsecurity
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r' and c.relname like 'api\_%'
  loop
    assert r.relrowsecurity, '[QA-S01 api_maquina_foundation] ' || (format('A5 RLS disabled on %s', r.relname));
    assert not exists (select 1 from pg_policy where polrelid = r.oid), '[QA-S01 api_maquina_foundation] ' || (format('A5 policy on %s', r.relname));
    assert not has_table_privilege('anon', r.oid, 'select,insert,update,delete,truncate,references,trigger'), '[QA-S01 api_maquina_foundation] ' || (format('A6 anon privilege on %s', r.relname));
    assert not has_table_privilege('authenticated', r.oid, 'select,insert,update,delete,truncate,references,trigger'), '[QA-S01 api_maquina_foundation] ' || (format('A6 authenticated privilege on %s', r.relname));
    assert not has_table_privilege('service_role', r.oid, 'select,insert,update,delete,truncate,references,trigger'), '[QA-S01 api_maquina_foundation] ' || (format('A6 service_role privilege on %s', r.relname));
  end loop;

  -- ===========================================================================
  -- B. Machine identity
  -- ===========================================================================
  select id into v_rene from public.funcionarios where cargo = 'Assistente' and apelido = 'René';
  assert v_rene is not null, '[QA-S01 api_maquina_foundation] B1 René identity missing';
  assert (select count(*) from public.funcionarios where cargo = 'Assistente') = 1, '[QA-S01 api_maquina_foundation] B1 more than one Assistente';
  assert (select token_pin !~ '^[0-9]{4}$' and escala_nome_planilha is null and codigo_vendedor_linx is null
          from public.funcionarios where id = v_rene), '[QA-S01 api_maquina_foundation] B1 René has human attributes';

  assert not exists (select 1 from public.list_active_employees() where funcionario_id = v_rene), '[QA-S01 api_maquina_foundation] B2 René in login selector';
  assert not exists (select 1 from public.list_observadores() where funcionario_id = v_rene), '[QA-S01 api_maquina_foundation] B2 René in Observador selector';
  assert not exists (select 1 from public.list_active_employees() l join public.funcionarios f on f.id = l.funcionario_id
                     where f.cargo = 'Observador'), '[QA-S01 api_maquina_foundation] B2 Observador leaked into login selector';

  -- Employee authentication rejected at every layer.
  assert (select not success and error_code = 'INVALID_CREDENTIALS' from public.verify_pin(v_rene, '0000')), '[QA-S01 api_maquina_foundation] B3 verify_pin accepted René';
  assert pg_temp.erro_de(format('select public.issue_employee_session(%L)', v_rene)) = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL', '[QA-S01 api_maquina_foundation] B3 session issued to René';
  assert pg_temp.erro_de(format(
    'insert into public.sessoes_funcionario (id_funcionario, token_hash, expira_em) values (%L, repeat(''0'',64), now() + interval ''1 hour'')', v_rene))
    = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL', '[QA-S01 api_maquina_foundation] B3 direct session insert accepted';

  -- Cargo is immutable in both directions; human attributes rejected.
  assert pg_temp.erro_de(format('update public.funcionarios set cargo = ''Gerente'' where id = %L', v_rene)) = 'CARGO_ASSISTENTE_IMUTAVEL', '[QA-S01 api_maquina_foundation] B4a René promoted';
  assert pg_temp.erro_de(format('update public.funcionarios set escala_nome_planilha = ''X'' where id = %L', v_rene)) like '%funcionarios_assistente_sem_atributos_humanos%', '[QA-S01 api_maquina_foundation] B4a René got escala name';
  assert pg_temp.erro_de(format('update public.funcionarios set token_pin = ''1234'' where id = %L', v_rene)) like '%funcionarios_assistente_sem_atributos_humanos%', '[QA-S01 api_maquina_foundation] B4a René got a PIN';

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
  assert v_txt is null, '[QA-S01 api_maquina_foundation] B4 uncovered funcionarios FK columns: ' || v_txt;

  -- B5. Concrete operational writes rejected; the reserved suggestion path works.
  assert pg_temp.erro_de(format('insert into public.atendimentos (id_funcionario, fora_de_ordem) values (%L, false)', v_rene))
    = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL', '[QA-S01 api_maquina_foundation] B5 atendimento for René accepted';
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por)
  values ('TESTE-API-QA', public.estoque_termo_busca_canonico('termo ficticio'), public.estoque_termo_busca_canonico('termo ficticio'),
          'pendente', 'sugestao', v_rene);
  assert pg_temp.erro_de(format(
    'update public.estoque_termos_busca set status = ''aprovado'', moderado_por = %L, moderado_em = now() where produto = ''TESTE-API-QA''', v_rene))
    = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL', '[QA-S01 api_maquina_foundation] B5 René moderated a term';

  -- B6. Existing employee and Observador behaviour unchanged (fictional rows).
  select count(*) into v_obs_antes from public.list_observadores();
  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('QA Ficticio Vendedor API', 'QA Ficticio Vendedor API', '1234', 'Vendedor') returning id into v_vend;
  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('QA Ficticio Observador API', 'QA Ficticio Observador API', '5678', 'Observador') returning id into v_obs;

  assert exists (select 1 from public.list_active_employees() where funcionario_id = v_vend), '[QA-S01 api_maquina_foundation] B6 Vendedor missing from login selector';
  assert not exists (select 1 from public.list_active_employees() where funcionario_id = v_obs), '[QA-S01 api_maquina_foundation] B6 Observador in login selector';
  assert (select count(*) from public.list_observadores()) = v_obs_antes + 1, '[QA-S01 api_maquina_foundation] B6 Observador selector changed';

  -- B6b. Permission flags. René can hold none of them: not the columns that exist today, not a
  -- column added by a later migration (pode_corrigir_imagens_produto arrives with 20261201_002,
  -- which is absent in QA and present in Production), not on insert. Human employees are unaffected.
  assert pg_temp.erro_de(format('update public.funcionarios set pode_gerenciar_termos_busca = true where id = %L', v_rene))
    = 'ASSISTENTE_SEM_PERMISSAO: pode_gerenciar_termos_busca', '[QA-S01 api_maquina_foundation] B6b René got termos permission';
  assert pg_temp.erro_de(format('update public.funcionarios set pode_gerenciar_imagens_produto = true where id = %L', v_rene))
    = 'ASSISTENTE_SEM_PERMISSAO: pode_gerenciar_imagens_produto', '[QA-S01 api_maquina_foundation] B6b René got imagens permission';
  if not exists (select 1 from information_schema.columns
                 where table_schema = 'public' and table_name = 'funcionarios' and column_name = 'pode_corrigir_imagens_produto') then
    alter table public.funcionarios add column pode_corrigir_imagens_produto boolean not null default false;
  end if;
  assert pg_temp.erro_de(format('update public.funcionarios set pode_corrigir_imagens_produto = true where id = %L', v_rene))
    = 'ASSISTENTE_SEM_PERMISSAO: pode_corrigir_imagens_produto', '[QA-S01 api_maquina_foundation] B6b René got the correction permission';
  assert pg_temp.erro_de('insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_corrigir_imagens_produto) values (''QA Ficticio Assistente 2'', ''QA Ficticio Assistente 2'', ''NAOPIN'', ''Assistente'', true)')
    = 'ASSISTENTE_SEM_PERMISSAO: pode_corrigir_imagens_produto', '[QA-S01 api_maquina_foundation] B6b a new Assistente was created with a permission';
  assert (select not pode_gerenciar_termos_busca and not pode_gerenciar_imagens_produto and not pode_corrigir_imagens_produto
          from public.funcionarios where id = v_rene), '[QA-S01 api_maquina_foundation] B6b René flags changed';
  update public.funcionarios
     set pode_gerenciar_termos_busca = true, pode_gerenciar_imagens_produto = true, pode_corrigir_imagens_produto = true
   where id = v_vend;
  assert (select pode_gerenciar_termos_busca and pode_gerenciar_imagens_produto and pode_corrigir_imagens_produto
          from public.funcionarios where id = v_vend), '[QA-S01 api_maquina_foundation] B6b a human employee cannot hold permissions';
  -- Promotion of a human who still holds flags is refused by the permission guard (it fires first, trigger
  -- names sort alphabetically); the cargo must stay unchanged either way.
  assert pg_temp.erro_de(format('update public.funcionarios set cargo = ''Assistente'' where id = %L', v_vend))
    = 'ASSISTENTE_SEM_PERMISSAO: pode_corrigir_imagens_produto', '[QA-S01 api_maquina_foundation] B6b a human holding flags became Assistente';
  assert (select cargo from public.funcionarios where id = v_vend) = 'Vendedor', '[QA-S01 api_maquina_foundation] B6b cargo changed despite the refusal';
  -- Clear every flag so B6 below exercises the immutability trigger itself, not the permission guard.
  update public.funcionarios
     set pode_gerenciar_termos_busca = false, pode_gerenciar_imagens_produto = false, pode_corrigir_imagens_produto = false
   where id = v_vend;
  assert (select count(*) from public.funcionarios where cargo = 'Assistente'
            and (pode_gerenciar_termos_busca or pode_gerenciar_imagens_produto or pode_corrigir_imagens_produto)) = 0,
         '[QA-S01 api_maquina_foundation] B6b an Assistente holds a permission';

  select session_token into v_sess from public.verify_pin(v_vend, '1234') where success;
  assert v_sess is not null, '[QA-S01 api_maquina_foundation] B6 Vendedor login failed';
  assert (select cargo from public.get_valid_employee_session_context(v_sess)) = 'Vendedor', '[QA-S01 api_maquina_foundation] B6 Vendedor session context';

  -- B7. Store-wide Escala (cross-joins every active funcionario): the
  -- fictional Vendedor appears, René and Observadores never do
  -- (20261130_201 / 20261130_101).
  assert exists (select 1 from public.get_escala_periodo(v_sess, current_date, current_date + 6) where id_funcionario = v_vend), '[QA-S01 api_maquina_foundation] B7 Vendedor missing from Escala';
  assert not exists (select 1 from public.get_escala_periodo(v_sess, current_date, current_date + 6) where id_funcionario = v_rene), '[QA-S01 api_maquina_foundation] B7 René listed on Escala';
  assert not exists (select 1 from public.get_escala_periodo(v_sess, current_date, current_date + 6) e
                     join public.funcionarios f on f.id = e.id_funcionario where f.cargo = 'Observador'), '[QA-S01 api_maquina_foundation] B7 Observador listed on Escala';
  assert pg_temp.erro_de(format('update public.funcionarios set cargo = ''Assistente'' where id = %L', v_vend)) = 'CARGO_ASSISTENTE_IMUTAVEL', '[QA-S01 api_maquina_foundation] B6 human became Assistente';

  select session_token into v_sess from public.verify_pin(v_obs, '5678') where success;
  assert v_sess is not null, '[QA-S01 api_maquina_foundation] B6 Observador login failed';
  assert pg_temp.erro_de(format('select public.iniciar_atendimento(%L)', v_sess)) = 'OBSERVADOR_SOMENTE_LEITURA', '[QA-S01 api_maquina_foundation] B6 Observador write guard changed';
  assert public.sugerir_termo_busca(v_sess, 'TESTE-API-QA', 'outro termo ficticio') is not null, '[QA-S01 api_maquina_foundation] B6 Observador suggestion path changed';

  -- ===========================================================================
  -- C. Provisioning guards
  -- ===========================================================================
  update public.api_config set ambiente = 'nao_configurado' where id = 1;
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_qa_0000aaaa'', %L, array[''status''], ''t'')',
    public.hash_session_token(c_tok1))) = 'AMBIENTE_NAO_CONFIGURADO', '[QA-S01 api_maquina_foundation] C1 provisioned in unconfigured env';

  update public.api_config set ambiente = 'qa' where id = 1;
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_prod_0000aaaa'', repeat(''a'',64), array[''status''], ''t'')')
    = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', '[QA-S01 api_maquina_foundation] C1 prod credential provisioned in QA';
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_qa_0000aaaa'', ''abc'', array[''status''], ''t'')')
    = 'HASH_INVALIDO', '[QA-S01 api_maquina_foundation] C1 bad hash accepted';
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_qa_0000aaaa'', repeat(''a'',64), array[''status''], ''t'', 91)')
    = 'VALIDADE_INVALIDA', '[QA-S01 api_maquina_foundation] C1 91-day validity accepted';
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_qa_0000aaaa'', repeat(''a'',64), array[]::text[], ''t'')')
    = 'ESCOPOS_OBRIGATORIOS', '[QA-S01 api_maquina_foundation] C1 empty scopes accepted';
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_qa_0000aaaa'', repeat(''a'',64), array[''admin.tudo''], ''t'')')
    like '%api_credencial_escopos_escopo_fkey%', '[QA-S01 api_maquina_foundation] C1 unknown scope accepted';

  v_cred1 := public.api_provisionar_credencial('rene_qa_0000aaaa', public.hash_session_token(c_tok1), array['status'], 'teste 1');

  -- Test-only scope/endpoint (rolled back) to exercise scope denial and the
  -- audit-parameter allowlist.
  insert into public.api_escopos (codigo, descricao) values ('teste_qa', 'teste');
  insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values ('teste_qa', 'teste_qa', array['q']);
  v_cred2 := public.api_provisionar_credencial('rene_qa_0000bbbb', public.hash_session_token(c_tok2), array['teste_qa'], 'teste 2');

  -- No plaintext stored anywhere.
  assert not exists (select 1 from public.api_credenciais c where c::text like '%' || repeat('A', 43) || '%'), '[QA-S01 api_maquina_foundation] C2 plaintext stored';
  assert (select token_hash = encode(extensions.digest(c_tok1, 'sha256'), 'hex') from public.api_credenciais where id = v_cred1), '[QA-S01 api_maquina_foundation] C2 hash mismatch';

  -- ===========================================================================
  -- D. Authentication outcomes
  -- ===========================================================================
  v_r := pg_temp.chamar(c_tok1);
  assert (v_r ->> 'ok')::boolean, '[QA-S01 api_maquina_foundation] D1 valid credential rejected: ' || v_r::text;
  assert (select array_agg(k order by k) from jsonb_object_keys(v_r) k) = array['dados','meta','ok'], '[QA-S01 api_maquina_foundation] D1 envelope keys';
  assert (select array_agg(k order by k) from jsonb_object_keys(v_r -> 'dados') k) = array['credencial','identidade','limites'], '[QA-S01 api_maquina_foundation] D1 dados keys';
  assert (select array_agg(k order by k) from jsonb_object_keys(v_r -> 'dados' -> 'identidade') k) = array['apelido','cargo'], '[QA-S01 api_maquina_foundation] D1 identidade keys';
  assert v_r #>> '{dados,identidade,apelido}' = 'René' and v_r #>> '{dados,identidade,cargo}' = 'Assistente', '[QA-S01 api_maquina_foundation] D1 identity payload';
  assert v_r #>> '{dados,credencial,identificador}' = 'rene_qa_0000aaaa', '[QA-S01 api_maquina_foundation] D1 identificador';
  assert v_r::text not like '%' || repeat('A', 43) || '%', '[QA-S01 api_maquina_foundation] D1 credential echoed';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred1 and resultado = 'ok') = 1, '[QA-S01 api_maquina_foundation] D1 ok not audited';

  select coalesce(sum(contagem), 0) into v_m from public.api_falhas_autenticacao;
  select count(*) into v_n from public.api_auditoria;

  assert pg_temp.chamar(null) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S01 api_maquina_foundation] D2 missing header accepted';
  assert pg_temp.chamar('') ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S01 api_maquina_foundation] D2 empty header accepted';
  assert pg_temp.chamar('Bearer ' || c_tok1) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S01 api_maquina_foundation] D2 malformed accepted';
  assert pg_temp.chamar(repeat('x', 100000)) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S01 api_maquina_foundation] D2 oversized accepted';
  assert pg_temp.chamar(c_tok1 || ''' or 1=1 --') ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S01 api_maquina_foundation] D2 injection-shaped accepted';
  for i in 1..25 loop
    assert pg_temp.chamar(c_desconhecido) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S01 api_maquina_foundation] D3 unknown accepted';
  end loop;

  -- Failures are aggregated counters and never audit rows.
  assert (select count(*) from public.api_auditoria) = v_n, '[QA-S01 api_maquina_foundation] D3 auth failures wrote audit rows';
  -- Scoped to this transaction's minute window: committed counters from
  -- earlier runs (e.g. the HTTP suite) may exist in other windows.
  assert (select contagem from public.api_falhas_autenticacao
          where motivo = 'credencial_desconhecida' and id_credencial is null and endpoint = 'status'
            and janela_inicio = date_trunc('minute', now())) = 25, '[QA-S01 api_maquina_foundation] D3 unknown not aggregated';
  assert (select count(*) from public.api_falhas_autenticacao
          where motivo = 'credencial_desconhecida' and janela_inicio = date_trunc('minute', now())) = 1, '[QA-S01 api_maquina_foundation] D3 one row per window';
  assert (select contagem from public.api_falhas_autenticacao
          where motivo = 'formato_invalido' and id_credencial is null
            and janela_inicio = date_trunc('minute', now())) = 5, '[QA-S01 api_maquina_foundation] D3 format failures';
  assert (select sum(contagem) from public.api_falhas_autenticacao) = v_m + 30, '[QA-S01 api_maquina_foundation] D3 failure total';
  assert not exists (select 1 from public.api_falhas_autenticacao f where f::text like '%' || repeat('E', 43) || '%'), '[QA-S01 api_maquina_foundation] D3 plaintext in failures';

  -- Environment mismatch.
  update public.api_config set ambiente = 'prod' where id = 1;
  assert pg_temp.chamar(c_tok1) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S01 api_maquina_foundation] D4 cross-environment accepted';
  update public.api_config set ambiente = 'qa' where id = 1;
  assert exists (select 1 from public.api_falhas_autenticacao where motivo = 'ambiente_incompativel' and id_credencial = v_cred1), '[QA-S01 api_maquina_foundation] D4 not recorded';

  -- Identity deactivation (kill switch) and reactivation.
  update public.funcionarios set is_active = false where id = v_rene;
  assert pg_temp.chamar(c_tok1) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S01 api_maquina_foundation] D5 inactive identity accepted';
  assert exists (select 1 from public.api_falhas_autenticacao where motivo = 'identidade_inativa' and id_credencial = v_cred1), '[QA-S01 api_maquina_foundation] D5 not recorded';
  update public.funcionarios set is_active = true where id = v_rene;
  assert (pg_temp.chamar(c_tok1) ->> 'ok')::boolean, '[QA-S01 api_maquina_foundation] D5 reactivation failed';

  -- Scope denial is audited.
  assert pg_temp.chamar(c_tok2) ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S01 api_maquina_foundation] D6 out-of-scope accepted';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred2 and resultado = 'escopo_negado'), '[QA-S01 api_maquina_foundation] D6 scope denial not audited';

  -- Disabled endpoint.
  update public.api_endpoints set ativo = false where codigo = 'status';
  assert pg_temp.chamar(c_tok1) ->> 'erro' = 'ENDPOINT_INDISPONIVEL', '[QA-S01 api_maquina_foundation] D7 disabled endpoint served';
  update public.api_endpoints set ativo = true where codigo = 'status';

  -- Expiry.
  update public.api_credenciais set criado_em = now() - interval '2 days', expira_em = now() - interval '1 day' where id = v_cred2;
  assert pg_temp.chamar(c_tok2) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S01 api_maquina_foundation] D8 expired accepted';
  assert exists (select 1 from public.api_falhas_autenticacao where motivo = 'credencial_expirada' and id_credencial = v_cred2), '[QA-S01 api_maquina_foundation] D8 not recorded';

  -- Revocation (idempotent) and rotation (new credential works, old does not).
  v_cred3 := public.api_provisionar_credencial('rene_qa_0000cccc', public.hash_session_token(c_tok3), array['status'], 'rotacao');
  assert public.api_revogar_credencial('rene_qa_0000aaaa', 'teste de rotação'), '[QA-S01 api_maquina_foundation] D9 revoke failed';
  assert not public.api_revogar_credencial('rene_qa_0000aaaa', 'de novo'), '[QA-S01 api_maquina_foundation] D9 revoke not idempotent';
  assert pg_temp.erro_de('select public.api_revogar_credencial(''rene_qa_0000cccc'', '' '')') = 'MOTIVO_OBRIGATORIO', '[QA-S01 api_maquina_foundation] D9 blank reason';
  assert pg_temp.chamar(c_tok1) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S01 api_maquina_foundation] D9 revoked accepted';
  assert exists (select 1 from public.api_falhas_autenticacao where motivo = 'credencial_revogada' and id_credencial = v_cred1), '[QA-S01 api_maquina_foundation] D9 not recorded';
  assert (pg_temp.chamar(c_tok3) ->> 'ok')::boolean, '[QA-S01 api_maquina_foundation] D9 rotated credential rejected';

  -- ===========================================================================
  -- E. Rate limiting (within one transaction now() is fixed, so all calls
  --    share one minute window and one Manaus-day window).
  -- ===========================================================================
  assert public.api_definir_limites('rene_qa_0000cccc', 3, 100), '[QA-S01 api_maquina_foundation] E0 set limits';
  delete from public.api_uso_janelas where id_credencial = v_cred3;
  for i in 1..3 loop
    assert (pg_temp.chamar(c_tok3) ->> 'ok')::boolean, '[QA-S01 api_maquina_foundation] ' || (format('E1 call %s denied', i));
  end loop;
  for i in 1..4 loop
    assert pg_temp.chamar(c_tok3) ->> 'erro' = 'LIMITE_EXCEDIDO', '[QA-S01 api_maquina_foundation] E1 minute limit not enforced';
  end loop;
  assert (select solicitacoes = 3 and negadas = 4 from public.api_uso_janelas where id_credencial = v_cred3 and tipo = 'minuto'), '[QA-S01 api_maquina_foundation] E1 minute counters';
  assert (select solicitacoes from public.api_uso_janelas where id_credencial = v_cred3 and tipo = 'dia') = 3, '[QA-S01 api_maquina_foundation] E1 day slot not refunded';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred3 and resultado = 'limite_excedido') = 1, '[QA-S01 api_maquina_foundation] E1 denial audit not bounded';

  v_cred4 := public.api_provisionar_credencial('rene_qa_0000dddd', public.hash_session_token(c_tok4), array['status'], 'dia');
  assert public.api_definir_limites('rene_qa_0000dddd', 100, 2), '[QA-S01 api_maquina_foundation] E2 set limits';
  assert (pg_temp.chamar(c_tok4) ->> 'ok')::boolean and (pg_temp.chamar(c_tok4) ->> 'ok')::boolean, '[QA-S01 api_maquina_foundation] E2 under day limit denied';
  assert pg_temp.chamar(c_tok4) ->> 'erro' = 'LIMITE_EXCEDIDO', '[QA-S01 api_maquina_foundation] E2 day limit not enforced';
  assert pg_temp.chamar(c_tok4) ->> 'erro' = 'LIMITE_EXCEDIDO', '[QA-S01 api_maquina_foundation] E2 day limit not enforced (2)';
  assert (select solicitacoes from public.api_uso_janelas where id_credencial = v_cred4 and tipo = 'dia') = 2, '[QA-S01 api_maquina_foundation] E2 day counter';
  assert (select solicitacoes = 2 and negadas = 2 from public.api_uso_janelas where id_credencial = v_cred4 and tipo = 'minuto'), '[QA-S01 api_maquina_foundation] E2 minute counters';

  -- ===========================================================================
  -- F. Audit metadata allowlist
  -- ===========================================================================
  perform public.api_registrar_auditoria(v_cred3, 'status', 'ok', 0, '{"q":"x","segredo":"y"}');
  assert (select parametros from public.api_auditoria where id_credencial = v_cred3 and linhas = 0) = '{}'::jsonb, '[QA-S01 api_maquina_foundation] F1 non-allowlisted param stored';
  perform public.api_registrar_auditoria(v_cred3, 'teste_qa', 'ok', 7,
    jsonb_build_object('q', repeat('ç', 300), 'z', 1, 'o', jsonb_build_object('a', 1)));
  assert (select parametros = jsonb_build_object('q', repeat('ç', 100)) from public.api_auditoria where id_credencial = v_cred3 and endpoint = 'teste_qa' and linhas = 7), '[QA-S01 api_maquina_foundation] F2 allowlist/truncation';
  perform public.api_registrar_auditoria(v_cred3, 'teste_qa', 'ok', 8, '"texto solto"');
  assert (select parametros = '{}'::jsonb from public.api_auditoria where id_credencial = v_cred3 and endpoint = 'teste_qa' and linhas = 8), '[QA-S01 api_maquina_foundation] F3 non-object params stored';

  -- ===========================================================================
  -- G. Retention (opportunistic, once per day)
  -- ===========================================================================
  insert into public.api_auditoria (ocorrido_em, id_credencial, endpoint, resultado) values (now() - interval '200 days', v_cred3, 'status', 'ok');
  insert into public.api_falhas_autenticacao (janela_inicio, motivo, endpoint, contagem) values (now() - interval '40 days', 'formato_invalido', 'status', 9);
  insert into public.api_uso_janelas (id_credencial, tipo, janela_inicio, solicitacoes) values (v_cred3, 'minuto', now() - interval '3 days', 1);
  update public.api_config set ultima_limpeza_em = now() - interval '25 hours' where id = 1;
  perform pg_temp.chamar(null);
  assert not exists (select 1 from public.api_auditoria where ocorrido_em < now() - interval '180 days'), '[QA-S01 api_maquina_foundation] G1 old audit kept';
  assert not exists (select 1 from public.api_falhas_autenticacao where janela_inicio < now() - interval '30 days'), '[QA-S01 api_maquina_foundation] G1 old failures kept';
  assert not exists (select 1 from public.api_uso_janelas where janela_inicio < now() - interval '2 days'), '[QA-S01 api_maquina_foundation] G1 old windows kept';
  assert (select ultima_limpeza_em = now() from public.api_config where id = 1), '[QA-S01 api_maquina_foundation] G1 cleanup timestamp';
  insert into public.api_auditoria (ocorrido_em, id_credencial, endpoint, resultado) values (now() - interval '200 days', v_cred3, 'status', 'ok');
  perform pg_temp.chamar(null);
  assert exists (select 1 from public.api_auditoria where ocorrido_em < now() - interval '180 days'), '[QA-S01 api_maquina_foundation] G2 cleanup ran twice in a day';

  raise notice 'api_maquina_foundation: ALL CHECKS PASSED';
end;
$$;

rollback;

-- =============================================================================
-- S02 — Slice 1 suite
-- Source: supabase/tests/api_catalogo.sql (sha256 7a8e3c32ffe7a129)
-- =============================================================================
-- Verification for 20261130_301_add_rene_catalogo.sql (Portal Benvisi API —
-- Slice 1, catalog and inventory). Run AFTER the migration, as postgres in
-- the QA SQL Editor. One transaction, rolled back. Fixtures are fictional
-- (products ZZQA-TESTE1 / ZZQA2, colours 0QA/1QA/2QA, fictional barcodes,
-- image publications, a fictional Vendedor and fictional credentials);
-- existing QA inventory, barcodes and publications are only READ, to prove
-- the refactored employee RPCs are behaviour-identical to the originals.
--
-- Sections: 0 fixtures · P privileges/attributes · Q old-vs-new equivalence
-- (verbatim pre-refactor copies below) · R authorization · S search ·
-- T product detail · U barcode · V audit · W shared gate (rate limit,
-- revocation). Expected SQL Editor result: "Success. No rows returned".
begin;

-- Verbatim copies of the four employee RPCs as they were before
-- 20261130_301 (extracted from their defining migrations; renamed only).
create function pg_temp.old_buscar_produtos_estoque(
  p_session_token text,
  p_termo text
)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  cores_disponiveis integer,
  unidades_total bigint
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_termo text;
  v_ref text;
  v_tokens text[];
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_termo := trim(regexp_replace(coalesce(p_termo, ''), '\s+', ' ', 'g'));
  if length(v_termo) < 2 then
    return;
  end if;

  -- Reference form of the query: upper-case, hyphens removed.
  v_ref := upper(replace(v_termo, '-', ''));

  -- Natural-language tokens: normalised, reduced to [a-z0-9-], leading
  -- hyphens dropped (\m needs a word character), stop-words and anything
  -- shorter than 2 chars removed (so "P%" cannot become a 1-char "p" token
  -- broader than the 2-char minimum the raw term obeys), then the gender-
  -- variant trim (final a/o dropped from tokens of 4+ chars — the token
  -- stays a valid word prefix of both forms). An empty array disables
  -- tier 3 (reference tiers still apply).
  select coalesce(array_agg(
           case when length(tok) >= 4 and tok ~ '[ao]$' then left(tok, -1) else tok end
         ), '{}'::text[])
  into v_tokens
  from (
    select regexp_replace(regexp_replace(t, '[^a-z0-9-]', '', 'g'), '^-+', '') as tok
    from unnest(string_to_array(public.estoque_normalizar_texto(v_termo), ' ')) as t
  ) x
  where tok ~ '[a-z0-9]'
    and length(tok) >= 2
    and tok not in ('de', 'da', 'do', 'das', 'dos', 'e');

  return query
  with referencias as (
    select
      s.produto,
      min(s.desc_produto) as desc_produto,
      min(s.tipo_produto) as tipo_produto,
      min(s.linha) as linha,
      count(distinct s.cor_codigo)::integer as cores_disponiveis,
      sum(s.quantidade_estoque)::bigint as unidades_total,
      string_agg(distinct concat_ws(' ', m.cor_nome_portal, m.cor_familia), ' ') as cores_texto
    from public.estoque_atual s
    left join public.estoque_cores_mapeamento m
      on m.cor_codigo = s.cor_codigo
     and m.cor_descricao_linx = s.cor_descricao_linx
    group by s.produto
  ),
  corpus as (
    select
      r.*,
      replace(r.produto, '-', '') as ref,
      public.estoque_normalizar_texto(concat_ws(' ',
        r.produto, r.desc_produto, r.tipo_produto, r.linha, r.cores_texto,
        (select string_agg(t.termo, ' ')
         from public.estoque_termos_busca t
         where t.produto = r.produto and t.status = 'aprovado')
      )) as texto
    from referencias r
  )
  select c.produto, c.desc_produto, c.tipo_produto, c.linha, c.cores_disponiveis, c.unidades_total
  from corpus c
  where c.ref = v_ref
     or left(c.ref, length(v_ref)) = v_ref
     or (
       cardinality(v_tokens) > 0
       and (select bool_and(c.texto ~ ('\m' || tok)) from unnest(v_tokens) as tok)
     )
  order by
    (c.ref = v_ref) desc,
    (left(c.ref, length(v_ref)) = v_ref) desc,
    c.produto
  limit 50;
end;
$$;

create function pg_temp.old_get_produto_estoque_detalhe(
  p_session_token text,
  p_produto text
)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  grade text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  preco numeric(10, 2),
  sync_concluido_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_produto text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_produto := upper(trim(coalesce(p_produto, '')));
  if length(v_produto) = 0 then
    return;
  end if;

  return query
  select
    s.produto,
    s.desc_produto,
    s.tipo_produto,
    s.linha,
    s.grade,
    s.cor_codigo,
    m.cor_nome_portal,
    m.cor_familia,
    s.tamanho_key,
    s.tamanho_venda,
    s.quantidade_estoque,
    pr.preco,
    f.concluido_em as sync_concluido_em
  from public.estoque_atual s
  cross join public.estoque_freshness_atual() f
  left join public.estoque_cores_mapeamento m
    on m.cor_codigo = s.cor_codigo
   and m.cor_descricao_linx = s.cor_descricao_linx
  left join public.estoque_precos_atual pr
    on pr.produto = s.produto
   and pr.cor_codigo = s.cor_codigo
  where s.produto = v_produto
    and s.tamanho_venda is not null
  order by s.cor_codigo, s.tamanho_key;
end;
$$;

create function pg_temp.old_get_estoque_por_codigo_barra(
  p_session_token text,
  p_codigo_barra text
)
returns table (
  resultado text,
  codigo_barra text,
  produto text,
  desc_produto text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  outras_cores_disponiveis integer,
  sync_concluido_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_codigo text;
  v_b record;
  v_desc text;
  v_label text;
  v_qty integer;
  v_cor_total bigint;
  v_prod_total bigint;
  v_outras integer;
  v_resultado text;
  v_fresh timestamptz;
  v_nome text;
  v_familia text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_codigo := btrim(coalesce(p_codigo_barra, ''));
  if length(v_codigo) = 0 then
    return;
  end if;

  select f.concluido_em into v_fresh from public.estoque_freshness_atual() f;

  select * into v_b from public.estoque_barcodes eb where eb.codigo_barra = v_codigo;
  if not found then
    return query select 'NAO_ENCONTRADO'::text, v_codigo, null::text, null::text, null::text,
      null::text, null::text, null::integer, null::text, null::integer, null::integer, v_fresh;
    return;
  end if;

  select coalesce(sum(greatest(a.quantidade_estoque, 0)), 0) into v_cor_total
  from public.estoque_atual a
  where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo;

  select coalesce(sum(greatest(a.quantidade_estoque, 0)), 0) into v_prod_total
  from public.estoque_atual a
  where a.produto = v_b.produto;

  select count(*)::integer into v_outras
  from (
    select a.cor_codigo
    from public.estoque_atual a
    where a.produto = v_b.produto and a.cor_codigo <> v_b.cor_codigo
    group by a.cor_codigo
    having sum(greatest(a.quantidade_estoque, 0)) > 0
  ) o;

  -- Live inventory row for this exact size (absent when the colour is sold out).
  select a.tamanho_venda, greatest(a.quantidade_estoque, 0) into v_label, v_qty
  from public.estoque_atual a
  where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo
    and a.tamanho_key = v_b.tamanho_key;
  v_qty := coalesce(v_qty, 0);

  select a.desc_produto into v_desc
  from public.estoque_atual a
  where a.produto = v_b.produto
  order by (a.cor_codigo = v_b.cor_codigo) desc, a.cor_codigo
  limit 1;

  v_resultado := case
    when v_qty > 0 then 'DISPONIVEL'
    when v_cor_total > 0 then 'TAMANHO_ESGOTADO'
    when v_prod_total > 0 then 'COR_ESGOTADA'
    else 'REFERENCIA_ESGOTADA'
  end;

  select m.cor_nome_portal, m.cor_familia into v_nome, v_familia
  from public.estoque_cores_mapeamento m
  where m.cor_codigo = v_b.cor_codigo
    and m.cor_descricao_linx = coalesce(
      (select a.cor_descricao_linx from public.estoque_atual a
        where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo limit 1),
      v_b.cor_descricao_linx)
  limit 1;

  return query select
    v_resultado, v_b.codigo_barra, v_b.produto,
    coalesce(v_desc, v_b.desc_produto),
    v_b.cor_codigo, v_nome, v_familia,
    v_b.tamanho_key, coalesce(v_label, v_b.tamanho_venda),
    v_qty, v_outras, v_fresh;
end;
$$;

create function pg_temp.old_get_produto_imagens_publicadas(p_session_token text, p_produto text)
returns table (
  cor_codigo text,
  slot text,
  storage_path text,
  width integer,
  height integer,
  publicado_em timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ctx record;
  v_produto text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_produto := pg_catalog.upper(pg_catalog.btrim(coalesce(p_produto, '')));
  if pg_catalog.length(v_produto) = 0 then
    return;
  end if;

  return query
  select p.cor_codigo, a.slot, a.storage_path, a.width, a.height, p.publicado_em
    from public.produto_imagem_publicacoes p
    join public.produto_imagem_publicacao_arquivos a on a.publicacao_id = p.id
   where p.produto = v_produto
     and p.status = 'ativa'
   order by p.cor_codigo, a.slot;
end;
$$;

create function pg_temp.hdr(p_token text)
returns void
language sql
as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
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

create function pg_temp.chaves(p jsonb)
returns text
language sql
as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000c001.' || repeat('K', 43);
  c_tok_status constant text := 'rene_qa_0000c002.' || repeat('L', 43);
  c_img constant text := '/storage/v1/object/public/produto-imagens-publicadas/';
  v_vend uuid;
  v_sess text;
  v_cred uuid;
  v_exec uuid;
  v_cand uuid;
  v_pub uuid;
  v_r jsonb;
  v_c jsonb;
  v_a text[];
  v_b text[];
  v_t text;
  v_n int;
  v_aud int;
  v_fresh timestamptz;
  r record;
begin
  -- ===========================================================================
  -- 0. Fictional fixtures (rolled back). Products ZZQA-TESTE1 / ZZQA2.
  -- ===========================================================================
  assert (select ambiente from public.api_config where id = 1) = 'qa', '[QA-S02 api_catalogo] 0 not the René QA environment';

  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('QA Ficticio Catalogo API', 'QA Ficticio Catalogo API', '4321', 'Vendedor') returning id into v_vend;
  select session_token into v_sess from public.verify_pin(v_vend, '4321') where success;
  assert v_sess is not null, '[QA-S02 api_catalogo] 0 fictional login';

  insert into public.estoque_atual (produto, desc_produto, tipo_produto, linha, cor_codigo, cor_descricao_linx, grade, tamanho_key, tamanho_venda, quantidade_estoque) values
    ('ZZQA-TESTE1', 'CAMISA POLO FICTICIA QA', 'POLO', 'MASCULINO', '0QA', 'VERDE QA LINX', 'P-M-G', 1, 'P', 2),
    ('ZZQA-TESTE1', 'CAMISA POLO FICTICIA QA', 'POLO', 'MASCULINO', '0QA', 'VERDE QA LINX', 'P-M-G', 2, 'M', 0),
    ('ZZQA-TESTE1', 'CAMISA POLO FICTICIA QA', 'POLO', 'MASCULINO', '0QA', 'VERDE QA LINX', 'P-M-G', 3, 'G', 5),
    ('ZZQA-TESTE1', 'CAMISA POLO FICTICIA QA', 'POLO', 'MASCULINO', '1QA', 'AZUL QA LINX',  'P-M-G', 1, 'P', 1),
    ('ZZQA-TESTE1', 'CAMISA POLO FICTICIA QA', 'POLO', 'MASCULINO', '2QA', 'ROSA QA LINX',  'P-M-G', 2, 'M', 3),
    ('ZZQA2',       'BERMUDA FICTICIA QA',     'BERMUDA', 'MASCULINO', '0QA', 'VERDE QA LINX', '38-40', 1, '38', 4);
  insert into public.estoque_cores_mapeamento (cor_codigo, cor_descricao_linx, cor_nome_portal, cor_familia)
  values ('0QA', 'VERDE QA LINX', 'Verde Fictício', 'Verde');
  insert into public.estoque_precos_atual (produto, cor_codigo, preco) values ('ZZQA-TESTE1', '0QA', 499.90), ('ZZQA2', '0QA', 199.00);
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por, moderado_por, moderado_em)
  values ('ZZQA-TESTE1', public.estoque_termo_busca_canonico('zebraficticia'), public.estoque_termo_busca_canonico('zebraficticia'),
          'aprovado', 'admin', v_vend, v_vend, now());
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por)
  values ('ZZQA-TESTE1', public.estoque_termo_busca_canonico('gatoficticio'), public.estoque_termo_busca_canonico('gatoficticio'),
          'pendente', 'sugestao', v_vend);
  insert into public.estoque_barcodes (codigo_barra, produto, cor_codigo, tamanho_key, tamanho_venda, desc_produto, cor_descricao_linx) values
    ('0001234500017', 'ZZQA-TESTE1', '0QA', 1, 'P', 'CAMISA POLO FICTICIA QA', 'VERDE QA LINX'),
    ('0QA 99887766',  'ZZQA-TESTE1', '0QA', 2, 'M', 'CAMISA POLO FICTICIA QA', 'VERDE QA LINX');

  -- Images: 0QA active with principal + secundaria; 1QA pending (unpublished);
  -- 2QA active with a secondary file only (never shown: no primary).
  insert into public.produto_imagem_execucoes (modo, status) values ('aquisicao', 'executando') returning id into v_exec;
  for r in select * from (values ('0QA', 'ativa', array['principal','secundaria']), ('1QA', 'pendente', array['principal']), ('2QA', 'ativa', array['secundaria'])) v(cor, st, slots) loop
    insert into public.produto_imagem_candidatos (execucao_id, produto, cor_codigo, lacoste_pid, lacoste_color_id, lacoste_color_label, lacoste_product_name, resolved_url, verification_ok, gallery_json)
    values (v_exec, 'ZZQA-TESTE1', r.cor, 'ZZQA-TESTE1', r.cor, 'QA', 'QA', 'https://example.invalid/qa', true, '[]') returning id into v_cand;
    insert into public.produto_imagem_publicacoes (candidato_id, produto, cor_codigo, status, publicado_em)
    values (v_cand, 'ZZQA-TESTE1', r.cor, r.st, case when r.st = 'ativa' then now() end) returning id into v_pub;
    insert into public.produto_imagem_publicacao_arquivos (publicacao_id, slot, source_url, storage_path, source_sha256, content_sha256, bytes, width, height, enviado_em)
    select v_pub, s, 'https://example.invalid/qa/' || s, 'qa-ficticio/ZZQA-TESTE1/' || r.cor || '/' || s || '.webp',
           repeat('a', 64), repeat('b', 64), 1000, 800, 800, now()
    from unnest(r.slots) s;
  end loop;

  v_cred := public.api_provisionar_credencial('rene_qa_0000c001', public.hash_session_token(c_tok), array['catalogo'], 'teste catalogo');
  -- Room for the parity loops below (every catalog call counts toward the limits).
  perform public.api_definir_limites('rene_qa_0000c001', 600, 100000);
  perform public.api_provisionar_credencial('rene_qa_0000c002', public.hash_session_token(c_tok_status), array['status'], 'teste status');
  select f.concluido_em into v_fresh from public.estoque_freshness_atual() f;

  -- ===========================================================================
  -- P. Privileges and attributes
  -- ===========================================================================
  for r in select unnest(array['public.rene_catalogo_buscar(text,integer)', 'public.rene_catalogo_produto(text)', 'public.rene_catalogo_codigo_barra(text)']) as f loop
    assert has_function_privilege('anon', r.f, 'execute'), '[QA-S02 api_catalogo] P1 anon cannot execute ' || r.f;
    assert not has_function_privilege('authenticated', r.f, 'execute') and not has_function_privilege('service_role', r.f, 'execute'), '[QA-S02 api_catalogo] P1 extra grant on ' || r.f;
    assert (select prosecdef and provolatile = 'v' from pg_proc where oid = r.f::regprocedure), '[QA-S02 api_catalogo] P1 attributes ' || r.f;
  end loop;
  for r in select unnest(array['public.estoque_buscar_produtos_dados(text)', 'public.estoque_produto_detalhe_dados(text)',
                                'public.estoque_codigo_barra_dados(text)', 'public.produto_imagens_publicadas_dados(text)',
                                'public.api_meta_catalogo()', 'public.api_url_imagem_publicada(text)']) as f loop
    assert not has_function_privilege('anon', r.f, 'execute') and not has_function_privilege('authenticated', r.f, 'execute')
       and not has_function_privilege('service_role', r.f, 'execute'), '[QA-S02 api_catalogo] P2 internal function executable: ' || r.f;
    assert not (select prosecdef from pg_proc where oid = r.f::regprocedure), '[QA-S02 api_catalogo] P2 internal function is definer: ' || r.f;
  end loop;
  -- Employee RPCs: identical signature, result type, attributes and ACL to Production (2026-11-30).
  for r in select * from (values
      ('public.buscar_produtos_estoque(text,text)', 'TABLE(produto text, desc_produto text, tipo_produto text, linha text, cores_disponiveis integer, unidades_total bigint)', 'search_path=public'),
      ('public.get_produto_estoque_detalhe(text,text)', 'TABLE(produto text, desc_produto text, tipo_produto text, linha text, grade text, cor_codigo text, cor_nome_portal text, cor_familia text, tamanho_key integer, tamanho_venda text, quantidade_estoque integer, preco numeric, sync_concluido_em timestamp with time zone)', 'search_path=public'),
      ('public.get_estoque_por_codigo_barra(text,text)', 'TABLE(resultado text, codigo_barra text, produto text, desc_produto text, cor_codigo text, cor_nome_portal text, cor_familia text, tamanho_key integer, tamanho_venda text, quantidade_estoque integer, outras_cores_disponiveis integer, sync_concluido_em timestamp with time zone)', 'search_path=public'),
      ('public.get_produto_imagens_publicadas(text,text)', 'TABLE(cor_codigo text, slot text, storage_path text, width integer, height integer, publicado_em timestamp with time zone)', 'search_path=""')
    ) v(f, ret, cfg) loop
    assert (select pg_get_function_result(oid) = r.ret and prosecdef and provolatile = 's'
                   and array_to_string(proconfig, ',') = r.cfg and proacl::text = '{postgres=X/postgres,anon=X/postgres}'
            from pg_proc where oid = r.f::regprocedure), '[QA-S02 api_catalogo] P3 employee RPC contract changed: ' || r.f;
  end loop;

  -- ===========================================================================
  -- Q. Behaviour equivalence: refactored employee RPCs vs verbatim
  --    pre-refactor copies (same rows, same order), over all fixtures and all
  --    existing QA inventory, barcodes and publications (read-only).
  -- ===========================================================================
  for v_t in
    select t from unnest(array[null, '', 'a', 'zz', 'zzqa', 'ZZQA-TESTE1', 'zzqateste1', 'zzqa-', 'polo ficticia', 'camisa polo',
                               'polo', 'verde', 'verde fictício', 'zebraficticia', 'gatoficticio', 'bermuda', 'P%', '-',
                               'de da do', '  zzqa   teste1  ']) t
    union all select distinct produto from public.estoque_atual
    union all select distinct left(produto, 3) from public.estoque_atual
    union all select distinct lower(desc_produto) from public.estoque_atual where desc_produto is not null
  loop
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_a from pg_temp.old_buscar_produtos_estoque(v_sess, v_t) with ordinality x;
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_b from public.buscar_produtos_estoque(v_sess, v_t) with ordinality x;
    assert v_a = v_b, '[QA-S02 api_catalogo] ' || (format('Q1 buscar_produtos_estoque differs for %L', v_t));
  end loop;

  for v_t in
    select t from unnest(array[null, '', 'zzqa-teste1', ' ZZQA-TESTE1 ', 'ZZQA2', 'NAOEXISTE-QA']) t
    union all select distinct produto from public.estoque_atual
  loop
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_a from pg_temp.old_get_produto_estoque_detalhe(v_sess, v_t) with ordinality x;
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_b from public.get_produto_estoque_detalhe(v_sess, v_t) with ordinality x;
    assert v_a = v_b, '[QA-S02 api_catalogo] ' || (format('Q2 get_produto_estoque_detalhe differs for %L', v_t));
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_a from pg_temp.old_get_produto_imagens_publicadas(v_sess, v_t) with ordinality x;
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_b from public.get_produto_imagens_publicadas(v_sess, v_t) with ordinality x;
    assert v_a = v_b, '[QA-S02 api_catalogo] ' || (format('Q3 get_produto_imagens_publicadas differs for %L', v_t));
  end loop;
  for v_t in select distinct produto from public.produto_imagem_publicacoes loop
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_a from pg_temp.old_get_produto_imagens_publicadas(v_sess, v_t) with ordinality x;
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_b from public.get_produto_imagens_publicadas(v_sess, v_t) with ordinality x;
    assert v_a = v_b, '[QA-S02 api_catalogo] ' || (format('Q3 get_produto_imagens_publicadas differs for %L', v_t));
  end loop;

  v_n := 0;
  for v_t in
    select t from unnest(array[null, '', '1234500017', '  0001234500017  ', 'inexistente-qa']) t
    union all select codigo_barra from public.estoque_barcodes
  loop
    select coalesce(array_agg(x::text), '{}') into v_a from pg_temp.old_get_estoque_por_codigo_barra(v_sess, v_t) x;
    select coalesce(array_agg(x::text), '{}') into v_b from public.get_estoque_por_codigo_barra(v_sess, v_t) x;
    assert v_a = v_b, '[QA-S02 api_catalogo] ' || (format('Q4 get_estoque_por_codigo_barra differs for %L', v_t));
    v_n := v_n + 1;
  end loop;
  assert v_n >= 7, '[QA-S02 api_catalogo] Q4 barcode sample too small';

  -- Session enforcement unchanged.
  assert pg_temp.erro_de('select * from public.buscar_produtos_estoque(''sessao-invalida'', ''polo'')') = 'INVALID_SESSION', '[QA-S02 api_catalogo] Q5 buscar session';
  assert pg_temp.erro_de('select * from public.get_produto_estoque_detalhe(''sessao-invalida'', ''ZZQA2'')') = 'INVALID_SESSION', '[QA-S02 api_catalogo] Q5 detalhe session';
  assert pg_temp.erro_de('select * from public.get_estoque_por_codigo_barra(''sessao-invalida'', ''0001234500017'')') = 'INVALID_SESSION', '[QA-S02 api_catalogo] Q5 barra session';
  assert pg_temp.erro_de('select * from public.get_produto_imagens_publicadas(''sessao-invalida'', ''ZZQA-TESTE1'')') = 'INVALID_SESSION', '[QA-S02 api_catalogo] Q5 imagens session';

  -- ===========================================================================
  -- R. René endpoints — authorization
  -- ===========================================================================
  perform pg_temp.hdr(null);
  assert public.rene_catalogo_buscar('polo') ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S02 api_catalogo] R1 buscar without credential';
  assert public.rene_catalogo_produto('ZZQA2') ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S02 api_catalogo] R1 produto without credential';
  assert public.rene_catalogo_codigo_barra('0001234500017') ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S02 api_catalogo] R1 barra without credential';
  perform pg_temp.hdr(c_tok_status);
  assert public.rene_catalogo_buscar('polo') ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S02 api_catalogo] R2 status-only credential reached catalog';
  assert public.rene_catalogo_produto('ZZQA2') ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S02 api_catalogo] R2 status-only credential reached catalog';
  assert public.rene_catalogo_codigo_barra('0001234500017') ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S02 api_catalogo] R2 status-only credential reached catalog';
  perform pg_temp.hdr(c_tok);
  assert public.rene_status() ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S02 api_catalogo] R2 catalog-only credential reached status';

  -- ===========================================================================
  -- S. rene_catalogo_buscar
  -- ===========================================================================
  select count(*) into v_aud from public.api_auditoria where id_credencial = v_cred;

  v_r := public.rene_catalogo_buscar('zebraficticia');
  assert (v_r ->> 'ok')::boolean, '[QA-S02 api_catalogo] S1 ' || v_r::text;
  assert pg_temp.chaves(v_r) = 'dados,meta,ok', '[QA-S02 api_catalogo] S1 envelope keys';
  assert pg_temp.chaves(v_r -> 'meta') = 'estoque_atualizado_em,gerado_em,versao_api', '[QA-S02 api_catalogo] S1 meta keys';
  assert (v_r #>> '{meta,estoque_atualizado_em}')::timestamptz is not distinct from v_fresh, '[QA-S02 api_catalogo] S1 freshness';
  assert pg_temp.chaves(v_r -> 'dados') = 'itens,quantidade,termo,truncado', '[QA-S02 api_catalogo] S1 dados keys';
  assert jsonb_array_length(v_r #> '{dados,itens}') = 1 and v_r #>> '{dados,itens,0,produto}' = 'ZZQA-TESTE1', '[QA-S02 api_catalogo] S1 approved search term not used';
  assert pg_temp.chaves(v_r #> '{dados,itens,0}') = 'cores_disponiveis,descricao,linha,produto,tipo,unidades_total', '[QA-S02 api_catalogo] S1 item keys';
  assert (v_r #>> '{dados,itens,0,unidades_total}')::int = 11 and (v_r #>> '{dados,itens,0,cores_disponiveis}')::int = 3, '[QA-S02 api_catalogo] S1 item values';

  assert jsonb_array_length(public.rene_catalogo_buscar('gatoficticio') #> '{dados,itens}') = 0, '[QA-S02 api_catalogo] S2 pending search term used';
  v_r := public.rene_catalogo_buscar('polo ficticia');
  assert (select array_agg(i ->> 'produto') from jsonb_array_elements(v_r #> '{dados,itens}') i) = array['ZZQA-TESTE1'], '[QA-S02 api_catalogo] S3 description tokens';
  v_r := public.rene_catalogo_buscar('verde fictício');
  assert exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'produto' = 'ZZQA2'), '[QA-S02 api_catalogo] S3 PT-BR colour name not searchable';

  -- Same matches and order as the employee search.
  v_r := public.rene_catalogo_buscar('  zzqa  ', 50);
  select coalesce(array_agg(i ->> 'produto' order by n), '{}') into v_a from jsonb_array_elements(v_r #> '{dados,itens}') with ordinality e(i, n);
  select coalesce(array_agg(b.produto order by b.ordinality), '{}') into v_b from public.buscar_produtos_estoque(v_sess, 'zzqa') with ordinality b;
  assert v_a = v_b and cardinality(v_a) >= 2, '[QA-S02 api_catalogo] S4 order differs from employee search';
  assert v_r #>> '{dados,termo}' = 'zzqa', '[QA-S02 api_catalogo] S4 normalised termo';

  v_r := public.rene_catalogo_buscar('zzqa', 1);
  assert jsonb_array_length(v_r #> '{dados,itens}') = 1 and (v_r #>> '{dados,truncado}')::boolean and (v_r #>> '{dados,quantidade}')::int = 1, '[QA-S02 api_catalogo] S5 limite/truncado';
  assert v_r #>> '{dados,itens,0,produto}' = v_b[1], '[QA-S02 api_catalogo] S5 limite keeps ranking';

  assert public.rene_catalogo_buscar('a') ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] S6 1-char termo';
  assert public.rene_catalogo_buscar(null) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] S6 null termo';
  assert public.rene_catalogo_buscar(repeat('x', 101)) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] S6 101-char termo';
  assert public.rene_catalogo_buscar('polo', 0) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] S6 limite 0';
  assert public.rene_catalogo_buscar('polo', 51) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] S6 limite 51';
  assert public.rene_catalogo_buscar('polo', null) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] S6 limite null';
  assert (public.rene_catalogo_buscar('''; drop table public.estoque_atual; --') ->> 'ok')::boolean, '[QA-S02 api_catalogo] S7 injection-shaped term rejected';
  assert to_regclass('public.estoque_atual') is not null, '[QA-S02 api_catalogo] S7 injection';

  -- ===========================================================================
  -- T. rene_catalogo_produto
  -- ===========================================================================
  v_r := public.rene_catalogo_produto('  zzqa-teste1 ');
  assert (v_r ->> 'ok')::boolean and (v_r #>> '{dados,encontrado}')::boolean, '[QA-S02 api_catalogo] T1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'cores,descricao,encontrado,grade,linha,produto,tipo,unidades_total', '[QA-S02 api_catalogo] T1 dados keys';
  assert v_r #>> '{dados,produto}' = 'ZZQA-TESTE1' and v_r #>> '{dados,descricao}' = 'CAMISA POLO FICTICIA QA'
     and v_r #>> '{dados,grade}' = 'P-M-G' and (v_r #>> '{dados,unidades_total}')::int = 11, '[QA-S02 api_catalogo] T1 header';
  assert (v_r #>> '{meta,estoque_atualizado_em}')::timestamptz is not distinct from v_fresh, '[QA-S02 api_catalogo] T1 freshness';
  assert (select array_agg(c ->> 'cor_codigo' order by n) from jsonb_array_elements(v_r #> '{dados,cores}') with ordinality e(c, n)) = array['0QA','1QA','2QA'], '[QA-S02 api_catalogo] T2 colour order';

  v_c := v_r #> '{dados,cores,0}';
  assert pg_temp.chaves(v_c) = 'cor_codigo,cor_familia,cor_nome,imagens,preco,tamanhos,unidades_total', '[QA-S02 api_catalogo] T2 colour keys';
  assert v_c ->> 'cor_nome' = 'Verde Fictício' and v_c ->> 'cor_familia' = 'Verde', '[QA-S02 api_catalogo] T2 PT-BR colour name';
  assert (v_c ->> 'preco')::numeric = 499.90 and (v_c ->> 'unidades_total')::int = 7, '[QA-S02 api_catalogo] T2 price/total';
  assert v_c -> 'tamanhos' = '[{"tamanho_key":1,"tamanho":"P","quantidade":2},{"tamanho_key":2,"tamanho":"M","quantidade":0},{"tamanho_key":3,"tamanho":"G","quantidade":5}]'::jsonb, '[QA-S02 api_catalogo] T2 sizes';
  assert v_c -> 'imagens' = jsonb_build_object('principal', c_img || 'qa-ficticio/ZZQA-TESTE1/0QA/principal.webp',
                                               'secundaria', c_img || 'qa-ficticio/ZZQA-TESTE1/0QA/secundaria.webp'), '[QA-S02 api_catalogo] T2 published images';

  v_c := v_r #> '{dados,cores,1}';
  assert v_c -> 'cor_nome' = 'null'::jsonb and v_c -> 'preco' = 'null'::jsonb, '[QA-S02 api_catalogo] T3 unmapped colour/missing price must be null';
  assert v_c -> 'imagens' = 'null'::jsonb, '[QA-S02 api_catalogo] T3 unpublished (pending) image exposed';
  assert v_r #> '{dados,cores,2,imagens}' = 'null'::jsonb, '[QA-S02 api_catalogo] T3 secondary-only colour shows images';

  assert v_r::text not like '%LINX%', '[QA-S02 api_catalogo] T4 raw Linx colour description exposed';
  assert v_r::text not like '%example.invalid%', '[QA-S02 api_catalogo] T4 image source URL exposed';
  assert v_r::text not like '%' || v_vend::text || '%' and v_r::text not like '%QA Ficticio%', '[QA-S02 api_catalogo] T4 employee data exposed';

  v_r := public.rene_catalogo_produto('NAOEXISTE-QA');
  assert (v_r ->> 'ok')::boolean and v_r -> 'dados' = '{"encontrado": false, "produto": "NAOEXISTE-QA"}'::jsonb, '[QA-S02 api_catalogo] T5 not found';
  assert public.rene_catalogo_produto('') ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] T6 empty produto';
  assert public.rene_catalogo_produto(repeat('X', 31)) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] T6 31-char produto';
  assert public.rene_catalogo_produto('ZZ' || chr(10) || 'QA') ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] T6 control char';

  -- ===========================================================================
  -- U. rene_catalogo_codigo_barra
  -- ===========================================================================
  v_r := public.rene_catalogo_codigo_barra('0001234500017');
  assert (v_r ->> 'ok')::boolean, '[QA-S02 api_catalogo] U1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'codigo_barra,cor_codigo,cor_familia,cor_nome,descricao,outras_cores_disponiveis,preco,produto,quantidade,resultado,tamanho,tamanho_key', '[QA-S02 api_catalogo] U1 keys';
  assert v_r -> 'dados' ->> 'codigo_barra' = '0001234500017' and jsonb_typeof(v_r #> '{dados,codigo_barra}') = 'string', '[QA-S02 api_catalogo] U1 leading zeros';
  assert v_r #>> '{dados,resultado}' = 'DISPONIVEL' and v_r #>> '{dados,produto}' = 'ZZQA-TESTE1' and v_r #>> '{dados,tamanho}' = 'P'
     and (v_r #>> '{dados,quantidade}')::int = 2 and v_r #>> '{dados,cor_nome}' = 'Verde Fictício'
     and (v_r #>> '{dados,preco}')::numeric = 499.90 and (v_r #>> '{dados,outras_cores_disponiveis}')::int = 2, '[QA-S02 api_catalogo] U1 values';
  assert (v_r #>> '{meta,estoque_atualizado_em}')::timestamptz is not distinct from v_fresh, '[QA-S02 api_catalogo] U1 freshness';

  assert public.rene_catalogo_codigo_barra('1234500017') #>> '{dados,resultado}' = 'NAO_ENCONTRADO', '[QA-S02 api_catalogo] U2 leading zeros not significant';
  assert public.rene_catalogo_codigo_barra('  0001234500017  ') #>> '{dados,codigo_barra}' = '0001234500017', '[QA-S02 api_catalogo] U2 outer whitespace';
  v_r := public.rene_catalogo_codigo_barra('0QA 99887766');
  assert v_r #>> '{dados,resultado}' = 'TAMANHO_ESGOTADO' and (v_r #>> '{dados,quantidade}')::int = 0, '[QA-S02 api_catalogo] U3 internal space / esgotado';
  v_r := public.rene_catalogo_codigo_barra('inexistente-qa');
  assert v_r #>> '{dados,resultado}' = 'NAO_ENCONTRADO' and v_r #> '{dados,produto}' = 'null'::jsonb and v_r #> '{dados,preco}' = 'null'::jsonb, '[QA-S02 api_catalogo] U4 not found';
  assert public.rene_catalogo_codigo_barra('') ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] U5 empty';
  assert public.rene_catalogo_codigo_barra(repeat('9', 65)) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S02 api_catalogo] U5 65 chars';

  -- Parity with the employee scanner (first 300 QA barcodes plus fixtures;
  -- full old/new equivalence over every barcode is section Q4).
  for v_t in select codigo_barra from public.estoque_barcodes order by codigo_barra limit 300 loop
    v_r := public.rene_catalogo_codigo_barra(v_t);
    select b.resultado, b.produto, b.quantidade_estoque into r from public.get_estoque_por_codigo_barra(v_sess, v_t) b;
    assert v_r #>> '{dados,resultado}' = r.resultado and v_r #>> '{dados,produto}' is not distinct from r.produto
       and (v_r #>> '{dados,quantidade}')::int is not distinct from r.quantidade_estoque, '[QA-S02 api_catalogo] ' || (format('U6 scanner parity %L', v_t));
  end loop;

  -- ===========================================================================
  -- V. Audit (allowlisted parameters, result codes)
  -- ===========================================================================
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'catalogo_buscar' and resultado = 'ok'
                 and parametros = '{"termo": "zebraficticia", "limite": 20}'::jsonb and linhas = 1), '[QA-S02 api_catalogo] V1 buscar audit';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'catalogo_produto' and resultado = 'ok'
                 and parametros = '{"produto": "ZZQA-TESTE1"}'::jsonb and linhas = 5), '[QA-S02 api_catalogo] V1 produto audit';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'catalogo_codigo_barra' and resultado = 'ok'
                 and parametros = '{"codigo_barra": "0001234500017"}'::jsonb and linhas = 1), '[QA-S02 api_catalogo] V1 barra audit';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'catalogo_buscar' and resultado = 'parametro_invalido'
                 and parametros = '{"termo": "polo", "limite": 51}'::jsonb), '[QA-S02 api_catalogo] V2 invalid-parameter audit';
  assert (select max(length(parametros ->> 'termo')) from public.api_auditoria where id_credencial = v_cred) <= 100, '[QA-S02 api_catalogo] V3 audit termo not truncated';
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred
                     and exists (select 1 from jsonb_object_keys(parametros) k
                                 where k not in ('termo', 'limite', 'produto', 'codigo_barra'))), '[QA-S02 api_catalogo] V4 non-allowlisted audit key';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred) > v_aud, '[QA-S02 api_catalogo] V5 no audit rows';

  -- ===========================================================================
  -- W. Shared gate still applies: rate limit and revocation.
  -- ===========================================================================
  select solicitacoes into v_n from public.api_uso_janelas where id_credencial = v_cred and tipo = 'minuto' and janela_inicio = date_trunc('minute', now());
  assert public.api_definir_limites('rene_qa_0000c001', v_n, 3000), '[QA-S02 api_catalogo] W1 set limit';
  perform pg_temp.hdr(c_tok);
  assert public.rene_catalogo_buscar('polo') ->> 'erro' = 'LIMITE_EXCEDIDO', '[QA-S02 api_catalogo] W1 rate limit not applied to catalog';
  assert public.api_definir_limites('rene_qa_0000c001', 600, 3000), '[QA-S02 api_catalogo] W1 reset limit';
  assert public.api_revogar_credencial('rene_qa_0000c001', 'teste'), '[QA-S02 api_catalogo] W2 revoke';
  assert public.rene_catalogo_produto('ZZQA2') ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S02 api_catalogo] W2 revoked credential reached catalog';

  raise notice 'api_catalogo: ALL CHECKS PASSED';
end;
$$;

rollback;

-- =============================================================================
-- S03 — Slice 2 suite
-- Source: supabase/tests/api_termos_busca.sql (sha256 a8bfccf25e2843e5)
-- =============================================================================
-- Verification for 20261130_401_add_rene_termos_busca.sql (René API — Slice 2,
-- moderated search-term suggestions). Run AFTER the migration, as postgres in
-- the QA SQL Editor. One transaction, rolled back. Fictional data only
-- (reference ZZQA-T2, fictional Gerente moderator, fictional credentials).
-- Expected SQL Editor result: "Success. No rows returned".
begin;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000d001.' || repeat('M', 43);
  c_tok_cat constant text := 'rene_qa_0000d002.' || repeat('N', 43);
  v_rene uuid;
  v_cred uuid;
  v_ger uuid;
  v_sess text;
  v_r jsonb;
  v_id uuid;
  v_n int;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '[QA-S03 api_termos_busca] 0 not the René QA environment';
  select id into v_rene from public.funcionarios where cargo = 'Assistente' and apelido = 'René';

  insert into public.estoque_atual (produto, desc_produto, tipo_produto, linha, cor_codigo, cor_descricao_linx, grade, tamanho_key, tamanho_venda, quantidade_estoque)
  values ('ZZQA-T2', 'CAMISETA FICTICIA QA', 'CAMISETA', 'MASCULINO', '0QA', 'VERDE QA LINX', 'U', 1, 'U', 1);
  insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_gerenciar_termos_busca)
  values ('QA Ficticio Moderador API', 'QA Ficticio Moderador API', '8765', 'Gerente', true) returning id into v_ger;
  select session_token into v_sess from public.verify_pin(v_ger, '8765') where success;
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por, moderado_por, moderado_em)
  values ('ZZQA-T2', 'termo aprovado qa', 'termo aprovado qa', 'aprovado', 'admin', v_ger, v_ger, now()),
         ('ZZQA-T2', 'termo desativado qa', 'termo desativado qa', 'aprovado', 'admin', v_ger, v_ger, now());
  update public.estoque_termos_busca set status = 'desativado', desativado_por = v_ger, desativado_em = now()
  where produto = 'ZZQA-T2' and termo = 'termo desativado qa';

  v_cred := public.api_provisionar_credencial('rene_qa_0000d001', public.hash_session_token(c_tok), array['termos_busca'], 'teste termos');
  perform public.api_provisionar_credencial('rene_qa_0000d002', public.hash_session_token(c_tok_cat), array['catalogo'], 'teste catalogo');
  update public.api_config set limite_sugestoes_dia = 20 where id = 1;

  -- A. Grants / scope
  assert has_function_privilege('anon', 'public.rene_termos_busca_sugerir(text,text)', 'execute')
     and not has_function_privilege('authenticated', 'public.rene_termos_busca_sugerir(text,text)', 'execute'), '[QA-S03 api_termos_busca] A1 grants sugerir';
  assert has_function_privilege('anon', 'public.rene_termos_busca_minhas_sugestoes(date,integer)', 'execute')
     and not has_function_privilege('service_role', 'public.rene_termos_busca_minhas_sugestoes(date,integer)', 'execute'), '[QA-S03 api_termos_busca] A1 grants minhas';
  perform pg_temp.hdr(null);
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'termo novo qa') ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S03 api_termos_busca] A2 no credential';
  perform pg_temp.hdr(c_tok_cat);
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'termo novo qa') ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S03 api_termos_busca] A3 catalog credential wrote';
  assert not exists (select 1 from public.estoque_termos_busca where produto = 'ZZQA-T2' and termo = 'termo novo qa'), '[QA-S03 api_termos_busca] A3 row written';
  perform pg_temp.hdr(c_tok);

  -- B. Input validation (existing helpers) and known-reference check (D2.1)
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'ab') ->> 'erro' = 'TERMO_INVALIDO', '[QA-S03 api_termos_busca] B1 2-char term';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', repeat('x', 31)) ->> 'erro' = 'TERMO_INVALIDO', '[QA-S03 api_termos_busca] B1 31-char term';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'drop; table') ->> 'erro' = 'TERMO_INVALIDO', '[QA-S03 api_termos_busca] B1 punctuation';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', null) ->> 'erro' = 'TERMO_INVALIDO', '[QA-S03 api_termos_busca] B1 null term';
  assert public.rene_termos_busca_sugerir('', 'termo novo qa') ->> 'erro' = 'PRODUTO_INVALIDO', '[QA-S03 api_termos_busca] B2 empty produto';
  assert public.rene_termos_busca_sugerir('ZZQA-NAOEXISTE', 'termo novo qa') ->> 'erro' = 'PRODUTO_NAO_ENCONTRADO', '[QA-S03 api_termos_busca] B3 unknown produto';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido') = 6, '[QA-S03 api_termos_busca] B4 invalid attempts audited';

  -- C. Successful suggestion enters the existing moderation queue as René
  v_r := public.rene_termos_busca_sugerir(' zzqa-t2 ', '  Termo   Novo QA ');
  assert (v_r ->> 'ok')::boolean, '[QA-S03 api_termos_busca] C1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'id,limite_dia,produto,status,sugestoes_hoje,termo', '[QA-S03 api_termos_busca] C1 keys';
  assert v_r #>> '{dados,produto}' = 'ZZQA-T2' and v_r #>> '{dados,termo}' = 'termo novo qa' and v_r #>> '{dados,status}' = 'pendente'
     and (v_r #>> '{dados,sugestoes_hoje}')::int = 1 and (v_r #>> '{dados,limite_dia}')::int = 20, '[QA-S03 api_termos_busca] C1 values';
  v_id := (v_r #>> '{dados,id}')::uuid;
  assert exists (select 1 from public.estoque_termos_busca where id = v_id and status = 'pendente' and origem = 'sugestao'
                 and sugerido_por = v_rene and termo_sugerido = 'termo novo qa' and moderado_por is null), '[QA-S03 api_termos_busca] C2 row shape';
  assert exists (select 1 from public.get_termos_busca_pendentes(v_sess) x where x::text like '%' || v_id::text || '%'), '[QA-S03 api_termos_busca] C3 not in moderation queue';
  -- A pending term never affects search until approved.
  assert not exists (select 1 from public.estoque_buscar_produtos_dados('termo novo qa') b where b.produto = 'ZZQA-T2'), '[QA-S03 api_termos_busca] C4 pending term searchable';

  -- D. Duplicate prevention (existing helper)
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'termo novo qa') ->> 'erro' = 'TERMO_JA_PENDENTE', '[QA-S03 api_termos_busca] D1 pending duplicate';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'Termo Aprovado QA') ->> 'erro' = 'TERMO_JA_APROVADO', '[QA-S03 api_termos_busca] D2 approved duplicate';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'termo desativado qa') ->> 'erro' = 'TERMO_DESATIVADO_PELA_GESTAO', '[QA-S03 api_termos_busca] D3 deactivated';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'conflito') = 3, '[QA-S03 api_termos_busca] D4 conflicts audited';

  -- E. Daily limit: successful submissions only, Manaus day, configurable
  update public.api_config set limite_sugestoes_dia = 3 where id = 1;
  assert (public.rene_termos_busca_sugerir('ZZQA-T2', 'segundo termo qa') ->> 'ok')::boolean, '[QA-S03 api_termos_busca] E1 second';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'segundo termo qa') ->> 'erro' = 'TERMO_JA_PENDENTE', '[QA-S03 api_termos_busca] E1 rejected does not count';
  v_r := public.rene_termos_busca_sugerir('ZZQA-T2', 'terceiro termo qa');
  assert (v_r ->> 'ok')::boolean and (v_r #>> '{dados,sugestoes_hoje}')::int = 3, '[QA-S03 api_termos_busca] E2 third (rejected attempts not counted)';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'quarto termo qa') ->> 'erro' = 'LIMITE_SUGESTOES_EXCEDIDO', '[QA-S03 api_termos_busca] E3 limit';
  assert not exists (select 1 from public.estoque_termos_busca where termo = 'quarto termo qa'), '[QA-S03 api_termos_busca] E3 row written over limit';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and resultado = 'limite_negocio_excedido'
                 and parametros = '{"produto": "ZZQA-T2", "termo": "quarto termo qa"}'::jsonb), '[QA-S03 api_termos_busca] E4 limit audited';
  -- Suggestions from earlier Manaus days do not count.
  update public.estoque_termos_busca set sugerido_em = now() - interval '2 days' where sugerido_por = v_rene and produto = 'ZZQA-T2';
  assert (public.rene_termos_busca_sugerir('ZZQA-T2', 'quarto termo qa') ->> 'ok')::boolean, '[QA-S03 api_termos_busca] E5 previous days counted';
  update public.api_config set limite_sugestoes_dia = 0 where id = 1;
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'quinto termo qa') ->> 'erro' = 'LIMITE_SUGESTOES_EXCEDIDO', '[QA-S03 api_termos_busca] E6 limit 0 disables';

  -- F. Own suggestions
  update public.api_config set limite_sugestoes_dia = 20 where id = 1;
  v_r := public.rene_termos_busca_minhas_sugestoes(null, 2);
  assert (v_r ->> 'ok')::boolean, '[QA-S03 api_termos_busca] F1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'desde,itens,limite_dia,quantidade,sugestoes_hoje', '[QA-S03 api_termos_busca] F1 keys';
  assert jsonb_array_length(v_r #> '{dados,itens}') = 2 and (v_r #>> '{dados,quantidade}')::int = 2, '[QA-S03 api_termos_busca] F2 limit';
  assert pg_temp.chaves(v_r #> '{dados,itens,0}') = 'id,moderado_em,produto,status,sugerido_em,termo,termo_sugerido', '[QA-S03 api_termos_busca] F3 item keys';
  assert v_r #>> '{dados,itens,0,termo}' = 'quarto termo qa', '[QA-S03 api_termos_busca] F4 newest first';
  assert (v_r #>> '{dados,sugestoes_hoje}')::int = 1, '[QA-S03 api_termos_busca] F5 today count';
  assert v_r::text not like '%' || v_ger::text || '%' and v_r::text not like '%' || v_rene::text || '%'
     and v_r::text not like '%QA Ficticio%', '[QA-S03 api_termos_busca] F6 identities exposed';
  assert jsonb_array_length(public.rene_termos_busca_minhas_sugestoes((now() at time zone 'America/Manaus')::date - 10, 200) #> '{dados,itens}') = 4, '[QA-S03 api_termos_busca] F7 window';
  assert public.rene_termos_busca_minhas_sugestoes(null, 0) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S03 api_termos_busca] F8 limite 0';
  assert public.rene_termos_busca_minhas_sugestoes(null, 201) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S03 api_termos_busca] F8 limite 201';
  assert public.rene_termos_busca_minhas_sugestoes((now() at time zone 'America/Manaus')::date + 1, 10) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S03 api_termos_busca] F8 future';
  assert public.rene_termos_busca_minhas_sugestoes((now() at time zone 'America/Manaus')::date - 367, 10) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S03 api_termos_busca] F8 too old';

  -- G. René still cannot moderate; Observador/employee path unchanged.
  begin
    update public.estoque_termos_busca set status = 'aprovado', moderado_por = v_rene, moderado_em = now() where id = v_id;
    assert false, '[QA-S03 api_termos_busca] G1 René moderated';
  exception when sqlstate 'P0001' then
    assert sqlerrm = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL', '[QA-S03 api_termos_busca] G1 ' || sqlerrm;
  end;
  assert public.sugerir_termo_busca(v_sess, 'ZZQA-T2', 'termo do gerente qa') is not null, '[QA-S03 api_termos_busca] G2 employee suggestion path';

  -- H. Audit allowlist
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred
                     and exists (select 1 from jsonb_object_keys(parametros) k where k not in ('produto', 'termo', 'desde', 'limite'))), '[QA-S03 api_termos_busca] H1 audit keys';
  select count(*) into v_n from public.api_auditoria where id_credencial = v_cred and endpoint = 'termos_busca_sugerir' and resultado = 'ok';
  assert v_n = 4, '[QA-S03 api_termos_busca] H2 ok audit count ' || v_n;

  -- I. Decision D2.1: known catalog references are accepted even when out of
  --    stock; unknown references are rejected. (Placed last so the counts in
  --    B–H are unaffected.) ZZQA-T2B is known to the Linx barcode catalog but
  --    has no estoque_atual row (sold out); ZZQA-T2C only has search-term
  --    history, which is NOT a catalog source.
  insert into public.estoque_barcodes (codigo_barra, produto, cor_codigo, tamanho_key, tamanho_venda, desc_produto, cor_descricao_linx)
  values ('0QA T2B 000001', 'ZZQA-T2B', '0QA', 1, 'U', 'BERMUDA FICTICIA QA ESGOTADA', 'VERDE QA LINX');
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por, moderado_por, moderado_em)
  values ('ZZQA-T2C', 'termo historico qa', 'termo historico qa', 'aprovado', 'admin', v_ger, v_ger, now());
  assert not exists (select 1 from public.estoque_atual where produto in ('ZZQA-T2B', 'ZZQA-T2C'))
     and not exists (select 1 from public.estoque_barcodes where produto = 'ZZQA-T2C'), '[QA-S03 api_termos_busca] I0 fixture shape';

  v_r := public.rene_termos_busca_sugerir(' zzqa-t2b ', 'bermuda esgotada qa');
  assert (v_r ->> 'ok')::boolean and v_r #>> '{dados,produto}' = 'ZZQA-T2B' and v_r #>> '{dados,status}' = 'pendente', '[QA-S03 api_termos_busca] I1 out-of-stock known reference rejected: ' || v_r::text;
  assert exists (select 1 from public.estoque_termos_busca where produto = 'ZZQA-T2B' and termo = 'bermuda esgotada qa'
                 and status = 'pendente' and origem = 'sugestao' and sugerido_por = v_rene), '[QA-S03 api_termos_busca] I1 row shape';
  assert exists (select 1 from public.get_termos_busca_pendentes(v_sess) x where x.produto = 'ZZQA-T2B'), '[QA-S03 api_termos_busca] I1 not in moderation queue';
  assert public.rene_termos_busca_sugerir('ZZQA-T2B', 'Bermuda Esgotada QA') ->> 'erro' = 'TERMO_JA_PENDENTE', '[QA-S03 api_termos_busca] I2 duplicate on out-of-stock reference';

  select count(*) into v_n from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido';
  assert public.rene_termos_busca_sugerir('ZZQA-NAOEXISTE2', 'termo novo qa') ->> 'erro' = 'PRODUTO_NAO_ENCONTRADO', '[QA-S03 api_termos_busca] I3 unknown reference accepted';
  assert public.rene_termos_busca_sugerir('ZZQA-T2C', 'outro termo qa') ->> 'erro' = 'PRODUTO_NAO_ENCONTRADO', '[QA-S03 api_termos_busca] I4 term history treated as catalog';
  assert not exists (select 1 from public.estoque_termos_busca where produto in ('ZZQA-NAOEXISTE2') or (produto = 'ZZQA-T2C' and sugerido_por = v_rene)), '[QA-S03 api_termos_busca] I3 row written for unknown reference';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido') = v_n + 2, '[QA-S03 api_termos_busca] I5 unknown references audited';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido'
                 and parametros = '{"produto": "ZZQA-NAOEXISTE2", "termo": "termo novo qa"}'::jsonb), '[QA-S03 api_termos_busca] I5 audit parameters';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and endpoint = 'termos_busca_sugerir' and resultado = 'ok') = 5, '[QA-S03 api_termos_busca] I6 ok audit count';

  -- Employee behaviour unchanged: employees still have no catalog check.
  assert public.sugerir_termo_busca(v_sess, 'ZZQA-NAOEXISTE3', 'termo livre gerente qa') is not null, '[QA-S03 api_termos_busca] I7 employee path gained a catalog check';
end;
$$;

rollback;

-- =============================================================================
-- S04 — Slice 3 suite
-- Source: supabase/tests/api_vendas_desempenho.sql (sha256 74d50d86d8c9c69d)
-- =============================================================================
-- Verification for 20261130_501_add_rene_vendas_desempenho.sql (René API —
-- Slice 3, sales, conversion and individual performance). Run AFTER the
-- migration, as postgres in the QA SQL Editor. One transaction, rolled back.
-- (pecas_liquidas is a generated column.) Fictional data only: two fictional sellers (legal names deliberately
-- different from apelidos), fictional daily sales and atendimentos.
-- Expected SQL Editor result: "Success. No rows returned".
begin;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

-- One concluded (or other status) atendimento on a Manaus day, with outcomes.
create function pg_temp.atend(p_func uuid, p_dia date, p_status text, p_motivos text[], p_detalhe text default null)
returns uuid language plpgsql as $f$
declare
  v_id uuid;
  v_ts timestamptz := (p_dia::timestamp + time '15:00') at time zone 'America/Manaus';
  m text;
begin
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em, cancelado_em)
  values (p_func, p_func, false, p_status, v_ts - interval '20 minutes',
          case when p_status = 'concluido' then v_ts end, case when p_status = 'cancelado' then v_ts end)
  returning id into v_id;
  foreach m in array coalesce(p_motivos, '{}') loop
    insert into public.atendimento_clientes (id_atendimento, id_motivo, categoria, motivo_rotulo, detalhe)
    select v_id, am.id, am.categoria, am.rotulo, p_detalhe from public.atendimento_motivos am where am.codigo = m;
  end loop;
  return v_id;
end;
$f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000e001.' || repeat('P', 43);
  c_tok_v constant text := 'rene_qa_0000e002.' || repeat('Q', 43);
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_d1 date := (now() at time zone 'America/Manaus')::date - 1;
  v_d2 date := (now() at time zone 'America/Manaus')::date - 2;
  v_fil text := (select codigo_filial from public.api_config where id = 1);
  v_a uuid; v_b uuid; v_sess text; v_cred uuid;
  v_r jsonb; v_x jsonb; r record; v_i int; v_n int;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '[QA-S04 api_vendas_desempenho] 0 not the René QA environment';
  assert not exists (select 1 from public.atendimentos where status = 'concluido' and concluido_em > now() - interval '60 days'), '[QA-S04 api_vendas_desempenho] 0 QA already has recent atendimentos; expectations assume none';
  assert not exists (select 1 from public.vendas_diarias_loja where data_venda > v_hoje - 60), '[QA-S04 api_vendas_desempenho] 0 QA already has recent sales; expectations assume none';

  insert into public.funcionarios (nome, apelido, token_pin, cargo, codigo_vendedor_linx)
  values ('Nome Legal Ficticio A', 'QA Ficticio Vend A', '1357', 'Vendedor', 'QA901') returning id into v_a;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, codigo_vendedor_linx)
  values ('Nome Legal Ficticio B', 'QA Ficticio Vend B', '2468', 'Vendedor', 'QA902') returning id into v_b;
  select session_token into v_sess from public.verify_pin(v_a, '1357') where success;

  insert into public.vendas_diarias_loja (codigo_filial, data_venda, venda_liquida, tickets, pecas_brutas, pecas_troca, atualizado_em) values
    (v_fil, v_d1, 1000, 10, 25, 1, now()), (v_fil, v_d2, 500, 5, 10, 0, now());
  insert into public.vendas_diarias_vendedor (codigo_filial, data_venda, funcionario_id, codigo_vendedor_linx, venda_liquida, tickets, pecas_brutas, pecas_troca, atualizado_em) values
    (v_fil, v_d1, v_a, 'QA901', 600, 6, 15, 1, now()), (v_fil, v_d2, v_a, 'QA901', 300, 3, 6, 0, now()),
    (v_fil, v_d1, v_b, 'QA902', 200, 2, 5, 0, now());

  perform pg_temp.atend(v_a, v_d1, 'concluido', array['compra_pessoal', 'preco']);
  perform pg_temp.atend(v_a, v_d1, 'concluido', array['compra_presente']);
  perform pg_temp.atend(v_a, v_d2, 'concluido', array[]::text[]);
  perform pg_temp.atend(v_b, v_d2, 'concluido', array['so_olhando'], 'cliente ficticia telefone 0000-QA');
  perform pg_temp.atend(v_b, v_d1, 'cancelado', array[]::text[]);
  perform pg_temp.atend(v_a, v_hoje - 40, 'concluido', array['compra_pessoal']);
  perform pg_temp.atend(v_b, v_hoje, 'concluido', array['compra_pessoal']);

  v_cred := public.api_provisionar_credencial('rene_qa_0000e001', public.hash_session_token(c_tok), array['vendas', 'atendimentos', 'desempenho'], 'teste s3');
  perform public.api_provisionar_credencial('rene_qa_0000e002', public.hash_session_token(c_tok_v), array['vendas'], 'teste vendas');

  -- A. Scopes / grants
  for r in select unnest(array['public.rene_vendas_periodo(text,date,date)', 'public.rene_vendas_comparativo(text,boolean,integer)',
                               'public.rene_atendimentos_resumo(date,date)', 'public.rene_desempenho_individual(date,date)']) f loop
    assert has_function_privilege('anon', r.f, 'execute') and not has_function_privilege('authenticated', r.f, 'execute')
       and not has_function_privilege('service_role', r.f, 'execute'), '[QA-S04 api_vendas_desempenho] A1 grants ' || r.f;
  end loop;
  perform pg_temp.hdr(c_tok_v);
  assert public.rene_atendimentos_resumo(v_d2, v_d1) ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S04 api_vendas_desempenho] A2 vendas-only reached atendimentos';
  assert public.rene_desempenho_individual(v_d2, v_d1) ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S04 api_vendas_desempenho] A2 vendas-only reached desempenho';
  perform pg_temp.hdr(null);
  assert public.rene_vendas_periodo('mes') ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S04 api_vendas_desempenho] A3 no credential';
  perform pg_temp.hdr(c_tok);

  -- B. Sales per period: identical to the Portal helper, apelido only
  v_r := public.rene_vendas_periodo(null, v_d2, v_d1);
  assert (v_r ->> 'ok')::boolean, '[QA-S04 api_vendas_desempenho] B1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'data_fim,data_inicio,linhas', '[QA-S04 api_vendas_desempenho] B1 keys';
  assert pg_temp.chaves(v_r -> 'meta') = 'gerado_em,vendas_atualizado_em,versao_api' and v_r #> '{meta,vendas_atualizado_em}' <> 'null'::jsonb, '[QA-S04 api_vendas_desempenho] B1 meta';
  assert jsonb_array_length(v_r #> '{dados,linhas}') = 4, '[QA-S04 api_vendas_desempenho] B2 rows';
  assert pg_temp.chaves(v_r #> '{dados,linhas,0}') = 'pa,pecas_brutas,pecas_liquidas,pecas_troca,pm,ticket_medio,tickets,tipo,venda_liquida,vendedor', '[QA-S04 api_vendas_desempenho] B2 row keys';
  v_i := 0;
  for r in select m.*, f.apelido from public.vendas_metricas_intervalo(v_fil, v_d2, v_d1) with ordinality m left join public.funcionarios f on f.id = m.funcionario_id order by m.ordinality loop
    v_x := v_r #> array['dados', 'linhas', v_i::text];
    assert (v_x ->> 'venda_liquida')::numeric = r.venda_liquida and (v_x ->> 'tickets')::int = r.tickets
       and (v_x ->> 'pecas_liquidas')::int = r.pecas_liquidas and (v_x ->> 'ticket_medio')::numeric is not distinct from r.ticket_medio
       and (v_x ->> 'pa')::numeric is not distinct from r.pa and (v_x ->> 'pm')::numeric is not distinct from r.pm, '[QA-S04 api_vendas_desempenho] ' || (format('B3 row %s differs from helper', v_i));
    assert v_x ->> 'vendedor' = case when r.eh_total then 'Total da loja' when r.eh_outros then 'Outros' else r.apelido::text end, '[QA-S04 api_vendas_desempenho] B3 vendedor label';
    v_i := v_i + 1;
  end loop;
  assert (v_r #>> '{dados,linhas,0,vendedor}') = 'QA Ficticio Vend A' and (v_r #>> '{dados,linhas,0,venda_liquida}')::numeric = 900, '[QA-S04 api_vendas_desempenho] B4 top seller';
  assert (v_r #>> '{dados,linhas,3,tipo}') = 'total' and (v_r #>> '{dados,linhas,3,venda_liquida}')::numeric = 1500, '[QA-S04 api_vendas_desempenho] B4 store total';
  assert (v_r #>> '{dados,linhas,2,tipo}') = 'outros' and (v_r #>> '{dados,linhas,2,venda_liquida}')::numeric = 400, '[QA-S04 api_vendas_desempenho] B4 Outros';
  assert v_r::text not like '%Nome Legal%' and v_r::text not like '%' || v_a::text || '%' and v_r::text not like '%QA901%', '[QA-S04 api_vendas_desempenho] B5 legal name/id/linx code exposed';

  v_r := public.rene_vendas_periodo('mes');
  assert (v_r ->> 'ok')::boolean and (v_r #>> '{dados,data_inicio}')::date = date_trunc('month', v_hoje)::date and (v_r #>> '{dados,data_fim}')::date = v_hoje, '[QA-S04 api_vendas_desempenho] B6 preset mes';
  assert public.rene_vendas_periodo('semana') ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S04 api_vendas_desempenho] B7 unknown preset';
  assert public.rene_vendas_periodo('mes', v_d2, v_d1) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S04 api_vendas_desempenho] B7 preset + dates';
  assert public.rene_vendas_periodo(null, v_d1, v_d2) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S04 api_vendas_desempenho] B7 inverted';
  assert public.rene_vendas_periodo(null, v_hoje, v_hoje + 1) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S04 api_vendas_desempenho] B7 future';
  assert public.rene_vendas_periodo(null, v_hoje - 366, v_hoje) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S04 api_vendas_desempenho] B7 367 days';
  assert (public.rene_vendas_periodo(null, v_hoje - 365, v_hoje) ->> 'ok')::boolean, '[QA-S04 api_vendas_desempenho] B7 366 days allowed';
  assert public.rene_vendas_periodo(null, null, v_d1) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S04 api_vendas_desempenho] B7 half range';

  -- C. Year-over-year comparison: Portal windows, store totals
  v_r := public.rene_vendas_comparativo('mes', true, 2);
  assert (v_r ->> 'ok')::boolean and jsonb_array_length(v_r #> '{dados,janelas}') = 2, '[QA-S04 api_vendas_desempenho] C1 ' || v_r::text;
  assert (v_r #>> '{dados,janelas,0,anos_atras}')::int = 1 and (v_r #>> '{dados,janelas,1,anos_atras}')::int = 0, '[QA-S04 api_vendas_desempenho] C2 order';
  select j.data_inicio, j.data_fim into r from public.resolver_janelas_comparativo('mes', true, v_hoje, 2) j where j.anos_atras = 0;
  assert (v_r #>> '{dados,janelas,1,data_inicio}')::date = r.data_inicio and (v_r #>> '{dados,janelas,1,data_fim}')::date = r.data_fim, '[QA-S04 api_vendas_desempenho] C3 window';
  assert (v_r #>> '{dados,janelas,1,venda_liquida}')::numeric is not distinct from
         (select m.venda_liquida from public.vendas_metricas_intervalo(v_fil, r.data_inicio, r.data_fim) m where m.eh_total), '[QA-S04 api_vendas_desempenho] C4 value';
  assert public.rene_vendas_comparativo('mes', true, 11) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S04 api_vendas_desempenho] C5 anos 11';
  assert public.rene_vendas_comparativo(null) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S04 api_vendas_desempenho] C5 null periodo';
  assert public.rene_vendas_comparativo('mes', null) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S04 api_vendas_desempenho] C5 null incluir_hoje';

  -- D. Atendimento volumes, outcomes, conversion (approved Card #36 definition)
  v_r := public.rene_atendimentos_resumo(v_d2, v_d1);
  assert (v_r ->> 'ok')::boolean, '[QA-S04 api_vendas_desempenho] D1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'data_fim,data_inicio,loja,por_vendedor,resultados', '[QA-S04 api_vendas_desempenho] D1 keys';
  assert v_r #> '{dados,loja}' = '{"atendimentos":4,"clientes":4,"convertidos":2,"nao_convertidos":2,"conversao_percentual":50}'::jsonb, '[QA-S04 api_vendas_desempenho] D2 store ' || (v_r #> '{dados,loja}')::text;
  assert v_r #> '{dados,por_vendedor}' = jsonb_build_array(
      jsonb_build_object('vendedor', 'QA Ficticio Vend A', 'atendimentos', 3, 'clientes', 3, 'convertidos', 2, 'conversao_percentual', 67),
      jsonb_build_object('vendedor', 'QA Ficticio Vend B', 'atendimentos', 1, 'clientes', 1, 'convertidos', 0, 'conversao_percentual', 0)), '[QA-S04 api_vendas_desempenho] D3 per seller';
  assert jsonb_array_length(v_r #> '{dados,resultados}') = 4
     and (select sum((e ->> 'quantidade')::int) from jsonb_array_elements(v_r #> '{dados,resultados}') e) = 4
     and v_r #>> '{dados,resultados,0,categoria}' = 'convertido', '[QA-S04 api_vendas_desempenho] D4 outcomes';
  assert v_r::text not like '%telefone%' and v_r::text not like '%Nome Legal%' and v_r::text not like '%' || v_b::text || '%', '[QA-S04 api_vendas_desempenho] D5 customer free text / legal name exposed';
  assert (public.rene_atendimentos_resumo(v_hoje - 50, v_hoje) #>> '{dados,loja,atendimentos}')::int = 6, '[QA-S04 api_vendas_desempenho] D6 wider window (cancelled excluded)';
  assert (public.rene_atendimentos_resumo(v_hoje - 30, v_hoje - 30) #>> '{dados,loja,conversao_percentual}') is null
     and public.rene_atendimentos_resumo(v_hoje - 30, v_hoje - 30) #> '{dados,por_vendedor}' = '[]'::jsonb, '[QA-S04 api_vendas_desempenho] D7 empty window';
  -- Equivalence with the employee "today" summary + frontend formula.
  select count(distinct x.id_atendimento) as n_at, count(x.id_atendimento_cliente) as n_cl, count(*) filter (where x.categoria = 'convertido') as n_conv
    into r from public.get_atendimento_resumo_hoje(v_sess) x;
  v_r := public.rene_atendimentos_resumo(v_hoje, v_hoje);
  assert (v_r #>> '{dados,loja,atendimentos}')::bigint = r.n_at and (v_r #>> '{dados,loja,clientes}')::bigint = r.n_cl and r.n_conv = 1
     and (v_r #>> '{dados,loja,conversao_percentual}')::int = 100, '[QA-S04 api_vendas_desempenho] D8 differs from Portal today summary';
  assert public.rene_atendimentos_resumo(null, v_d1) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S04 api_vendas_desempenho] D9 missing date';

  -- E. Individual performance
  v_r := public.rene_desempenho_individual(v_d2, v_d1);
  assert (v_r ->> 'ok')::boolean, '[QA-S04 api_vendas_desempenho] E1 ' || v_r::text;
  assert jsonb_array_length(v_r #> '{dados,vendedores}') = 2, '[QA-S04 api_vendas_desempenho] E2 two sellers';
  v_x := v_r #> '{dados,vendedores,0}';
  assert pg_temp.chaves(v_x) = 'atendimentos,clientes,conversao_percentual,convertidos,pa,pecas_liquidas,pm,ticket_medio,tickets,venda_liquida,vendedor', '[QA-S04 api_vendas_desempenho] E3 keys';
  assert v_x ->> 'vendedor' = 'QA Ficticio Vend A' and (v_x ->> 'venda_liquida')::numeric = 900 and (v_x ->> 'atendimentos')::int = 3
     and (v_x ->> 'conversao_percentual')::int = 67, '[QA-S04 api_vendas_desempenho] E4 seller A';
  assert v_r #>> '{dados,vendedores,1,vendedor}' = 'QA Ficticio Vend B' and (v_r #>> '{dados,vendedores,1,venda_liquida}')::numeric = 200
     and (v_r #>> '{dados,vendedores,1,conversao_percentual}')::int = 0, '[QA-S04 api_vendas_desempenho] E5 seller B';
  assert v_r::text not like '%Outros%' and v_r::text not like '%Total da loja%' and v_r::text not like '%Nome Legal%', '[QA-S04 api_vendas_desempenho] E6 non-individual rows / legal names';

  -- F. Audit
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'vendas_periodo' and resultado = 'ok'
                 and parametros = jsonb_build_object('periodo', null, 'data_inicio', v_d2, 'data_fim', v_d1) and linhas = 4), '[QA-S04 api_vendas_desempenho] F1 audit vendas';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'vendas_periodo' and resultado = 'parametro_invalido'
                 and parametros ->> 'periodo' = 'semana'), '[QA-S04 api_vendas_desempenho] F2 invalid audited';
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred
                     and exists (select 1 from jsonb_object_keys(parametros) k where k not in ('periodo', 'data_inicio', 'data_fim', 'incluir_hoje', 'anos'))), '[QA-S04 api_vendas_desempenho] F3 audit keys';
end;
$$;

rollback;

-- =============================================================================
-- S05 — Slice 4 suite
-- Source: supabase/tests/api_checklist.sql (sha256 a3aeb3ab8194930e)
-- =============================================================================
-- Verification for 20261201_101_add_rene_checklist.sql (René API — Slice 4,
-- checklist compliance). Run AFTER the migration, as postgres in the QA SQL
-- Editor. One transaction, rolled back. Fictional data only: two fictional
-- sellers, one fictional manager, ten fictional atendimentos covering every
-- category. Expected SQL Editor result: "Success. No rows returned".
begin;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

create function pg_temp.atend(p_func uuid, p_dia date, p_obrigatorio boolean default null, p_motivo text default null, p_status text default 'concluido')
returns uuid language plpgsql as $f$
declare
  v_id uuid;
  v_ts timestamptz := (p_dia::timestamp + time '15:00') at time zone 'America/Manaus';
begin
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em, cancelado_em,
                                   checklist_obrigatorio, checklist_decisao_motivo, checklist_decisao_em, checklist_politica_no_momento)
  values (p_func, p_func, false, p_status, v_ts - interval '20 minutes',
          case when p_status = 'concluido' then v_ts end, case when p_status = 'cancelado' then v_ts end,
          p_obrigatorio, p_motivo, case when p_obrigatorio is not null then v_ts - interval '5 minutes' end,
          case when p_obrigatorio is not null then 'periodic_verification' end)
  returning id into v_id;
  return v_id;
end;
$f$;

create function pg_temp.ck(p_atend uuid, p_func uuid, p_ator uuid, p_validado boolean, p_respostas jsonb default null)
returns void language sql as $f$
  insert into public.atendimento_checklists (id_atendimento, id_funcionario, versao, respostas, id_funcionario_ator, checklist_validado)
  values (p_atend, p_func, 2, coalesce(p_respostas,
    '[{"codigo":"conferir_provador","concluido":true},{"codigo":"arrumar_devolver_pecas","concluido":true},{"codigo":"verificar_loja","concluido":true}]'::jsonb),
    p_ator, p_validado);
$f$;

create function pg_temp.pend(p_atend uuid, p_func uuid, p_adiado timestamptz, p_resolvido timestamptz, p_tipo text)
returns void language sql as $f$
  insert into public.checklist_pendencias (id_atendimento, id_funcionario, checklist_versao, politica_no_momento, status, adiado_em, resolvido_em, tipo_resolucao)
  values (p_atend, p_func, 2, 'defer_allowed', case when p_resolvido is null then 'pending' else 'resolved' end, p_adiado, p_resolvido, p_tipo);
$f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000f001.' || repeat('R', 43);
  c_tok_s constant text := 'rene_qa_0000f002.' || repeat('S', 43);
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_d1 date := (now() at time zone 'America/Manaus')::date - 1;
  v_t0 timestamptz := ((now() at time zone 'America/Manaus')::date - 1 + time '15:00') at time zone 'America/Manaus';
  v_a uuid; v_b uuid; v_g uuid; v_x uuid; v_cred uuid;
  v_r jsonb;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '[QA-S05 api_checklist] 0 not the René QA environment';
  assert not exists (select 1 from public.atendimentos where status = 'concluido' and concluido_em > now() - interval '60 days'), '[QA-S05 api_checklist] 0 QA has recent atendimentos';
  assert not exists (select 1 from public.checklist_pendencias where status = 'pending'), '[QA-S05 api_checklist] 0 QA has open pendencias';

  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio A', 'QA Ficticio Ck A', '1111', 'Vendedor') returning id into v_a;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio B', 'QA Ficticio Ck B', '2222', 'Vendedor') returning id into v_b;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio G', 'QA Ficticio Ck G', '3333', 'Gerente') returning id into v_g;

  -- Seller A
  v_x := pg_temp.atend(v_a, v_d1); perform pg_temp.ck(v_x, v_a, v_a, true);                       -- concluido_no_fechamento
  v_x := pg_temp.atend(v_a, v_d1); perform pg_temp.ck(v_x, v_a, null, true);                      -- concluido_no_fechamento (historical actor null)
  v_x := pg_temp.atend(v_a, v_d1); perform pg_temp.ck(v_x, v_a, v_g, true);                       -- concluido_pela_gestao
  v_x := pg_temp.atend(v_a, v_d1); perform pg_temp.ck(v_x, v_a, v_g, false,
    '[{"codigo":"conferir_provador","concluido":true},{"codigo":"arrumar_devolver_pecas","concluido":false},{"codigo":"verificar_loja","concluido":false}]');  -- excecao
  v_x := pg_temp.atend(v_a, v_d1); perform pg_temp.pend(v_x, v_a, v_t0, v_t0 + interval '3 hours', 'fechamento_atendimento');
  -- Seller B
  v_x := pg_temp.atend(v_b, v_d1); perform pg_temp.pend(v_x, v_b, v_t0, v_t0 + interval '5 hours', 'checklist_avulso');
  v_x := pg_temp.atend(v_b, v_d1); perform pg_temp.pend(v_x, v_b, v_t0, null, null);              -- adiado_pendente
  perform pg_temp.atend(v_b, v_d1, false, 'nao_selecionado');                                     -- dispensado
  perform pg_temp.atend(v_b, v_d1);                                                               -- sem_registro
  v_x := pg_temp.atend(v_b, v_d1, true, 'sorteio'); perform pg_temp.ck(v_x, v_b, v_b, true);      -- concluido_no_fechamento (sampled)
  -- Outside the window / not concluded
  perform pg_temp.atend(v_a, v_hoje - 20);
  perform pg_temp.atend(v_b, v_d1, null, null, 'cancelado');

  insert into public.checklist_conclusoes_avulsas (id_funcionario, id_funcionario_ator, versao, respostas, completado_em)
  values (v_b, v_b, 2, '[]'::jsonb, v_t0 + interval '5 hours');
  insert into public.checklist_policy_eventos (politica_anterior, politica_nova, id_funcionario_ator, criado_em)
  values ('required', 'periodic_verification', v_g, v_t0);

  v_cred := public.api_provisionar_credencial('rene_qa_0000f001', public.hash_session_token(c_tok), array['checklist'], 'teste checklist');
  perform public.api_provisionar_credencial('rene_qa_0000f002', public.hash_session_token(c_tok_s), array['status'], 'teste status');

  -- A. Grants / scope
  assert has_function_privilege('anon', 'public.rene_checklist_conformidade(date,date)', 'execute')
     and not has_function_privilege('authenticated', 'public.rene_checklist_conformidade(date,date)', 'execute')
     and not has_function_privilege('anon', 'public.api_checklist_classificacao(date,date)', 'execute'), '[QA-S05 api_checklist] A1 grants';
  perform pg_temp.hdr(c_tok_s);
  assert public.rene_checklist_conformidade(v_d1, v_d1) ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S05 api_checklist] A2 scope';
  perform pg_temp.hdr(c_tok);

  -- B. Store metrics
  v_r := public.rene_checklist_conformidade(v_d1, v_d1);
  assert (v_r ->> 'ok')::boolean, '[QA-S05 api_checklist] B1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'data_fim,data_inicio,itens_nao_confirmados_em_excecoes,loja,mudancas_politica,politica_atual,por_vendedor', '[QA-S05 api_checklist] B1 keys';
  assert (v_r #>> '{dados,loja,atendimentos_concluidos}')::int = 10, '[QA-S05 api_checklist] B2 concluded count';
  assert v_r #> '{dados,loja,categorias}' = '{"concluido_no_fechamento":3,"concluido_pela_gestao":1,"excecao_gestao_sem_validacao":1,
      "adiado_resolvido_no_fechamento":1,"adiado_resolvido_avulso":1,"adiado_pendente":1,"dispensado_verificacao_periodica":1,"sem_registro":1}'::jsonb,
      '[QA-S05 api_checklist] B3 categories ' || (v_r #> '{dados,loja,categorias}')::text;
  assert v_r #> '{dados,loja,verificacao_periodica}' = '{"sorteio":1,"gap_maximo":0,"pos_obrigatorio":0,"nao_selecionado":1}'::jsonb, '[QA-S05 api_checklist] B4 sampling';
  assert (v_r #>> '{dados,loja,adiamentos_resolvidos,quantidade}')::int = 2
     and (v_r #>> '{dados,loja,adiamentos_resolvidos,horas_mediana}')::numeric = 4.0
     and (v_r #>> '{dados,loja,adiamentos_resolvidos,horas_maximo}')::numeric = 5.0, '[QA-S05 api_checklist] B5 deferral latency';
  assert (v_r #>> '{dados,loja,pendencias_abertas_agora,quantidade}')::int = 1
     and (v_r #>> '{dados,loja,pendencias_abertas_agora,horas_mais_antiga}')::numeric >= 0, '[QA-S05 api_checklist] B6 open pendencias';
  assert (v_r #>> '{dados,loja,checklists_avulsos}')::int = 1, '[QA-S05 api_checklist] B7 standalone completions';
  assert not exists (select 1 from jsonb_each(v_r #> '{dados,loja}') e where e.key in ('conformidade', 'conformidade_percentual', 'compliance')), '[QA-S05 api_checklist] B8 single compliance score';

  -- C. Per employee
  assert jsonb_array_length(v_r #> '{dados,por_vendedor}') = 2, '[QA-S05 api_checklist] C1 employees';
  assert v_r #>> '{dados,por_vendedor,0,vendedor}' = 'QA Ficticio Ck A' and (v_r #>> '{dados,por_vendedor,0,atendimentos_concluidos}')::int = 5
     and (v_r #>> '{dados,por_vendedor,0,categorias,concluido_no_fechamento}')::int = 2
     and (v_r #>> '{dados,por_vendedor,0,categorias,excecao_gestao_sem_validacao}')::int = 1
     and (v_r #>> '{dados,por_vendedor,0,pendencias_abertas_agora}')::int = 0, '[QA-S05 api_checklist] C2 seller A';
  assert v_r #>> '{dados,por_vendedor,1,vendedor}' = 'QA Ficticio Ck B' and (v_r #>> '{dados,por_vendedor,1,atendimentos_concluidos}')::int = 5
     and (v_r #>> '{dados,por_vendedor,1,categorias,sem_registro}')::int = 1
     and (v_r #>> '{dados,por_vendedor,1,pendencias_abertas_agora}')::int = 1
     and (v_r #>> '{dados,por_vendedor,1,checklists_avulsos}')::int = 1, '[QA-S05 api_checklist] C3 seller B';
  assert pg_temp.chaves(v_r #> '{dados,por_vendedor,0}') = 'atendimentos_concluidos,categorias,checklists_avulsos,pendencias_abertas_agora,vendedor', '[QA-S05 api_checklist] C4 keys';

  -- D. Items, policy, privacy
  assert v_r #> '{dados,itens_nao_confirmados_em_excecoes}' @> jsonb_build_array(
           jsonb_build_object('versao', 2, 'codigo', 'arrumar_devolver_pecas', 'quantidade', 1),
           jsonb_build_object('versao', 2, 'codigo', 'verificar_loja', 'quantidade', 1))
     and jsonb_array_length(v_r #> '{dados,itens_nao_confirmados_em_excecoes}') = 2
     and v_r #>> '{dados,itens_nao_confirmados_em_excecoes,0,titulo}' is not null, '[QA-S05 api_checklist] D1 unconfirmed items';
  assert jsonb_array_length(v_r #> '{dados,mudancas_politica}') = 1
     and v_r #>> '{dados,mudancas_politica,0,anterior}' = 'required' and v_r #>> '{dados,mudancas_politica,0,nova}' = 'periodic_verification'
     and pg_temp.chaves(v_r #> '{dados,mudancas_politica,0}') = 'anterior,em,nova', '[QA-S05 api_checklist] D2 policy changes (no actor)';
  assert v_r #>> '{dados,politica_atual}' = (select policy from public.checklist_config where id = 1), '[QA-S05 api_checklist] D3 current policy';
  assert v_r::text not like '%Nome Legal%' and v_r::text not like '%' || v_g::text || '%' and v_r::text not like '%Ck G%', '[QA-S05 api_checklist] D4 manager identity / legal names exposed';

  -- E. Windows and validation
  assert (public.rene_checklist_conformidade(v_hoje - 30, v_hoje) #>> '{dados,loja,atendimentos_concluidos}')::int = 11, '[QA-S05 api_checklist] E1 wider window';
  assert (public.rene_checklist_conformidade(v_hoje - 5, v_hoje - 5) #>> '{dados,loja,atendimentos_concluidos}')::int = 0, '[QA-S05 api_checklist] E2 empty window';
  assert public.rene_checklist_conformidade(v_d1, null) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S05 api_checklist] E3 half range';
  assert public.rene_checklist_conformidade(v_hoje, v_hoje + 1) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S05 api_checklist] E3 future';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'checklist_conformidade' and resultado = 'ok' and linhas = 10), '[QA-S05 api_checklist] E4 audit';
end;
$$;

rollback;

-- =============================================================================
-- S06 — Slice 5 suite
-- Source: supabase/tests/api_operacoes.sql (sha256 6da52b5a5ca25f03)
-- =============================================================================
-- Verification for 20261201_201_add_rene_operacoes.sql (René API — Slice 5,
-- operations). Run AFTER the migration, as postgres in the QA SQL Editor.
-- One transaction, rolled back. Fictional data only (fictional employees,
-- Escala publication for the current month, Lista da Vez, check-ins,
-- Limpeza, Organização). Includes verbatim pre-refactor copies of
-- get_escala_periodo (20261130_201) and get_lista_vez_estado (20260923_001)
-- for old-vs-new equivalence. Expected: "Success. No rows returned".
begin;

create function pg_temp.old_get_escala_periodo(p_session_token text, p_data_inicio date, p_data_fim date)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_caller_gestao boolean;
  v_pode_ver_gestao boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_data_fim < p_data_inicio or p_data_fim - p_data_inicio > 31 then
    raise exception using errcode = 'P0001', message = 'INTERVALO_INVALIDO';
  end if;

  select f.escala_grupo_gestao into v_caller_gestao
  from public.funcionarios f
  where f.id = v_ctx.id_funcionario;

  v_pode_ver_gestao := (v_ctx.cargo = 'Administrador' or coalesce(v_caller_gestao, false));

  return query
  select
    d.dia::date,
    f.id,
    f.nome::text,
    f.apelido::text,
    case
      when e.status = 'folga' then 'folga'
      when e.status = 'ferias' then 'ferias'
      when e.status = 'trabalho'
        then public.escala_classificar_turno(e.hora_inicio, e.hora_fim, h.abertura, h.fechamento)
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_inicio end as hora_inicio,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_fim end as hora_fim,
    fer.nome as feriado_nome,
    fer.abrangencia as feriado_abrangencia
  from generate_series(p_data_inicio, p_data_fim, interval '1 day') as d(dia)
  cross join public.funcionarios f
  cross join lateral public.loja_horario_do_dia(d.dia::date) h
  left join public.feriados fer on fer.data = d.dia::date
  left join public.escala_publicacoes ep
    on ep.mes_referencia = date_trunc('month', d.dia)::date and ep.ativa = true
  left join public.escala_entradas e
    on e.id_publicacao = ep.id and e.id_funcionario = f.id and e.data = d.dia::date
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.cargo <> 'Observador'
    and f.cargo <> 'Assistente'
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

create function pg_temp.old_get_lista_vez_estado(
  p_session_token text
)
returns table (
  id_funcionario uuid,
  nome text,
  status text,
  ordem int,
  iniciado_em timestamptz,
  id_atendimento uuid,
  id_funcionario_iniciador uuid,
  prazo_provisorio_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_dia date;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_dia := (now() at time zone 'America/Manaus')::date;

  return query
    select
      f.id_funcionario,
      coalesce(nullif(btrim(fu.apelido::text), ''), fu.nome::text) as nome,
      case
        when f.disponivel then 'disponivel'
        when a.status = 'finalizando' then 'finalizando'
        else 'em_atendimento'
      end as status,
      case
        when f.disponivel then
          row_number() over (partition by f.disponivel order by f.posicao asc)::int
        else null
      end as ordem,
      case when a.status = 'ativo' then a.iniciado_em else null end as iniciado_em,
      case when a.status in ('ativo', 'finalizando') then a.id else null end as id_atendimento,
      case when a.status = 'ativo' then a.id_funcionario_iniciador else null end
        as id_funcionario_iniciador,
      case
        when a.status = 'ativo' then
          a.iniciado_em + make_interval(
            secs => case when a.id_funcionario_iniciador <> a.id_funcionario then 60 else 20 end
          )
        else null
      end as prazo_provisorio_em
    from public.lista_vez_fila f
    join public.funcionarios fu on fu.id = f.id_funcionario
    left join public.atendimentos a
      on a.id_funcionario = f.id_funcionario and a.status in ('ativo', 'finalizando')
    where f.dia_manaus = v_dia
      and f.na_fila = true
    order by f.disponivel desc, f.posicao asc;
end;
$$;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

create function pg_temp.erro_de(p_sql text)
returns text language plpgsql as $f$
begin
  execute p_sql;
  return null;
exception when others then
  return sqlerrm;
end;
$f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000a501.' || repeat('T', 43);
  c_tok_e constant text := 'rene_qa_0000a502.' || repeat('U', 43);
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_mes date := date_trunc('month', (now() at time zone 'America/Manaus')::date)::date;
  v_dom date := (now() at time zone 'America/Manaus')::date - extract(dow from (now() at time zone 'America/Manaus')::date)::integer;
  v_v1 uuid; v_v2 uuid; v_v3 uuid; v_g uuid; v_obs uuid; v_rene uuid; v_pub uuid;
  v_s1 text; v_sg text; v_cred uuid;
  v_r jsonb; v_a text[]; v_b text[]; r record; v_ini date; v_fim date;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '[QA-S06 api_operacoes] 0 not the René QA environment';
  assert not exists (select 1 from public.escala_publicacoes where ativa and mes_referencia = v_mes), '[QA-S06 api_operacoes] 0 QA already has an active Escala for this month';
  assert not exists (select 1 from public.lista_vez_fila where dia_manaus = v_hoje), '[QA-S06 api_operacoes] 0 QA Lista da Vez not empty today';
  assert not exists (select 1 from public.limpeza_atribuicoes where data between v_hoje - 1 and v_hoje), '[QA-S06 api_operacoes] 0 QA has Limpeza assignments';
  assert not exists (select 1 from public.estoque_organizacao_atribuicoes where semana_inicio = v_dom), '[QA-S06 api_operacoes] 0 QA has Organização this week';
  select id into v_rene from public.funcionarios where cargo = 'Assistente';

  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio V1', 'QA Op V1', '4101', 'Vendedor') returning id into v_v1;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, escala_grupo_gestao) values ('Nome Legal Ficticio V2', 'QA Op V2', '4102', 'Vendedor', true) returning id into v_v2;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio V3', 'QA Op V3', '4103', 'Caixa') returning id into v_v3;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, escala_grupo_gestao) values ('Nome Legal Ficticio G', 'QA Op G', '4104', 'Gerente', true) returning id into v_g;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio Obs', 'QA Op Obs', '4105', 'Observador') returning id into v_obs;
  select session_token into v_s1 from public.verify_pin(v_v1, '4101') where success;
  select session_token into v_sg from public.verify_pin(v_g, '4104') where success;

  -- Escala: current month published; V1 works / folga, V2 (Gestão) works.
  insert into public.escala_publicacoes (mes_referencia, publicado_por, ativa, publicado_em) values (v_mes, v_g, true, now()) returning id into v_pub;
  insert into public.escala_entradas (id_publicacao, id_funcionario, data, status, hora_inicio, hora_fim) values
    (v_pub, v_v1, v_hoje, 'trabalho', '10:00', '18:00'),
    (v_pub, v_v2, v_hoje, 'trabalho', '12:00', '20:00'),
    (v_pub, v_v3, v_hoje, 'ferias', null, null);

  -- Lista da Vez today: V1 available #1, V3 available #2, V2 in an active atendimento.
  insert into public.lista_vez_fila (id_funcionario, dia_manaus, posicao, disponivel, na_fila) values
    (v_v1, v_hoje, 1, true, true), (v_v3, v_hoje, 2, true, true), (v_v2, v_hoje, 3, false, true);
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em)
  values (v_v2, v_v2, false, 'ativo', now() - interval '5 minutes');
  insert into public.lista_vez_eventos (id_funcionario, dia_manaus, tipo, id_funcionario_ator) values (v_v3, v_hoje, 'remocao_admin', v_g);

  -- Check-ins (one per employee per Manaus day).
  insert into public.turno_presenca (id_funcionario, checked_in_at) values
    (v_v1, now()), (v_v2, now() - interval '1 day'), (v_obs, now());

  -- Limpeza: yesterday pending (late) + conflict; today done + no candidate.
  insert into public.limpeza_atribuicoes (data, turno, tarefa, funcionario_id, origem, bloqueada, status, conflito_motivo, concluido_por, concluido_em) values
    (v_hoje - 1, 'manha', 'varrer', v_v1, 'automatica', false, 'pendente', null, null, null),
    (v_hoje - 1, 'tarde', 'varrer', v_v2, 'automatica', false, 'conflito', 'motivo ficticio', null, null),
    (v_hoje, 'manha', 'varrer', v_v1, 'manual', false, 'concluida', null, v_v1, now()),
    (v_hoje, 'tarde', 'passar_pano', null, 'automatica', false, 'sem_candidato', null, null, null);

  -- Organização this week.
  insert into public.estoque_organizacao_atribuicoes (semana_inicio, funcionario_id, numero_estante, prateleiras_concluidas, origem, concluido_por, concluido_em) values
    (v_dom, v_v1, 1, 5, 'automatica', v_v1, now()), (v_dom, v_v2, 2, 2, 'automatica', null, null);

  v_cred := public.api_provisionar_credencial('rene_qa_0000a501', public.hash_session_token(c_tok), array['escala', 'operacoes'], 'teste s5');
  perform public.api_provisionar_credencial('rene_qa_0000a502', public.hash_session_token(c_tok_e), array['escala'], 'teste escala');

  -- Q. Refactored employee RPCs identical to verbatim pre-refactor copies.
  for r in select * from (values (v_s1), (v_sg)) v(s) loop
    for v_ini, v_fim in select x, y from (values (v_hoje - 3, v_hoje + 3), (v_mes, v_mes + 31), (v_hoje, v_hoje), (v_hoje - 40, v_hoje - 20)) w(x, y) loop
      select coalesce(array_agg(o::text order by o.ordinality), '{}') into v_a from pg_temp.old_get_escala_periodo(r.s, v_ini, v_fim) with ordinality o;
      select coalesce(array_agg(o::text order by o.ordinality), '{}') into v_b from public.get_escala_periodo(r.s, v_ini, v_fim) with ordinality o;
      assert v_a = v_b and cardinality(v_a) > 0, '[QA-S06 api_operacoes] ' || (format('Q1 get_escala_periodo differs %s..%s', v_ini, v_fim));
    end loop;
    select coalesce(array_agg(o::text order by o.ordinality), '{}') into v_a from pg_temp.old_get_lista_vez_estado(r.s) with ordinality o;
    select coalesce(array_agg(o::text order by o.ordinality), '{}') into v_b from public.get_lista_vez_estado(r.s) with ordinality o;
    assert v_a = v_b and cardinality(v_a) = 3, '[QA-S06 api_operacoes] Q2 get_lista_vez_estado differs';
  end loop;
  assert pg_temp.erro_de(format('select * from public.get_escala_periodo(%L, %L, %L)', v_s1, v_hoje, v_hoje + 40)) = 'INTERVALO_INVALIDO', '[QA-S06 api_operacoes] Q3 interval rule';
  assert pg_temp.erro_de('select * from public.get_escala_periodo(''x'', current_date, current_date)') = 'INVALID_SESSION', '[QA-S06 api_operacoes] Q3 session';
  assert pg_temp.erro_de('select * from public.get_lista_vez_estado(''x'')') = 'INVALID_SESSION', '[QA-S06 api_operacoes] Q3 session lista';
  -- Non-Gestão session does not see the Gestão group; René does.
  assert not exists (select 1 from public.get_escala_periodo(v_s1, v_hoje, v_hoje) where id_funcionario = v_v2), '[QA-S06 api_operacoes] Q4 Gestão visible to non-Gestão';
  assert (select prosecdef and provolatile = 's' and array_to_string(proconfig, ',') = 'search_path=public' and proacl::text = '{postgres=X/postgres,anon=X/postgres}'
          from pg_proc where oid = 'public.get_lista_vez_estado(text)'::regprocedure), '[QA-S06 api_operacoes] Q5 get_lista_vez_estado contract';
  assert (select prosecdef and provolatile = 's' and array_to_string(proconfig, ',') = 'search_path=public' and proacl::text = '{postgres=X/postgres,anon=X/postgres}'
          from pg_proc where oid = 'public.get_escala_periodo(text,date,date)'::regprocedure), '[QA-S06 api_operacoes] Q5 get_escala_periodo contract';

  -- A. Grants and scopes
  for r in select unnest(array['public.rene_escala(date,date)', 'public.rene_presenca(date,date)', 'public.rene_lista_vez(date)',
                               'public.rene_limpeza(date,date)', 'public.rene_organizacao(date)', 'public.rene_operacoes_controles()']) f loop
    assert has_function_privilege('anon', r.f, 'execute') and not has_function_privilege('authenticated', r.f, 'execute'), '[QA-S06 api_operacoes] A1 ' || r.f;
  end loop;
  assert not has_function_privilege('anon', 'public.escala_periodo_dados(date,date,boolean)', 'execute')
     and not has_function_privilege('anon', 'public.lista_vez_estado_dados()', 'execute'), '[QA-S06 api_operacoes] A1 internal executable';
  perform pg_temp.hdr(c_tok_e);
  assert public.rene_limpeza(v_hoje - 1, v_hoje) ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S06 api_operacoes] A2 escala-only reached operacoes';
  perform pg_temp.hdr(c_tok);

  -- B. Escala
  v_r := public.rene_escala(v_hoje, v_hoje);
  assert (v_r ->> 'ok')::boolean, '[QA-S06 api_operacoes] B1 ' || v_r::text;
  assert pg_temp.chaves(v_r #> '{dados,itens,0}') = 'data,feriado,hora_fim,hora_inicio,secao,vendedor', '[QA-S06 api_operacoes] B1 keys';
  assert exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'vendedor' = 'QA Op V1' and i ->> 'hora_inicio' = '10:00:00'
                 and i ->> 'secao' = (select e.secao from public.escala_periodo_dados(v_hoje, v_hoje, true) e where e.id_funcionario = v_v1)), '[QA-S06 api_operacoes] B2 V1 shift';
  assert exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'vendedor' = 'QA Op V2' and i -> 'hora_inicio' = 'null'::jsonb), '[QA-S06 api_operacoes] B3 Gestão included, hours withheld';
  assert exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'vendedor' = 'QA Op V3' and i ->> 'secao' = 'ferias'), '[QA-S06 api_operacoes] B4 ferias';
  assert not exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'vendedor' in ('QA Op Obs', 'René')), '[QA-S06 api_operacoes] B5 Observador/Assistente listed';
  assert v_r::text not like '%Nome Legal%' and v_r::text not like '%' || v_v1::text || '%', '[QA-S06 api_operacoes] B6 legal name / id exposed';
  assert jsonb_array_length(v_r #> '{dados,meses_publicados}') = 1, '[QA-S06 api_operacoes] B7 published month';
  assert (select array_agg(i ->> 'vendedor' order by n) from jsonb_array_elements(v_r #> '{dados,itens}') with ordinality e(i, n)) =
         (select array_agg(x order by x) from (select i ->> 'vendedor' x from jsonb_array_elements(v_r #> '{dados,itens}') i) s), '[QA-S06 api_operacoes] B8 apelido order';
  assert public.rene_escala(v_hoje, v_hoje + 31) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S06 api_operacoes] B9 32 days';
  assert public.rene_escala(v_hoje + 60, v_hoje + 63) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S06 api_operacoes] B9 too far ahead';
  assert (public.rene_escala(v_hoje + 30, v_hoje + 31) ->> 'ok')::boolean, '[QA-S06 api_operacoes] B9 future month allowed';

  -- C. Attendance check-ins
  v_r := public.rene_presenca(v_hoje - 1, v_hoje);
  assert (v_r ->> 'ok')::boolean and jsonb_array_length(v_r #> '{dados,itens}') = 2, '[QA-S06 api_operacoes] C1 ' || v_r::text;
  assert pg_temp.chaves(v_r #> '{dados,itens,0}') = 'data,primeiro_registro_em,registros,ultimo_registro_em,vendedor', '[QA-S06 api_operacoes] C2 keys';
  assert not exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'vendedor' = 'QA Op Obs'), '[QA-S06 api_operacoes] C3 Observador listed';
  assert public.rene_presenca(v_hoje, v_hoje + 1) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S06 api_operacoes] C4 future';

  -- D. Lista da Vez
  v_r := public.rene_lista_vez(null);
  assert (v_r ->> 'ok')::boolean, '[QA-S06 api_operacoes] D1 ' || v_r::text;
  assert (select array_agg(i ->> 'vendedor' order by n) from jsonb_array_elements(v_r #> '{dados,estado_atual}') with ordinality e(i, n)) = array['QA Op V1', 'QA Op V3', 'QA Op V2'], '[QA-S06 api_operacoes] D2 order';
  assert v_r #>> '{dados,estado_atual,0,status}' = 'disponivel' and (v_r #>> '{dados,estado_atual,1,ordem}')::int = 2
     and v_r #>> '{dados,estado_atual,2,status}' = 'em_atendimento' and v_r #> '{dados,estado_atual,2,em_atendimento_desde}' <> 'null'::jsonb, '[QA-S06 api_operacoes] D3 status';
  assert pg_temp.chaves(v_r #> '{dados,estado_atual,0}') = 'em_atendimento_desde,ordem,status,vendedor', '[QA-S06 api_operacoes] D4 keys (no atendimento ids)';
  assert jsonb_array_length(v_r #> '{dados,eventos}') = 1 and v_r #>> '{dados,eventos,0,tipo}' = 'remocao_admin'
     and pg_temp.chaves(v_r #> '{dados,eventos,0}') = 'em,tipo,vendedor', '[QA-S06 api_operacoes] D5 events without actor';
  assert v_r::text not like '%QA Op G%', '[QA-S06 api_operacoes] D5 actor exposed';
  v_r := public.rene_lista_vez(v_hoje - 1);
  assert v_r #> '{dados,estado_atual}' = 'null'::jsonb and v_r #> '{dados,eventos}' = '[]'::jsonb, '[QA-S06 api_operacoes] D6 past day';
  assert public.rene_lista_vez(v_hoje + 1) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S06 api_operacoes] D7 future';

  -- E. Limpeza
  v_r := public.rene_limpeza(v_hoje - 1, v_hoje);
  assert (v_r ->> 'ok')::boolean, '[QA-S06 api_operacoes] E1 ' || v_r::text;
  assert v_r #> '{dados,resumo}' = '{"total":4,"concluidas":1,"pendentes":1,"atrasadas":1,"conflitos":1,"sem_candidato":1,"requer_atencao":3}'::jsonb, '[QA-S06 api_operacoes] E2 summary ' || (v_r #> '{dados,resumo}')::text;
  assert v_r #>> '{dados,itens,0,vendedor}' = 'QA Op V1' and (v_r #>> '{dados,itens,0,atrasada}')::boolean, '[QA-S06 api_operacoes] E3 late item first';
  assert exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'status' = 'concluida' and i ->> 'concluido_por' = 'QA Op V1'), '[QA-S06 api_operacoes] E4 completion';
  assert v_r::text not like '%motivo ficticio%' and v_r::text not like '%Nome Legal%', '[QA-S06 api_operacoes] E5 conflict free text / legal name exposed';
  assert public.rene_limpeza(v_hoje - 62, v_hoje) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S06 api_operacoes] E6 63 days';

  -- F. Organização
  v_r := public.rene_organizacao(v_dom);
  assert (v_r ->> 'ok')::boolean, '[QA-S06 api_operacoes] F1 ' || v_r::text;
  assert v_r #> '{dados,resumo}' = '{"estantes":2,"estantes_concluidas":1,"prateleiras_concluidas":7,"prateleiras_total":10}'::jsonb, '[QA-S06 api_operacoes] F2 summary';
  assert v_r #>> '{dados,itens,0,vendedor}' = 'QA Op V1' and (v_r #>> '{dados,itens,0,concluida}')::boolean and (v_r #>> '{dados,itens,1,estante}')::int = 2, '[QA-S06 api_operacoes] F3 rows';
  assert public.rene_organizacao(v_dom + 1) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S06 api_operacoes] F4 not Sunday';

  -- G. Controls
  v_r := public.rene_operacoes_controles();
  assert (v_r ->> 'ok')::boolean, '[QA-S06 api_operacoes] G1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'checklist,data,escala,estoque_atualizado_em,falhas_sincronizacao_abertas,limpeza_hoje,lista_vez,presenca_hoje', '[QA-S06 api_operacoes] G1 keys';
  assert (v_r #>> '{dados,escala,mes_atual_publicado}')::boolean and (v_r #>> '{dados,lista_vez,na_fila}')::int = 3
     and (v_r #>> '{dados,lista_vez,disponiveis}')::int = 2 and (v_r #>> '{dados,presenca_hoje}')::int = 1
     and (v_r #>> '{dados,limpeza_hoje,total}')::int = 2 and (v_r #>> '{dados,limpeza_hoje,requer_atencao}')::int = 3, '[QA-S06 api_operacoes] G2 values';

  -- H. Audit
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'organizacao' and resultado = 'ok'
                 and parametros = jsonb_build_object('semana_inicio', v_dom) and linhas = 2), '[QA-S06 api_operacoes] H1 audit';
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred
                     and exists (select 1 from jsonb_object_keys(parametros) k where k not in ('data_inicio', 'data_fim', 'data', 'semana_inicio'))), '[QA-S06 api_operacoes] H2 audit keys';
end;
$$;

rollback;

-- =============================================================================
-- S07 — Slice 6 suite
-- Source: supabase/tests/api_embalagens_treinamentos.sql (sha256 6669b23d63bf4cd3)
-- =============================================================================
-- Verification for 20261201_301_add_rene_embalagens_treinamentos.sql (René API
-- — Slice 6, packaging counts and training). Run AFTER the migration, as
-- postgres in the QA SQL Editor. One transaction, rolled back. Fictional
-- data only. Expected SQL Editor result: "Success. No rows returned".
begin;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000a601.' || repeat('V', 43);
  c_tok_e constant text := 'rene_qa_0000a602.' || repeat('W', 43);
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_v1 uuid; v_v2 uuid; v_g uuid; v_obs uuid; v_c uuid; v_mod uuid; v_ver uuid; v_cred uuid;
  v_i1 uuid; v_i2 uuid; v_u1 int; v_u2 int;
  v_r jsonb; v_x jsonb; v_emp int;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '[QA-S07 api_embalagens_treinamentos] 0 not the René QA environment';
  assert not exists (select 1 from public.contagens), '[QA-S07 api_embalagens_treinamentos] 0 QA has contagens';
  assert not exists (select 1 from public.treinamento_modulos), '[QA-S07 api_embalagens_treinamentos] 0 QA has training modules';

  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio E1', 'QA Emb V1', '5101', 'Vendedor') returning id into v_v1;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio E2', 'QA Emb V2', '5102', 'Caixa') returning id into v_v2;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio EG', 'QA Emb G', '5103', 'Administrador') returning id into v_g;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('Nome Legal Ficticio EO', 'QA Emb Obs', '5104', 'Observador') returning id into v_obs;

  -- Packaging: two catalogue items.
  select id, unidades_por_pacote into v_i1, v_u1 from public.contagem_embalagem_itens order by ordem_exibicao, rotulo limit 1;
  select id, unidades_por_pacote into v_i2, v_u2 from public.contagem_embalagem_itens order by ordem_exibicao, rotulo offset 1 limit 1;
  insert into public.contagens (iniciado_por, submetido_por, submetido_em, status, observacao, revisada_por, revisada_em)
  values (v_v1, v_v1, now() - interval '1 day', 'revisada', 'observacao ficticia secreta', v_g, now() - interval '20 hours') returning id into v_c;
  insert into public.contagem_itens (id_contagem, id_item, pacotes_fechados, unidades_avulsas) values (v_c, v_i1, 3, 2), (v_c, v_i2, 0, 7);
  insert into public.contagens (iniciado_por, submetido_por, submetido_em, status, revisada_por, revisada_em)
  values (v_v1, v_v1, now() - interval '400 days', 'revisada', v_g, now() - interval '400 days');
  insert into public.contagens (iniciado_por, submetido_por, submetido_em, status) values (v_v2, v_v2, now(), 'pendente_revisao');

  -- Training: one module with one published version.
  insert into public.treinamento_modulos (slug, ordem_exibicao, criado_por) values ('qa-modulo-ficticio', 1, v_g) returning id into v_mod;
  insert into public.treinamento_versoes (id_modulo, versao, status, titulo, criado_por, publicado_por, publicado_em, duracao_estimada_min)
  values (v_mod, 1, 'publicada', 'Modulo ficticio QA', v_g, v_g, now() - interval '10 days', 15) returning id into v_ver;
  insert into public.treinamento_progresso (id_funcionario, id_modulo, id_versao, tentativa, status, iniciado_em, concluido_em) values
    (v_v1, v_mod, v_ver, 1, 'concluido', now() - interval '5 days', now() - interval '4 days'),
    (v_v2, v_mod, v_ver, 1, 'em_andamento', now() - interval '1 day', null);

  v_cred := public.api_provisionar_credencial('rene_qa_0000a601', public.hash_session_token(c_tok), array['embalagens', 'treinamentos'], 'teste s6');
  perform public.api_provisionar_credencial('rene_qa_0000a602', public.hash_session_token(c_tok_e), array['embalagens'], 'teste emb');

  -- A. Grants / scopes
  assert has_function_privilege('anon', 'public.rene_embalagens(date,date)', 'execute') and has_function_privilege('anon', 'public.rene_treinamentos()', 'execute')
     and not has_function_privilege('authenticated', 'public.rene_treinamentos()', 'execute'), '[QA-S07 api_embalagens_treinamentos] A1 grants';
  perform pg_temp.hdr(c_tok_e);
  assert public.rene_treinamentos() ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S07 api_embalagens_treinamentos] A2 scope';
  perform pg_temp.hdr(c_tok);

  -- B. Packaging
  v_r := public.rene_embalagens(v_hoje - 7, v_hoje);
  assert (v_r ->> 'ok')::boolean, '[QA-S07 api_embalagens_treinamentos] B1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'contagens,data_fim,data_inicio,pendentes_revisao,quantidade', '[QA-S07 api_embalagens_treinamentos] B1 keys';
  assert (v_r #>> '{dados,quantidade}')::int = 1 and (v_r #>> '{dados,pendentes_revisao}')::int = 1, '[QA-S07 api_embalagens_treinamentos] B2 counts';
  v_x := v_r #> '{dados,contagens,0}';
  assert pg_temp.chaves(v_x) = 'itens,revisada_em,revisada_por,submetido_em,submetido_por', '[QA-S07 api_embalagens_treinamentos] B3 keys (no observacao)';
  assert v_x ->> 'submetido_por' = 'QA Emb V1' and v_x ->> 'revisada_por' = 'QA Emb G', '[QA-S07 api_embalagens_treinamentos] B4 apelidos';
  assert jsonb_array_length(v_x -> 'itens') = 2
     and (v_x #>> '{itens,0,total_unidades}')::bigint = 3 * v_u1 + 2
     and (v_x #>> '{itens,1,total_unidades}')::bigint = 7, '[QA-S07 api_embalagens_treinamentos] B5 totals (Portal formula)';
  assert v_r::text not like '%secreta%' and v_r::text not like '%Nome Legal%', '[QA-S07 api_embalagens_treinamentos] B6 free text / legal name exposed';
  assert (public.rene_embalagens(v_hoje - 366, v_hoje - 367) ->> 'erro') = 'PARAMETRO_INVALIDO', '[QA-S07 api_embalagens_treinamentos] B7 inverted';
  assert (public.rene_embalagens(v_hoje - 366, v_hoje) ->> 'erro') = 'PARAMETRO_INVALIDO', '[QA-S07 api_embalagens_treinamentos] B7 367 days';

  -- C. Training
  select count(*) into v_emp from public.funcionarios where is_active and cargo not in ('Observador', 'Assistente');
  v_r := public.rene_treinamentos();
  assert (v_r ->> 'ok')::boolean, '[QA-S07 api_embalagens_treinamentos] C1 ' || v_r::text;
  assert jsonb_array_length(v_r #> '{dados,modulos}') = 1, '[QA-S07 api_embalagens_treinamentos] C2 modules';
  v_x := v_r #> '{dados,modulos,0}';
  assert v_x ->> 'modulo' = 'qa-modulo-ficticio' and v_x ->> 'titulo' = 'Modulo ficticio QA' and (v_x ->> 'versao_publicada')::int = 1
     and (v_x ->> 'concluidos')::int = 1 and (v_x ->> 'em_andamento')::int = 1 and (v_x ->> 'nao_iniciados')::int = v_emp - 2, '[QA-S07 api_embalagens_treinamentos] C3 module summary';
  assert jsonb_array_length(v_r #> '{dados,progresso}') = v_emp, '[QA-S07 api_embalagens_treinamentos] C4 one entry per active employee';
  assert not exists (select 1 from jsonb_array_elements(v_r #> '{dados,progresso}') e where e ->> 'vendedor' in ('QA Emb Obs', 'René')), '[QA-S07 api_embalagens_treinamentos] C5 Observador/Assistente listed';
  select e into v_x from jsonb_array_elements(v_r #> '{dados,progresso}') e where e ->> 'vendedor' = 'QA Emb V1';
  assert v_x #>> '{modulos,0,status}' = 'concluido' and (v_x #>> '{modulos,0,versao_atual}')::boolean and (v_x #>> '{modulos,0,tentativa}')::int = 1, '[QA-S07 api_embalagens_treinamentos] C6 V1 completed';
  assert pg_temp.chaves(v_x #> '{modulos,0}') = 'concluido_em,iniciado_em,modulo,status,tentativa,versao,versao_atual', '[QA-S07 api_embalagens_treinamentos] C6 keys';
  select e into v_x from jsonb_array_elements(v_r #> '{dados,progresso}') e where e ->> 'vendedor' = 'QA Emb G';
  assert v_x #>> '{modulos,0,status}' = 'nao_iniciado' and v_x #> '{modulos,0,versao_atual}' = 'null'::jsonb, '[QA-S07 api_embalagens_treinamentos] C7 not started';
  assert v_r::text not like '%Nome Legal%' and v_r::text not like '%' || v_v1::text || '%', '[QA-S07 api_embalagens_treinamentos] C8 legal name / id exposed';

  -- D. Audit
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'embalagens' and resultado = 'ok' and linhas = 1), '[QA-S07 api_embalagens_treinamentos] D1 audit embalagens';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'treinamentos' and resultado = 'ok' and parametros = '{}'::jsonb), '[QA-S07 api_embalagens_treinamentos] D2 audit treinamentos';
end;
$$;

rollback;

-- =============================================================================
-- S08 — Consolidated regression (all endpoints)
-- Source: supabase/tests/api_regressao_consolidada.sql (sha256 1482275ce09fc27c)
-- =============================================================================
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
  assert (select ambiente from public.api_config where id = 1) = 'qa', '[QA-S08 api_regressao_consolidada] 0 not the René QA environment';
  select id into v_rene from public.funcionarios where cargo = 'Assistente';

  -- 1. Every rene_* entry point: anon-only, SECURITY DEFINER, volatile, pinned
  --    search_path, calls api_autorizar with a catalogued, active endpoint.
  v_n := 0;
  for r in select p.oid, p.proname, p.prosrc from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'rene\_%' loop
    v_n := v_n + 1;
    assert has_function_privilege('anon', r.oid, 'execute') and not has_function_privilege('authenticated', r.oid, 'execute')
       and not has_function_privilege('service_role', r.oid, 'execute'), '[QA-S08 api_regressao_consolidada] 1 grants ' || r.proname;
    assert (select prosecdef and provolatile = 'v' and array_to_string(proconfig, ',') = 'search_path=public, pg_temp' from pg_proc where oid = r.oid), '[QA-S08 api_regressao_consolidada] 1 attributes ' || r.proname;
    v_codigo := substring(r.prosrc from 'api_autorizar\(''([a-z0-9_]+)''\)');
    assert v_codigo is not null and exists (select 1 from public.api_endpoints e where e.codigo = v_codigo and e.ativo), '[QA-S08 api_regressao_consolidada] 1 endpoint not catalogued ' || r.proname;
    assert r.prosrc ~ 'api_registrar_auditoria', '[QA-S08 api_regressao_consolidada] 1 endpoint never audits ' || r.proname;
  end loop;
  assert v_n = 21, '[QA-S08 api_regressao_consolidada] 1 unexpected number of rene_* endpoints: ' || v_n;
  assert (select count(*) from public.api_endpoints) = 21 and (select count(*) from public.api_escopos) = 11, '[QA-S08 api_regressao_consolidada] 1 catalogue size';

  -- 2. Internal api_* helpers: nobody may execute; only the trigger is definer.
  for r in select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname like 'api\_%' loop
    assert not has_function_privilege('anon', r.oid, 'execute') and not has_function_privilege('authenticated', r.oid, 'execute')
       and not has_function_privilege('service_role', r.oid, 'execute'), '[QA-S08 api_regressao_consolidada] 2 internal executable ' || r.proname;
    assert (select prosecdef = (proname = 'api_bloquear_identidade_maquina') from pg_proc where oid = r.oid), '[QA-S08 api_regressao_consolidada] 2 definer ' || r.proname;
  end loop;
  for r in select unnest(array['estoque_buscar_produtos_dados', 'estoque_produto_detalhe_dados', 'estoque_codigo_barra_dados',
                               'produto_imagens_publicadas_dados', 'escala_periodo_dados', 'lista_vez_estado_dados']) f loop
    assert (select bool_and(not prosecdef and not has_function_privilege('anon', oid, 'execute') and not has_function_privilege('service_role', oid, 'execute'))
            from pg_proc where proname = r.f), '[QA-S08 api_regressao_consolidada] 2 shared *_dados ' || r.f;
  end loop;

  -- 3. API tables: RLS, no policies, no privileges for API roles.
  for r in select c.oid, c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'public' and c.relkind = 'r' and c.relname like 'api\_%' loop
    assert (select relrowsecurity from pg_class where oid = r.oid) and not exists (select 1 from pg_policy where polrelid = r.oid), '[QA-S08 api_regressao_consolidada] 3 RLS ' || r.relname;
    assert not has_table_privilege('anon', r.oid, 'select,insert,update,delete')
       and not has_table_privilege('authenticated', r.oid, 'select,insert,update,delete')
       and not has_table_privilege('service_role', r.oid, 'select,insert,update,delete'), '[QA-S08 api_regressao_consolidada] 3 privileges ' || r.relname;
  end loop;

  -- 4. Refactored employee RPCs keep their Production contracts.
  for r in select * from (values
      ('public.buscar_produtos_estoque(text,text)', 'search_path=public'), ('public.get_produto_estoque_detalhe(text,text)', 'search_path=public'),
      ('public.get_estoque_por_codigo_barra(text,text)', 'search_path=public'), ('public.get_produto_imagens_publicadas(text,text)', 'search_path=""'),
      ('public.get_escala_periodo(text,date,date)', 'search_path=public'), ('public.get_lista_vez_estado(text)', 'search_path=public')) v(f, cfg) loop
    assert (select prosecdef and provolatile = 's' and array_to_string(proconfig, ',') = r.cfg and proacl::text = '{postgres=X/postgres,anon=X/postgres}'
            from pg_proc where oid = r.f::regprocedure), '[QA-S08 api_regressao_consolidada] 4 employee RPC contract ' || r.f;
  end loop;

  -- 5. Authentication and scope enforcement on EVERY endpoint (dynamic).
  v_cred_status := public.api_provisionar_credencial('rene_qa_0000b001', public.hash_session_token(c_tok_status), array['status'], 'regressao status');
  select array_agg(codigo) into v_esc from public.api_escopos;
  v_cred_all := public.api_provisionar_credencial('rene_qa_0000b002', public.hash_session_token(c_tok_all), v_esc, 'regressao todos');
  perform public.api_definir_limites('rene_qa_0000b002', 600, 100000);
  perform public.api_definir_limites('rene_qa_0000b001', 600, 100000);
  for r in select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'rene\_%' loop
    perform pg_temp.hdr(null);
    assert pg_temp.chamar(r.proname) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S08 api_regressao_consolidada] 5 no credential reached ' || r.proname;
    perform pg_temp.hdr('rene_qa_0000b003.' || repeat('Z', 43));
    assert pg_temp.chamar(r.proname) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S08 api_regressao_consolidada] 5 unknown credential reached ' || r.proname;
    perform pg_temp.hdr(c_tok_status);
    v_r := pg_temp.chamar(r.proname);
    if r.proname = 'rene_status' then
      assert (v_r ->> 'ok')::boolean, '[QA-S08 api_regressao_consolidada] 5 status credential rejected by rene_status';
    else
      assert v_r ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S08 api_regressao_consolidada] 5 status-only credential reached ' || r.proname || ': ' || v_r::text;
    end if;
    -- With every scope: never an authorization error (parameter errors are fine).
    perform pg_temp.hdr(c_tok_all);
    v_r := pg_temp.chamar(r.proname);
    assert coalesce(v_r ->> 'erro', '') not in ('NAO_AUTENTICADO', 'ESCOPO_NEGADO', 'LIMITE_EXCEDIDO', 'ENDPOINT_INDISPONIVEL'), '[QA-S08 api_regressao_consolidada] 5 full credential rejected by ' || r.proname || ': ' || v_r::text;
    assert jsonb_typeof(v_r -> 'meta') = 'object' and (v_r ? 'ok'), '[QA-S08 api_regressao_consolidada] 5 envelope ' || r.proname;
    assert v_r::text !~* '(token_pin|token_hash|session|x-rene-api-key)', '[QA-S08 api_regressao_consolidada] 5 secret-like field in ' || r.proname;
  end loop;
  -- Scope denials are audited, bounded and allowlisted.
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred_status and resultado = 'escopo_negado') = 20, '[QA-S08 api_regressao_consolidada] 5 scope denials audited';
  assert not exists (select 1 from public.api_falhas_autenticacao f where f::text like '%' || repeat('Z', 43) || '%'), '[QA-S08 api_regressao_consolidada] 5 plaintext in failures';
  assert not exists (select 1 from public.api_auditoria a where a::text like '%' || repeat('X', 43) || '%' or a::text like '%' || repeat('Y', 43) || '%'), '[QA-S08 api_regressao_consolidada] 5 plaintext in audit';

  -- 6. Rate limit applies to every endpoint family.
  select solicitacoes into v_n from public.api_uso_janelas where id_credencial = v_cred_all and tipo = 'minuto' and janela_inicio = date_trunc('minute', now());
  perform public.api_definir_limites('rene_qa_0000b002', v_n, 100000);
  perform pg_temp.hdr(c_tok_all);
  assert pg_temp.chamar('rene_vendas_comparativo') ->> 'erro' = 'LIMITE_EXCEDIDO', '[QA-S08 api_regressao_consolidada] 6 rate limit';
  assert pg_temp.chamar('rene_operacoes_controles') ->> 'erro' = 'LIMITE_EXCEDIDO', '[QA-S08 api_regressao_consolidada] 6 rate limit (2)';

  -- 7. Operational exclusion: every funcionarios FK column (except the
  --    reserved sugerido_por and the credential owner) is covered.
  select string_agg(format('%s.%s', c.conrelid::regclass, a.attname), ', ') into v_txt
  from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
  where c.contype = 'f' and c.confrelid = 'public.funcionarios'::regclass and c.conrelid <> 'public.funcionarios'::regclass
    and not (c.conrelid = 'public.estoque_termos_busca'::regclass and a.attname = 'sugerido_por')
    and c.conrelid <> 'public.api_credenciais'::regclass
    and not exists (select 1 from pg_trigger t where t.tgrelid = c.conrelid and t.tgname = 'trg_bloquear_identidade_maquina'
                    and a.attname::text = any(string_to_array(rtrim(encode(t.tgargs, 'escape'), '\000'), '\000')));
  assert v_txt is null, '[QA-S08 api_regressao_consolidada] 7 uncovered funcionarios FK columns: ' || v_txt;

  -- 8. René: no login, no session, not in selectors, not on the Escala.
  assert not exists (select 1 from public.list_active_employees() where funcionario_id = v_rene)
     and not exists (select 1 from public.list_observadores() where funcionario_id = v_rene), '[QA-S08 api_regressao_consolidada] 8 selectors';
  assert (select not success from public.verify_pin(v_rene, '0000')), '[QA-S08 api_regressao_consolidada] 8 verify_pin';
  assert not exists (select 1 from public.escala_periodo_dados(current_date, current_date, true) where id_funcionario = v_rene), '[QA-S08 api_regressao_consolidada] 8 escala';

  -- 9. Employee and Observador behaviour unchanged (fictional rows).
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('QA Regressao Vend', 'QA Regressao Vend', '9191', 'Vendedor') returning id into v_vend;
  insert into public.funcionarios (nome, apelido, token_pin, cargo) values ('QA Regressao Obs', 'QA Regressao Obs', '9292', 'Observador') returning id into v_obs;
  select session_token into v_sess from public.verify_pin(v_vend, '9191') where success;
  assert v_sess is not null and (select cargo from public.get_valid_employee_session_context(v_sess)) = 'Vendedor', '[QA-S08 api_regressao_consolidada] 9 employee login';
  assert exists (select 1 from public.get_escala_periodo(v_sess, current_date, current_date) where id_funcionario = v_vend), '[QA-S08 api_regressao_consolidada] 9 employee escala';
  perform * from public.get_lista_vez_estado(v_sess);
  perform * from public.buscar_produtos_estoque(v_sess, 'polo');
  select session_token into v_sess from public.verify_pin(v_obs, '9292') where success;
  begin
    perform public.iniciar_atendimento(v_sess);
    assert false, '[QA-S08 api_regressao_consolidada] 9 Observador wrote';
  exception when sqlstate 'P0001' then
    assert sqlerrm = 'OBSERVADOR_SOMENTE_LEITURA', '[QA-S08 api_regressao_consolidada] 9 Observador guard: ' || sqlerrm;
  end;
  assert not exists (select 1 from public.get_escala_periodo(v_sess, current_date, current_date) where id_funcionario = v_obs), '[QA-S08 api_regressao_consolidada] 9 Observador on Escala';
end;
$$;

rollback;

-- =============================================================================
-- S09 — Slice 6 rollback rehearsal
-- Source: scripts/rene-api/qa/slice6_rollback_rehearsal.sql (sha256 22bb5d88d1a5f0a0)
-- =============================================================================
-- REHEARSAL of supabase/rollback/20261201_301_rene_embalagens_treinamentos_ROLLBACK.sql (QA ONLY). Ends with ROLLBACK.
-- Expected: "Success. No rows returned".
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then raise exception '[QA-S09 slice6_rollback_rehearsal] REHEARSAL_QA_ONLY'; end if;
end $$;
drop function if exists public.rene_embalagens(date, date);
drop function if exists public.rene_treinamentos();
delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('embalagens', 'treinamentos'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('embalagens', 'treinamentos'));
delete from public.api_credencial_escopos where escopo in ('embalagens', 'treinamentos');
delete from public.api_endpoints where escopo in ('embalagens', 'treinamentos');
delete from public.api_escopos where codigo in ('embalagens', 'treinamentos');
do $$ begin
  assert not exists (select 1 from pg_proc where proname in ('rene_embalagens', 'rene_treinamentos')), '[QA-S09 slice6_rollback_rehearsal] R1 Slice 6 functions left';
  assert not exists (select 1 from public.api_escopos where codigo in ('embalagens', 'treinamentos')), '[QA-S09 slice6_rollback_rehearsal] R2 scopes left';
  assert exists (select 1 from pg_proc where proname = 'rene_operacoes_controles') and exists (select 1 from pg_proc where proname = 'get_contagem_historico'), '[QA-S09 slice6_rollback_rehearsal] R3 earlier slices / Portal affected';
end $$;
rollback;

-- =============================================================================
-- S10 — Slice 5 rollback rehearsal
-- Source: scripts/rene-api/qa/slice5_rollback_rehearsal.sql (sha256 e2cd4838d773f0ef)
-- =============================================================================
-- REHEARSAL of supabase/rollback/20261201_201_rene_operacoes_ROLLBACK.sql (QA ONLY). Ends with ROLLBACK.
-- Expected: "Success. No rows returned".
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then raise exception '[QA-S10 slice5_rollback_rehearsal] REHEARSAL_QA_ONLY'; end if;
end $$;
create or replace function public.get_escala_periodo(p_session_token text, p_data_inicio date, p_data_fim date)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_caller_gestao boolean;
  v_pode_ver_gestao boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_data_fim < p_data_inicio or p_data_fim - p_data_inicio > 31 then
    raise exception using errcode = 'P0001', message = 'INTERVALO_INVALIDO';
  end if;

  select f.escala_grupo_gestao into v_caller_gestao
  from public.funcionarios f
  where f.id = v_ctx.id_funcionario;

  v_pode_ver_gestao := (v_ctx.cargo = 'Administrador' or coalesce(v_caller_gestao, false));

  return query
  select
    d.dia::date,
    f.id,
    f.nome::text,
    f.apelido::text,
    case
      when e.status = 'folga' then 'folga'
      when e.status = 'ferias' then 'ferias'
      when e.status = 'trabalho'
        then public.escala_classificar_turno(e.hora_inicio, e.hora_fim, h.abertura, h.fechamento)
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_inicio end as hora_inicio,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_fim end as hora_fim,
    fer.nome as feriado_nome,
    fer.abrangencia as feriado_abrangencia
  from generate_series(p_data_inicio, p_data_fim, interval '1 day') as d(dia)
  cross join public.funcionarios f
  cross join lateral public.loja_horario_do_dia(d.dia::date) h
  left join public.feriados fer on fer.data = d.dia::date
  left join public.escala_publicacoes ep
    on ep.mes_referencia = date_trunc('month', d.dia)::date and ep.ativa = true
  left join public.escala_entradas e
    on e.id_publicacao = ep.id and e.id_funcionario = f.id and e.data = d.dia::date
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.cargo <> 'Observador'
    and f.cargo <> 'Assistente'
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;

create or replace function public.get_lista_vez_estado(
  p_session_token text
)
returns table (
  id_funcionario uuid,
  nome text,
  status text,
  ordem int,
  iniciado_em timestamptz,
  id_atendimento uuid,
  id_funcionario_iniciador uuid,
  prazo_provisorio_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_dia date;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_dia := (now() at time zone 'America/Manaus')::date;

  return query
    select
      f.id_funcionario,
      coalesce(nullif(btrim(fu.apelido::text), ''), fu.nome::text) as nome,
      case
        when f.disponivel then 'disponivel'
        when a.status = 'finalizando' then 'finalizando'
        else 'em_atendimento'
      end as status,
      case
        when f.disponivel then
          row_number() over (partition by f.disponivel order by f.posicao asc)::int
        else null
      end as ordem,
      case when a.status = 'ativo' then a.iniciado_em else null end as iniciado_em,
      case when a.status in ('ativo', 'finalizando') then a.id else null end as id_atendimento,
      case when a.status = 'ativo' then a.id_funcionario_iniciador else null end
        as id_funcionario_iniciador,
      case
        when a.status = 'ativo' then
          a.iniciado_em + make_interval(
            secs => case when a.id_funcionario_iniciador <> a.id_funcionario then 60 else 20 end
          )
        else null
      end as prazo_provisorio_em
    from public.lista_vez_fila f
    join public.funcionarios fu on fu.id = f.id_funcionario
    left join public.atendimentos a
      on a.id_funcionario = f.id_funcionario and a.status in ('ativo', 'finalizando')
    where f.dia_manaus = v_dia
      and f.na_fila = true
    order by f.disponivel desc, f.posicao asc;
end;
$$;

drop function if exists public.rene_escala(date, date);
drop function if exists public.rene_presenca(date, date);
drop function if exists public.rene_lista_vez(date);
drop function if exists public.rene_limpeza(date, date);
drop function if exists public.rene_organizacao(date);
drop function if exists public.rene_operacoes_controles();
drop function if exists public.api_janela_valida(date, date, integer, integer);
drop function if exists public.escala_periodo_dados(date, date, boolean);
drop function if exists public.lista_vez_estado_dados();

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('escala', 'operacoes'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('escala', 'operacoes'));
delete from public.api_credencial_escopos where escopo in ('escala', 'operacoes');
delete from public.api_endpoints where escopo in ('escala', 'operacoes');
delete from public.api_escopos where codigo in ('escala', 'operacoes');
do $$ begin
  assert not exists (select 1 from pg_proc where proname in ('rene_escala', 'rene_presenca', 'rene_lista_vez', 'rene_limpeza', 'rene_organizacao',
                     'rene_operacoes_controles', 'api_janela_valida', 'escala_periodo_dados', 'lista_vez_estado_dados')), '[QA-S10 slice5_rollback_rehearsal] R1 Slice 5 functions left';
  assert not exists (select 1 from public.api_escopos where codigo in ('escala', 'operacoes')), '[QA-S10 slice5_rollback_rehearsal] R2 scopes left';
  assert (select md5(regexp_replace(regexp_replace(prosrc, '--[^\n]*', '', 'g'), '\s+', '', 'g')) from pg_proc where oid = 'public.get_lista_vez_estado(text)'::regprocedure)
         = '834db0ec2071cb2e0bef59499aba9586', '[QA-S10 slice5_rollback_rehearsal] R3 get_lista_vez_estado not restored to the Production body';
  assert (select prosrc like '%f.cargo <> ''Assistente''%' and prosrc like '%from generate_series%' from pg_proc where oid = 'public.get_escala_periodo(text,date,date)'::regprocedure),
         '[QA-S10 slice5_rollback_rehearsal] R4 get_escala_periodo not restored to the 20261130_201 body';
  assert (select proacl::text = '{postgres=X/postgres,anon=X/postgres}' and provolatile = 's' and prosecdef from pg_proc where oid = 'public.get_escala_periodo(text,date,date)'::regprocedure)
     and (select proacl::text = '{postgres=X/postgres,anon=X/postgres}' and provolatile = 's' and prosecdef from pg_proc where oid = 'public.get_lista_vez_estado(text)'::regprocedure), '[QA-S10 slice5_rollback_rehearsal] R5 contracts';
  assert exists (select 1 from pg_proc where proname = 'rene_checklist_conformidade'), '[QA-S10 slice5_rollback_rehearsal] R6 earlier slices affected';
end $$;
rollback;

-- =============================================================================
-- S11 — Slice 4 rollback rehearsal
-- Source: scripts/rene-api/qa/slice4_rollback_rehearsal.sql (sha256 c1c2e3b4dc5ca50a)
-- =============================================================================
-- REHEARSAL of supabase/rollback/20261201_101_rene_checklist_ROLLBACK.sql (QA ONLY). Ends with ROLLBACK.
-- Expected: "Success. No rows returned".
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then raise exception '[QA-S11 slice4_rollback_rehearsal] REHEARSAL_QA_ONLY'; end if;
end $$;
drop function if exists public.rene_checklist_conformidade(date, date);
drop function if exists public.api_checklist_classificacao(date, date);
delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'checklist');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'checklist');
delete from public.api_credencial_escopos where escopo = 'checklist';
delete from public.api_endpoints where escopo = 'checklist';
delete from public.api_escopos where codigo = 'checklist';
do $$ begin
  assert not exists (select 1 from pg_proc where proname in ('rene_checklist_conformidade', 'api_checklist_classificacao')), '[QA-S11 slice4_rollback_rehearsal] R1 Slice 4 functions left';
  assert not exists (select 1 from public.api_escopos where codigo = 'checklist') and not exists (select 1 from public.api_endpoints where escopo = 'checklist'), '[QA-S11 slice4_rollback_rehearsal] R2 scope/endpoint left';
  assert exists (select 1 from pg_proc where proname = 'api_resolver_intervalo') and exists (select 1 from pg_proc where proname = 'rene_vendas_periodo'), '[QA-S11 slice4_rollback_rehearsal] R3 earlier slices affected';
  assert exists (select 1 from pg_proc where proname = 'concluir_atendimento') and exists (select 1 from pg_proc where proname = 'get_checklist_pendencias_count'), '[QA-S11 slice4_rollback_rehearsal] R4 Portal checklist functions affected';
end $$;
rollback;

-- =============================================================================
-- S12 — Slice 3 rollback rehearsal
-- Source: scripts/rene-api/qa/slice3_rollback_rehearsal.sql (sha256 b40ee9cd27cfb6ba)
-- =============================================================================
-- REHEARSAL of supabase/rollback/20261130_501_rene_vendas_desempenho_ROLLBACK.sql (QA ONLY).
-- Same statements plus a QA guard; ends with assertions and ROLLBACK.
-- Expected: "Success. No rows returned".
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception '[QA-S12 slice3_rollback_rehearsal] REHEARSAL_QA_ONLY';
  end if;
end $$;
drop function if exists public.rene_vendas_periodo(text, date, date);
drop function if exists public.rene_vendas_comparativo(text, boolean, integer);
drop function if exists public.rene_atendimentos_resumo(date, date);
drop function if exists public.rene_desempenho_individual(date, date);
drop function if exists public.api_resolver_intervalo(text, date, date, integer);
drop function if exists public.api_atendimento_conversao(date, date);
drop function if exists public.api_percentual(integer, integer);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho'));
delete from public.api_credencial_escopos where escopo in ('vendas', 'atendimentos', 'desempenho');
delete from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho');
delete from public.api_escopos where codigo in ('vendas', 'atendimentos', 'desempenho');

alter table public.api_config drop column codigo_filial;
do $$ begin
  assert not exists (select 1 from pg_proc where proname in ('rene_vendas_periodo', 'rene_vendas_comparativo', 'rene_atendimentos_resumo',
                     'rene_desempenho_individual', 'api_resolver_intervalo', 'api_atendimento_conversao', 'api_percentual')), '[QA-S12 slice3_rollback_rehearsal] R1 Slice 3 functions left';
  assert not exists (select 1 from public.api_escopos where codigo in ('vendas', 'atendimentos', 'desempenho')), '[QA-S12 slice3_rollback_rehearsal] R2 scopes left';
  assert not exists (select 1 from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho')), '[QA-S12 slice3_rollback_rehearsal] R3 endpoints left';
  assert not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'api_config' and column_name = 'codigo_filial'), '[QA-S12 slice3_rollback_rehearsal] R4 column left';
  assert exists (select 1 from pg_proc where proname = 'vendas_metricas_intervalo') and exists (select 1 from pg_proc where proname = 'get_vendas_metricas_periodo'), '[QA-S12 slice3_rollback_rehearsal] R5 Portal sales functions affected';
  assert exists (select 1 from pg_proc where proname = 'rene_termos_busca_sugerir') and exists (select 1 from pg_proc where proname = 'rene_catalogo_produto'), '[QA-S12 slice3_rollback_rehearsal] R6 earlier slices affected';
end $$;
rollback;

-- =============================================================================
-- S13 — Slice 2 rollback rehearsal
-- Source: scripts/rene-api/qa/slice2_rollback_rehearsal.sql (sha256 b8d5d985610ec3ac)
-- =============================================================================
-- REHEARSAL of supabase/rollback/20261130_401_rene_termos_busca_ROLLBACK.sql (QA ONLY).
-- Same statements as the committed rollback, plus a QA-only guard; NOTIFY and
-- COMMIT replaced by end-state assertions and ROLLBACK. Nothing persists.
-- Valid while Slice 2 is the latest applied slice OR as part of the reverse-
-- order chain in rene_api_qa_package.md. Expected: "Success. No rows returned".
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception '[QA-S13 slice2_rollback_rehearsal] REHEARSAL_QA_ONLY';
  end if;
end $$;
drop function if exists public.rene_termos_busca_sugerir(text, text);
drop function if exists public.rene_termos_busca_minhas_sugestoes(date, integer);
delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'termos_busca');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'termos_busca');
delete from public.api_credencial_escopos where escopo = 'termos_busca';
delete from public.api_endpoints where escopo = 'termos_busca';
delete from public.api_escopos where codigo = 'termos_busca';
alter table public.api_auditoria drop constraint api_auditoria_resultado_check;
alter table public.api_auditoria add constraint api_auditoria_resultado_check
  check (resultado in ('ok', 'escopo_negado', 'limite_excedido', 'endpoint_indisponivel', 'parametro_invalido', 'limite_negocio_excedido'));
alter table public.api_config drop column limite_sugestoes_dia;
do $$ begin
  assert not exists (select 1 from pg_proc where proname like 'rene_termos_busca%'), '[QA-S13 slice2_rollback_rehearsal] R1 Slice 2 functions left';
  assert not exists (select 1 from public.api_escopos where codigo = 'termos_busca'), '[QA-S13 slice2_rollback_rehearsal] R2 scope left';
  assert not exists (select 1 from public.api_endpoints where escopo = 'termos_busca'), '[QA-S13 slice2_rollback_rehearsal] R3 endpoints left';
  assert not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'api_config' and column_name = 'limite_sugestoes_dia'), '[QA-S13 slice2_rollback_rehearsal] R4 column left';
  assert (select pg_get_constraintdef(oid) from pg_constraint where conname = 'api_auditoria_resultado_check') not like '%conflito%', '[QA-S13 slice2_rollback_rehearsal] R5 constraint not restored';
  assert exists (select 1 from pg_proc where proname = 'rene_catalogo_produto') and exists (select 1 from pg_proc where proname = 'rene_status'), '[QA-S13 slice2_rollback_rehearsal] R6 earlier slices affected';
end $$;
rollback;

-- =============================================================================
-- S14 — Slice 1 rollback rehearsal
-- Source: scripts/rene-api/qa/slice1_rollback_rehearsal.sql (sha256 79ce353a4dea5257)
-- =============================================================================
-- REHEARSAL of supabase/rollback/20261130_301_rene_catalogo_ROLLBACK.sql (QA ONLY).
-- Identical to the committed rollback except: a QA-only guard; a pre-rollback
-- snapshot of everything outside Slice 1; NOTIFY and COMMIT replaced by
-- end-state assertions and ROLLBACK. Nothing persists. Valid whether or not
-- Slices 2–6 are installed (fixed 2026-12-01: R3 previously assumed only
-- Slices 0–1 existed and failed as step S14 of the consolidated runner).
-- Expected SQL Editor result: "Success. No rows returned".
-- Rollback for 20261130_301_add_rene_catalogo.sql (René API, Slice 1).
--
-- Non-destructive alternative first: disable the catalog endpoints, keeping
-- functions, audit and the employee RPC refactor in place:
--   update public.api_endpoints set ativo = false where escopo = 'catalogo';
--
-- This full rollback restores the four employee RPCs to their pre-Slice-1
-- definitions (verbatim from their defining migrations; CREATE OR REPLACE
-- keeps their grants), drops the René catalog endpoints and the internal
-- *_dados functions, and DELETES the catalog scope, its credential grants and
-- the audit/failure rows recorded for catalog endpoints. Run as postgres.
-- Drift check first: if a later migration changed one of these RPCs or the
-- *_dados functions, regenerate this file instead.
begin;

do $$
begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception '[QA-S14 slice1_rollback_rehearsal] REHEARSAL_QA_ONLY: this project is not the configured René QA environment';
  end if;
end;
$$;

-- Rehearsal-only: snapshot everything OUTSIDE Slice 1 before the rollback, so
-- the end-state can prove it is exactly untouched whatever later slices are
-- installed (the rollback is independent of Slices 2–6). Catalog endpoint
-- codes are captured now because the rollback deletes them.
create temp table rehearsal_fora_slice1 on commit drop as
with catalogo as (select codigo from public.api_endpoints where escopo = 'catalogo')
select 'endpoint' as tipo, e.codigo::text as chave, md5(e::text) as h from public.api_endpoints e where e.escopo <> 'catalogo'
union all
select 'escopo', s.codigo::text, md5(s::text) from public.api_escopos s where s.codigo <> 'catalogo'
union all
select 'concessao', c.id_credencial::text || '/' || c.escopo, md5(c::text) from public.api_credencial_escopos c where c.escopo <> 'catalogo'
union all
select 'auditoria', 'linhas', md5(coalesce(string_agg(a::text, '|' order by a::text), '')) from public.api_auditoria a where a.endpoint not in (select codigo from catalogo)
union all
select 'falhas', 'linhas', md5(coalesce(string_agg(f::text, '|' order by f::text), '')) from public.api_falhas_autenticacao f where f.endpoint is null or f.endpoint not in (select codigo from catalogo)
union all
select 'funcao', p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, ''))
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.prokind in ('f', 'p')
  and p.proname not in ('rene_catalogo_buscar', 'rene_catalogo_produto', 'rene_catalogo_codigo_barra', 'api_meta_catalogo',
                        'api_url_imagem_publicada', 'estoque_buscar_produtos_dados', 'estoque_produto_detalhe_dados',
                        'estoque_codigo_barra_dados', 'produto_imagens_publicadas_dados',
                        'buscar_produtos_estoque', 'get_produto_estoque_detalhe', 'get_estoque_por_codigo_barra',
                        'get_produto_imagens_publicadas');

create or replace function public.buscar_produtos_estoque(
  p_session_token text,
  p_termo text
)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  cores_disponiveis integer,
  unidades_total bigint
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_termo text;
  v_ref text;
  v_tokens text[];
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_termo := trim(regexp_replace(coalesce(p_termo, ''), '\s+', ' ', 'g'));
  if length(v_termo) < 2 then
    return;
  end if;

  -- Reference form of the query: upper-case, hyphens removed.
  v_ref := upper(replace(v_termo, '-', ''));

  -- Natural-language tokens: normalised, reduced to [a-z0-9-], leading
  -- hyphens dropped (\m needs a word character), stop-words and anything
  -- shorter than 2 chars removed (so "P%" cannot become a 1-char "p" token
  -- broader than the 2-char minimum the raw term obeys), then the gender-
  -- variant trim (final a/o dropped from tokens of 4+ chars — the token
  -- stays a valid word prefix of both forms). An empty array disables
  -- tier 3 (reference tiers still apply).
  select coalesce(array_agg(
           case when length(tok) >= 4 and tok ~ '[ao]$' then left(tok, -1) else tok end
         ), '{}'::text[])
  into v_tokens
  from (
    select regexp_replace(regexp_replace(t, '[^a-z0-9-]', '', 'g'), '^-+', '') as tok
    from unnest(string_to_array(public.estoque_normalizar_texto(v_termo), ' ')) as t
  ) x
  where tok ~ '[a-z0-9]'
    and length(tok) >= 2
    and tok not in ('de', 'da', 'do', 'das', 'dos', 'e');

  return query
  with referencias as (
    select
      s.produto,
      min(s.desc_produto) as desc_produto,
      min(s.tipo_produto) as tipo_produto,
      min(s.linha) as linha,
      count(distinct s.cor_codigo)::integer as cores_disponiveis,
      sum(s.quantidade_estoque)::bigint as unidades_total,
      string_agg(distinct concat_ws(' ', m.cor_nome_portal, m.cor_familia), ' ') as cores_texto
    from public.estoque_atual s
    left join public.estoque_cores_mapeamento m
      on m.cor_codigo = s.cor_codigo
     and m.cor_descricao_linx = s.cor_descricao_linx
    group by s.produto
  ),
  corpus as (
    select
      r.*,
      replace(r.produto, '-', '') as ref,
      public.estoque_normalizar_texto(concat_ws(' ',
        r.produto, r.desc_produto, r.tipo_produto, r.linha, r.cores_texto,
        (select string_agg(t.termo, ' ')
         from public.estoque_termos_busca t
         where t.produto = r.produto and t.status = 'aprovado')
      )) as texto
    from referencias r
  )
  select c.produto, c.desc_produto, c.tipo_produto, c.linha, c.cores_disponiveis, c.unidades_total
  from corpus c
  where c.ref = v_ref
     or left(c.ref, length(v_ref)) = v_ref
     or (
       cardinality(v_tokens) > 0
       and (select bool_and(c.texto ~ ('\m' || tok)) from unnest(v_tokens) as tok)
     )
  order by
    (c.ref = v_ref) desc,
    (left(c.ref, length(v_ref)) = v_ref) desc,
    c.produto
  limit 50;
end;
$$;

create or replace function public.get_produto_estoque_detalhe(
  p_session_token text,
  p_produto text
)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  grade text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  preco numeric(10, 2),
  sync_concluido_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_produto text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_produto := upper(trim(coalesce(p_produto, '')));
  if length(v_produto) = 0 then
    return;
  end if;

  return query
  select
    s.produto,
    s.desc_produto,
    s.tipo_produto,
    s.linha,
    s.grade,
    s.cor_codigo,
    m.cor_nome_portal,
    m.cor_familia,
    s.tamanho_key,
    s.tamanho_venda,
    s.quantidade_estoque,
    pr.preco,
    f.concluido_em as sync_concluido_em
  from public.estoque_atual s
  cross join public.estoque_freshness_atual() f
  left join public.estoque_cores_mapeamento m
    on m.cor_codigo = s.cor_codigo
   and m.cor_descricao_linx = s.cor_descricao_linx
  left join public.estoque_precos_atual pr
    on pr.produto = s.produto
   and pr.cor_codigo = s.cor_codigo
  where s.produto = v_produto
    and s.tamanho_venda is not null
  order by s.cor_codigo, s.tamanho_key;
end;
$$;

create or replace function public.get_estoque_por_codigo_barra(
  p_session_token text,
  p_codigo_barra text
)
returns table (
  resultado text,
  codigo_barra text,
  produto text,
  desc_produto text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  outras_cores_disponiveis integer,
  sync_concluido_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_codigo text;
  v_b record;
  v_desc text;
  v_label text;
  v_qty integer;
  v_cor_total bigint;
  v_prod_total bigint;
  v_outras integer;
  v_resultado text;
  v_fresh timestamptz;
  v_nome text;
  v_familia text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_codigo := btrim(coalesce(p_codigo_barra, ''));
  if length(v_codigo) = 0 then
    return;
  end if;

  select f.concluido_em into v_fresh from public.estoque_freshness_atual() f;

  select * into v_b from public.estoque_barcodes eb where eb.codigo_barra = v_codigo;
  if not found then
    return query select 'NAO_ENCONTRADO'::text, v_codigo, null::text, null::text, null::text,
      null::text, null::text, null::integer, null::text, null::integer, null::integer, v_fresh;
    return;
  end if;

  select coalesce(sum(greatest(a.quantidade_estoque, 0)), 0) into v_cor_total
  from public.estoque_atual a
  where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo;

  select coalesce(sum(greatest(a.quantidade_estoque, 0)), 0) into v_prod_total
  from public.estoque_atual a
  where a.produto = v_b.produto;

  select count(*)::integer into v_outras
  from (
    select a.cor_codigo
    from public.estoque_atual a
    where a.produto = v_b.produto and a.cor_codigo <> v_b.cor_codigo
    group by a.cor_codigo
    having sum(greatest(a.quantidade_estoque, 0)) > 0
  ) o;

  -- Live inventory row for this exact size (absent when the colour is sold out).
  select a.tamanho_venda, greatest(a.quantidade_estoque, 0) into v_label, v_qty
  from public.estoque_atual a
  where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo
    and a.tamanho_key = v_b.tamanho_key;
  v_qty := coalesce(v_qty, 0);

  select a.desc_produto into v_desc
  from public.estoque_atual a
  where a.produto = v_b.produto
  order by (a.cor_codigo = v_b.cor_codigo) desc, a.cor_codigo
  limit 1;

  v_resultado := case
    when v_qty > 0 then 'DISPONIVEL'
    when v_cor_total > 0 then 'TAMANHO_ESGOTADO'
    when v_prod_total > 0 then 'COR_ESGOTADA'
    else 'REFERENCIA_ESGOTADA'
  end;

  select m.cor_nome_portal, m.cor_familia into v_nome, v_familia
  from public.estoque_cores_mapeamento m
  where m.cor_codigo = v_b.cor_codigo
    and m.cor_descricao_linx = coalesce(
      (select a.cor_descricao_linx from public.estoque_atual a
        where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo limit 1),
      v_b.cor_descricao_linx)
  limit 1;

  return query select
    v_resultado, v_b.codigo_barra, v_b.produto,
    coalesce(v_desc, v_b.desc_produto),
    v_b.cor_codigo, v_nome, v_familia,
    v_b.tamanho_key, coalesce(v_label, v_b.tamanho_venda),
    v_qty, v_outras, v_fresh;
end;
$$;

create or replace function public.get_produto_imagens_publicadas(p_session_token text, p_produto text)
returns table (
  cor_codigo text,
  slot text,
  storage_path text,
  width integer,
  height integer,
  publicado_em timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ctx record;
  v_produto text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_produto := pg_catalog.upper(pg_catalog.btrim(coalesce(p_produto, '')));
  if pg_catalog.length(v_produto) = 0 then
    return;
  end if;

  return query
  select p.cor_codigo, a.slot, a.storage_path, a.width, a.height, p.publicado_em
    from public.produto_imagem_publicacoes p
    join public.produto_imagem_publicacao_arquivos a on a.publicacao_id = p.id
   where p.produto = v_produto
     and p.status = 'ativa'
   order by p.cor_codigo, a.slot;
end;
$$;

drop function if exists public.rene_catalogo_buscar(text, integer);
drop function if exists public.rene_catalogo_produto(text);
drop function if exists public.rene_catalogo_codigo_barra(text);
drop function if exists public.api_meta_catalogo();
drop function if exists public.api_url_imagem_publicada(text);
drop function if exists public.estoque_buscar_produtos_dados(text);
drop function if exists public.estoque_produto_detalhe_dados(text);
drop function if exists public.estoque_codigo_barra_dados(text);
drop function if exists public.produto_imagens_publicadas_dados(text);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'catalogo');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'catalogo');
delete from public.api_credencial_escopos where escopo = 'catalogo';
delete from public.api_endpoints where escopo = 'catalogo';
delete from public.api_escopos where codigo = 'catalogo';

-- Rehearsal end-state assertions (instead of NOTIFY/COMMIT).
do $$
declare
  r record;
  v_dif text;
begin
  assert not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
                     and p.proname in ('rene_catalogo_buscar', 'rene_catalogo_produto', 'rene_catalogo_codigo_barra', 'api_meta_catalogo',
                                       'api_url_imagem_publicada', 'estoque_buscar_produtos_dados', 'estoque_produto_detalhe_dados',
                                       'estoque_codigo_barra_dados', 'produto_imagens_publicadas_dados')), '[QA-S14 slice1_rollback_rehearsal] R1 Slice 1 functions left';
  -- Employee RPCs restored to the Production-verified pre-Slice-1 bodies and contracts.
  for r in select * from (values
      ('buscar_produtos_estoque',        'cd7b3ad015e886878baadf2c70ffaabc'),
      ('get_produto_estoque_detalhe',    '484d153d80b970605f2c608db5fa2cfd'),
      ('get_estoque_por_codigo_barra',   '43b32b777dc97a79303183e0015212ed'),
      ('get_produto_imagens_publicadas', '1bb1102bd94dd7cc7f5d3234205da61b')) v(fn, h) loop
    assert (select md5(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', '', 'g')) = r.h
                   and p.prosecdef and p.proacl::text = '{postgres=X/postgres,anon=X/postgres}'
            from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = r.fn),
           '[QA-S14 slice1_rollback_rehearsal] R2 not restored: ' || r.fn;
  end loop;
  assert not exists (select 1 from public.api_escopos where codigo = 'catalogo'), '[QA-S14 slice1_rollback_rehearsal] R3 catalog scope left';
  assert not exists (select 1 from public.api_endpoints where escopo = 'catalogo'), '[QA-S14 slice1_rollback_rehearsal] R3 catalog endpoints left';
  -- Everything outside Slice 1 exactly as before the rollback (holds with only
  -- Slice 0 installed and with Slices 2–6 installed). Replaces the earlier
  -- hard-coded "only 'status' remains", which assumed Slices 0–1 only.
  select string_agg(coalesce(a.tipo, d.tipo) || ':' || coalesce(a.chave, d.chave), ', ') into v_dif
  from rehearsal_fora_slice1 a
  full join (
    select 'endpoint' as tipo, e.codigo::text as chave, md5(e::text) as h from public.api_endpoints e where e.escopo <> 'catalogo'
    union all
    select 'escopo', s.codigo::text, md5(s::text) from public.api_escopos s where s.codigo <> 'catalogo'
    union all
    select 'concessao', c.id_credencial::text || '/' || c.escopo, md5(c::text) from public.api_credencial_escopos c where c.escopo <> 'catalogo'
    union all
    select 'auditoria', 'linhas', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.api_auditoria x
    union all
    select 'falhas', 'linhas', md5(coalesce(string_agg(f::text, '|' order by f::text), '')) from public.api_falhas_autenticacao f
    union all
    select 'funcao', p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, ''))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind in ('f', 'p')
      and p.proname not in ('buscar_produtos_estoque', 'get_produto_estoque_detalhe', 'get_estoque_por_codigo_barra',
                            'get_produto_imagens_publicadas')
  ) d on d.tipo = a.tipo and d.chave = a.chave
  where a.h is distinct from d.h;
  assert v_dif is null, '[QA-S14 slice1_rollback_rehearsal] R3 objects outside Slice 1 affected: ' || v_dif;
  assert (select count(*) from rehearsal_fora_slice1 where tipo = 'endpoint') = (select count(*) from public.api_endpoints)
     and exists (select 1 from public.api_endpoints where codigo = 'status'), '[QA-S14 slice1_rollback_rehearsal] R3 Slice 0 endpoint affected';
  assert exists (select 1 from pg_proc where proname = 'rene_status' and prosecdef), '[QA-S14 slice1_rollback_rehearsal] R4 Slice 0 affected';
  assert exists (select 1 from public.funcionarios where cargo = 'Assistente'), '[QA-S14 slice1_rollback_rehearsal] R4 René identity affected';
end;
$$;

rollback;

-- =============================================================================
-- S15 — Full-chain rollback rehearsal (20261207_101 reconciliation first, then 6 -> 0)
-- Source: scripts/rene-api/qa/full_chain_rollback_rehearsal.sql (sha256 513379606eeef831)
-- =============================================================================
-- FULL-CHAIN ROLLBACK REHEARSAL (QA ONLY) — every René rollback in reverse
-- order (Slice 6 -> 0) inside ONE transaction, then assertions that the
-- schema is back to the pre-René Production state, then ROLLBACK.
-- Nothing persists. Expected SQL Editor result: "Success. No rows returned".
-- Generated from the committed files in supabase/rollback/ (begin/commit/
-- notify removed). Regenerate if any rollback file changes.
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then raise exception '[QA-S15 full_chain_rollback_rehearsal] REHEARSAL_QA_ONLY'; end if;
end $$;

-- ==================== 20261207_101_rene_estoque_reconciliacao_ROLLBACK.sql (incremental release, rolled back FIRST)
-- The reconciliation release was added after the six-slice chain, so it is undone before the chain.
-- Every statement is idempotent (if exists / delete), so this step also works on a database where the
-- release was never applied. The historical rollbacks below are unchanged.
delete from public.api_auditoria where endpoint in ('estoque_total', 'estoque_excecoes');
delete from public.api_falhas_autenticacao where endpoint in ('estoque_total', 'estoque_excecoes');
delete from public.api_endpoints where codigo in ('estoque_total', 'estoque_excecoes');

drop function if exists public.rene_estoque_total();
drop function if exists public.rene_estoque_excecoes(integer, integer, uuid);
drop function if exists public.api_meta_estoque_reconciliacao(public.estoque_linx_captura);
drop function if exists public.api_estoque_divergencias(public.estoque_linx_captura);
drop function if exists public.api_estoque_categorias(public.estoque_linx_captura);
drop function if exists public.api_estoque_ultima_falha(timestamptz);
drop function if exists public.estoque_reconciliacao_publicar(timestamptz, timestamptz, text, text, jsonb, jsonb);
drop function if exists public.estoque_reconciliacao_registrar_erro(timestamptz, text, text);

drop table if exists public.estoque_linx_excecoes;
drop table if exists public.estoque_linx_captura_tentativas;
drop table if exists public.estoque_linx_captura;

-- Intermediate check: the reconciliation release is fully gone and the original API is intact (19 endpoints,
-- 11 scopes, 19 rene_* functions). The strict end-state assertions at the bottom still run unchanged.
do $$
begin
  assert not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
                     and (p.proname like 'rene\_estoque\_%' or p.proname like 'api\_estoque\_%' or p.proname like 'api\_meta\_estoque\_%'
                          or p.proname like 'estoque\_reconciliacao\_%')), '[QA-S15 full_chain_rollback_rehearsal] C0 reconciliation functions left';
  assert to_regclass('public.estoque_linx_captura') is null and to_regclass('public.estoque_linx_excecoes') is null
         and to_regclass('public.estoque_linx_captura_tentativas') is null, '[QA-S15 full_chain_rollback_rehearsal] C0 reconciliation tables left';
  assert not exists (select 1 from public.api_endpoints where codigo in ('estoque_total', 'estoque_excecoes')), '[QA-S15 full_chain_rollback_rehearsal] C0 reconciliation endpoints left';
  assert (select count(*) from public.api_endpoints) = 19 and (select count(*) from public.api_escopos) = 11, '[QA-S15 full_chain_rollback_rehearsal] C0 original API endpoints/scopes changed';
  assert (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
          where n.nspname = 'public' and p.proname like 'rene\_%') = 19, '[QA-S15 full_chain_rollback_rehearsal] C0 original rene_* functions changed';
end $$;

-- ==================== 20261201_301_rene_embalagens_treinamentos_ROLLBACK.sql
-- Rollback for 20261201_301_add_rene_embalagens_treinamentos.sql (René API, Slice 6).
-- Non-destructive alternative: update public.api_endpoints set ativo = false where escopo in ('embalagens', 'treinamentos');
-- Full rollback drops both endpoints and DELETES the scopes, their credential grants and
-- their audit/failure rows. Read-only slice: no business data is touched.

drop function if exists public.rene_embalagens(date, date);
drop function if exists public.rene_treinamentos();

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('embalagens', 'treinamentos'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('embalagens', 'treinamentos'));
delete from public.api_credencial_escopos where escopo in ('embalagens', 'treinamentos');
delete from public.api_endpoints where escopo in ('embalagens', 'treinamentos');
delete from public.api_escopos where codigo in ('embalagens', 'treinamentos');



-- ==================== 20261201_201_rene_operacoes_ROLLBACK.sql
-- Rollback for 20261201_201_add_rene_operacoes.sql (René API, Slice 5).
-- Non-destructive alternative: update public.api_endpoints set ativo = false where escopo in ('escala', 'operacoes');
-- Restores get_escala_periodo (20261130_201 body) and get_lista_vez_estado
-- (20260923_001 body) verbatim — CREATE OR REPLACE keeps their grants —
-- then drops the Slice 5 functions and DELETES the scopes, credential grants
-- and audit/failure rows of these endpoints. Read-only slice: no business data
-- is touched. Drift check first: regenerate if a later migration changed
-- either employee RPC.

create or replace function public.get_escala_periodo(p_session_token text, p_data_inicio date, p_data_fim date)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_caller_gestao boolean;
  v_pode_ver_gestao boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_data_fim < p_data_inicio or p_data_fim - p_data_inicio > 31 then
    raise exception using errcode = 'P0001', message = 'INTERVALO_INVALIDO';
  end if;

  select f.escala_grupo_gestao into v_caller_gestao
  from public.funcionarios f
  where f.id = v_ctx.id_funcionario;

  v_pode_ver_gestao := (v_ctx.cargo = 'Administrador' or coalesce(v_caller_gestao, false));

  return query
  select
    d.dia::date,
    f.id,
    f.nome::text,
    f.apelido::text,
    case
      when e.status = 'folga' then 'folga'
      when e.status = 'ferias' then 'ferias'
      when e.status = 'trabalho'
        then public.escala_classificar_turno(e.hora_inicio, e.hora_fim, h.abertura, h.fechamento)
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_inicio end as hora_inicio,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_fim end as hora_fim,
    fer.nome as feriado_nome,
    fer.abrangencia as feriado_abrangencia
  from generate_series(p_data_inicio, p_data_fim, interval '1 day') as d(dia)
  cross join public.funcionarios f
  cross join lateral public.loja_horario_do_dia(d.dia::date) h
  left join public.feriados fer on fer.data = d.dia::date
  left join public.escala_publicacoes ep
    on ep.mes_referencia = date_trunc('month', d.dia)::date and ep.ativa = true
  left join public.escala_entradas e
    on e.id_publicacao = ep.id and e.id_funcionario = f.id and e.data = d.dia::date
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.cargo <> 'Observador'
    and f.cargo <> 'Assistente'
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;

create or replace function public.get_lista_vez_estado(
  p_session_token text
)
returns table (
  id_funcionario uuid,
  nome text,
  status text,
  ordem int,
  iniciado_em timestamptz,
  id_atendimento uuid,
  id_funcionario_iniciador uuid,
  prazo_provisorio_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_dia date;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_dia := (now() at time zone 'America/Manaus')::date;

  return query
    select
      f.id_funcionario,
      coalesce(nullif(btrim(fu.apelido::text), ''), fu.nome::text) as nome,
      case
        when f.disponivel then 'disponivel'
        when a.status = 'finalizando' then 'finalizando'
        else 'em_atendimento'
      end as status,
      case
        when f.disponivel then
          row_number() over (partition by f.disponivel order by f.posicao asc)::int
        else null
      end as ordem,
      case when a.status = 'ativo' then a.iniciado_em else null end as iniciado_em,
      case when a.status in ('ativo', 'finalizando') then a.id else null end as id_atendimento,
      case when a.status = 'ativo' then a.id_funcionario_iniciador else null end
        as id_funcionario_iniciador,
      case
        when a.status = 'ativo' then
          a.iniciado_em + make_interval(
            secs => case when a.id_funcionario_iniciador <> a.id_funcionario then 60 else 20 end
          )
        else null
      end as prazo_provisorio_em
    from public.lista_vez_fila f
    join public.funcionarios fu on fu.id = f.id_funcionario
    left join public.atendimentos a
      on a.id_funcionario = f.id_funcionario and a.status in ('ativo', 'finalizando')
    where f.dia_manaus = v_dia
      and f.na_fila = true
    order by f.disponivel desc, f.posicao asc;
end;
$$;

drop function if exists public.rene_escala(date, date);
drop function if exists public.rene_presenca(date, date);
drop function if exists public.rene_lista_vez(date);
drop function if exists public.rene_limpeza(date, date);
drop function if exists public.rene_organizacao(date);
drop function if exists public.rene_operacoes_controles();
drop function if exists public.api_janela_valida(date, date, integer, integer);
drop function if exists public.escala_periodo_dados(date, date, boolean);
drop function if exists public.lista_vez_estado_dados();

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('escala', 'operacoes'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('escala', 'operacoes'));
delete from public.api_credencial_escopos where escopo in ('escala', 'operacoes');
delete from public.api_endpoints where escopo in ('escala', 'operacoes');
delete from public.api_escopos where codigo in ('escala', 'operacoes');



-- ==================== 20261201_101_rene_checklist_ROLLBACK.sql
-- Rollback for 20261201_101_add_rene_checklist.sql (René API, Slice 4).
-- Non-destructive alternative: update public.api_endpoints set ativo = false where escopo = 'checklist';
-- Full rollback drops the endpoint and helper and DELETES the scope, its credential grants and
-- its audit/failure rows. Read-only slice: no business data is touched.

drop function if exists public.rene_checklist_conformidade(date, date);
drop function if exists public.api_checklist_classificacao(date, date);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'checklist');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'checklist');
delete from public.api_credencial_escopos where escopo = 'checklist';
delete from public.api_endpoints where escopo = 'checklist';
delete from public.api_escopos where codigo = 'checklist';



-- ==================== 20261130_501_rene_vendas_desempenho_ROLLBACK.sql
-- Rollback for 20261130_501_add_rene_vendas_desempenho.sql (René API, Slice 3).
-- Non-destructive alternative: update public.api_endpoints set ativo = false
--   where escopo in ('vendas', 'atendimentos', 'desempenho');
-- Full rollback drops the four endpoints and three internal helpers and
-- DELETES the scopes, their credential grants and their audit/failure rows.
-- No business data is touched (all Slice 3 endpoints are read-only).

drop function if exists public.rene_vendas_periodo(text, date, date);
drop function if exists public.rene_vendas_comparativo(text, boolean, integer);
drop function if exists public.rene_atendimentos_resumo(date, date);
drop function if exists public.rene_desempenho_individual(date, date);
drop function if exists public.api_resolver_intervalo(text, date, date, integer);
drop function if exists public.api_atendimento_conversao(date, date);
drop function if exists public.api_percentual(integer, integer);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho'));
delete from public.api_credencial_escopos where escopo in ('vendas', 'atendimentos', 'desempenho');
delete from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho');
delete from public.api_escopos where codigo in ('vendas', 'atendimentos', 'desempenho');

alter table public.api_config drop column codigo_filial;



-- ==================== 20261130_401_rene_termos_busca_ROLLBACK.sql
-- Rollback for 20261130_401_add_rene_termos_busca.sql (René API, Slice 2).
--
-- Non-destructive alternative first: disable the endpoints, or set the daily
-- limit to 0 (blocks new suggestions, keeps reads):
--   update public.api_endpoints set ativo = false where escopo = 'termos_busca';
--   update public.api_config set limite_sugestoes_dia = 0 where id = 1;
--
-- This full rollback drops the two endpoints and DELETES the scope, its
-- credential grants and the audit/failure rows recorded for these endpoints.
-- Suggestions René already submitted stay in estoque_termos_busca: they are
-- business data in the moderation workflow, attributed to the Assistente row
-- (and therefore also block the Slice 0 full rollback, by design).

drop function if exists public.rene_termos_busca_sugerir(text, text);
drop function if exists public.rene_termos_busca_minhas_sugestoes(date, integer);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'termos_busca');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'termos_busca');
delete from public.api_credencial_escopos where escopo = 'termos_busca';
delete from public.api_endpoints where escopo = 'termos_busca';
delete from public.api_escopos where codigo = 'termos_busca';

alter table public.api_auditoria drop constraint api_auditoria_resultado_check;
alter table public.api_auditoria add constraint api_auditoria_resultado_check
  check (resultado in (
    'ok', 'escopo_negado', 'limite_excedido', 'endpoint_indisponivel',
    'parametro_invalido', 'limite_negocio_excedido'
  ));

alter table public.api_config drop column limite_sugestoes_dia;



-- ==================== 20261130_301_rene_catalogo_ROLLBACK.sql
-- Rollback for 20261130_301_add_rene_catalogo.sql (René API, Slice 1).
--
-- Non-destructive alternative first: disable the catalog endpoints, keeping
-- functions, audit and the employee RPC refactor in place:
--   update public.api_endpoints set ativo = false where escopo = 'catalogo';
--
-- This full rollback restores the four employee RPCs to their pre-Slice-1
-- definitions (verbatim from their defining migrations; CREATE OR REPLACE
-- keeps their grants), drops the René catalog endpoints and the internal
-- *_dados functions, and DELETES the catalog scope, its credential grants and
-- the audit/failure rows recorded for catalog endpoints. Run as postgres.
-- Drift check first: if a later migration changed one of these RPCs or the
-- *_dados functions, regenerate this file instead.

create or replace function public.buscar_produtos_estoque(
  p_session_token text,
  p_termo text
)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  cores_disponiveis integer,
  unidades_total bigint
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_termo text;
  v_ref text;
  v_tokens text[];
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_termo := trim(regexp_replace(coalesce(p_termo, ''), '\s+', ' ', 'g'));
  if length(v_termo) < 2 then
    return;
  end if;

  -- Reference form of the query: upper-case, hyphens removed.
  v_ref := upper(replace(v_termo, '-', ''));

  -- Natural-language tokens: normalised, reduced to [a-z0-9-], leading
  -- hyphens dropped (\m needs a word character), stop-words and anything
  -- shorter than 2 chars removed (so "P%" cannot become a 1-char "p" token
  -- broader than the 2-char minimum the raw term obeys), then the gender-
  -- variant trim (final a/o dropped from tokens of 4+ chars — the token
  -- stays a valid word prefix of both forms). An empty array disables
  -- tier 3 (reference tiers still apply).
  select coalesce(array_agg(
           case when length(tok) >= 4 and tok ~ '[ao]$' then left(tok, -1) else tok end
         ), '{}'::text[])
  into v_tokens
  from (
    select regexp_replace(regexp_replace(t, '[^a-z0-9-]', '', 'g'), '^-+', '') as tok
    from unnest(string_to_array(public.estoque_normalizar_texto(v_termo), ' ')) as t
  ) x
  where tok ~ '[a-z0-9]'
    and length(tok) >= 2
    and tok not in ('de', 'da', 'do', 'das', 'dos', 'e');

  return query
  with referencias as (
    select
      s.produto,
      min(s.desc_produto) as desc_produto,
      min(s.tipo_produto) as tipo_produto,
      min(s.linha) as linha,
      count(distinct s.cor_codigo)::integer as cores_disponiveis,
      sum(s.quantidade_estoque)::bigint as unidades_total,
      string_agg(distinct concat_ws(' ', m.cor_nome_portal, m.cor_familia), ' ') as cores_texto
    from public.estoque_atual s
    left join public.estoque_cores_mapeamento m
      on m.cor_codigo = s.cor_codigo
     and m.cor_descricao_linx = s.cor_descricao_linx
    group by s.produto
  ),
  corpus as (
    select
      r.*,
      replace(r.produto, '-', '') as ref,
      public.estoque_normalizar_texto(concat_ws(' ',
        r.produto, r.desc_produto, r.tipo_produto, r.linha, r.cores_texto,
        (select string_agg(t.termo, ' ')
         from public.estoque_termos_busca t
         where t.produto = r.produto and t.status = 'aprovado')
      )) as texto
    from referencias r
  )
  select c.produto, c.desc_produto, c.tipo_produto, c.linha, c.cores_disponiveis, c.unidades_total
  from corpus c
  where c.ref = v_ref
     or left(c.ref, length(v_ref)) = v_ref
     or (
       cardinality(v_tokens) > 0
       and (select bool_and(c.texto ~ ('\m' || tok)) from unnest(v_tokens) as tok)
     )
  order by
    (c.ref = v_ref) desc,
    (left(c.ref, length(v_ref)) = v_ref) desc,
    c.produto
  limit 50;
end;
$$;

create or replace function public.get_produto_estoque_detalhe(
  p_session_token text,
  p_produto text
)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  grade text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  preco numeric(10, 2),
  sync_concluido_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_produto text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_produto := upper(trim(coalesce(p_produto, '')));
  if length(v_produto) = 0 then
    return;
  end if;

  return query
  select
    s.produto,
    s.desc_produto,
    s.tipo_produto,
    s.linha,
    s.grade,
    s.cor_codigo,
    m.cor_nome_portal,
    m.cor_familia,
    s.tamanho_key,
    s.tamanho_venda,
    s.quantidade_estoque,
    pr.preco,
    f.concluido_em as sync_concluido_em
  from public.estoque_atual s
  cross join public.estoque_freshness_atual() f
  left join public.estoque_cores_mapeamento m
    on m.cor_codigo = s.cor_codigo
   and m.cor_descricao_linx = s.cor_descricao_linx
  left join public.estoque_precos_atual pr
    on pr.produto = s.produto
   and pr.cor_codigo = s.cor_codigo
  where s.produto = v_produto
    and s.tamanho_venda is not null
  order by s.cor_codigo, s.tamanho_key;
end;
$$;

create or replace function public.get_estoque_por_codigo_barra(
  p_session_token text,
  p_codigo_barra text
)
returns table (
  resultado text,
  codigo_barra text,
  produto text,
  desc_produto text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  outras_cores_disponiveis integer,
  sync_concluido_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_codigo text;
  v_b record;
  v_desc text;
  v_label text;
  v_qty integer;
  v_cor_total bigint;
  v_prod_total bigint;
  v_outras integer;
  v_resultado text;
  v_fresh timestamptz;
  v_nome text;
  v_familia text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_codigo := btrim(coalesce(p_codigo_barra, ''));
  if length(v_codigo) = 0 then
    return;
  end if;

  select f.concluido_em into v_fresh from public.estoque_freshness_atual() f;

  select * into v_b from public.estoque_barcodes eb where eb.codigo_barra = v_codigo;
  if not found then
    return query select 'NAO_ENCONTRADO'::text, v_codigo, null::text, null::text, null::text,
      null::text, null::text, null::integer, null::text, null::integer, null::integer, v_fresh;
    return;
  end if;

  select coalesce(sum(greatest(a.quantidade_estoque, 0)), 0) into v_cor_total
  from public.estoque_atual a
  where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo;

  select coalesce(sum(greatest(a.quantidade_estoque, 0)), 0) into v_prod_total
  from public.estoque_atual a
  where a.produto = v_b.produto;

  select count(*)::integer into v_outras
  from (
    select a.cor_codigo
    from public.estoque_atual a
    where a.produto = v_b.produto and a.cor_codigo <> v_b.cor_codigo
    group by a.cor_codigo
    having sum(greatest(a.quantidade_estoque, 0)) > 0
  ) o;

  -- Live inventory row for this exact size (absent when the colour is sold out).
  select a.tamanho_venda, greatest(a.quantidade_estoque, 0) into v_label, v_qty
  from public.estoque_atual a
  where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo
    and a.tamanho_key = v_b.tamanho_key;
  v_qty := coalesce(v_qty, 0);

  select a.desc_produto into v_desc
  from public.estoque_atual a
  where a.produto = v_b.produto
  order by (a.cor_codigo = v_b.cor_codigo) desc, a.cor_codigo
  limit 1;

  v_resultado := case
    when v_qty > 0 then 'DISPONIVEL'
    when v_cor_total > 0 then 'TAMANHO_ESGOTADO'
    when v_prod_total > 0 then 'COR_ESGOTADA'
    else 'REFERENCIA_ESGOTADA'
  end;

  select m.cor_nome_portal, m.cor_familia into v_nome, v_familia
  from public.estoque_cores_mapeamento m
  where m.cor_codigo = v_b.cor_codigo
    and m.cor_descricao_linx = coalesce(
      (select a.cor_descricao_linx from public.estoque_atual a
        where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo limit 1),
      v_b.cor_descricao_linx)
  limit 1;

  return query select
    v_resultado, v_b.codigo_barra, v_b.produto,
    coalesce(v_desc, v_b.desc_produto),
    v_b.cor_codigo, v_nome, v_familia,
    v_b.tamanho_key, coalesce(v_label, v_b.tamanho_venda),
    v_qty, v_outras, v_fresh;
end;
$$;

create or replace function public.get_produto_imagens_publicadas(p_session_token text, p_produto text)
returns table (
  cor_codigo text,
  slot text,
  storage_path text,
  width integer,
  height integer,
  publicado_em timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ctx record;
  v_produto text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_produto := pg_catalog.upper(pg_catalog.btrim(coalesce(p_produto, '')));
  if pg_catalog.length(v_produto) = 0 then
    return;
  end if;

  return query
  select p.cor_codigo, a.slot, a.storage_path, a.width, a.height, p.publicado_em
    from public.produto_imagem_publicacoes p
    join public.produto_imagem_publicacao_arquivos a on a.publicacao_id = p.id
   where p.produto = v_produto
     and p.status = 'ativa'
   order by p.cor_codigo, a.slot;
end;
$$;

drop function if exists public.rene_catalogo_buscar(text, integer);
drop function if exists public.rene_catalogo_produto(text);
drop function if exists public.rene_catalogo_codigo_barra(text);
drop function if exists public.api_meta_catalogo();
drop function if exists public.api_url_imagem_publicada(text);
drop function if exists public.estoque_buscar_produtos_dados(text);
drop function if exists public.estoque_produto_detalhe_dados(text);
drop function if exists public.estoque_codigo_barra_dados(text);
drop function if exists public.produto_imagens_publicadas_dados(text);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'catalogo');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'catalogo');
delete from public.api_credencial_escopos where escopo = 'catalogo';
delete from public.api_endpoints where escopo = 'catalogo';
delete from public.api_escopos where codigo = 'catalogo';



-- ==================== 20261127_101_api_maquina_ROLLBACK.sql
-- Rollback for 20261127_101_add_api_maquina_foundation.sql and
-- 20261130_201_exclude_assistente_from_escala_periodo.sql (René API, Slice 0).
--
-- Prefer the non-destructive kill switch first (see scripts/rene-api/qa_operacoes.sql):
--   update public.funcionarios set is_active = false where cargo = 'Assistente';
-- which stops every credential immediately and keeps the audit trail.
--
-- This full rollback DELETES the API audit trail and the René identity. It
-- aborts if René is referenced by any business row (e.g. a Slice 7 search-term
-- suggestion), so attributed history is never silently lost. Run as postgres.

do $$
begin
  if exists (
    select 1 from public.estoque_termos_busca t
    join public.funcionarios f on f.id = t.sugerido_por
    where f.cargo = 'Assistente'
  ) then
    raise exception '[QA-S15 full_chain_rollback_rehearsal] ROLLBACK_ABORTADO: Assistente identity is referenced by estoque_termos_busca; deactivate instead';
  end if;
end;
$$;

drop function if exists public.rene_status();
drop function if exists public.api_provisionar_credencial(text, text, text[], text, int, text);
drop function if exists public.api_revogar_credencial(text, text);
drop function if exists public.api_definir_limites(text, int, int);
drop function if exists public.api_autorizar(text);
drop function if exists public.api_registrar_auditoria(uuid, text, text, int, jsonb);
drop function if exists public.api_resposta_erro(text);
drop function if exists public.api_limpeza_oportunista();
drop function if exists public.api_token_da_requisicao();

drop table if exists public.api_auditoria;
drop table if exists public.api_falhas_autenticacao;
drop table if exists public.api_uso_janelas;
drop table if exists public.api_credencial_escopos;
drop table if exists public.api_credenciais;
drop table if exists public.api_endpoints;
drop table if exists public.api_escopos;
drop table if exists public.api_config;

-- Operational-exclusion triggers, wherever they were attached.
do $$
declare
  r record;
begin
  for r in
    select t.tgrelid::regclass as tabela
    from pg_trigger t
    where t.tgname = 'trg_bloquear_identidade_maquina' and not t.tgisinternal
  loop
    execute format('drop trigger trg_bloquear_identidade_maquina on %s', r.tabela);
  end loop;
end;
$$;
drop function if exists public.api_bloquear_identidade_maquina();

drop trigger if exists trg_assistente_sem_permissoes on public.funcionarios;
drop function if exists public.api_assistente_sem_permissoes();

drop trigger if exists trg_cargo_assistente_imutavel on public.funcionarios;
drop function if exists public.api_cargo_assistente_imutavel();

delete from public.funcionarios where cargo = 'Assistente';

alter table public.funcionarios drop constraint if exists funcionarios_assistente_sem_atributos_humanos;
alter table public.funcionarios drop constraint funcionarios_cargo_check;
alter table public.funcionarios
  add constraint funcionarios_cargo_check
  check (cargo in ('Vendedor', 'Caixa', 'Gerente', 'Administrador', 'Observador'));

-- list_active_employees back to its 20261127_001 (Observador) definition.
create or replace function public.list_active_employees()
returns table(funcionario_id uuid, nome text)
language sql
stable
security definer
set search_path to 'public'
as $$
    select
        f.id as funcionario_id,
        f.nome::text as nome
    from public.funcionarios f
    where f.is_active = true
      and f.cargo <> 'Observador'
    order by f.nome;
$$;

-- get_escala_periodo back to its 20261130_101 (Observador Escala exclusion)
-- definition, i.e. without the `f.cargo <> 'Assistente'` predicate added by
-- 20261130_201. Drift check first: if a later migration changed this
-- function, regenerate this section from the live definition instead.
create or replace function public.get_escala_periodo(p_session_token text, p_data_inicio date, p_data_fim date)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_caller_gestao boolean;
  v_pode_ver_gestao boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_data_fim < p_data_inicio or p_data_fim - p_data_inicio > 31 then
    raise exception using errcode = 'P0001', message = 'INTERVALO_INVALIDO';
  end if;

  select f.escala_grupo_gestao into v_caller_gestao
  from public.funcionarios f
  where f.id = v_ctx.id_funcionario;

  v_pode_ver_gestao := (v_ctx.cargo = 'Administrador' or coalesce(v_caller_gestao, false));

  return query
  select
    d.dia::date,
    f.id,
    f.nome::text,
    f.apelido::text,
    case
      when e.status = 'folga' then 'folga'
      when e.status = 'ferias' then 'ferias'
      when e.status = 'trabalho'
        then public.escala_classificar_turno(e.hora_inicio, e.hora_fim, h.abertura, h.fechamento)
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_inicio end as hora_inicio,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_fim end as hora_fim,
    fer.nome as feriado_nome,
    fer.abrangencia as feriado_abrangencia
  from generate_series(p_data_inicio, p_data_fim, interval '1 day') as d(dia)
  cross join public.funcionarios f
  cross join lateral public.loja_horario_do_dia(d.dia::date) h
  left join public.feriados fer on fer.data = d.dia::date
  left join public.escala_publicacoes ep
    on ep.mes_referencia = date_trunc('month', d.dia)::date and ep.ativa = true
  left join public.escala_entradas e
    on e.id_publicacao = ep.id and e.id_funcionario = f.id and e.data = d.dia::date
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.cargo <> 'Observador'
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;



-- ==================== End-state assertions: pre-René Production state.
do $$
declare
  r record;
begin
  assert not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
                     and (p.proname like 'api\_%' or p.proname like 'rene\_%' or p.proname like '%\_dados')), '[QA-S15 full_chain_rollback_rehearsal] C1 René functions left';
  assert not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relname like 'api\_%'), '[QA-S15 full_chain_rollback_rehearsal] C2 api tables left';
  assert not exists (select 1 from pg_trigger where tgname in ('trg_bloquear_identidade_maquina', 'trg_cargo_assistente_imutavel', 'trg_assistente_sem_permissoes')), '[QA-S15 full_chain_rollback_rehearsal] C3 triggers left';
  assert not exists (select 1 from public.funcionarios where cargo = 'Assistente'), '[QA-S15 full_chain_rollback_rehearsal] C4 Assistente left';
  assert (select pg_get_constraintdef(oid) from pg_constraint where conname = 'funcionarios_cargo_check') not like '%Assistente%', '[QA-S15 full_chain_rollback_rehearsal] C5 cargo check';
  -- Employee RPC bodies equal the Production snapshots (comment/whitespace-normalised md5).
  for r in select * from (values
      ('buscar_produtos_estoque',        'cd7b3ad015e886878baadf2c70ffaabc'),
      ('get_produto_estoque_detalhe',    '484d153d80b970605f2c608db5fa2cfd'),
      ('get_estoque_por_codigo_barra',   '43b32b777dc97a79303183e0015212ed'),
      ('get_produto_imagens_publicadas', '1bb1102bd94dd7cc7f5d3234205da61b'),
      ('get_lista_vez_estado',           '834db0ec2071cb2e0bef59499aba9586'),
      ('get_escala_periodo',             '86c757ef03d3c84fb7aad66f8c28949d')) v(fn, h) loop
    assert (select md5(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', '', 'g')) = r.h
                   and p.proacl::text = '{postgres=X/postgres,anon=X/postgres}' and p.prosecdef and p.provolatile = 's'
            from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = r.fn), '[QA-S15 full_chain_rollback_rehearsal] C6 not Production body/contract: ' || r.fn;
  end loop;
  assert (select md5(regexp_replace(prosrc, '\s+', '', 'g')) from pg_proc where proname = 'list_active_employees') = 'c7c81a1b1410948d9f7d995e86d00ced', '[QA-S15 full_chain_rollback_rehearsal] C7 list_active_employees not the Production body';
  assert (select count(*) from public.list_observadores()) = 2 and exists (select 1 from pg_proc where proname = 'assert_not_observador'), '[QA-S15 full_chain_rollback_rehearsal] C8 Observador affected';
end $$;

rollback;

-- =============================================================================
-- S16 — Production provisioning guards (simulated prod, rolled back)
-- Source: supabase/tests/api_producao_provisionamento.sql (sha256 8b085e79eb525343)
-- =============================================================================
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
  assert v_amb_original = 'qa', '[QA-S16 api_producao_provisionamento] P0 not the QA environment (refusing to run)';

  -- A. Unconfigured environment: nothing can be provisioned.
  update public.api_config set ambiente = 'nao_configurado' where id = 1;
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''status''], ''t'', 3)', c_h)) = 'AMBIENTE_NAO_CONFIGURADO', '[QA-S16 api_producao_provisionamento] A1 prod id accepted while unconfigured';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_qa_0000aaa3'', %L, array[''status''], ''t'', 3)', c_h)) = 'AMBIENTE_NAO_CONFIGURADO', '[QA-S16 api_producao_provisionamento] A1 qa id accepted while unconfigured';

  -- B. QA: behaviour preserved; a prod identifier is refused.
  update public.api_config set ambiente = 'qa' where id = 1;
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''status''], ''t'', 3)', c_h)) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', '[QA-S16 api_producao_provisionamento] B1 prod id accepted in QA';
  v_q1 := public.api_provisionar_credencial('rene_qa_0000aaa3', public.hash_session_token(c_tq1), array['status','catalogo','vendas'], 'qa amplo', 90);
  assert (select ambiente = 'qa' and expira_em > now() + interval '89 days' from public.api_credenciais where id = v_q1), '[QA-S16 api_producao_provisionamento] B2 qa credential shape';
  assert (select count(*) from public.api_credencial_escopos where id_credencial = v_q1) = 3, '[QA-S16 api_producao_provisionamento] B2 qa scopes not unrestricted';

  -- C. Production (simulated): identifier validation.
  update public.api_config set ambiente = 'prod' where id = 1;
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_qa_0000aaa9'', %L, array[''status''], ''t'', 3)', c_h)) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', '[QA-S16 api_producao_provisionamento] C1 qa id accepted in prod';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000AAAA'', %L, array[''status''], ''t'', 3)', c_h)) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', '[QA-S16 api_producao_provisionamento] C1 uppercase hex accepted';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1x'', %L, array[''status''], ''t'', 3)', c_h)) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', '[QA-S16 api_producao_provisionamento] C1 trailing char accepted';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(null, %L, array[''status''], ''t'', 3)', c_h)) = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL', '[QA-S16 api_producao_provisionamento] C1 null id accepted';
  assert pg_temp.erro_de('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', ''abc'', array[''status''], ''t'', 3)') = 'HASH_INVALIDO', '[QA-S16 api_producao_provisionamento] C2 bad hash';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[]::text[], ''t'', 3)', c_h)) = 'ESCOPOS_OBRIGATORIOS', '[QA-S16 api_producao_provisionamento] C2 empty scopes';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''status''], ''t'', 91)', c_h)) = 'VALIDADE_INVALIDA', '[QA-S16 api_producao_provisionamento] C2 91 days';

  -- D. Initial stage: status-only and at most 7 days until proven.
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''status''], ''t'', 8)', c_h)) = 'PRODUCAO_ESTAGIO_INICIAL', '[QA-S16 api_producao_provisionamento] D1 8-day first credential';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''status'',''catalogo''], ''t'', 3)', c_h)) = 'PRODUCAO_ESTAGIO_INICIAL', '[QA-S16 api_producao_provisionamento] D1 widened first credential';
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa1'', %L, array[''catalogo''], ''t'', 3)', c_h)) = 'PRODUCAO_ESTAGIO_INICIAL', '[QA-S16 api_producao_provisionamento] D1 non-status first credential';
  assert not exists (select 1 from public.api_credenciais where ambiente = 'prod'), '[QA-S16 api_producao_provisionamento] D1 rejected call left a row';

  v_p1 := public.api_provisionar_credencial('rene_prod_0000aaa1', public.hash_session_token(c_tp1), array['status'], 'prod inicial', 3);
  assert (select ambiente = 'prod' and expira_em <= now() + interval '3 days' + interval '1 minute' and token_hash = encode(extensions.digest(c_tp1, 'sha256'), 'hex') from public.api_credenciais where id = v_p1), '[QA-S16 api_producao_provisionamento] D2 prod credential shape or hash';
  assert not exists (select 1 from public.api_credenciais c where c::text like '%' || repeat('P', 43) || '%'), '[QA-S16 api_producao_provisionamento] D2 plaintext stored';

  -- Unproven: a second, widened credential is still refused.
  assert pg_temp.erro_de(format('select public.api_provisionar_credencial(''rene_prod_0000aaa2'', %L, array[''status'',''vendas''], ''t'', 7)', c_h)) = 'PRODUCAO_ESTAGIO_INICIAL', '[QA-S16 api_producao_provisionamento] D3 widened before proof';

  -- E. Authentication isolation between environments.
  assert pg_temp.chamar(c_tq1) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S16 api_producao_provisionamento] E1 qa credential accepted in prod';
  v_r := pg_temp.chamar(c_tp1);
  assert (v_r ->> 'ok')::boolean and v_r #>> '{dados,credencial,ambiente}' = 'prod' and v_r #>> '{dados,credencial,identificador}' = 'rene_prod_0000aaa1', '[QA-S16 api_producao_provisionamento] E2 prod credential rejected in prod: ' || v_r::text;
  assert v_r::text not like '%' || repeat('P', 43) || '%', '[QA-S16 api_producao_provisionamento] E2 credential echoed';

  -- A denied call does not count as proof; the successful status call above does.
  assert exists (select 1 from public.api_auditoria where id_credencial = v_p1 and endpoint = 'status' and resultado = 'ok'), '[QA-S16 api_producao_provisionamento] E3 status ok not audited';

  -- F. Proven: widening and longer validity are now allowed (the rotation step).
  v_p2 := public.api_provisionar_credencial('rene_prod_0000aaa2', public.hash_session_token(c_tp2), array['status','vendas'], 'prod ampliada', 90);
  assert (select count(*) = 2 and bool_and(ambiente = 'prod') from public.api_credencial_escopos s join public.api_credenciais c on c.id = s.id_credencial where c.id = v_p2), '[QA-S16 api_producao_provisionamento] F1 widened prod scopes';
  assert (pg_temp.chamar(c_tp2) ->> 'ok')::boolean, '[QA-S16 api_producao_provisionamento] F1 widened credential rejected';

  -- G. Revocation and kill switch unchanged.
  assert public.api_revogar_credencial('rene_prod_0000aaa1', 'rotacao'), '[QA-S16 api_producao_provisionamento] G1 revoke';
  assert pg_temp.chamar(c_tp1) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S16 api_producao_provisionamento] G1 revoked credential accepted';
  update public.api_config set ambiente = 'qa' where id = 1;
  assert pg_temp.chamar(c_tp2) ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S16 api_producao_provisionamento] G2 prod credential accepted in qa';
  assert exists (select 1 from public.api_falhas_autenticacao where motivo = 'ambiente_incompativel' and id_credencial = v_p2), '[QA-S16 api_producao_provisionamento] G2 mismatch not recorded';

  -- H. Privileges: only the owner role may call the provisioning function.
  assert not has_function_privilege('anon', 'public.api_provisionar_credencial(text,text,text[],text,int,text)', 'execute'), '[QA-S16 api_producao_provisionamento] H1 anon can provision';
  assert not has_function_privilege('authenticated', 'public.api_provisionar_credencial(text,text,text[],text,int,text)', 'execute'), '[QA-S16 api_producao_provisionamento] H1 authenticated can provision';
  assert not has_function_privilege('service_role', 'public.api_provisionar_credencial(text,text,text[],text,int,text)', 'execute'), '[QA-S16 api_producao_provisionamento] H1 service_role can provision';

  update public.api_config set ambiente = v_amb_original where id = 1;
  raise notice 'api_producao_provisionamento: ALL CHECKS PASSED';
end;
$$;

rollback;

-- =============================================================================
-- S17 — Inventory reconciliation endpoints (rene_estoque_total / rene_estoque_excecoes)
-- Source: supabase/tests/api_estoque_reconciliacao.sql (sha256 926f09906142023a)
-- =============================================================================
-- Verification for 20261207_101_add_rene_estoque_reconciliacao.sql (René API:
-- store-wide inventory reconciliation). Run AFTER the migration, as postgres in
-- the QA SQL Editor. One transaction, rolled back. Fictional data only
-- (references ZZQA-*, fictional credentials). Existing QA data is only READ.
-- Expected SQL Editor result: "Success. No rows returned".
--
-- Sections: A privileges · B registry · C authentication/scope/rate limit/
-- disabled endpoint · D missing capture · E publish (mixed fixture) · F total ·
-- G exceptions and pagination · H failure indicator · I rejected payloads
-- change nothing · J empty inventory · K attempt log is bounded · L Consulta
-- de Estoque outputs untouched · M audit.
begin;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k collate "C") from jsonb_object_keys(p) k $f$;

-- Fixture: six product/colour groups of the fictional store.
--   ZZQA-ACESS/1QA  aggregate 5, cells 3+1 = 4           -> +1 divergence (accessory)
--   ZZQA-BERMU/0QA  aggregate -4, cells -2 -2            -> aggregate negative + 2 negative cells
--   ZZQA-CAMIS/0QA  aggregate 10, cells 4+3+3            -> normal
--   ZZQA-CAMIS/1QA  aggregate 3, cells -1+2+2 = 3        -> one negative cell, aggregate fine
--   ZZQA-NULO/0QA   aggregate 0, cells 0                 -> zero group
--   ZZQA-TENIS/0QA  aggregate 2, labelled 1+1, one UNLABELLED cell +1 -> -1 divergence
-- Signed aggregate 16 = positives 20 + negatives -4. Positive labelled cells 9
-- over 3 references (ACESS, CAMIS, TENIS). Negative cells 3, -5 units.
-- Divergences +1 and -1 (net 0, 2 groups). Exceptions: 1 + 3 + 2 = 6.
create function pg_temp.resumo(p_extra jsonb default '{}'::jsonb)
returns jsonb language sql as $f$
  select jsonb_build_object(
    'unidades_total', 16, 'unidades_positivas', 20, 'unidades_negativas', -4,
    'grupos_total', 6, 'grupos_positivos', 4, 'grupos_negativos', 1, 'grupos_zero', 1,
    'referencias_com_estoque', 3, 'skus_com_estoque', 9,
    'celulas_negativas', 3, 'unidades_celulas_negativas', -5,
    'grupos_divergentes', 2, 'divergencia_liquida', 0,
    'celulas_sem_rotulo_com_saldo', 1, 'unidades_sem_rotulo', 1,
    'categorias', jsonb_build_object(
      'estoque_negativo', jsonb_build_object('status', 'disponivel'),
      'estoque_reservado', jsonb_build_object('status', 'indisponivel', 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'),
      'estoque_defeituoso', jsonb_build_object('status', 'indisponivel', 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'),
      'estoque_em_transito', jsonb_build_object('status', 'indisponivel', 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'))
  ) || p_extra;
$f$;

create function pg_temp.excecoes()
returns jsonb language sql as $f$
  select jsonb_build_array(
    jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'sku', 'produto', 'ZZQA-CAMIS', 'cor_codigo', '1QA',
      'tamanho_key', 1, 'tamanho_venda', 'P', 'posicao_rotulada', true, 'quantidade', -1,
      'desc_produto', 'CAMISETA FICTICIA QA', 'tipo_produto', 'CAMISETA', 'linha', 'MASCULINO', 'grade', 'GQA', 'cor_descricao_linx', 'AZUL QA LINX'),
    jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'agregado', 'produto', 'ZZQA-BERMU', 'cor_codigo', '0QA',
      'quantidade', -4, 'quantidade_agregada', -4, 'soma_celulas', -4,
      'desc_produto', 'BERMUDA FICTICIA QA', 'tipo_produto', 'BERMUDA', 'linha', 'MASCULINO', 'grade', 'GQA', 'cor_descricao_linx', 'VERDE QA LINX'),
    jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'sku', 'produto', 'ZZQA-BERMU', 'cor_codigo', '0QA',
      'tamanho_key', 2, 'tamanho_venda', 'M', 'posicao_rotulada', true, 'quantidade', -2,
      'desc_produto', 'BERMUDA FICTICIA QA', 'cor_descricao_linx', 'VERDE QA LINX'),
    jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'sku', 'produto', 'ZZQA-BERMU', 'cor_codigo', '0QA',
      'tamanho_key', 1, 'tamanho_venda', 'P', 'posicao_rotulada', true, 'quantidade', -2,
      'desc_produto', 'BERMUDA FICTICIA QA', 'cor_descricao_linx', 'VERDE QA LINX'),
    jsonb_build_object('categoria', 'divergencia_agregado_tamanhos', 'nivel', 'agregado', 'produto', 'ZZQA-ACESS', 'cor_codigo', '1QA',
      'quantidade', 1, 'quantidade_agregada', 5, 'soma_celulas', 4,
      'desc_produto', 'CINTO FICTICIO QA', 'tipo_produto', 'ACESSORIOS', 'cor_descricao_linx', 'PRETO QA LINX'),
    jsonb_build_object('categoria', 'divergencia_agregado_tamanhos', 'nivel', 'agregado', 'produto', 'ZZQA-TENIS', 'cor_codigo', '0QA',
      'quantidade', -1, 'quantidade_agregada', 2, 'soma_celulas', 3,
      'desc_produto', 'TENIS FICTICIO QA')
  );
$f$;

-- Runs a statement that must fail with an exact message; returns it.
create function pg_temp.erro_de(p_sql text)
returns text language plpgsql as $f$
begin
  execute p_sql;
  return null;
exception when others then
  return sqlerrm;
end;
$f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000e001.' || repeat('E', 43);
  c_tok_status constant text := 'rene_qa_0000e002.' || repeat('F', 43);
  c_tok_rev constant text := 'rene_qa_0000e003.' || repeat('G', 43);
  v_cred uuid; v_cred_status uuid; v_cred_rev uuid;
  v_r jsonb; v_r2 jsonb; v_n int; v_id uuid; v_id2 uuid;
  v_hash_antes text; v_hash_depois text; v_fresh_antes timestamptz;
  v_meta_antes jsonb;
  v_cap_antes uuid;
  v_ordens int[]; v_apos int; v_pag int;
  r record;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '[QA-S17 api_estoque_reconciliacao] 0 not the René QA environment';
  assert not exists (select 1 from public.estoque_linx_captura), '[QA-S17 api_estoque_reconciliacao] 0 QA already holds a capture (test needs a clean state)';

  -- Baseline of what the Consulta de Estoque publishes (section L).
  select md5(coalesce(string_agg(a::text, '|' order by a.produto, a.cor_codigo, a.tamanho_key), '')) into v_hash_antes from public.estoque_atual a;
  select f.concluido_em into v_fresh_antes from public.estoque_freshness_atual() f;
  v_meta_antes := public.api_meta_catalogo() - 'gerado_em';

  v_cred := public.api_provisionar_credencial('rene_qa_0000e001', public.hash_session_token(c_tok), array['catalogo'], 'teste reconciliacao');
  v_cred_status := public.api_provisionar_credencial('rene_qa_0000e002', public.hash_session_token(c_tok_status), array['status'], 'teste status');
  v_cred_rev := public.api_provisionar_credencial('rene_qa_0000e003', public.hash_session_token(c_tok_rev), array['catalogo'], 'teste revogada');
  perform public.api_definir_limites('rene_qa_0000e001', 600, 100000);

  -- A. Privileges and attributes
  assert has_function_privilege('anon', 'public.rene_estoque_total()', 'execute')
     and not has_function_privilege('authenticated', 'public.rene_estoque_total()', 'execute')
     and not has_function_privilege('service_role', 'public.rene_estoque_total()', 'execute'), '[QA-S17 api_estoque_reconciliacao] A1 total grants';
  assert has_function_privilege('anon', 'public.rene_estoque_excecoes(integer,integer,uuid)', 'execute')
     and not has_function_privilege('authenticated', 'public.rene_estoque_excecoes(integer,integer,uuid)', 'execute')
     and not has_function_privilege('service_role', 'public.rene_estoque_excecoes(integer,integer,uuid)', 'execute'), '[QA-S17 api_estoque_reconciliacao] A1 excecoes grants';
  assert (select count(*) from pg_proc where oid in ('public.rene_estoque_total()'::regprocedure,
            'public.rene_estoque_excecoes(integer,integer,uuid)'::regprocedure)
          and prosecdef and provolatile = 'v' and array_to_string(proconfig, ',') = 'search_path=public, pg_temp') = 2, '[QA-S17 api_estoque_reconciliacao] A2 attributes';
  for r in select unnest(array[
      'public.estoque_reconciliacao_publicar(timestamptz,timestamptz,text,text,jsonb,jsonb)',
      'public.estoque_reconciliacao_registrar_erro(timestamptz,text,text)']) f loop
    assert has_function_privilege('service_role', r.f::regprocedure, 'execute')
       and not has_function_privilege('anon', r.f::regprocedure, 'execute')
       and not has_function_privilege('authenticated', r.f::regprocedure, 'execute'), '[QA-S17 api_estoque_reconciliacao] A3 capture function grants ' || r.f;
    assert (select prosecdef and array_to_string(proconfig, ',') = 'search_path=public, pg_temp' from pg_proc where oid = r.f::regprocedure), '[QA-S17 api_estoque_reconciliacao] A3 attributes ' || r.f;
  end loop;
  for r in select unnest(array['public.estoque_linx_captura', 'public.estoque_linx_excecoes', 'public.estoque_linx_captura_tentativas']) t loop
    assert (select relrowsecurity from pg_class where oid = r.t::regclass) and not exists (select 1 from pg_policy where polrelid = r.t::regclass), '[QA-S17 api_estoque_reconciliacao] A4 RLS ' || r.t;
    assert not has_table_privilege('anon', r.t::regclass, 'select,insert,update,delete')
       and not has_table_privilege('authenticated', r.t::regclass, 'select,insert,update,delete')
       and not has_table_privilege('service_role', r.t::regclass, 'select,insert,update,delete'), '[QA-S17 api_estoque_reconciliacao] A4 privileges ' || r.t;
  end loop;
  for r in select p.oid, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace
             and p.proname in ('api_estoque_ultima_falha', 'api_estoque_categorias', 'api_estoque_divergencias', 'api_meta_estoque_reconciliacao') loop
    assert not has_function_privilege('anon', r.oid, 'execute') and not has_function_privilege('service_role', r.oid, 'execute')
       and not (select prosecdef from pg_proc where oid = r.oid), '[QA-S17 api_estoque_reconciliacao] A5 helper ' || r.proname;
  end loop;

  -- B. Registry: existing scope, no new scope, API version 1
  assert (select count(*) from public.api_endpoints where codigo in ('estoque_total', 'estoque_excecoes') and escopo = 'catalogo' and ativo) = 2, '[QA-S17 api_estoque_reconciliacao] B1 endpoints';
  assert (select parametros_auditaveis from public.api_endpoints where codigo = 'estoque_total') = '{}'
     and (select parametros_auditaveis from public.api_endpoints where codigo = 'estoque_excecoes') = array['limite', 'apos', 'captura_id'], '[QA-S17 api_estoque_reconciliacao] B2 audit allowlists';
  assert (select count(*) from public.api_escopos) = 11, '[QA-S17 api_estoque_reconciliacao] B3 scope added';

  -- C. Authentication, scope, disabled endpoint, revocation
  perform pg_temp.hdr(null);
  assert public.rene_estoque_total() ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S17 api_estoque_reconciliacao] C1 total no credential';
  assert public.rene_estoque_excecoes() ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S17 api_estoque_reconciliacao] C1 excecoes no credential';
  perform pg_temp.hdr('rene_qa_0000e009.' || repeat('Z', 43));
  assert public.rene_estoque_total() ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S17 api_estoque_reconciliacao] C2 unknown credential';
  perform pg_temp.hdr(c_tok_status);
  assert public.rene_estoque_total() ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S17 api_estoque_reconciliacao] C3 total scope';
  assert public.rene_estoque_excecoes() ->> 'erro' = 'ESCOPO_NEGADO', '[QA-S17 api_estoque_reconciliacao] C3 excecoes scope';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred_status and resultado = 'escopo_negado'
          and endpoint in ('estoque_total', 'estoque_excecoes')) = 2, '[QA-S17 api_estoque_reconciliacao] C3 denials audited';
  perform public.api_revogar_credencial('rene_qa_0000e003', 'teste');
  perform pg_temp.hdr(c_tok_rev);
  assert public.rene_estoque_total() ->> 'erro' = 'NAO_AUTENTICADO', '[QA-S17 api_estoque_reconciliacao] C4 revoked credential';
  perform pg_temp.hdr(c_tok);
  update public.api_endpoints set ativo = false where codigo = 'estoque_total';
  assert public.rene_estoque_total() ->> 'erro' = 'ENDPOINT_INDISPONIVEL', '[QA-S17 api_estoque_reconciliacao] C5 disabled total';
  assert public.rene_estoque_excecoes() ->> 'erro' <> 'ENDPOINT_INDISPONIVEL', '[QA-S17 api_estoque_reconciliacao] C5 disabling total disabled excecoes';
  update public.api_endpoints set ativo = false where codigo = 'estoque_excecoes';
  assert public.rene_estoque_excecoes() ->> 'erro' = 'ENDPOINT_INDISPONIVEL', '[QA-S17 api_estoque_reconciliacao] C5 disabled excecoes';
  update public.api_endpoints set ativo = true where codigo in ('estoque_total', 'estoque_excecoes');

  -- D. No capture yet: unavailable, never a zero total
  v_r := public.rene_estoque_total();
  assert v_r ->> 'erro' = 'ESTOQUE_INDISPONIVEL' and not (v_r ->> 'ok')::boolean and not (v_r ? 'dados'), '[QA-S17 api_estoque_reconciliacao] D1 total without capture: ' || v_r::text;
  v_r := public.rene_estoque_excecoes();
  assert v_r ->> 'erro' = 'ESTOQUE_INDISPONIVEL' and not (v_r ? 'dados'), '[QA-S17 api_estoque_reconciliacao] D1 excecoes without capture';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'endpoint_indisponivel' and linhas = 0
          and endpoint = 'estoque_total') = 1
     and (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'endpoint_indisponivel' and linhas = 0
          and endpoint = 'estoque_excecoes') >= 1, '[QA-S17 api_estoque_reconciliacao] D2 unavailable audited';

  -- E. Publish the mixed fixture
  select * into r from public.estoque_reconciliacao_publicar(now() - interval '20 minutes', now() - interval '20 minutes',
    'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes());
  assert r.excecoes_gravadas = 6 and r.captura_id is not null, '[QA-S17 api_estoque_reconciliacao] E1 publish result';
  v_id := r.captura_id;
  assert (select count(*) from public.estoque_linx_captura) = 1 and (select captura_id from public.estoque_linx_captura) = v_id, '[QA-S17 api_estoque_reconciliacao] E2 singleton';
  assert (select count(*) from public.estoque_linx_excecoes where captura_id = v_id) = 6, '[QA-S17 api_estoque_reconciliacao] E2 exceptions';
  assert (select array_agg(produto || '/' || categoria || '/' || nivel || '/' || coalesce(tamanho_key::text, '-') order by ordem)
          from public.estoque_linx_excecoes where captura_id = v_id) = array[
            'ZZQA-ACESS/divergencia_agregado_tamanhos/agregado/-', 'ZZQA-TENIS/divergencia_agregado_tamanhos/agregado/-',
            'ZZQA-BERMU/estoque_negativo/agregado/-', 'ZZQA-BERMU/estoque_negativo/sku/1',
            'ZZQA-BERMU/estoque_negativo/sku/2', 'ZZQA-CAMIS/estoque_negativo/sku/1'], '[QA-S17 api_estoque_reconciliacao] E3 deterministic order';
  assert (select count(*) from public.estoque_linx_captura_tentativas where status = 'sucesso' and captura_id = v_id) = 1, '[QA-S17 api_estoque_reconciliacao] E4 attempt logged';

  -- F. rene_estoque_total
  v_r := public.rene_estoque_total();
  assert (v_r ->> 'ok')::boolean, '[QA-S17 api_estoque_reconciliacao] F1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'captura_id,desatualizado,estoque_atualizado_em,excecoes,fonte,grupos,idade_minutos,referencias_com_estoque,skus_com_estoque,ultima_sincronizacao_falhou,unidades_negativas,unidades_positivas,unidades_total', '[QA-S17 api_estoque_reconciliacao] F2 keys: ' || pg_temp.chaves(v_r -> 'dados');
  assert (v_r #>> '{dados,unidades_total}')::bigint = 16 and (v_r #>> '{dados,unidades_positivas}')::bigint = 20
     and (v_r #>> '{dados,unidades_negativas}')::bigint = -4, '[QA-S17 api_estoque_reconciliacao] F3 signed totals';
  assert (v_r #>> '{dados,referencias_com_estoque}')::int = 3 and (v_r #>> '{dados,skus_com_estoque}')::int = 9, '[QA-S17 api_estoque_reconciliacao] F4 reference and SKU counts';
  assert (v_r #>> '{dados,idade_minutos}')::int = 20 and not (v_r #>> '{dados,desatualizado}')::boolean
     and not (v_r #>> '{dados,ultima_sincronizacao_falhou}')::boolean, '[QA-S17 api_estoque_reconciliacao] F5 freshness';
  assert (v_r #>> '{dados,estoque_atualizado_em}')::timestamptz = (v_r #>> '{meta,estoque_atualizado_em}')::timestamptz
     and (v_r #>> '{dados,captura_id}')::uuid = v_id and (v_r #>> '{meta,captura_id}')::uuid = v_id
     and (v_r #>> '{meta,versao_api}')::int = 1, '[QA-S17 api_estoque_reconciliacao] F6 freshness consistent in dados and meta';
  assert v_r #>> '{dados,fonte,filial}' = 'LACOSTE SHOPPING  MANAUS' and (v_r #>> '{dados,grupos,total}')::int = 6
     and (v_r #>> '{dados,grupos,negativos}')::int = 1 and (v_r #>> '{dados,grupos,zero}')::int = 1, '[QA-S17 api_estoque_reconciliacao] F7 source and groups';
  -- Exception summaries: detected / unavailable are distinguishable; levels never summed.
  assert (v_r #>> '{dados,excecoes,total_ocorrencias}')::int = 6, '[QA-S17 api_estoque_reconciliacao] F8 total occurrences';
  assert (select jsonb_agg(c ->> 'status' order by ord) from jsonb_array_elements(v_r #> '{dados,excecoes,categorias}') with ordinality t(c, ord))
         = '["detectado", "indisponivel", "indisponivel", "indisponivel"]'::jsonb, '[QA-S17 api_estoque_reconciliacao] F9 category statuses';
  assert (v_r #>> '{dados,excecoes,categorias,0,codigo}') = 'estoque_negativo'
     and (v_r #>> '{dados,excecoes,categorias,0,niveis,agregado,ocorrencias}')::int = 1
     and (v_r #>> '{dados,excecoes,categorias,0,niveis,agregado,unidades}')::bigint = -4
     and (v_r #>> '{dados,excecoes,categorias,0,niveis,sku,ocorrencias}')::int = 3
     and (v_r #>> '{dados,excecoes,categorias,0,niveis,sku,unidades}')::bigint = -5, '[QA-S17 api_estoque_reconciliacao] F10 negative levels separate';
  assert (v_r #> '{dados,excecoes,categorias,1,ocorrencias}') = 'null'::jsonb and v_r #>> '{dados,excecoes,categorias,1,codigo}' = 'estoque_reservado'
     and (v_r #>> '{dados,excecoes,categorias,2,ocorrencias}') is null and (v_r #>> '{dados,excecoes,categorias,3,ocorrencias}') is null, '[QA-S17 api_estoque_reconciliacao] F11 unavailable is null, not zero';
  assert (v_r #>> '{dados,excecoes,divergencias_agregado_tamanhos,ocorrencias}')::int = 2
     and (v_r #>> '{dados,excecoes,divergencias_agregado_tamanhos,diferenca_liquida}')::bigint = 0, '[QA-S17 api_estoque_reconciliacao] F12 divergences';
  assert v_r::text !~* '(token_pin|token_hash|session|x-rene-api-key)', '[QA-S17 api_estoque_reconciliacao] F13 secret-like field';

  -- G. rene_estoque_excecoes and pagination
  insert into public.estoque_cores_mapeamento (cor_codigo, cor_descricao_linx, cor_nome_portal, cor_familia)
  values ('0QA', 'VERDE QA LINX', 'Verde QA', 'Verde'), ('1QA', 'AZUL QA LINX', 'Azul QA', 'Azul')
  on conflict (cor_codigo, cor_descricao_linx) do nothing;
  insert into public.estoque_barcodes (codigo_barra, produto, cor_codigo, tamanho_key, tamanho_venda, desc_produto, cor_descricao_linx)
  values ('QA BERMU 0QA P', 'ZZQA-BERMU', '0QA', 1, 'P', 'BERMUDA FICTICIA QA', 'VERDE QA LINX'),
         ('QA BERMU 0QA P2', 'ZZQA-BERMU', '0QA', 1, 'P', 'BERMUDA FICTICIA QA', 'VERDE QA LINX');
  v_r := public.rene_estoque_excecoes();
  assert (v_r ->> 'ok')::boolean, '[QA-S17 api_estoque_reconciliacao] G1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'captura_id,categorias,desatualizado,divergencias_agregado_tamanhos,estoque_atualizado_em,idade_minutos,itens,paginacao,ultima_sincronizacao_falhou,unidades_total', '[QA-S17 api_estoque_reconciliacao] G2 keys: ' || pg_temp.chaves(v_r -> 'dados');
  assert (v_r #>> '{dados,paginacao,total}')::int = 6 and (v_r #>> '{dados,paginacao,quantidade}')::int = 6
     and (v_r #>> '{dados,paginacao,completo}')::boolean and (v_r #> '{dados,paginacao,proxima_apos}') = 'null'::jsonb
     and (v_r #>> '{dados,paginacao,limite}')::int = 100, '[QA-S17 api_estoque_reconciliacao] G3 single page is complete';
  assert pg_temp.chaves(v_r #> '{dados,itens,0}') = 'categoria,codigos_barra,cor_codigo,cor_descricao_linx,cor_familia,cor_nome,descricao,grade,linha,nivel,ordem,posicao_rotulada,produto,quantidade,quantidade_agregada,soma_celulas,tamanho,tamanho_key,tipo', '[QA-S17 api_estoque_reconciliacao] G4 item keys: ' || pg_temp.chaves(v_r #> '{dados,itens,0}');
  -- item 4 = BERMU sku 1 (ordem 4): barcodes and curated colour; item 3 = aggregate level (no barcodes)
  assert (v_r #>> '{dados,itens,3,produto}') = 'ZZQA-BERMU' and (v_r #>> '{dados,itens,3,tamanho_key}')::int = 1
     and v_r #> '{dados,itens,3,codigos_barra}' = '["QA BERMU 0QA P", "QA BERMU 0QA P2"]'::jsonb
     and v_r #>> '{dados,itens,3,cor_nome}' = 'Verde QA' and v_r #>> '{dados,itens,3,tamanho}' = 'P' and (v_r #>> '{dados,itens,3,quantidade}')::int = -2, '[QA-S17 api_estoque_reconciliacao] G5 sku detail';
  assert (v_r #> '{dados,itens,2,codigos_barra}') = 'null'::jsonb and v_r #>> '{dados,itens,2,nivel}' = 'agregado'
     and (v_r #>> '{dados,itens,2,quantidade}')::int = -4 and (v_r #>> '{dados,itens,2,soma_celulas}')::int = -4, '[QA-S17 api_estoque_reconciliacao] G6 aggregate detail';
  assert (v_r #>> '{dados,itens,0,quantidade_agregada}')::int = 5 and (v_r #>> '{dados,itens,0,soma_celulas}')::int = 4
     and (v_r #>> '{dados,itens,0,quantidade}')::int = 1 and v_r #> '{dados,itens,0,cor_nome}' = 'null'::jsonb, '[QA-S17 api_estoque_reconciliacao] G7 divergence detail, unmapped colour is null';
  assert (v_r #>> '{dados,itens,5,produto}') = 'ZZQA-CAMIS' and v_r #>> '{dados,itens,5,cor_nome}' = 'Azul QA'
     and v_r #> '{dados,itens,5,codigos_barra}' = '[]'::jsonb, '[QA-S17 api_estoque_reconciliacao] G8 sku without barcode is an empty list';
  -- Pagination, limit 2 -> 3 pages, every item exactly once, in order.
  v_apos := null; v_pag := 0; v_ordens := '{}';
  loop
    v_r := public.rene_estoque_excecoes(2, v_apos, v_id);
    assert (v_r ->> 'ok')::boolean, '[QA-S17 api_estoque_reconciliacao] G9 page ' || v_r::text;
    v_pag := v_pag + 1;
    assert (v_r #>> '{dados,paginacao,quantidade}')::int = jsonb_array_length(v_r #> '{dados,itens}'), '[QA-S17 api_estoque_reconciliacao] G9 quantity';
    assert (v_r #>> '{dados,paginacao,total}')::int = 6, '[QA-S17 api_estoque_reconciliacao] G9 total on every page';
    select v_ordens || coalesce(array_agg((i ->> 'ordem')::int order by ord), '{}') into v_ordens
    from jsonb_array_elements(v_r #> '{dados,itens}') with ordinality t(i, ord);
    exit when (v_r #>> '{dados,paginacao,completo}')::boolean;
    assert (v_r #>> '{dados,paginacao,proxima_apos}')::int = (select max(x) from unnest(v_ordens) x), '[QA-S17 api_estoque_reconciliacao] G9 cursor';
    v_apos := (v_r #>> '{dados,paginacao,proxima_apos}')::int;
    assert v_pag < 10, '[QA-S17 api_estoque_reconciliacao] G9 runaway pagination';
  end loop;
  assert v_pag = 3 and v_ordens = array[1, 2, 3, 4, 5, 6], '[QA-S17 api_estoque_reconciliacao] G10 pages ' || v_pag || ' ordens ' || v_ordens::text;
  -- Exactly-full last page is complete (limit = total) and a cursor past the end is empty and complete.
  v_r := public.rene_estoque_excecoes(6, null, null);
  assert (v_r #>> '{dados,paginacao,completo}')::boolean and jsonb_array_length(v_r #> '{dados,itens}') = 6, '[QA-S17 api_estoque_reconciliacao] G11 exact fit';
  v_r := public.rene_estoque_excecoes(5, null, null);
  assert not (v_r #>> '{dados,paginacao,completo}')::boolean and (v_r #>> '{dados,paginacao,proxima_apos}')::int = 5, '[QA-S17 api_estoque_reconciliacao] G11 one left';
  v_r := public.rene_estoque_excecoes(10, 6, null);
  assert (v_r #>> '{dados,paginacao,completo}')::boolean and jsonb_array_length(v_r #> '{dados,itens}') = 0 and (v_r #>> '{dados,paginacao,total}')::int = 6, '[QA-S17 api_estoque_reconciliacao] G12 past the end';
  -- Parameter validation
  v_n := (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido');
  assert public.rene_estoque_excecoes(0) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S17 api_estoque_reconciliacao] G13 limite 0';
  assert public.rene_estoque_excecoes(201) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S17 api_estoque_reconciliacao] G13 limite 201';
  assert public.rene_estoque_excecoes(null) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S17 api_estoque_reconciliacao] G13 limite null';
  assert public.rene_estoque_excecoes(10, -1) ->> 'erro' = 'PARAMETRO_INVALIDO', '[QA-S17 api_estoque_reconciliacao] G13 apos negative';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido') = v_n + 4, '[QA-S17 api_estoque_reconciliacao] G14 invalid audited';
  assert (public.rene_estoque_excecoes(200) ->> 'ok')::boolean, '[QA-S17 api_estoque_reconciliacao] G15 limite 200 accepted';

  -- H. Failure indicator
  update public.estoque_linx_captura set publicado_em = now() - interval '10 minutes';
  assert not (public.rene_estoque_total() #>> '{dados,ultima_sincronizacao_falhou}')::boolean, '[QA-S17 api_estoque_reconciliacao] H1 no failure';
  perform public.estoque_reconciliacao_registrar_erro(now(), 'linx timeout!', 'ConnectionError: aplserver');
  assert (public.rene_estoque_total() #>> '{dados,ultima_sincronizacao_falhou}')::boolean, '[QA-S17 api_estoque_reconciliacao] H2 failed capture newer than the snapshot';
  assert (public.rene_estoque_excecoes() #>> '{dados,ultima_sincronizacao_falhou}')::boolean, '[QA-S17 api_estoque_reconciliacao] H2 excecoes too';
  assert (select error_code from public.estoque_linx_captura_tentativas where status = 'erro' order by id desc limit 1) = 'LINX_TIMEOUT_', '[QA-S17 api_estoque_reconciliacao] H3 error code sanitised';
  -- The stale snapshot is still returned, with its real age, never as fresh.
  v_r := public.rene_estoque_total();
  assert (v_r #>> '{dados,unidades_total}')::bigint = 16 and (v_r #>> '{dados,idade_minutos}')::int = 20, '[QA-S17 api_estoque_reconciliacao] H4 stale data keeps its own timestamp';
  -- A newer good capture clears the indicator and replaces the generation as a whole.
  select * into r from public.estoque_reconciliacao_publicar(now(), now() - interval '5 minutes',
    'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes());
  v_id2 := r.captura_id;
  assert v_id2 <> v_id and (select count(*) from public.estoque_linx_excecoes) = 6
     and not exists (select 1 from public.estoque_linx_excecoes where captura_id = v_id), '[QA-S17 api_estoque_reconciliacao] H5 one generation only';
  assert not (public.rene_estoque_total() #>> '{dados,ultima_sincronizacao_falhou}')::boolean
     and (public.rene_estoque_total() #>> '{dados,idade_minutos}')::int = 5, '[QA-S17 api_estoque_reconciliacao] H6 indicator cleared, new freshness';
  -- A failed Consulta sync run started after the capture also raises the indicator.
  update public.estoque_linx_captura set publicado_em = now() - interval '10 minutes';
  insert into public.estoque_sync_execucoes (status, erro, iniciado_em, concluido_em)
  values ('erro', 'teste', now() - interval '1 minute', now());
  assert (public.rene_estoque_total() #>> '{dados,ultima_sincronizacao_falhou}')::boolean, '[QA-S17 api_estoque_reconciliacao] H7 failed sync run';
  -- ...but one that started BEFORE the capture does not.
  update public.estoque_linx_captura set publicado_em = now() + interval '1 minute';
  assert not (public.rene_estoque_total() #>> '{dados,ultima_sincronizacao_falhou}')::boolean, '[QA-S17 api_estoque_reconciliacao] H8 older failures ignored';
  update public.estoque_linx_captura set publicado_em = now();
  -- Pagination started on the old generation reports the change.
  v_r := public.rene_estoque_excecoes(2, 2, v_id);
  assert v_r ->> 'erro' = 'CAPTURA_ALTERADA' and not (v_r ? 'dados'), '[QA-S17 api_estoque_reconciliacao] H9 generation changed mid-pagination';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and resultado = 'conflito' and endpoint = 'estoque_excecoes'), '[QA-S17 api_estoque_reconciliacao] H9 audited';
  assert (public.rene_estoque_excecoes(2, 2, v_id2) ->> 'ok')::boolean, '[QA-S17 api_estoque_reconciliacao] H10 current generation accepted';

  -- J. A capture replacement committing BETWEEN the capture read and the page read of rene_estoque_excecoes.
  -- Deterministic interleaving: copies of the deployed function body with the replacement injected at the
  -- marked hook point (each statement of the function sees what committed before it, exactly as it would
  -- under READ COMMITTED). The copy WITHOUT the revalidation block is the negative control: it shows the defect.
  declare
    v_def text := pg_get_functiondef('public.rene_estoque_excecoes(integer,integer,uuid)'::regprocedure);
    v_pos text := '-- [concurrency hook point]';
    v_ini text := '-- [revalidation begin]';
    v_fim text := '-- [revalidation end]';
    v_com text; v_sem text;
    v_antes uuid := (select captura_id from public.estoque_linx_captura);
    v_ctrl jsonb; v_a1 jsonb; v_a2 jsonb; v_a3 jsonb;
    v_aud_antes bigint;
  begin
    assert position(v_pos in v_def) > 0 and position(v_ini in v_def) > 0 and position(v_fim in v_def) > position(v_ini in v_def), '[QA-S17 api_estoque_reconciliacao] J0 markers present in the deployed body';
    v_com := replace(replace(v_def, 'public.rene_estoque_excecoes(', 'pg_temp.exc_com('), v_pos, 'perform pg_temp.gancho();');
    v_sem := substr(v_com, 1, position(v_ini in v_com) - 1) || substr(v_com, position(v_fim in v_com) + length(v_fim));
    v_aud_antes := (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'conflito');

    -- negative control (no revalidation): the defect, reproduced
    begin
      create function pg_temp.gancho() returns void language plpgsql as $g$
      begin
        perform public.estoque_reconciliacao_publicar(now(), now(), 'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes());
      end $g$;
      execute replace(v_sem, 'pg_temp.exc_com(', 'pg_temp.exc_sem(');
      v_ctrl := pg_temp.exc_sem(2, null, null);
      raise exception using errcode = 'P0777', message = 'rollback of the control';
    exception when sqlstate 'P0777' then null;
    end;
    assert (v_ctrl ->> 'ok')::boolean and (v_ctrl #>> '{dados,paginacao,quantidade}')::int = 0
       and (v_ctrl #>> '{dados,paginacao,completo}')::boolean and (v_ctrl #>> '{dados,captura_id}')::uuid = v_antes,
       '[QA-S17 api_estoque_reconciliacao] J1 control: without revalidation the race returns an ok, empty, complete page of the OLD capture ' || v_ctrl::text;

    -- the deployed logic: the same interleaving must report the change, with and without a caller-supplied capture id
    begin
      create function pg_temp.gancho() returns void language plpgsql as $g$
      begin
        perform public.estoque_reconciliacao_publicar(now(), now(), 'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes());
      end $g$;
      execute v_com;
      v_a1 := pg_temp.exc_com(2, null, null);
      raise exception using errcode = 'P0777', message = 'rollback 1';
    exception when sqlstate 'P0777' then null;
    end;
    begin
      create function pg_temp.gancho() returns void language plpgsql as $g$
      begin
        perform public.estoque_reconciliacao_publicar(now(), now(), 'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes());
      end $g$;
      execute v_com;
      v_a2 := pg_temp.exc_com(2, 2, v_antes);
      v_a3 := (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'conflito');
      raise exception using errcode = 'P0777', message = 'rollback 2';
    exception when sqlstate 'P0777' then null;
    end;
    assert v_a1 ->> 'erro' = 'CAPTURA_ALTERADA' and not (v_a1 ? 'dados'), '[QA-S17 api_estoque_reconciliacao] J2 race on the first page is reported, not an empty success: ' || v_a1::text;
    assert v_a2 ->> 'erro' = 'CAPTURA_ALTERADA' and not (v_a2 ? 'dados'), '[QA-S17 api_estoque_reconciliacao] J3 race with a supplied capture id is reported: ' || v_a2::text;
    assert (v_a3 #>> '{}')::bigint >= v_aud_antes + 1, '[QA-S17 api_estoque_reconciliacao] J4 the race is audited as conflito';
    -- the subtransactions are gone: the real function still serves the real capture
    assert (select captura_id from public.estoque_linx_captura) = v_antes
       and (public.rene_estoque_excecoes(2, null, v_antes) #>> '{dados,paginacao,quantidade}')::int = 2, '[QA-S17 api_estoque_reconciliacao] J5 state restored, normal page unaffected';
  end;

  -- I. Rejected payloads change nothing
  v_cap_antes := (select captura_id from public.estoque_linx_captura);
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now() - interval ''5 minutes'', %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes()::text)) = 'CAPTURA_ANTIGA', '[QA-S17 api_estoque_reconciliacao] I1 same source time is not newer';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now() - interval ''6 minutes'', %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes()::text)) = 'CAPTURA_ANTIGA', '[QA-S17 api_estoque_reconciliacao] I2 older source time';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now() + interval ''10 minutes'', %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes()::text)) = 'CAPTURA_FONTE_FORA_DA_JANELA', '[QA-S17 api_estoque_reconciliacao] I3 future source time';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now() - interval ''2 hours'', %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes()::text)) = 'CAPTURA_FONTE_FORA_DA_JANELA', '[QA-S17 api_estoque_reconciliacao] I3 old source time';
  -- Incomplete list (one exception dropped), wrong sums, bad categories, bad figures
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), (pg_temp.excecoes() - 5)::text)) = 'EXCECOES_INCONSISTENTES', '[QA-S17 api_estoque_reconciliacao] I5 truncated list';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo('{"unidades_celulas_negativas": -4}'::jsonb), pg_temp.excecoes()::text)) = 'EXCECOES_INCONSISTENTES', '[QA-S17 api_estoque_reconciliacao] I6 wrong cell sum';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo('{"categorias": {"estoque_negativo": {"status": "disponivel"}}}'::jsonb), pg_temp.excecoes()::text)) = 'CATEGORIAS_INVALIDAS', '[QA-S17 api_estoque_reconciliacao] I7 missing categories';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', jsonb_set(pg_temp.resumo(), '{categorias,estoque_reservado,status}', '"disponivel"'), pg_temp.excecoes()::text)) = 'CATEGORIAS_INVALIDAS', '[QA-S17 api_estoque_reconciliacao] I8 unsupported category claimed available';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo('{"unidades_total": "16"}'::jsonb), pg_temp.excecoes()::text)) = 'RESUMO_INVALIDO', '[QA-S17 api_estoque_reconciliacao] I9 string figure';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo('{"unidades_total": 15}'::jsonb), pg_temp.excecoes()::text)) is not null, '[QA-S17 api_estoque_reconciliacao] I10 total <> positive + negative';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), '{"a": 1}')) = 'EXCECOES_INVALIDAS', '[QA-S17 api_estoque_reconciliacao] I11 exceptions not an array';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'Versao Invalida', pg_temp.resumo(), pg_temp.excecoes()::text)) is not null, '[QA-S17 api_estoque_reconciliacao] I12 query version';
  -- Duplicate exception key is rejected by the unique index (and rolls the whole publish back).
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1',
           pg_temp.resumo('{"celulas_negativas": 4, "unidades_celulas_negativas": -6}'::jsonb),
           (pg_temp.excecoes() || (pg_temp.excecoes() -> 0))::text)) like '%estoque_linx_excecoes_chave_idx%', '[QA-S17 api_estoque_reconciliacao] I13 duplicate exception';
  assert (select captura_id from public.estoque_linx_captura) = v_cap_antes
     and (select count(*) from public.estoque_linx_excecoes) = 6 and (select count(distinct captura_id) from public.estoque_linx_excecoes) = 1
     and (select count(*) from public.estoque_linx_captura) = 1, '[QA-S17 api_estoque_reconciliacao] I14 nothing changed by rejected payloads';

  -- J. Genuinely empty inventory: a valid zero, not an error
  select * into r from public.estoque_reconciliacao_publicar(now(), now() - interval '1 minute', 'LACOSTE SHOPPING  MANAUS', 'v1',
    jsonb_build_object('unidades_total', 0, 'unidades_positivas', 0, 'unidades_negativas', 0,
      'grupos_total', 0, 'grupos_positivos', 0, 'grupos_negativos', 0, 'grupos_zero', 0,
      'referencias_com_estoque', 0, 'skus_com_estoque', 0, 'celulas_negativas', 0, 'unidades_celulas_negativas', 0,
      'grupos_divergentes', 0, 'divergencia_liquida', 0, 'celulas_sem_rotulo_com_saldo', 0, 'unidades_sem_rotulo', 0,
      'categorias', pg_temp.resumo() -> 'categorias'), '[]'::jsonb);
  assert r.excecoes_gravadas = 0 and (select count(*) from public.estoque_linx_excecoes) = 0, '[QA-S17 api_estoque_reconciliacao] J1 empty publish';
  v_r := public.rene_estoque_total();
  assert (v_r ->> 'ok')::boolean and (v_r #>> '{dados,unidades_total}')::bigint = 0 and (v_r #>> '{dados,skus_com_estoque}')::int = 0
     and (v_r #>> '{dados,excecoes,total_ocorrencias}')::int = 0, '[QA-S17 api_estoque_reconciliacao] J2 empty total is a zero, not an error';
  assert (select jsonb_agg(c ->> 'status' order by ord) from jsonb_array_elements(v_r #> '{dados,excecoes,categorias}') with ordinality t(c, ord))
         = '["zero", "indisponivel", "indisponivel", "indisponivel"]'::jsonb, '[QA-S17 api_estoque_reconciliacao] J3 zero vs unavailable';
  v_r := public.rene_estoque_excecoes();
  assert (v_r #>> '{dados,paginacao,completo}')::boolean and v_r #> '{dados,itens}' = '[]'::jsonb and (v_r #>> '{dados,paginacao,total}')::int = 0, '[QA-S17 api_estoque_reconciliacao] J4 empty list';

  -- K. The attempt log is bounded
  for v_n in 1..520 loop
    perform public.estoque_reconciliacao_registrar_erro(now(), 'TESTE', null);
  end loop;
  assert (select count(*) from public.estoque_linx_captura_tentativas) = 500, '[QA-S17 api_estoque_reconciliacao] K1 attempt log bounded: ' || (select count(*) from public.estoque_linx_captura_tentativas);

  -- L. The Consulta de Estoque outputs are exactly as before
  select md5(coalesce(string_agg(a::text, '|' order by a.produto, a.cor_codigo, a.tamanho_key), '')) into v_hash_depois from public.estoque_atual a;
  assert v_hash_depois = v_hash_antes, '[QA-S17 api_estoque_reconciliacao] L1 estoque_atual changed';
  assert (select f.concluido_em from public.estoque_freshness_atual() f) is not distinct from v_fresh_antes, '[QA-S17 api_estoque_reconciliacao] L2 Portal freshness changed';
  assert (public.api_meta_catalogo() - 'gerado_em') = v_meta_antes, '[QA-S17 api_estoque_reconciliacao] L3 catalogue meta changed';
  assert not exists (select 1 from public.estoque_atual where produto like 'ZZQA-%'), '[QA-S17 api_estoque_reconciliacao] L4 reconciliation fixture leaked into estoque_atual';

  -- M. Audit: allowlisted parameters only, one ok row per successful call
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'estoque_total'
                     and parametros <> '{}'::jsonb), '[QA-S17 api_estoque_reconciliacao] M1 total audit parameters';
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'estoque_excecoes'
                     and exists (select 1 from jsonb_object_keys(parametros) k where k not in ('limite', 'apos', 'captura_id'))), '[QA-S17 api_estoque_reconciliacao] M2 excecoes audit keys';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'estoque_excecoes' and resultado = 'ok'
                 and linhas = 2 and (parametros ->> 'limite')::int = 2 and parametros ->> 'captura_id' = v_id::text), '[QA-S17 api_estoque_reconciliacao] M3 pagination audited';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'estoque_total' and resultado = 'ok' and linhas = 1), '[QA-S17 api_estoque_reconciliacao] M4 total audited';
  assert not exists (select 1 from public.api_auditoria a where a::text like '%' || repeat('E', 43) || '%' or a::text like '%' || repeat('F', 43) || '%'), '[QA-S17 api_estoque_reconciliacao] M5 plaintext credential in audit';

  -- N. Rate limit applies (last: it exhausts the minute window)
  select solicitacoes into v_n from public.api_uso_janelas where id_credencial = v_cred and tipo = 'minuto' and janela_inicio = date_trunc('minute', now());
  perform public.api_definir_limites('rene_qa_0000e001', v_n, 100000);
  assert public.rene_estoque_total() ->> 'erro' = 'LIMITE_EXCEDIDO', '[QA-S17 api_estoque_reconciliacao] N1 total rate limit';
  assert public.rene_estoque_excecoes() ->> 'erro' = 'LIMITE_EXCEDIDO', '[QA-S17 api_estoque_reconciliacao] N1 excecoes rate limit';
end;
$$;

rollback;

-- =============================================================================
-- Reached only if all 17 steps completed without error (fail-fast).
-- =============================================================================
select 'PASS' as resultado, 17 as etapas,
       'S01-S08 suites, S09-S15 rollback rehearsals, S16 simulated-Production suite and S17 inventory-reconciliation suite completed; every step rolled back' as detalhe;
