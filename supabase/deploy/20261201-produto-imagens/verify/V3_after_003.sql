-- V3 after 20261201_003 (read-only). Every `ok` must be true.
select 'registered in migration history' as check,
       exists (select 1 from supabase_migrations.schema_migrations where name = '20261201_003_add_listar_publicacoes_imagem_esgotadas') as ok, null::text as info
union all select 'listar_publicacoes_imagem_esgotadas exists, service_role only',
       (select count(*) = 1 and bool_and(has_function_privilege('service_role', p.oid, 'execute')
                                          and not has_function_privilege('anon', p.oid, 'execute')
                                          and not has_function_privilege('authenticated', p.oid, 'execute'))
          from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'listar_publicacoes_imagem_esgotadas'), null
union all select 'it runs; rows returned = publications with exhausted retries (expected 0 today)', null,
       (select count(*) from public.listar_publicacoes_imagem_esgotadas(50))::text;
