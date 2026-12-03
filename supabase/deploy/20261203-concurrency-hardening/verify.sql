-- Read-only checks for 20261203_001_harden_scoring_lease_and_reacquisition_lock.
-- Every `ok` must be true. `info` rows must equal the values taken before applying.
select 'registered in migration history' as check,
       exists (select 1 from supabase_migrations.schema_migrations
                where name = '20261203_001_harden_scoring_lease_and_reacquisition_lock') as ok,
       null::text as info
union all select 'lease-aware registrar exists, service_role only',
       to_regprocedure('public.registrar_pontuacao_candidato(uuid, uuid, text, text, text, text, jsonb, text[])') is not null
       and has_function_privilege('service_role', 'public.registrar_pontuacao_candidato(uuid, uuid, text, text, text, text, jsonb, text[])', 'execute')
       and not has_function_privilege('anon', 'public.registrar_pontuacao_candidato(uuid, uuid, text, text, text, text, jsonb, text[])', 'execute')
       and not has_function_privilege('authenticated', 'public.registrar_pontuacao_candidato(uuid, uuid, text, text, text, text, jsonb, text[])', 'execute'), null
union all select 'legacy 7-argument registrar is gone (only one overload)',
       (select count(*) = 1 from pg_proc where pronamespace = 'public'::regnamespace and proname = 'registrar_pontuacao_candidato'), null
union all select 'origin trigger takes the product/colour lock',
       (select position('produto_imagem_lock' in pg_get_functiondef('public.produto_imagem_candidato_origem()'::regprocedure)) > 0), null
union all select 'origin trigger function not executable by API roles',
       (select not has_function_privilege('anon', 'public.produto_imagem_candidato_origem()', 'execute')
           and not has_function_privilege('authenticated', 'public.produto_imagem_candidato_origem()', 'execute')
           and not has_function_privilege('service_role', 'public.produto_imagem_candidato_origem()', 'execute')), null
union all select 'unchanged: candidates / approved / publications (compare before and after)', null,
       (select count(*) from public.produto_imagem_candidatos) || ' / ' ||
       (select count(*) from public.produto_imagem_candidatos where status = 'aprovado') || ' / ' ||
       (select count(*) from public.produto_imagem_publicacoes)
union all select 'unchanged: candidate fingerprint (compare before and after)', null,
       (select md5(string_agg(id::text || status || coalesce(revisado_por::text, ''), ',' order by id)) from public.produto_imagem_candidatos)
union all select 'unchanged: scoring state (compare before and after)', null,
       (select md5(string_agg(id::text || coalesce(pontuacao_tentativas::text, '') || (scoring_notes is not null)::text, ',' order by id)) from public.produto_imagem_candidatos)
union all select 'automatic approval still disabled, cap 0',
       (select not habilitada and limite_diario = 0 from public.produto_imagem_aprovacao_automatica_config), null;
