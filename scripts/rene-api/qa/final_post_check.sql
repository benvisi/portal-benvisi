-- René API — final QA post-check (read-only). Run FIRST (pre-check) and LAST
-- in the manual package. Expected values are the QA state verified after the
-- 2026-12-02 end-to-end session was closed and its dataset cleaned up (3 API
-- credentials, all revoked; audit 98, failure counters 6, rate-limit windows 9).
-- Schema fingerprint rebaselined 2026-12-02 after 20261202_101 (Production provisioning;
-- previous fingerprint 58ffbe27b320d4a702fb7181d1d6207d; same 314 objects).
-- Rebaselined 2026-12-03 after the amended 20261127_101 (Assistente permission guard: +1 function, api_assistente_sem_permissoes,
-- and its trigger on funcionarios): 315 objects, fingerprint 61d7a38d7c0650944fda0857c8143267. This is the state of QA AFTER
-- qa_reconcile_20261127_101.sql has been applied; before that (314 objects, f46aec81574ad47f15a2751606070cf4) this check reports FAIL.
-- 2026-12-07: 20261207_101 (inventory reconciliation: 21 endpoints) adds 12 objects (3 tables, 1 identity sequence, 8 functions):
-- 327 objects. The new fingerprint can only be read from QA AFTER that migration is applied there: run this check once, copy the
-- printed value into 'schema fingerprint' below (it reads FAIL, by design, until then).
-- Earlier baseline (2026-12-01): 1 credential, audit 62, counters 3, windows 3. Also detects a
-- leftover end-to-end demo dataset ('QA Demo' employees, ZZQA-DEMO, 0QD/1QD).
-- Every row should read PASS; INFO rows are context. A FAIL caused only by
-- unrelated QA activity (another person using QA) must be investigated, not
-- ignored.
with snap as (
  select 'f:' || p.oid::regprocedure::text k, md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text,'')) h
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind in ('f','p')
  union all
  select 't:' || c.relname, md5(coalesce(c.relacl::text,'') || c.relrowsecurity::text || coalesce((select string_agg(pg_get_constraintdef(x.oid), ',' order by x.conname) from pg_constraint x where x.conrelid=c.oid),'') || coalesce((select string_agg(polname||pg_get_expr(polqual,polrelid), ',' order by polname) from pg_policy where polrelid=c.oid),'') || coalesce((select string_agg(tgname||encode(tgargs,'hex'), ',' order by tgname) from pg_trigger where tgrelid=c.oid and not tgisinternal),'') || coalesce((select string_agg(attname||':'||format_type(atttypid,atttypmod), ',' order by attnum) from pg_attribute where attrelid=c.oid and attnum>0 and not attisdropped),''))
  from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','v','S')
),
atual(item, valor) as (
  values
    ('schema objects',                 (select count(*)::text from snap)),
    ('schema fingerprint',             (select md5(string_agg(k||h, ';' order by k)) from snap)),
    ('rene_* endpoints',               (select count(*)::text from pg_proc where proname like 'rene\_%')),
    ('active catalogued endpoints',    (select count(*)::text from public.api_endpoints where ativo)),
    ('scopes',                         (select string_agg(codigo, ',' order by codigo) from public.api_escopos)),
    ('api_config',                     (select ambiente||' '||limite_sugestoes_dia||' '||codigo_filial from public.api_config)),
    ('funcionarios',                   (select count(*)::text from public.funcionarios)),
    ('Assistente rows',                (select count(*)::text from public.funcionarios where cargo = 'Assistente')),
    ('Observador rows',                (select count(*)::text from public.funcionarios where cargo = 'Observador')),
    ('API credentials',                (select count(*)::text from public.api_credenciais)),
    ('ACTIVE API credentials',         (select count(*)::text from public.api_credenciais where revogado_em is null and expira_em > now())),
    ('test credentials rene_qa_0000*', (select count(*)::text from public.api_credenciais where identificador like 'rene\_qa\_0000%')),
    ('audit rows',                     (select count(*)::text from public.api_auditoria)),
    ('failure-counter rows',           (select count(*)::text from public.api_falhas_autenticacao)),
    ('rate-limit windows',             (select count(*)::text from public.api_uso_janelas)),
    ('René suggestions',               (select count(*)::text from public.estoque_termos_busca t join public.funcionarios f on f.id = t.sugerido_por where f.cargo = 'Assistente')),
    ('fixture employees',              (select count(*)::text from public.funcionarios where apelido::text ilike any (array['QA Ficticio%', 'QA Op %', 'QA Emb %', 'QA Regressao%', 'QA Demo %']))),
    ('fixture inventory ZZQA*',        (select (count(*) + (select count(*) from public.estoque_barcodes where produto like 'ZZQA%') + (select count(*) from public.estoque_precos_atual where produto like 'ZZQA%'))::text from public.estoque_atual where produto like 'ZZQA%')),
    ('fixture colour map *QA',         (select count(*)::text from public.estoque_cores_mapeamento where cor_codigo in ('0QA', '1QA', '2QA', '0QD', '1QD'))),
    ('fixture search terms',           (select count(*)::text from public.estoque_termos_busca where produto like 'ZZQA%' or produto = 'TESTE-API-QA')),
    ('fixture image files',            (select count(*)::text from public.produto_imagem_publicacao_arquivos where storage_path like 'qa-ficticio/%')),
    ('fixture sales (QA90x)',          (select count(*)::text from public.vendas_diarias_vendedor where codigo_vendedor_linx like 'QA9%')),
    ('contagens',                      (select count(*)::text from public.contagens)),
    ('training modules',               (select count(*)::text from public.treinamento_modulos)),
    ('Escala publications',            (select count(*)::text from public.escala_publicacoes)),
    ('checklist rows',                 (select (count(*) + (select count(*) from public.checklist_pendencias))::text from public.atendimento_checklists)),
    ('Escala excludes Assistente',     (select (prosrc like '%f.cargo <> ''Assistente''%')::text from pg_proc where oid = 'public.escala_periodo_dados(date,date,boolean)'::regprocedure))
),
esperado(item, valor) as (
  values
    ('schema objects', '327'), ('schema fingerprint', 'PENDING_REBASELINE_AFTER_20261207_101'),
    ('rene_* endpoints', '21'), ('active catalogued endpoints', '21'),
    ('scopes', 'atendimentos,catalogo,checklist,desempenho,embalagens,escala,operacoes,status,termos_busca,treinamentos,vendas'),
    ('api_config', 'qa 20 060420'), ('funcionarios', '7'), ('Assistente rows', '1'), ('Observador rows', '2'),
    ('API credentials', '3'), ('ACTIVE API credentials', '0'), ('test credentials rene_qa_0000*', '0'),
    ('audit rows', '98'), ('failure-counter rows', '6'), ('rate-limit windows', '9'), ('René suggestions', '0'),
    ('fixture employees', '0'), ('fixture inventory ZZQA*', '0'), ('fixture colour map *QA', '0'), ('fixture search terms', '0'),
    ('fixture image files', '0'), ('fixture sales (QA90x)', '0'), ('contagens', '0'), ('training modules', '0'),
    ('Escala publications', '0'), ('checklist rows', '0'), ('Escala excludes Assistente', 'true')
)
select a.item, e.valor as esperado, a.valor as atual,
       case when a.valor is not distinct from e.valor then 'PASS' else 'FAIL' end as resultado
from atual a join esperado e using (item)
union all
select 'employee sessions (live QA usage may change this)', null, (select count(*)::text from public.sessoes_funcionario), 'INFO'
order by resultado, item;
