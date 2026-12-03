-- Rollback for 20261201_101_add_rene_checklist.sql (René API, Slice 4).
-- Non-destructive alternative: update public.api_endpoints set ativo = false where escopo = 'checklist';
-- Full rollback drops the endpoint and helper and DELETES the scope, its credential grants and
-- its audit/failure rows. Read-only slice: no business data is touched.
begin;

drop function if exists public.rene_checklist_conformidade(date, date);
drop function if exists public.api_checklist_classificacao(date, date);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'checklist');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'checklist');
delete from public.api_credencial_escopos where escopo = 'checklist';
delete from public.api_endpoints where escopo = 'checklist';
delete from public.api_escopos where codigo = 'checklist';

notify pgrst, 'reload schema';

commit;
