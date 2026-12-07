-- Read-only checks for 20261207_101_add_rene_estoque_reconciliacao.
-- Run in the Production SQL editor AFTER apply.sql (it needs the new tables). Every `ok` must be true. Writes nothing.
-- Run baseline.sql both BEFORE and AFTER the release: its rows must be identical.
select 'registered in migration history' as check,
       exists (select 1 from supabase_migrations.schema_migrations
                where version = '20261207000001' and name = '20261207_101_add_rene_estoque_reconciliacao') as ok,
       null::text as info
union all select '21 endpoints catalogued and active, 21 rene_* functions, 11 scopes',
       (select count(*) = 21 from public.api_endpoints where ativo)
       and (select count(*) = 21 from pg_proc where pronamespace = 'public'::regnamespace and proname like 'rene\_%')
       and (select count(*) = 11 from public.api_escopos), null
union all select 'both new endpoints use the existing catalogo scope',
       (select count(*) = 2 from public.api_endpoints where codigo in ('estoque_total', 'estoque_excecoes') and escopo = 'catalogo'), null
union all select 'rene_estoque_total / rene_estoque_excecoes: security definer, executable by anon only',
       (select count(*) = 2 from pg_proc p
         where p.pronamespace = 'public'::regnamespace and p.proname in ('rene_estoque_total', 'rene_estoque_excecoes')
           and p.prosecdef and p.provolatile = 'v'
           and p.proconfig @> array['search_path=public, pg_temp'])
       and has_function_privilege('anon', 'public.rene_estoque_total()', 'execute')
       and has_function_privilege('anon', 'public.rene_estoque_excecoes(integer,integer,uuid)', 'execute')
       and not has_function_privilege('authenticated', 'public.rene_estoque_total()', 'execute')
       and not has_function_privilege('authenticated', 'public.rene_estoque_excecoes(integer,integer,uuid)', 'execute')
       and not has_function_privilege('service_role', 'public.rene_estoque_total()', 'execute')
       and not has_function_privilege('service_role', 'public.rene_estoque_excecoes(integer,integer,uuid)', 'execute'), null
union all select 'capture tables: RLS on, no privilege for anon / authenticated / service_role',
       (select count(*) = 3 from pg_class c
         where c.relnamespace = 'public'::regnamespace
           and c.relname in ('estoque_linx_captura', 'estoque_linx_excecoes', 'estoque_linx_captura_tentativas')
           and c.relrowsecurity
           and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')
           and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete')
           and not has_table_privilege('service_role', c.oid, 'select,insert,update,delete')), null
union all select 'capture functions: service_role only (the sync script), nobody else',
       has_function_privilege('service_role', 'public.estoque_reconciliacao_publicar(timestamptz,timestamptz,text,text,jsonb,jsonb)', 'execute')
       and has_function_privilege('service_role', 'public.estoque_reconciliacao_registrar_erro(timestamptz,text,text)', 'execute')
       and not has_function_privilege('anon', 'public.estoque_reconciliacao_publicar(timestamptz,timestamptz,text,text,jsonb,jsonb)', 'execute')
       and not has_function_privilege('authenticated', 'public.estoque_reconciliacao_publicar(timestamptz,timestamptz,text,text,jsonb,jsonb)', 'execute')
       and not has_function_privilege('anon', 'public.estoque_reconciliacao_registrar_erro(timestamptz,text,text)', 'execute')
       and not has_function_privilege('authenticated', 'public.estoque_reconciliacao_registrar_erro(timestamptz,text,text)', 'execute'), null
union all select 'api_estoque_* helpers are not executable by any API role',
       (select count(*) = 4 from pg_proc p
         where p.pronamespace = 'public'::regnamespace
           and p.proname in ('api_estoque_ultima_falha', 'api_estoque_categorias', 'api_estoque_divergencias', 'api_meta_estoque_reconciliacao')
           and not p.prosecdef
           and not has_function_privilege('anon', p.oid, 'execute')
           and not has_function_privilege('authenticated', p.oid, 'execute')
           and not has_function_privilege('service_role', p.oid, 'execute')), null
union all select 'INFO: current capture (empty until the new sync script has run once)',
       null, coalesce((select to_char(fonte_lida_em at time zone 'America/Manaus', 'YYYY-MM-DD HH24:MI') || ' Manaus, total ' || unidades_total::text from public.estoque_linx_captura where id = 1), 'no capture published yet')
union all select 'INFO: capture attempts logged (ok / failed)',
       null, (select count(*) filter (where status = 'sucesso') || ' / ' || count(*) filter (where status = 'erro') from public.estoque_linx_captura_tentativas);
