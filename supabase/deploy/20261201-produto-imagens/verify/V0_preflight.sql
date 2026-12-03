-- V0 pre-flight (read-only). Run immediately before migration 001. Every `ok` must be true.
-- `info` rows are the baseline to compare after each migration (they must not change).
with snap(proname, md5) as (values
  ('ativar_publicacao_imagem',            'd3259696450df8b214c1bfb1d17aaba4'),
  ('get_candidatos_imagem_pendentes',     'facde18d5ffed348a1d51711b7a9c5a8'),
  ('listar_cores_estoque_sem_imagem',     '4a9116395e1cdb4ec76a75c94b7f9ec2'),
  ('listar_publicacoes_imagem_pendentes', '9e6e7abe7d9eb819b2120fda79d8f079'),
  ('registrar_pontuacao_candidato',       'bd50ed4af66b478f46d992ecdac7012a'),
  ('revogar_publicacao_imagem',           '233cafc8953edac6ed5e9bc59d27ce56'))
select 'history ends at 20261201000002' as check,
       (select max(version) from supabase_migrations.schema_migrations) = '20261201000002' as ok, null::text as info
union all select 'no 20261201_00x migration registered',
       not exists (select 1 from supabase_migrations.schema_migrations where name like '20261201\_00%'), null
union all select 'none of the new tables exists',
       to_regclass('public.produto_imagem_aprovacao_automatica_config') is null
   and to_regclass('public.produto_imagem_eventos_admin') is null, null
union all select 'six replaced functions are identical to the rollback snapshot',
       (select count(*) = 6 from snap s join pg_proc p on p.proname = s.proname and p.pronamespace = 'public'::regnamespace
         where md5(pg_get_functiondef(p.oid)) = s.md5), null
union all select 'candidatos has none of the new columns',
       not exists (select 1 from information_schema.columns where table_schema = 'public'
                    and table_name = 'produto_imagem_candidatos'
                    and column_name in ('aprovacao_automatica','pontuacao_tentativas','origem','exige_aprovacao_humana')), null
union all select 'baseline: candidates / approved / publications', null,
       (select count(*) from public.produto_imagem_candidatos) || ' / ' ||
       (select count(*) from public.produto_imagem_candidatos where status = 'aprovado') || ' / ' ||
       (select count(*) from public.produto_imagem_publicacoes)
union all select 'baseline: publications by status', null,
       (select string_agg(status || '=' || n, ', ' order by status)
          from (select status, count(*) n from public.produto_imagem_publicacoes group by 1) t)
union all select 'baseline: pending candidates', null,
       (select count(*) from public.produto_imagem_candidatos where status = 'pendente')::text
union all select 'baseline: listar_publicacoes_imagem_pendentes(20) rows', null,
       (select count(*) from public.listar_publicacoes_imagem_pendentes(20))::text
union all select 'baseline: candidate fingerprint (md5 of id,status,revisado_por)', null,
       (select md5(string_agg(id::text || status || coalesce(revisado_por::text, ''), ',' order by id))
          from public.produto_imagem_candidatos)
union all select 'baseline: publication fingerprint (md5 of id,status)', null,
       (select md5(string_agg(id::text || status, ',' order by id)) from public.produto_imagem_publicacoes);
