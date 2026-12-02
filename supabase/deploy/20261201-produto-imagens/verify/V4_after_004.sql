-- V4 after 20261201_004 (read-only). Every `ok` must be true.
select 'registered in migration history' as check,
       exists (select 1 from supabase_migrations.schema_migrations where name = '20261201_004_add_cancelamento_reaquisicao_imagem') as ok, null::text as info
union all select 'cancellation column, check and unique index exist',
       exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'produto_imagem_eventos_admin' and column_name = 'cancela_evento_id')
       and exists (select 1 from pg_constraint where conname = 'produto_imagem_eventos_admin_cancelamento_check')
       and to_regclass('public.produto_imagem_eventos_admin_cancelamento_uidx') is not null, null
union all select 'audit log still empty (nothing written by the migrations)',
       (select count(*) = 0 from public.produto_imagem_eventos_admin), null
union all select 'three new session RPCs callable by anon, not authenticated',
       (select count(*) = 3 and bool_and(has_function_privilege('anon', p.oid, 'execute') and not has_function_privilege('authenticated', p.oid, 'execute'))
          from pg_proc p where p.pronamespace = 'public'::regnamespace
           and p.proname in ('cancelar_reaquisicao_imagem','get_reaquisicoes_imagem_pendentes','get_candidatos_imagem_rejeitados')), null
union all select 'worker list function still service_role only, same signature',
       to_regprocedure('public.listar_cores_estoque_sem_imagem(integer)') is not null
       and (select bool_and(has_function_privilege('service_role', p.oid, 'execute') and not has_function_privilege('anon', p.oid, 'execute'))
              from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'listar_cores_estoque_sem_imagem'), null
union all select 'reacquisition helper not callable by API roles',
       (select bool_and(not has_function_privilege('anon', p.oid, 'execute') and not has_function_privilege('authenticated', p.oid, 'execute'))
          from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'produto_imagem_reaquisicao_pendente'), null
union all select 'unchanged: candidates / approved / publications (compare with V0)', null,
       (select count(*) from public.produto_imagem_candidatos) || ' / ' ||
       (select count(*) from public.produto_imagem_candidatos where status = 'aprovado') || ' / ' ||
       (select count(*) from public.produto_imagem_publicacoes)
union all select 'unchanged: candidate fingerprint (compare with V0)', null,
       (select md5(string_agg(id::text || status || coalesce(revisado_por::text, ''), ',' order by id)) from public.produto_imagem_candidatos)
union all select 'unchanged: publication fingerprint (compare with V0)', null,
       (select md5(string_agg(id::text || status, ',' order by id)) from public.produto_imagem_publicacoes)
union all select 'final: automatic approval disabled, cap 0',
       (select not habilitada and limite_diario = 0 from public.produto_imagem_aprovacao_automatica_config), null
union all select 'final: migration history shows the four new rows in order', null,
       (select string_agg(name, ' < ' order by version) from supabase_migrations.schema_migrations where name like '20261201\_00%');
