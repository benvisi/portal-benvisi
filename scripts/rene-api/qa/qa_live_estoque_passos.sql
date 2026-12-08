-- René API, QA ONLY: live REST test of rene_estoque_total / rene_estoque_excecoes (release 20261207_101).
-- Companion of scripts/rene-api/qa/teste_http_estoque_qa.py. Paste ONE step at a time (each `-- PASSO n` block is
-- separate) into the QA SQL editor (project fupdeihsucacsprunljk), as postgres, and run the matching HTTP phase after it.
-- Fictional data only (references ZZQA-LIVE-*). Never paste any of this into Production: every step refuses to run
-- unless api_config.ambiente = 'qa' and the QA project's marker credentials exist.
--
-- Order:  0 baseline  ->  HTTP sem_captura  ->  1 capture A  ->  HTTP captura_a  ->  2 capture B (replaces A)  ->  HTTP captura_b
--         ->  3 failed attempt  ->  HTTP falha  ->  4 capture C  ->  HTTP recuperada  ->  5 disable  ->  HTTP desativado
--         ->  6 enable  ->  HTTP reativado  ->  HTTP limite (fresh minute)  ->  7 revoke  ->  HTTP revogada  ->  8 cleanup.
-- Credentials: create two with scripts/rene-api/gerar_credencial.py --ambiente qa --rotulo "QA estoque live"
--   one with --escopos status,catalogo (file for RENE_API_KEY_FILE) and one with --escopos status (RENE_API_KEY_FILE_SEM_ESCOPO);
--   paste the printed `select public.api_provisionar_credencial(...)` for each. Both carry the label "QA estoque live".

-- ===== PASSO 0 (read-only): baseline. Record these numbers; PASSO 8 returns the project to them. =====
select (select ambiente from public.api_config where id = 1) as ambiente,
       to_regclass('public.estoque_linx_captura') is not null as migracao_aplicada,
       (select count(*) from public.estoque_linx_captura) as capturas,
       (select count(*) from public.api_credenciais) as credenciais,
       (select count(*) from public.api_credenciais where rotulo = 'QA estoque live') as credenciais_do_teste,
       (select count(*) from public.api_auditoria) as auditoria,
       (select count(*) from public.api_falhas_autenticacao) as falhas_autenticacao,
       (select count(*) from public.api_endpoints where not ativo) as endpoints_desativados;

-- ===== PASSO 1: capture A (published as the sync would: one atomic call). 6 exceptions, signed total 16. =====
do $p$
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', 'not the QA environment';
  perform * from public.estoque_reconciliacao_publicar(
    now(), now() - interval '5 minutes', 'LACOSTE SHOPPING  MANAUS', 'vqa-live',
    jsonb_build_object(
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
        'estoque_em_transito', jsonb_build_object('status', 'indisponivel', 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'))),
    jsonb_build_array(
      jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'sku', 'produto', 'ZZQA-LIVE-CAMIS', 'cor_codigo', '1QA',
        'tamanho_key', 1, 'tamanho_venda', 'P', 'posicao_rotulada', true, 'quantidade', -1,
        'desc_produto', 'CAMISETA FICTICIA QA', 'tipo_produto', 'CAMISETA', 'linha', 'MASCULINO', 'grade', 'GQA'),
      jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'agregado', 'produto', 'ZZQA-LIVE-BERMU', 'cor_codigo', '0QA',
        'quantidade', -4, 'quantidade_agregada', -4, 'soma_celulas', -4,
        'desc_produto', 'BERMUDA FICTICIA QA', 'tipo_produto', 'BERMUDA', 'linha', 'MASCULINO', 'grade', 'GQA'),
      jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'sku', 'produto', 'ZZQA-LIVE-BERMU', 'cor_codigo', '0QA',
        'tamanho_key', 1, 'tamanho_venda', 'P', 'posicao_rotulada', true, 'quantidade', -2),
      jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'sku', 'produto', 'ZZQA-LIVE-BERMU', 'cor_codigo', '0QA',
        'tamanho_key', 2, 'tamanho_venda', 'M', 'posicao_rotulada', true, 'quantidade', -2),
      jsonb_build_object('categoria', 'divergencia_agregado_tamanhos', 'nivel', 'agregado', 'produto', 'ZZQA-LIVE-ACESS', 'cor_codigo', '1QA',
        'quantidade', 1, 'quantidade_agregada', 5, 'soma_celulas', 4,
        'desc_produto', 'ACESSORIO FICTICIO QA', 'tipo_produto', 'ACESSORIO', 'linha', 'UNISSEX', 'grade', 'GQA'),
      jsonb_build_object('categoria', 'divergencia_agregado_tamanhos', 'nivel', 'agregado', 'produto', 'ZZQA-LIVE-TENIS', 'cor_codigo', '0QA',
        'quantidade', -1, 'quantidade_agregada', 2, 'soma_celulas', 3,
        'desc_produto', 'TENIS FICTICIO QA', 'tipo_produto', 'CALCADO', 'linha', 'MASCULINO', 'grade', 'GQA')));
end $p$;

