-- REHEARSAL of supabase/rollback/20261201_301_rene_embalagens_treinamentos_ROLLBACK.sql (QA ONLY). Ends with ROLLBACK.
-- Expected: "Success. No rows returned".
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then raise exception 'REHEARSAL_QA_ONLY'; end if;
end $$;
drop function if exists public.rene_embalagens(date, date);
drop function if exists public.rene_treinamentos();
delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('embalagens', 'treinamentos'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('embalagens', 'treinamentos'));
delete from public.api_credencial_escopos where escopo in ('embalagens', 'treinamentos');
delete from public.api_endpoints where escopo in ('embalagens', 'treinamentos');
delete from public.api_escopos where codigo in ('embalagens', 'treinamentos');
do $$ begin
  assert not exists (select 1 from pg_proc where proname in ('rene_embalagens', 'rene_treinamentos')), 'R1 Slice 6 functions left';
  assert not exists (select 1 from public.api_escopos where codigo in ('embalagens', 'treinamentos')), 'R2 scopes left';
  assert exists (select 1 from pg_proc where proname = 'rene_operacoes_controles') and exists (select 1 from pg_proc where proname = 'get_contagem_historico'), 'R3 earlier slices / Portal affected';
end $$;
rollback;
