-- V1 after 20261201_001 (read-only). Every `ok` must be true; compare `info` with V0.
select 'registered in migration history' as check,
       exists (select 1 from supabase_migrations.schema_migrations where name = '20261201_001_add_produto_imagem_aprovacao_automatica') as ok, null::text as info
union all select 'config row exists: disabled, cap 0, no categories, no accepted versions',
       (select count(*) = 1 and bool_and(not habilitada and limite_diario = 0 and categorias_permitidas = '{}' and versoes_politica_aceitas = '{}')
          from public.produto_imagem_aprovacao_automatica_config), null
union all select 'produto_imagem_aprovacao_automatica_ativa() is false',
       public.produto_imagem_aprovacao_automatica_ativa() = false, null
union all select 'RLS on, no table privilege for anon/authenticated/service_role on config',
       (select relrowsecurity from pg_class where oid = 'public.produto_imagem_aprovacao_automatica_config'::regclass)
       and not has_table_privilege('anon', 'public.produto_imagem_aprovacao_automatica_config', 'select,insert,update,delete')
       and not has_table_privilege('authenticated', 'public.produto_imagem_aprovacao_automatica_config', 'select,insert,update,delete')
       and not has_table_privilege('service_role', 'public.produto_imagem_aprovacao_automatica_config', 'select,insert,update,delete'), null
union all select '8 new candidate columns',
       (select count(*) = 8 from information_schema.columns where table_schema = 'public' and table_name = 'produto_imagem_candidatos'
         and column_name in ('aprovacao_automatica','aprovacao_politica_versao','aprovacao_motivo','pontuacao_tentativas',
                             'pontuacao_ultima_tentativa_em','pontuacao_ultimo_erro','pontuacao_tentativa_id','pontuacao_tentativa_expira_em')), null
union all select 'no automatic approval recorded',
       not exists (select 1 from public.produto_imagem_candidatos where aprovacao_automatica), null
union all select 'new checks and daily-cap index exist',
       (select count(*) = 4 from pg_constraint where conrelid = 'public.produto_imagem_candidatos'::regclass
         and conname in ('produto_imagem_candidatos_revisor_check','produto_imagem_candidatos_aprovacao_automatica_check',
                         'produto_imagem_candidatos_pontuacao_tentativas_check','produto_imagem_candidatos_pontuacao_lease_check'))
       and to_regclass('public.produto_imagem_candidatos_aprov_auto_idx') is not null, null
union all select 'worker functions: service_role only (no anon/authenticated)',
       (select count(*) = 6 and bool_and(has_function_privilege('service_role', p.oid, 'execute')
                                          and not has_function_privilege('anon', p.oid, 'execute')
                                          and not has_function_privilege('authenticated', p.oid, 'execute'))
          from pg_proc p where p.pronamespace = 'public'::regnamespace
           and p.proname in ('aprovar_candidato_imagem_automatico','get_aprovacao_automatica_status','iniciar_tentativa_pontuacao',
                             'encerrar_tentativa_pontuacao','redefinir_tentativas_pontuacao','registrar_pontuacao_candidato')), null
union all select 'replaced worker functions keep their signatures (old callers keep working)',
       to_regprocedure('public.registrar_pontuacao_candidato(uuid,text,text,text,text,jsonb,text[])') is not null
   and to_regprocedure('public.listar_publicacoes_imagem_pendentes(integer)') is not null
   and to_regprocedure('public.ativar_publicacao_imagem(uuid)') is not null, null
union all select 'unchanged: candidates / approved / publications (compare with V0)', null,
       (select count(*) from public.produto_imagem_candidatos) || ' / ' ||
       (select count(*) from public.produto_imagem_candidatos where status = 'aprovado') || ' / ' ||
       (select count(*) from public.produto_imagem_publicacoes)
union all select 'unchanged: listar_publicacoes_imagem_pendentes(20) rows (compare with V0)', null,
       (select count(*) from public.listar_publicacoes_imagem_pendentes(20))::text
union all select 'unchanged: candidate fingerprint (compare with V0)', null,
       (select md5(string_agg(id::text || status || coalesce(revisado_por::text, ''), ',' order by id)) from public.produto_imagem_candidatos)
union all select 'unchanged: publication fingerprint (compare with V0)', null,
       (select md5(string_agg(id::text || status, ',' order by id)) from public.produto_imagem_publicacoes);
