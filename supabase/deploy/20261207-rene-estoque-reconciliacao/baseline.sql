-- Existing Portal inventory and credential state, for a before/after comparison of 20261207_101.
-- Run BEFORE apply.sql and again AFTER it (and after the first new capture): every row must be identical,
-- except `estoque_atual` which the normal hourly sync may legitimately change between the two runs;
-- for that row compare only two runs taken with no sync in between. Writes nothing; works before and after the release.
select 'estoque_atual rows / units' as item,
       (select count(*) || ' / ' || coalesce(sum(quantidade_estoque), 0) from public.estoque_atual) as valor
union all select 'estoque_atual fingerprint',
       (select md5(coalesce(string_agg(produto || '|' || cor_codigo || '|' || tamanho_key::text || '|' || quantidade_estoque::text, ',' order by produto, cor_codigo, tamanho_key), '')) from public.estoque_atual)
union all select 'estoque_atual_grupos rows',
       (select count(*)::text from public.estoque_atual_grupos)
union all select 'credentials: active / revoked',
       (select count(*) filter (where revogado_em is null and expira_em > now()) || ' / ' || count(*) filter (where revogado_em is not null) from public.api_credenciais)
union all select 'api_endpoints rows (19 before the release, 21 after)',
       (select count(*)::text from public.api_endpoints)
union all select 'latest successful inventory sync',
       (select coalesce(to_char(max(concluido_em) at time zone 'America/Manaus', 'YYYY-MM-DD HH24:MI'), 'none') from public.estoque_sync_execucoes where status = 'sucesso');