-- ===== PASSO 2: capture B replaces capture A (new captura_id, 2 exceptions, signed total 5). =====
do $p$
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', 'not the QA environment';
  perform * from public.estoque_reconciliacao_publicar(
    now(), now() - interval '3 minutes', 'LACOSTE SHOPPING  MANAUS', 'vqa-live',
    jsonb_build_object(
      'unidades_total', 5, 'unidades_positivas', 7, 'unidades_negativas', -2,
      'grupos_total', 2, 'grupos_positivos', 1, 'grupos_negativos', 1, 'grupos_zero', 0,
      'referencias_com_estoque', 1, 'skus_com_estoque', 1,
      'celulas_negativas', 1, 'unidades_celulas_negativas', -2,
      'grupos_divergentes', 0, 'divergencia_liquida', 0,
      'celulas_sem_rotulo_com_saldo', 0, 'unidades_sem_rotulo', 0,
      'categorias', jsonb_build_object(
        'estoque_negativo', jsonb_build_object('status', 'disponivel'),
        'estoque_reservado', jsonb_build_object('status', 'indisponivel', 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'),
        'estoque_defeituoso', jsonb_build_object('status', 'indisponivel', 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'),
        'estoque_em_transito', jsonb_build_object('status', 'indisponivel', 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'))),
    jsonb_build_array(
      jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'agregado', 'produto', 'ZZQA-LIVE-NOVO', 'cor_codigo', '0QA',
        'quantidade', -2, 'quantidade_agregada', -2, 'soma_celulas', -2, 'desc_produto', 'PRODUTO NOVO FICTICIO QA'),
      jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'sku', 'produto', 'ZZQA-LIVE-NOVO', 'cor_codigo', '0QA',
        'tamanho_key', 1, 'tamanho_venda', 'P', 'posicao_rotulada', true, 'quantidade', -2)));
end $p$;

-- ===== PASSO 3: a capture attempt fails after capture B (what the sync script records on its own failure). =====
select public.estoque_reconciliacao_registrar_erro(now(), 'QA_LIVE_FALHA_SIMULADA', 'simulated failure for the live test');

-- ===== PASSO 4: capture C succeeds afterwards: the failure indicator must clear. =====
do $p$
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', 'not the QA environment';
  perform * from public.estoque_reconciliacao_publicar(
    now(), now() - interval '1 minute', 'LACOSTE SHOPPING  MANAUS', 'vqa-live',
    jsonb_build_object(
      'unidades_total', 5, 'unidades_positivas', 7, 'unidades_negativas', -2,
      'grupos_total', 2, 'grupos_positivos', 1, 'grupos_negativos', 1, 'grupos_zero', 0,
      'referencias_com_estoque', 1, 'skus_com_estoque', 1,
      'celulas_negativas', 1, 'unidades_celulas_negativas', -2,
      'grupos_divergentes', 0, 'divergencia_liquida', 0,
      'celulas_sem_rotulo_com_saldo', 0, 'unidades_sem_rotulo', 0,
      'categorias', jsonb_build_object(
        'estoque_negativo', jsonb_build_object('status', 'disponivel'),
        'estoque_reservado', jsonb_build_object('status', 'indisponivel', 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'),
        'estoque_defeituoso', jsonb_build_object('status', 'indisponivel', 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'),
        'estoque_em_transito', jsonb_build_object('status', 'indisponivel', 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'))),
    jsonb_build_array(
      jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'agregado', 'produto', 'ZZQA-LIVE-NOVO', 'cor_codigo', '0QA',
        'quantidade', -2, 'quantidade_agregada', -2, 'soma_celulas', -2, 'desc_produto', 'PRODUTO NOVO FICTICIO QA'),
      jsonb_build_object('categoria', 'estoque_negativo', 'nivel', 'sku', 'produto', 'ZZQA-LIVE-NOVO', 'cor_codigo', '0QA',
        'tamanho_key', 1, 'tamanho_venda', 'P', 'posicao_rotulada', true, 'quantidade', -2)));
end $p$;

-- ===== PASSO 5: an administrator disables both endpoints. =====
update public.api_endpoints set ativo = false where codigo in ('estoque_total', 'estoque_excecoes');

-- ===== PASSO 6: and enables them again. =====
update public.api_endpoints set ativo = true where codigo in ('estoque_total', 'estoque_excecoes');

-- ===== PASSO 7: revoke the temporary credentials (the HTTP phase `revogada` must then fail to authenticate). =====
update public.api_credenciais
   set revogado_em = now(), revogado_motivo = 'QA live test finished'
 where rotulo = 'QA estoque live' and revogado_em is null;

-- ===== PASSO 8: cleanup. Removes everything the live test created and checks the QA baseline of PASSO 0 is back. =====
do $p$
declare
  v_desde timestamptz;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', 'not the QA environment';
  assert not exists (select 1 from public.api_credenciais where rotulo = 'QA estoque live' and revogado_em is null),
    'revoke the temporary credentials first (PASSO 7)';
  select min(criado_em) - interval '1 minute' into v_desde from public.api_credenciais where rotulo = 'QA estoque live';
  if v_desde is not null then
    delete from public.api_falhas_autenticacao where janela_inicio >= date_trunc('minute', v_desde);
    delete from public.api_auditoria where id_credencial in (select id from public.api_credenciais where rotulo = 'QA estoque live');
    delete from public.api_credenciais where rotulo = 'QA estoque live';  -- scopes and usage windows cascade
  end if;
  delete from public.estoque_linx_excecoes where captura_id is not null;
  delete from public.estoque_linx_captura where id = 1;
  delete from public.estoque_linx_captura_tentativas where id is not null;
  update public.api_endpoints set ativo = true where codigo in ('estoque_total', 'estoque_excecoes');
  assert not exists (select 1 from public.api_credenciais where rotulo = 'QA estoque live'), 'temporary credentials left behind';
  assert (select count(*) from public.estoque_linx_captura) = 0 and (select count(*) from public.estoque_linx_excecoes) = 0, 'capture fixtures left behind';
end $p$;

select (select count(*) from public.api_credenciais) as credenciais,
       (select count(*) from public.api_auditoria) as auditoria,
       (select count(*) from public.api_falhas_autenticacao) as falhas_autenticacao,
       (select count(*) from public.api_endpoints where not ativo) as endpoints_desativados,
       (select count(*) from public.estoque_linx_captura_tentativas) as tentativas;
