-- REHEARSAL of supabase/rollback/20261201_101_rene_checklist_ROLLBACK.sql (QA ONLY). Ends with ROLLBACK.
-- Expected: "Success. No rows returned".
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then raise exception 'REHEARSAL_QA_ONLY'; end if;
end $$;
drop function if exists public.rene_checklist_conformidade(date, date);
drop function if exists public.api_checklist_classificacao(date, date);
delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'checklist');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'checklist');
delete from public.api_credencial_escopos where escopo = 'checklist';
delete from public.api_endpoints where escopo = 'checklist';
delete from public.api_escopos where codigo = 'checklist';
do $$ begin
  assert not exists (select 1 from pg_proc where proname in ('rene_checklist_conformidade', 'api_checklist_classificacao')), 'R1 Slice 4 functions left';
  assert not exists (select 1 from public.api_escopos where codigo = 'checklist') and not exists (select 1 from public.api_endpoints where escopo = 'checklist'), 'R2 scope/endpoint left';
  assert exists (select 1 from pg_proc where proname = 'api_resolver_intervalo') and exists (select 1 from pg_proc where proname = 'rene_vendas_periodo'), 'R3 earlier slices affected';
  assert exists (select 1 from pg_proc where proname = 'concluir_atendimento') and exists (select 1 from pg_proc where proname = 'get_checklist_pendencias_count'), 'R4 Portal checklist functions affected';
end $$;
rollback;
