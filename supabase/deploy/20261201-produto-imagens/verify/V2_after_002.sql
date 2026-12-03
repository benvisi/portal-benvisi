-- V2 after 20261201_002 (read-only). Every `ok` must be true; compare `info` with V0/V1.
select 'registered in migration history' as check,
       exists (select 1 from supabase_migrations.schema_migrations where name = '20261201_002_add_produto_imagem_correcao_admin') as ok, null::text as info
union all select 'audit event log exists, empty, RLS on, no table privileges for API roles',
       to_regclass('public.produto_imagem_eventos_admin') is not null
       and (select relrowsecurity from pg_class where oid = 'public.produto_imagem_eventos_admin'::regclass)
       and not has_table_privilege('anon', 'public.produto_imagem_eventos_admin', 'select,insert,update,delete')
       and not has_table_privilege('authenticated', 'public.produto_imagem_eventos_admin', 'select,insert,update,delete')
       and not has_table_privilege('service_role', 'public.produto_imagem_eventos_admin', 'select,insert,update,delete')
       and (select count(*) = 0 from public.produto_imagem_eventos_admin), null
union all select 'audit log is append-only (update/delete and truncate triggers)',
       (select count(*) = 2 from pg_trigger where tgrelid = 'public.produto_imagem_eventos_admin'::regclass and not tgisinternal), null
union all select 'nobody holds the correction capability yet',
       (select count(*) = 0 from public.funcionarios where pode_corrigir_imagens_produto), null
union all select 'every existing candidate is a plain acquisition needing no extra approval',
       not exists (select 1 from public.produto_imagem_candidatos
                    where origem <> 'aquisicao' or exige_aprovacao_humana or aprovacao_excecao
                       or evento_origem_id is not null or candidato_anterior_id is not null), null
union all select 'origin trigger present',
       exists (select 1 from pg_trigger where tgname = 'produto_imagem_candidato_origem' and not tgisinternal), null
union all select 'review queue keeps the original 15 columns first (old frontend unaffected)',
       pg_get_function_result('public.get_candidatos_imagem_pendentes(text)'::regprocedure)
         like 'TABLE(id uuid, produto text, cor_codigo text, lacoste_product_name text, lacoste_color_label text, resolved_url text, galeria jsonb, primary_candidate_url text, primary_candidate_reason text, secondary_candidate_url text, secondary_candidate_reason text, confianca text, avaliacoes_ia jsonb, limitacoes text[], criado_em timestamp with time zone, %', null
union all select 'session RPCs callable by anon (the app role), not by authenticated',
       (select count(*) = 8 and bool_and(has_function_privilege('anon', p.oid, 'execute') and not has_function_privilege('authenticated', p.oid, 'execute'))
          from pg_proc p where p.pronamespace = 'public'::regnamespace
           and p.proname in ('get_candidatos_imagem_pendentes','get_aprovacoes_imagem_auditoria','get_historico_imagem_cor',
                             'get_produto_imagens_permissao_correcao','corrigir_selecao_imagem','solicitar_reaquisicao_imagem',
                             'aprovar_candidato_imagem_excecao','revogar_publicacao_imagem')), null
union all select 'helpers are not callable by anon/authenticated',
       (select count(*) = 8 and bool_and(not has_function_privilege('anon', p.oid, 'execute') and not has_function_privilege('authenticated', p.oid, 'execute'))
          from pg_proc p where p.pronamespace = 'public'::regnamespace
           and p.proname in ('produto_imagens_exigir_corretor','produto_imagem_motivo','produto_imagem_tem_pessoa','produto_imagem_tem_elegivel',
                             'produto_imagem_reaquisicao_pendente','produto_imagem_candidato_mais_recente','produto_imagem_candidato_origem',
                             'produto_imagem_eventos_somente_insercao')), null
union all select 'worker list function still service_role only',
       (select bool_and(has_function_privilege('service_role', p.oid, 'execute') and not has_function_privilege('anon', p.oid, 'execute'))
          from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'listar_cores_estoque_sem_imagem'), null
union all select 'unchanged: candidates / approved / publications (compare with V0)', null,
       (select count(*) from public.produto_imagem_candidatos) || ' / ' ||
       (select count(*) from public.produto_imagem_candidatos where status = 'aprovado') || ' / ' ||
       (select count(*) from public.produto_imagem_publicacoes)
union all select 'unchanged: publication fingerprint (compare with V0)', null,
       (select md5(string_agg(id::text || status, ',' order by id)) from public.produto_imagem_publicacoes)
union all select 'automatic approval still disabled, cap 0',
       (select not habilitada and limite_diario = 0 from public.produto_imagem_aprovacao_automatica_config), null;
