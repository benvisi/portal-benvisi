-- René API, Production rollout step P1: read-only PRE-FLIGHT (before any migration).
-- Writes nothing. Paste into the PRODUCTION SQL editor. Every row must say PASS
-- (rows marked INFO are for you to read). Stop on any FAIL.
select * from (
  select 1 as n, 'INFO: database / server time (Manaus)' as verificacao, 'INFO' as resultado,
         current_database() || ' / ' || to_char(now() at time zone 'America/Manaus', 'YYYY-MM-DD HH24:MI') as detalhe
  union all
  select 2, 'René API not installed yet (no api_config table)',
         case when to_regclass('public.api_config') is null then 'PASS' else 'FAIL' end,
         'if FAIL: the migrations may already be applied, do not re-run them'
  union all
  select 3, 'no rene_*/api_* functions yet',
         case when not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and (p.proname like 'rene\_%' or p.proname like 'api\_%')) then 'PASS' else 'FAIL' end, ''
  union all
  select 4, 'no Assistente identity yet',
         case when not exists (select 1 from public.funcionarios where cargo = 'Assistente') then 'PASS' else 'FAIL' end, ''
  union all
  select 5, 'Card #48 present: cargo Observador allowed (20261127_001)',
         case when exists (select 1 from pg_constraint where conname = 'funcionarios_cargo_check' and pg_get_constraintdef(oid) like '%Observador%') then 'PASS' else 'FAIL' end, ''
  union all
  select 6, 'Card #48 present: Escala excludes Observador (20261130_101)',
         case when exists (select 1 from pg_proc where oid = 'public.escala_periodo_dados(date,date,boolean)'::regprocedure and prosrc like '%f.cargo <> ''Observador''%') then 'PASS' else 'FAIL' end, ''
  union all
  select 7, 'required tables exist',
         case when (select count(*) from unnest(array['funcionarios','sessoes_funcionario','estoque_atual','estoque_precos_atual','estoque_barcodes','estoque_cores_mapeamento','estoque_termos_busca','produto_imagem_publicacao_arquivos','vendas_diarias_vendedor','vendas_diarias_loja','atendimentos','atendimento_checklists','checklist_pendencias','treinamento_modulos','escala_publicacoes']) t where to_regclass('public.' || t) is null) = 0 then 'PASS' else 'FAIL' end,
         coalesce((select string_agg(t, ', ') from unnest(array['funcionarios','sessoes_funcionario','estoque_atual','estoque_precos_atual','estoque_barcodes','estoque_cores_mapeamento','estoque_termos_busca','produto_imagem_publicacao_arquivos','vendas_diarias_vendedor','vendas_diarias_loja','atendimentos','atendimento_checklists','checklist_pendencias','treinamento_modulos','escala_publicacoes']) t where to_regclass('public.' || t) is null), 'all present')
  union all
  select 8, 'extensions.digest available (token hashing)',
         case when to_regprocedure('extensions.digest(text,text)') is not null then 'PASS' else 'FAIL' end, ''
  union all
  select 9, 'no inventory sync running',
         case when to_regclass('public.estoque_sync_execucoes') is null or not exists (select 1 from public.estoque_sync_execucoes where status = 'executando') then 'PASS' else 'FAIL' end, ''
  union all
  select 11, 'migration ledger exists and uses the manual YYYYMMDD_NNN convention',
         case when to_regclass('supabase_migrations.schema_migrations') is not null
                   and exists (select 1 from supabase_migrations.schema_migrations where version ~ '^[0-9]{8}_[0-9]{3}$') then 'PASS' else 'FAIL' end,
         'if FAIL the runner refuses to start: decide the registration format first'
  union all
  select 12, 'none of the nine René migrations registered in the ledger',
         case when to_regclass('supabase_migrations.schema_migrations') is not null
                   and not exists (select 1 from supabase_migrations.schema_migrations where version = any(array['20261127_101','20261130_201','20261130_301','20261130_401','20261130_501','20261201_101','20261201_201','20261201_301','20261202_101'])) then 'PASS' else 'FAIL' end, ''
  union all
  select 13, 'INFO: ledger rows / latest versions', 'INFO',
         (select count(*)::text || ' rows; latest: ' || coalesce(string_agg(version, ', ' order by version desc) filter (where rn <= 3), '') from (select version, row_number() over (order by version desc) rn from supabase_migrations.schema_migrations) l)
  union all
  select 10, 'INFO: store sales data present for branch 060420 (last 30 days, rows)', 'INFO',
         (select count(*)::text from public.vendas_diarias_loja where codigo_filial = '060420' and data_venda >= current_date - 30)
) q order by n;
