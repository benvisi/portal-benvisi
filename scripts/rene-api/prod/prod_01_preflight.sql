-- GENERATED from prod_01_preflight.tpl and ledger_versions.json by build_prod_checks.py. Do not edit by hand.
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
  select 11, 'migration ledger exists and is EXACTLY the pinned baseline (rows, latest version, digest of every version|name)',
         case when to_regclass('supabase_migrations.schema_migrations') is not null
                   and (select count(*) = 98 and max(version collate "C") = '20261203000005' and md5(string_agg(version || '|' || coalesce(name, ''), ';' order by version collate "C")) = '72f3d9b322a6ac2ad072e4e11625fcaf' from supabase_migrations.schema_migrations) then 'PASS' else 'FAIL' end,
         'if FAIL another release was registered (or history changed) since ' || '2026-12-03' || ': do not run the runner; review the new rows, re-baseline ledger_versions.json, rebuild (runbook: If the baseline changed)'
  union all
  select 12, 'none of the ten René versions or names is registered in the ledger (any name, any version)',
         case when to_regclass('supabase_migrations.schema_migrations') is not null
                   and not exists (select 1 from supabase_migrations.schema_migrations l join (values ('20261204000001', '20261127_101_add_api_maquina_foundation'), ('20261204000002', '20261130_201_exclude_assistente_from_escala_periodo'), ('20261204000003', '20261130_301_add_rene_catalogo'), ('20261204000004', '20261130_401_add_rene_termos_busca'), ('20261204000005', '20261130_501_add_rene_vendas_desempenho'), ('20261204000006', '20261201_101_add_rene_checklist'), ('20261204000007', '20261201_201_add_rene_operacoes'), ('20261204000008', '20261201_301_add_rene_embalagens_treinamentos'), ('20261204000009', '20261202_101_enable_rene_prod_provisioning'), ('20261204000010', '20261203_101_reconcile_machine_identity_guard_coverage')) m(v, n) on l.version = m.v or l.name = m.n) then 'PASS' else 'FAIL' end, ''
  union all
  select 14, 'the ten fixed ledger versions sort after the latest Production version (nothing is reassigned at run time)',
         case when to_regclass('supabase_migrations.schema_migrations') is not null
                   and not exists (select 1 from (values ('20261204000001'), ('20261204000002'), ('20261204000003'), ('20261204000004'), ('20261204000005'), ('20261204000006'), ('20261204000007'), ('20261204000008'), ('20261204000009'), ('20261204000010')) m(v) where m.v collate "C" <= (select max(version collate "C") from supabase_migrations.schema_migrations)) then 'PASS' else 'FAIL' end, ''
  union all
  select 15, 'funcionarios permission flags (pode_*) known to the Assistente guard: INFO columns present', 'INFO',
         coalesce((select string_agg(column_name, ', ' order by column_name) from information_schema.columns where table_schema = 'public' and table_name = 'funcionarios' and column_name like 'pode\_%'), 'none')
  union all
  select 13, 'INFO: ledger rows / latest versions', 'INFO',
         (select count(*)::text || ' rows; latest: ' || coalesce(string_agg(version, ', ' order by version desc) filter (where rn <= 3), '') from (select version, row_number() over (order by version collate "C" desc) rn from supabase_migrations.schema_migrations) l)
  union all
  select 10, 'INFO: store sales data present for branch 060420 (last 30 days, rows)', 'INFO',
         (select count(*)::text from public.vendas_diarias_loja where codigo_filial = '060420' and data_venda >= current_date - 30)
) q order by n;
