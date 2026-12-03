-- Slice 1 post-check (QA, read-only). Run AFTER the Slice 1 suite, the
-- Slice 0 regression suite and the Slice 1 rollback rehearsal. Expected
-- values are the state verified right after applying 20261130_301 on
-- 2026-11-30. Every row should read PASS ("INFO" rows are context).
with snap as (
  select 'f:' || p.oid::regprocedure::text k, md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text,'')) h
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.prokind in ('f','p')
  union all
  select 't:' || c.relname, md5(coalesce(c.relacl::text,'') || c.relrowsecurity::text || coalesce((select string_agg(pg_get_constraintdef(x.oid), ',' order by x.conname) from pg_constraint x where x.conrelid=c.oid),'') || coalesce((select string_agg(polname||pg_get_expr(polqual,polrelid), ',' order by polname) from pg_policy where polrelid=c.oid),'') || coalesce((select string_agg(tgname||encode(tgargs,'hex'), ',' order by tgname) from pg_trigger where tgrelid=c.oid and not tgisinternal),'') || coalesce((select string_agg(attname||':'||format_type(atttypid,atttypmod), ',' order by attnum) from pg_attribute where attrelid=c.oid and attnum>0 and not attisdropped),''))
  from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind in ('r','v','S')
), estavel as (
  select * from snap where k not in ('f:buscar_produtos_estoque(text,text)','f:get_produto_estoque_detalhe(text,text)','f:get_estoque_por_codigo_barra(text,text)','f:get_produto_imagens_publicadas(text,text)')
    and k not like 'f:rene_catalogo_%' and k not in ('f:api_meta_catalogo()','f:api_url_imagem_publicada(text)','f:estoque_buscar_produtos_dados(text)','f:estoque_produto_detalhe_dados(text)','f:estoque_codigo_barra_dados(text)','f:produto_imagens_publicadas_dados(text)')
), funcs as (
  select p.proname, md5(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', '', 'g')) h, p.proacl::text acl
  from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'
),
atual(item, valor) as (
  values
    ('schema objects',              (select count(*)::text from snap)),
    ('untouched objects',           (select count(*)::text from estavel)),
    ('untouched-objects fingerprint', (select md5(string_agg(k||h, ';' order by k)) from estavel)),
    ('md5 buscar_produtos_estoque',        (select h from funcs where proname = 'buscar_produtos_estoque')),
    ('md5 get_produto_estoque_detalhe',    (select h from funcs where proname = 'get_produto_estoque_detalhe')),
    ('md5 get_estoque_por_codigo_barra',   (select h from funcs where proname = 'get_estoque_por_codigo_barra')),
    ('md5 get_produto_imagens_publicadas', (select h from funcs where proname = 'get_produto_imagens_publicadas')),
    ('md5 estoque_buscar_produtos_dados',  (select h from funcs where proname = 'estoque_buscar_produtos_dados')),
    ('md5 estoque_produto_detalhe_dados',  (select h from funcs where proname = 'estoque_produto_detalhe_dados')),
    ('md5 estoque_codigo_barra_dados',     (select h from funcs where proname = 'estoque_codigo_barra_dados')),
    ('md5 produto_imagens_publicadas_dados', (select h from funcs where proname = 'produto_imagens_publicadas_dados')),
    ('md5 rene_catalogo_buscar',           (select h from funcs where proname = 'rene_catalogo_buscar')),
    ('md5 rene_catalogo_produto',          (select h from funcs where proname = 'rene_catalogo_produto')),
    ('md5 rene_catalogo_codigo_barra',     (select h from funcs where proname = 'rene_catalogo_codigo_barra')),
    ('employee RPC grants',         (select string_agg(distinct acl, ' ') from funcs where proname in ('buscar_produtos_estoque','get_produto_estoque_detalhe','get_estoque_por_codigo_barra','get_produto_imagens_publicadas'))),
    ('scope catalog',               (select string_agg(codigo, ',' order by codigo) from public.api_escopos)),
    ('endpoint catalog',            (select string_agg(codigo||':'||ativo, ',' order by codigo) from public.api_endpoints)),
    ('fixture rows: estoque_atual ZZQA*', (select count(*)::text from public.estoque_atual where produto like 'ZZQA%')),
    ('fixture rows: barcodes ZZQA*',      (select count(*)::text from public.estoque_barcodes where produto like 'ZZQA%')),
    ('fixture rows: prices ZZQA*',        (select count(*)::text from public.estoque_precos_atual where produto like 'ZZQA%')),
    ('fixture rows: colour map *QA',      (select count(*)::text from public.estoque_cores_mapeamento where cor_codigo in ('0QA','1QA','2QA'))),
    ('fixture rows: search terms ZZQA*',  (select count(*)::text from public.estoque_termos_busca where produto like 'ZZQA%' or produto = 'TESTE-API-QA')),
    ('fixture rows: image candidates ZZQA*', (select count(*)::text from public.produto_imagem_candidatos where produto like 'ZZQA%')),
    ('fixture rows: image files qa-ficticio', (select count(*)::text from public.produto_imagem_publicacao_arquivos where storage_path like 'qa-ficticio/%')),
    ('fictional QA employees',      (select count(*)::text from public.funcionarios where apelido::text ilike 'QA Ficticio%')),
    ('funcionarios',                (select count(*)::text from public.funcionarios)),
    ('API credentials',             (select count(*)::text from public.api_credenciais)),
    ('ACTIVE API credentials',      (select count(*)::text from public.api_credenciais where revogado_em is null and expira_em > now())),
    ('test credentials rene_qa_0000*', (select count(*)::text from public.api_credenciais where identificador like 'rene\_qa\_0000%')),
    ('audit rows',                  (select count(*)::text from public.api_auditoria)),
    ('failure-counter rows',        (select count(*)::text from public.api_falhas_autenticacao)),
    ('rate-limit windows',          (select count(*)::text from public.api_uso_janelas)),
    ('api_config',                  (select ambiente||' '||coalesce(ultima_limpeza_em::text,'null') from public.api_config)),
    ('Escala excludes Assistente',  (select (prosrc like '%f.cargo <> ''Assistente''%')::text from pg_proc where oid = 'public.get_escala_periodo(text,date,date)'::regprocedure))
),
esperado(item, valor) as (
  values
    ('schema objects', '292'),
    ('untouched objects', '279'),
    ('untouched-objects fingerprint', 'c85447822696b41aa0e3329eace2105d'),
    ('md5 buscar_produtos_estoque', '0e303a15bbcb5f929f5c8a209db289c4'),
    ('md5 get_produto_estoque_detalhe', 'd59324a5131eabf7669b44eeb7c393c2'),
    ('md5 get_estoque_por_codigo_barra', '7705cb9a0e525784ee07de0593a96fab'),
    ('md5 get_produto_imagens_publicadas', '6c7b772ece8d414672517ea5338b5a2f'),
    ('md5 estoque_buscar_produtos_dados', 'f9a31074ff1146798d7c15e47660dab4'),
    ('md5 estoque_produto_detalhe_dados', 'b787958b5f6e8147d4178d0a147e9038'),
    ('md5 estoque_codigo_barra_dados', '21593bfe735d70d14e6fef24d9abe280'),
    ('md5 produto_imagens_publicadas_dados', '08b4d620e179efdfda7911e57cfae700'),
    ('md5 rene_catalogo_buscar', '7e9632c984505c9877a15ee680602b3b'),
    ('md5 rene_catalogo_produto', 'b880a97f5fb48bfc53b6131784a5dc30'),
    ('md5 rene_catalogo_codigo_barra', '9984fbb83330151c7cd935a5f0f9b853'),
    ('employee RPC grants', '{postgres=X/postgres,anon=X/postgres}'),
    ('scope catalog', 'catalogo,status'),
    ('endpoint catalog', 'catalogo_buscar:true,catalogo_codigo_barra:true,catalogo_produto:true,status:true'),
    ('fixture rows: estoque_atual ZZQA*', '0'),
    ('fixture rows: barcodes ZZQA*', '0'),
    ('fixture rows: prices ZZQA*', '0'),
    ('fixture rows: colour map *QA', '0'),
    ('fixture rows: search terms ZZQA*', '0'),
    ('fixture rows: image candidates ZZQA*', '0'),
    ('fixture rows: image files qa-ficticio', '0'),
    ('fictional QA employees', '0'),
    ('funcionarios', '7'),
    ('API credentials', '1'),
    ('ACTIVE API credentials', '0'),
    ('test credentials rene_qa_0000*', '0'),
    ('audit rows', '62'),
    ('failure-counter rows', '3'),
    ('rate-limit windows', '3'),
    ('api_config', 'qa 2026-11-27 22:15:02.587901+00'),
    ('Escala excludes Assistente', 'true')
)
select a.item, e.valor as esperado, a.valor as atual,
       case when a.valor is not distinct from e.valor then 'PASS' else 'FAIL' end as resultado
from atual a join esperado e using (item)
union all
select 'employee sessions (live QA usage may change this)', null, (select count(*)::text from public.sessoes_funcionario), 'INFO'
order by resultado, item;
