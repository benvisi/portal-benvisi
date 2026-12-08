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
  assert (select ambiente from public.api_config where id = 1) = 'qa', '0 not the René QA environment';
  assert not exists (select 1 from public.estoque_linx_captura), '0 QA already holds a capture (test needs a clean state)';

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
     and not has_function_privilege('service_role', 'public.rene_estoque_total()', 'execute'), 'A1 total grants';
  assert has_function_privilege('anon', 'public.rene_estoque_excecoes(integer,integer,uuid)', 'execute')
     and not has_function_privilege('authenticated', 'public.rene_estoque_excecoes(integer,integer,uuid)', 'execute')
     and not has_function_privilege('service_role', 'public.rene_estoque_excecoes(integer,integer,uuid)', 'execute'), 'A1 excecoes grants';
  assert (select count(*) from pg_proc where oid in ('public.rene_estoque_total()'::regprocedure,
            'public.rene_estoque_excecoes(integer,integer,uuid)'::regprocedure)
          and prosecdef and provolatile = 'v' and array_to_string(proconfig, ',') = 'search_path=public, pg_temp') = 2, 'A2 attributes';
  for r in select unnest(array[
      'public.estoque_reconciliacao_publicar(timestamptz,timestamptz,text,text,jsonb,jsonb)',
      'public.estoque_reconciliacao_registrar_erro(timestamptz,text,text)']) f loop
    assert has_function_privilege('service_role', r.f::regprocedure, 'execute')
       and not has_function_privilege('anon', r.f::regprocedure, 'execute')
       and not has_function_privilege('authenticated', r.f::regprocedure, 'execute'), 'A3 capture function grants ' || r.f;
    assert (select prosecdef and array_to_string(proconfig, ',') = 'search_path=public, pg_temp' from pg_proc where oid = r.f::regprocedure), 'A3 attributes ' || r.f;
  end loop;
  for r in select unnest(array['public.estoque_linx_captura', 'public.estoque_linx_excecoes', 'public.estoque_linx_captura_tentativas']) t loop
    assert (select relrowsecurity from pg_class where oid = r.t::regclass) and not exists (select 1 from pg_policy where polrelid = r.t::regclass), 'A4 RLS ' || r.t;
    assert not has_table_privilege('anon', r.t::regclass, 'select,insert,update,delete')
       and not has_table_privilege('authenticated', r.t::regclass, 'select,insert,update,delete')
       and not has_table_privilege('service_role', r.t::regclass, 'select,insert,update,delete'), 'A4 privileges ' || r.t;
  end loop;
  for r in select p.oid, p.proname from pg_proc p where p.pronamespace = 'public'::regnamespace
             and p.proname in ('api_estoque_ultima_falha', 'api_estoque_categorias', 'api_estoque_divergencias', 'api_meta_estoque_reconciliacao') loop
    assert not has_function_privilege('anon', r.oid, 'execute') and not has_function_privilege('service_role', r.oid, 'execute')
       and not (select prosecdef from pg_proc where oid = r.oid), 'A5 helper ' || r.proname;
  end loop;

  -- B. Registry: existing scope, no new scope, API version 1
  assert (select count(*) from public.api_endpoints where codigo in ('estoque_total', 'estoque_excecoes') and escopo = 'catalogo' and ativo) = 2, 'B1 endpoints';
  assert (select parametros_auditaveis from public.api_endpoints where codigo = 'estoque_total') = '{}'
     and (select parametros_auditaveis from public.api_endpoints where codigo = 'estoque_excecoes') = array['limite', 'apos', 'captura_id'], 'B2 audit allowlists';
  assert (select count(*) from public.api_escopos) = 11, 'B3 scope added';

  -- C. Authentication, scope, disabled endpoint, revocation
  perform pg_temp.hdr(null);
  assert public.rene_estoque_total() ->> 'erro' = 'NAO_AUTENTICADO', 'C1 total no credential';
  assert public.rene_estoque_excecoes() ->> 'erro' = 'NAO_AUTENTICADO', 'C1 excecoes no credential';
  perform pg_temp.hdr('rene_qa_0000e009.' || repeat('Z', 43));
  assert public.rene_estoque_total() ->> 'erro' = 'NAO_AUTENTICADO', 'C2 unknown credential';
  perform pg_temp.hdr(c_tok_status);
  assert public.rene_estoque_total() ->> 'erro' = 'ESCOPO_NEGADO', 'C3 total scope';
  assert public.rene_estoque_excecoes() ->> 'erro' = 'ESCOPO_NEGADO', 'C3 excecoes scope';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred_status and resultado = 'escopo_negado'
          and endpoint in ('estoque_total', 'estoque_excecoes')) = 2, 'C3 denials audited';
  perform public.api_revogar_credencial('rene_qa_0000e003', 'teste');
  perform pg_temp.hdr(c_tok_rev);
  assert public.rene_estoque_total() ->> 'erro' = 'NAO_AUTENTICADO', 'C4 revoked credential';
  perform pg_temp.hdr(c_tok);
  update public.api_endpoints set ativo = false where codigo = 'estoque_total';
  assert public.rene_estoque_total() ->> 'erro' = 'ENDPOINT_INDISPONIVEL', 'C5 disabled total';
  assert public.rene_estoque_excecoes() ->> 'erro' <> 'ENDPOINT_INDISPONIVEL', 'C5 disabling total disabled excecoes';
  update public.api_endpoints set ativo = false where codigo = 'estoque_excecoes';
  assert public.rene_estoque_excecoes() ->> 'erro' = 'ENDPOINT_INDISPONIVEL', 'C5 disabled excecoes';
  update public.api_endpoints set ativo = true where codigo in ('estoque_total', 'estoque_excecoes');

  -- D. No capture yet: unavailable, never a zero total
  v_r := public.rene_estoque_total();
  assert v_r ->> 'erro' = 'ESTOQUE_INDISPONIVEL' and not (v_r ->> 'ok')::boolean and not (v_r ? 'dados'), 'D1 total without capture: ' || v_r::text;
  v_r := public.rene_estoque_excecoes();
  assert v_r ->> 'erro' = 'ESTOQUE_INDISPONIVEL' and not (v_r ? 'dados'), 'D1 excecoes without capture';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'endpoint_indisponivel' and linhas = 0
          and endpoint = 'estoque_total') = 1
     and (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'endpoint_indisponivel' and linhas = 0
          and endpoint = 'estoque_excecoes') >= 1, 'D2 unavailable audited';

  -- E. Publish the mixed fixture
  select * into r from public.estoque_reconciliacao_publicar(now() - interval '20 minutes', now() - interval '20 minutes',
    'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes());
  assert r.excecoes_gravadas = 6 and r.captura_id is not null, 'E1 publish result';
  v_id := r.captura_id;
  assert (select count(*) from public.estoque_linx_captura) = 1 and (select captura_id from public.estoque_linx_captura) = v_id, 'E2 singleton';
  assert (select count(*) from public.estoque_linx_excecoes where captura_id = v_id) = 6, 'E2 exceptions';
  assert (select array_agg(produto || '/' || categoria || '/' || nivel || '/' || coalesce(tamanho_key::text, '-') order by ordem)
          from public.estoque_linx_excecoes where captura_id = v_id) = array[
            'ZZQA-ACESS/divergencia_agregado_tamanhos/agregado/-', 'ZZQA-TENIS/divergencia_agregado_tamanhos/agregado/-',
            'ZZQA-BERMU/estoque_negativo/agregado/-', 'ZZQA-BERMU/estoque_negativo/sku/1',
            'ZZQA-BERMU/estoque_negativo/sku/2', 'ZZQA-CAMIS/estoque_negativo/sku/1'], 'E3 deterministic order';
  assert (select count(*) from public.estoque_linx_captura_tentativas where status = 'sucesso' and captura_id = v_id) = 1, 'E4 attempt logged';

  -- F. rene_estoque_total
  v_r := public.rene_estoque_total();
  assert (v_r ->> 'ok')::boolean, 'F1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'captura_id,desatualizado,estoque_atualizado_em,excecoes,fonte,grupos,idade_minutos,referencias_com_estoque,skus_com_estoque,ultima_sincronizacao_falhou,unidades_negativas,unidades_positivas,unidades_total', 'F2 keys: ' || pg_temp.chaves(v_r -> 'dados');
  assert (v_r #>> '{dados,unidades_total}')::bigint = 16 and (v_r #>> '{dados,unidades_positivas}')::bigint = 20
     and (v_r #>> '{dados,unidades_negativas}')::bigint = -4, 'F3 signed totals';
  assert (v_r #>> '{dados,referencias_com_estoque}')::int = 3 and (v_r #>> '{dados,skus_com_estoque}')::int = 9, 'F4 reference and SKU counts';
  assert (v_r #>> '{dados,idade_minutos}')::int = 20 and not (v_r #>> '{dados,desatualizado}')::boolean
     and not (v_r #>> '{dados,ultima_sincronizacao_falhou}')::boolean, 'F5 freshness';
  assert (v_r #>> '{dados,estoque_atualizado_em}')::timestamptz = (v_r #>> '{meta,estoque_atualizado_em}')::timestamptz
     and (v_r #>> '{dados,captura_id}')::uuid = v_id and (v_r #>> '{meta,captura_id}')::uuid = v_id
     and (v_r #>> '{meta,versao_api}')::int = 1, 'F6 freshness consistent in dados and meta';
  assert v_r #>> '{dados,fonte,filial}' = 'LACOSTE SHOPPING  MANAUS' and (v_r #>> '{dados,grupos,total}')::int = 6
     and (v_r #>> '{dados,grupos,negativos}')::int = 1 and (v_r #>> '{dados,grupos,zero}')::int = 1, 'F7 source and groups';
  -- Exception summaries: detected / unavailable are distinguishable; levels never summed.
  assert (v_r #>> '{dados,excecoes,total_ocorrencias}')::int = 6, 'F8 total occurrences';
  assert (select jsonb_agg(c ->> 'status' order by ord) from jsonb_array_elements(v_r #> '{dados,excecoes,categorias}') with ordinality t(c, ord))
         = '["detectado", "indisponivel", "indisponivel", "indisponivel"]'::jsonb, 'F9 category statuses';
  assert (v_r #>> '{dados,excecoes,categorias,0,codigo}') = 'estoque_negativo'
     and (v_r #>> '{dados,excecoes,categorias,0,niveis,agregado,ocorrencias}')::int = 1
     and (v_r #>> '{dados,excecoes,categorias,0,niveis,agregado,unidades}')::bigint = -4
     and (v_r #>> '{dados,excecoes,categorias,0,niveis,sku,ocorrencias}')::int = 3
     and (v_r #>> '{dados,excecoes,categorias,0,niveis,sku,unidades}')::bigint = -5, 'F10 negative levels separate';
  assert (v_r #> '{dados,excecoes,categorias,1,ocorrencias}') = 'null'::jsonb and v_r #>> '{dados,excecoes,categorias,1,codigo}' = 'estoque_reservado'
     and (v_r #>> '{dados,excecoes,categorias,2,ocorrencias}') is null and (v_r #>> '{dados,excecoes,categorias,3,ocorrencias}') is null, 'F11 unavailable is null, not zero';
  assert (v_r #>> '{dados,excecoes,divergencias_agregado_tamanhos,ocorrencias}')::int = 2
     and (v_r #>> '{dados,excecoes,divergencias_agregado_tamanhos,diferenca_liquida}')::bigint = 0, 'F12 divergences';
  assert v_r::text !~* '(token_pin|token_hash|session|x-rene-api-key)', 'F13 secret-like field';

  -- G. rene_estoque_excecoes and pagination
  insert into public.estoque_cores_mapeamento (cor_codigo, cor_descricao_linx, cor_nome_portal, cor_familia)
  values ('0QA', 'VERDE QA LINX', 'Verde QA', 'Verde'), ('1QA', 'AZUL QA LINX', 'Azul QA', 'Azul')
  on conflict (cor_codigo, cor_descricao_linx) do nothing;
  insert into public.estoque_barcodes (codigo_barra, produto, cor_codigo, tamanho_key, tamanho_venda, desc_produto, cor_descricao_linx)
  values ('QA BERMU 0QA P', 'ZZQA-BERMU', '0QA', 1, 'P', 'BERMUDA FICTICIA QA', 'VERDE QA LINX'),
         ('QA BERMU 0QA P2', 'ZZQA-BERMU', '0QA', 1, 'P', 'BERMUDA FICTICIA QA', 'VERDE QA LINX');
  v_r := public.rene_estoque_excecoes();
  assert (v_r ->> 'ok')::boolean, 'G1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'captura_id,categorias,desatualizado,divergencias_agregado_tamanhos,estoque_atualizado_em,idade_minutos,itens,paginacao,ultima_sincronizacao_falhou,unidades_total', 'G2 keys: ' || pg_temp.chaves(v_r -> 'dados');
  assert (v_r #>> '{dados,paginacao,total}')::int = 6 and (v_r #>> '{dados,paginacao,quantidade}')::int = 6
     and (v_r #>> '{dados,paginacao,completo}')::boolean and (v_r #> '{dados,paginacao,proxima_apos}') = 'null'::jsonb
     and (v_r #>> '{dados,paginacao,limite}')::int = 100, 'G3 single page is complete';
  assert pg_temp.chaves(v_r #> '{dados,itens,0}') = 'categoria,codigos_barra,cor_codigo,cor_descricao_linx,cor_familia,cor_nome,descricao,grade,linha,nivel,ordem,posicao_rotulada,produto,quantidade,quantidade_agregada,soma_celulas,tamanho,tamanho_key,tipo', 'G4 item keys: ' || pg_temp.chaves(v_r #> '{dados,itens,0}');
  -- item 4 = BERMU sku 1 (ordem 4): barcodes and curated colour; item 3 = aggregate level (no barcodes)
  assert (v_r #>> '{dados,itens,3,produto}') = 'ZZQA-BERMU' and (v_r #>> '{dados,itens,3,tamanho_key}')::int = 1
     and v_r #> '{dados,itens,3,codigos_barra}' = '["QA BERMU 0QA P", "QA BERMU 0QA P2"]'::jsonb
     and v_r #>> '{dados,itens,3,cor_nome}' = 'Verde QA' and v_r #>> '{dados,itens,3,tamanho}' = 'P' and (v_r #>> '{dados,itens,3,quantidade}')::int = -2, 'G5 sku detail';
  assert (v_r #> '{dados,itens,2,codigos_barra}') = 'null'::jsonb and v_r #>> '{dados,itens,2,nivel}' = 'agregado'
     and (v_r #>> '{dados,itens,2,quantidade}')::int = -4 and (v_r #>> '{dados,itens,2,soma_celulas}')::int = -4, 'G6 aggregate detail';
  assert (v_r #>> '{dados,itens,0,quantidade_agregada}')::int = 5 and (v_r #>> '{dados,itens,0,soma_celulas}')::int = 4
     and (v_r #>> '{dados,itens,0,quantidade}')::int = 1 and v_r #> '{dados,itens,0,cor_nome}' = 'null'::jsonb, 'G7 divergence detail, unmapped colour is null';
  assert (v_r #>> '{dados,itens,5,produto}') = 'ZZQA-CAMIS' and v_r #>> '{dados,itens,5,cor_nome}' = 'Azul QA'
     and v_r #> '{dados,itens,5,codigos_barra}' = '[]'::jsonb, 'G8 sku without barcode is an empty list';
  -- Pagination, limit 2 -> 3 pages, every item exactly once, in order.
  v_apos := null; v_pag := 0; v_ordens := '{}';
  loop
    v_r := public.rene_estoque_excecoes(2, v_apos, v_id);
    assert (v_r ->> 'ok')::boolean, 'G9 page ' || v_r::text;
    v_pag := v_pag + 1;
    assert (v_r #>> '{dados,paginacao,quantidade}')::int = jsonb_array_length(v_r #> '{dados,itens}'), 'G9 quantity';
    assert (v_r #>> '{dados,paginacao,total}')::int = 6, 'G9 total on every page';
    select v_ordens || coalesce(array_agg((i ->> 'ordem')::int order by ord), '{}') into v_ordens
    from jsonb_array_elements(v_r #> '{dados,itens}') with ordinality t(i, ord);
    exit when (v_r #>> '{dados,paginacao,completo}')::boolean;
    assert (v_r #>> '{dados,paginacao,proxima_apos}')::int = (select max(x) from unnest(v_ordens) x), 'G9 cursor';
    v_apos := (v_r #>> '{dados,paginacao,proxima_apos}')::int;
    assert v_pag < 10, 'G9 runaway pagination';
  end loop;
  assert v_pag = 3 and v_ordens = array[1, 2, 3, 4, 5, 6], 'G10 pages ' || v_pag || ' ordens ' || v_ordens::text;
  -- Exactly-full last page is complete (limit = total) and a cursor past the end is empty and complete.
  v_r := public.rene_estoque_excecoes(6, null, null);
  assert (v_r #>> '{dados,paginacao,completo}')::boolean and jsonb_array_length(v_r #> '{dados,itens}') = 6, 'G11 exact fit';
  v_r := public.rene_estoque_excecoes(5, null, null);
  assert not (v_r #>> '{dados,paginacao,completo}')::boolean and (v_r #>> '{dados,paginacao,proxima_apos}')::int = 5, 'G11 one left';
  v_r := public.rene_estoque_excecoes(10, 6, null);
  assert (v_r #>> '{dados,paginacao,completo}')::boolean and jsonb_array_length(v_r #> '{dados,itens}') = 0 and (v_r #>> '{dados,paginacao,total}')::int = 6, 'G12 past the end';
  -- Parameter validation
  v_n := (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido');
  assert public.rene_estoque_excecoes(0) ->> 'erro' = 'PARAMETRO_INVALIDO', 'G13 limite 0';
  assert public.rene_estoque_excecoes(201) ->> 'erro' = 'PARAMETRO_INVALIDO', 'G13 limite 201';
  assert public.rene_estoque_excecoes(null) ->> 'erro' = 'PARAMETRO_INVALIDO', 'G13 limite null';
  assert public.rene_estoque_excecoes(10, -1) ->> 'erro' = 'PARAMETRO_INVALIDO', 'G13 apos negative';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido') = v_n + 4, 'G14 invalid audited';
  assert (public.rene_estoque_excecoes(200) ->> 'ok')::boolean, 'G15 limite 200 accepted';

  -- H. Failure indicator
  update public.estoque_linx_captura set publicado_em = now() - interval '10 minutes';
  assert not (public.rene_estoque_total() #>> '{dados,ultima_sincronizacao_falhou}')::boolean, 'H1 no failure';
  perform public.estoque_reconciliacao_registrar_erro(now(), 'linx timeout!', 'ConnectionError: aplserver');
  assert (public.rene_estoque_total() #>> '{dados,ultima_sincronizacao_falhou}')::boolean, 'H2 failed capture newer than the snapshot';
  assert (public.rene_estoque_excecoes() #>> '{dados,ultima_sincronizacao_falhou}')::boolean, 'H2 excecoes too';
  assert (select error_code from public.estoque_linx_captura_tentativas where status = 'erro' order by id desc limit 1) = 'LINX_TIMEOUT_', 'H3 error code sanitised';
  -- The stale snapshot is still returned, with its real age, never as fresh.
  v_r := public.rene_estoque_total();
  assert (v_r #>> '{dados,unidades_total}')::bigint = 16 and (v_r #>> '{dados,idade_minutos}')::int = 20, 'H4 stale data keeps its own timestamp';
  -- A newer good capture clears the indicator and replaces the generation as a whole.
  select * into r from public.estoque_reconciliacao_publicar(now(), now() - interval '5 minutes',
    'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes());
  v_id2 := r.captura_id;
  assert v_id2 <> v_id and (select count(*) from public.estoque_linx_excecoes) = 6
     and not exists (select 1 from public.estoque_linx_excecoes where captura_id = v_id), 'H5 one generation only';
  assert not (public.rene_estoque_total() #>> '{dados,ultima_sincronizacao_falhou}')::boolean
     and (public.rene_estoque_total() #>> '{dados,idade_minutos}')::int = 5, 'H6 indicator cleared, new freshness';
  -- A failed Consulta sync run started after the capture also raises the indicator.
  update public.estoque_linx_captura set publicado_em = now() - interval '10 minutes';
  insert into public.estoque_sync_execucoes (status, erro, iniciado_em, concluido_em)
  values ('erro', 'teste', now() - interval '1 minute', now());
  assert (public.rene_estoque_total() #>> '{dados,ultima_sincronizacao_falhou}')::boolean, 'H7 failed sync run';
  -- ...but one that started BEFORE the capture does not.
  update public.estoque_linx_captura set publicado_em = now() + interval '1 minute';
  assert not (public.rene_estoque_total() #>> '{dados,ultima_sincronizacao_falhou}')::boolean, 'H8 older failures ignored';
  update public.estoque_linx_captura set publicado_em = now();
  -- Pagination started on the old generation reports the change.
  v_r := public.rene_estoque_excecoes(2, 2, v_id);
  assert v_r ->> 'erro' = 'CAPTURA_ALTERADA' and not (v_r ? 'dados'), 'H9 generation changed mid-pagination';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and resultado = 'conflito' and endpoint = 'estoque_excecoes'), 'H9 audited';
  assert (public.rene_estoque_excecoes(2, 2, v_id2) ->> 'ok')::boolean, 'H10 current generation accepted';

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
    assert position(v_pos in v_def) > 0 and position(v_ini in v_def) > 0 and position(v_fim in v_def) > position(v_ini in v_def), 'J0 markers present in the deployed body';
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
       'J1 control: without revalidation the race returns an ok, empty, complete page of the OLD capture ' || v_ctrl::text;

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
    assert v_a1 ->> 'erro' = 'CAPTURA_ALTERADA' and not (v_a1 ? 'dados'), 'J2 race on the first page is reported, not an empty success: ' || v_a1::text;
    assert v_a2 ->> 'erro' = 'CAPTURA_ALTERADA' and not (v_a2 ? 'dados'), 'J3 race with a supplied capture id is reported: ' || v_a2::text;
    assert (v_a3 #>> '{}')::bigint >= v_aud_antes + 1, 'J4 the race is audited as conflito';
    -- the subtransactions are gone: the real function still serves the real capture
    assert (select captura_id from public.estoque_linx_captura) = v_antes
       and (public.rene_estoque_excecoes(2, null, v_antes) #>> '{dados,paginacao,quantidade}')::int = 2, 'J5 state restored, normal page unaffected';
  end;

  -- I. Rejected payloads change nothing
  v_cap_antes := (select captura_id from public.estoque_linx_captura);
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now() - interval ''5 minutes'', %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes()::text)) = 'CAPTURA_ANTIGA', 'I1 same source time is not newer';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now() - interval ''6 minutes'', %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes()::text)) = 'CAPTURA_ANTIGA', 'I2 older source time';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now() + interval ''10 minutes'', %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes()::text)) = 'CAPTURA_FONTE_FORA_DA_JANELA', 'I3 future source time';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now() - interval ''2 hours'', %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), pg_temp.excecoes()::text)) = 'CAPTURA_FONTE_FORA_DA_JANELA', 'I3 old source time';
  -- Incomplete list (one exception dropped), wrong sums, bad categories, bad figures
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), (pg_temp.excecoes() - 5)::text)) = 'EXCECOES_INCONSISTENTES', 'I5 truncated list';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo('{"unidades_celulas_negativas": -4}'::jsonb), pg_temp.excecoes()::text)) = 'EXCECOES_INCONSISTENTES', 'I6 wrong cell sum';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo('{"categorias": {"estoque_negativo": {"status": "disponivel"}}}'::jsonb), pg_temp.excecoes()::text)) = 'CATEGORIAS_INVALIDAS', 'I7 missing categories';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', jsonb_set(pg_temp.resumo(), '{categorias,estoque_reservado,status}', '"disponivel"'), pg_temp.excecoes()::text)) = 'CATEGORIAS_INVALIDAS', 'I8 unsupported category claimed available';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo('{"unidades_total": "16"}'::jsonb), pg_temp.excecoes()::text)) = 'RESUMO_INVALIDO', 'I9 string figure';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo('{"unidades_total": 15}'::jsonb), pg_temp.excecoes()::text)) is not null, 'I10 total <> positive + negative';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1', pg_temp.resumo(), '{"a": 1}')) = 'EXCECOES_INVALIDAS', 'I11 exceptions not an array';
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'Versao Invalida', pg_temp.resumo(), pg_temp.excecoes()::text)) is not null, 'I12 query version';
  -- Duplicate exception key is rejected by the unique index (and rolls the whole publish back).
  assert pg_temp.erro_de(format('select public.estoque_reconciliacao_publicar(now(), now(), %L, %L, %L::jsonb, %L::jsonb)',
           'LACOSTE SHOPPING  MANAUS', 'v1',
           pg_temp.resumo('{"celulas_negativas": 4, "unidades_celulas_negativas": -6}'::jsonb),
           (pg_temp.excecoes() || (pg_temp.excecoes() -> 0))::text)) like '%estoque_linx_excecoes_chave_idx%', 'I13 duplicate exception';
  assert (select captura_id from public.estoque_linx_captura) = v_cap_antes
     and (select count(*) from public.estoque_linx_excecoes) = 6 and (select count(distinct captura_id) from public.estoque_linx_excecoes) = 1
     and (select count(*) from public.estoque_linx_captura) = 1, 'I14 nothing changed by rejected payloads';

  -- J. Genuinely empty inventory: a valid zero, not an error
  select * into r from public.estoque_reconciliacao_publicar(now(), now() - interval '1 minute', 'LACOSTE SHOPPING  MANAUS', 'v1',
    jsonb_build_object('unidades_total', 0, 'unidades_positivas', 0, 'unidades_negativas', 0,
      'grupos_total', 0, 'grupos_positivos', 0, 'grupos_negativos', 0, 'grupos_zero', 0,
      'referencias_com_estoque', 0, 'skus_com_estoque', 0, 'celulas_negativas', 0, 'unidades_celulas_negativas', 0,
      'grupos_divergentes', 0, 'divergencia_liquida', 0, 'celulas_sem_rotulo_com_saldo', 0, 'unidades_sem_rotulo', 0,
      'categorias', pg_temp.resumo() -> 'categorias'), '[]'::jsonb);
  assert r.excecoes_gravadas = 0 and (select count(*) from public.estoque_linx_excecoes) = 0, 'J1 empty publish';
  v_r := public.rene_estoque_total();
  assert (v_r ->> 'ok')::boolean and (v_r #>> '{dados,unidades_total}')::bigint = 0 and (v_r #>> '{dados,skus_com_estoque}')::int = 0
     and (v_r #>> '{dados,excecoes,total_ocorrencias}')::int = 0, 'J2 empty total is a zero, not an error';
  assert (select jsonb_agg(c ->> 'status' order by ord) from jsonb_array_elements(v_r #> '{dados,excecoes,categorias}') with ordinality t(c, ord))
         = '["zero", "indisponivel", "indisponivel", "indisponivel"]'::jsonb, 'J3 zero vs unavailable';
  v_r := public.rene_estoque_excecoes();
  assert (v_r #>> '{dados,paginacao,completo}')::boolean and v_r #> '{dados,itens}' = '[]'::jsonb and (v_r #>> '{dados,paginacao,total}')::int = 0, 'J4 empty list';

  -- K. The attempt log is bounded
  for v_n in 1..520 loop
    perform public.estoque_reconciliacao_registrar_erro(now(), 'TESTE', null);
  end loop;
  assert (select count(*) from public.estoque_linx_captura_tentativas) = 500, 'K1 attempt log bounded: ' || (select count(*) from public.estoque_linx_captura_tentativas);

  -- L. The Consulta de Estoque outputs are exactly as before
  select md5(coalesce(string_agg(a::text, '|' order by a.produto, a.cor_codigo, a.tamanho_key), '')) into v_hash_depois from public.estoque_atual a;
  assert v_hash_depois = v_hash_antes, 'L1 estoque_atual changed';
  assert (select f.concluido_em from public.estoque_freshness_atual() f) is not distinct from v_fresh_antes, 'L2 Portal freshness changed';
  assert (public.api_meta_catalogo() - 'gerado_em') = v_meta_antes, 'L3 catalogue meta changed';
  assert not exists (select 1 from public.estoque_atual where produto like 'ZZQA-%'), 'L4 reconciliation fixture leaked into estoque_atual';

  -- M. Audit: allowlisted parameters only, one ok row per successful call
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'estoque_total'
                     and parametros <> '{}'::jsonb), 'M1 total audit parameters';
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'estoque_excecoes'
                     and exists (select 1 from jsonb_object_keys(parametros) k where k not in ('limite', 'apos', 'captura_id'))), 'M2 excecoes audit keys';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'estoque_excecoes' and resultado = 'ok'
                 and linhas = 2 and (parametros ->> 'limite')::int = 2 and parametros ->> 'captura_id' = v_id::text), 'M3 pagination audited';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'estoque_total' and resultado = 'ok' and linhas = 1), 'M4 total audited';
  assert not exists (select 1 from public.api_auditoria a where a::text like '%' || repeat('E', 43) || '%' or a::text like '%' || repeat('F', 43) || '%'), 'M5 plaintext credential in audit';

  -- N. Rate limit applies (last: it exhausts the minute window)
  select solicitacoes into v_n from public.api_uso_janelas where id_credencial = v_cred and tipo = 'minuto' and janela_inicio = date_trunc('minute', now());
  perform public.api_definir_limites('rene_qa_0000e001', v_n, 100000);
  assert public.rene_estoque_total() ->> 'erro' = 'LIMITE_EXCEDIDO', 'N1 total rate limit';
  assert public.rene_estoque_excecoes() ->> 'erro' = 'LIMITE_EXCEDIDO', 'N1 excecoes rate limit';
end;
$$;

rollback;
