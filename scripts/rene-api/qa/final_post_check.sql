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
-- 327 objects. The migration adds exactly those 12 objects and changes none (checked 2026-12-07 on the test database: 0 existing
-- objects changed, 0 removed). So the rows 'reconciliation objects' (12) and 'fingerprint of the objects that existed before'
-- (the 315-object fingerprint above, recomputed WITHOUT the 12 new keys) must PASS once the migration is applied: that proves
-- every schema difference is the expected one. Only then copy the printed full 'schema fingerprint' into the expected value
-- below (it reads FAIL, by design, until that is done after a live QA run; never copy it before the two rows above pass).
-- 2026-12-08: 'rate-limit windows' moved from a PASS row to INFO. The foundation's retention step deletes usage windows older than 2 days
-- whenever it runs, so the count is time-dependent (9 -> 0 after the live REST test); it is not a drift signal.
-- 2026-12-08 (later): rene_estoque_excecoes was amended (revalidates the capture generation after the page read). QA gets it through
-- qa_reconcile_20261207_101_excecoes.sql. Full fingerprint c3afb875... is the state BEFORE that reconcile; after it the full fingerprint
-- reads FAIL (placeholder) until re-baselined, and the two rows below prove the delta is exactly that one function: the fingerprint of every
-- other object is 1da4aab46e4898320da2ffd720318419 (read from live QA before the reconcile) and the new body carries the revalidation.
-- Rebaselined 2026-12-08 (final) after the owner ran qa_reconcile_20261207_101_excecoes.sql: 327 objects, fingerprint db74dea0f82c552334d24d5a7d013ed0,
-- accepted only after the 315-object fingerprint, the all-but-rene_estoque_excecoes fingerprint and the revalidation row all passed.
-- Rebaselined 2026-12-08 after the live QA run of 20261207_101 (owner applied the migration; 17-step runner PASS): 327 objects,
-- fingerprint c3afb87559557de047125d97aeb6f5b9, accepted only after 'reconciliation objects' = 12 and the earlier-objects
-- fingerprint 61d7a38d7c0650944fda0857c8143267 both passed on QA.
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
    ('reconciliation objects (20261207_101)', (select count(*)::text from snap where k in ('f:api_estoque_categorias(estoque_linx_captura)', 'f:api_estoque_divergencias(estoque_linx_captura)', 'f:api_estoque_ultima_falha(timestamp with time zone)', 'f:api_meta_estoque_reconciliacao(estoque_linx_captura)', 'f:estoque_reconciliacao_publicar(timestamp with time zone,timestamp with time zone,text,text,jsonb,jsonb)', 'f:estoque_reconciliacao_registrar_erro(timestamp with time zone,text,text)', 'f:rene_estoque_excecoes(integer,integer,uuid)', 'f:rene_estoque_total()', 't:estoque_linx_captura', 't:estoque_linx_captura_tentativas', 't:estoque_linx_captura_tentativas_id_seq', 't:estoque_linx_excecoes'))),
    ('fingerprint of the objects that existed before 20261207_101', (select md5(string_agg(k||h, ';' order by k)) from snap where k not in ('f:api_estoque_categorias(estoque_linx_captura)', 'f:api_estoque_divergencias(estoque_linx_captura)', 'f:api_estoque_ultima_falha(timestamp with time zone)', 'f:api_meta_estoque_reconciliacao(estoque_linx_captura)', 'f:estoque_reconciliacao_publicar(timestamp with time zone,timestamp with time zone,text,text,jsonb,jsonb)', 'f:estoque_reconciliacao_registrar_erro(timestamp with time zone,text,text)', 'f:rene_estoque_excecoes(integer,integer,uuid)', 'f:rene_estoque_total()', 't:estoque_linx_captura', 't:estoque_linx_captura_tentativas', 't:estoque_linx_captura_tentativas_id_seq', 't:estoque_linx_excecoes'))),
    ('fingerprint of all objects except rene_estoque_excecoes', (select md5(string_agg(k||h, ';' order by k)) from snap where k <> 'f:rene_estoque_excecoes(integer,integer,uuid)')),
    ('rene_estoque_excecoes revalidates the capture after the page read', (select (prosrc like '%[revalidation end]%')::text from pg_proc where oid = 'public.rene_estoque_excecoes(integer,integer,uuid)'::regprocedure)),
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
    ('schema objects', '327'), ('schema fingerprint', 'db74dea0f82c552334d24d5a7d013ed0'),
    ('fingerprint of all objects except rene_estoque_excecoes', '1da4aab46e4898320da2ffd720318419'),
    ('rene_estoque_excecoes revalidates the capture after the page read', 'true'),
    ('reconciliation objects (20261207_101)', '12'),
    ('fingerprint of the objects that existed before 20261207_101', '61d7a38d7c0650944fda0857c8143267'),
    ('rene_* endpoints', '21'), ('active catalogued endpoints', '21'),
    ('scopes', 'atendimentos,catalogo,checklist,desempenho,embalagens,escala,operacoes,status,termos_busca,treinamentos,vendas'),
    ('api_config', 'qa 20 060420'), ('funcionarios', '7'), ('Assistente rows', '1'), ('Observador rows', '2'),
    ('API credentials', '3'), ('ACTIVE API credentials', '0'), ('test credentials rene_qa_0000*', '0'),
    ('audit rows', '98'), ('failure-counter rows', '6'), ('René suggestions', '0'),
    ('fixture employees', '0'), ('fixture inventory ZZQA*', '0'), ('fixture colour map *QA', '0'), ('fixture search terms', '0'),
    ('fixture image files', '0'), ('fixture sales (QA90x)', '0'), ('contagens', '0'), ('training modules', '0'),
    ('Escala publications', '0'), ('checklist rows', '0'), ('Escala excludes Assistente', 'true')
)
select a.item, e.valor as esperado, a.valor as atual,
       case when a.valor is not distinct from e.valor then 'PASS' else 'FAIL' end as resultado
from atual a join esperado e using (item)
union all
select 'rate-limit windows (pruned after 2 days by api_limpeza_oportunista: time-dependent, was 9 on 2026-12-02, 0 after the 2026-12-08 live test)', null, (select count(*)::text from public.api_uso_janelas), 'INFO'
union all
select 'employee sessions (live QA usage may change this)', null, (select count(*)::text from public.sessoes_funcionario), 'INFO'
order by resultado, item;
