-- Rollback for 20261201_301_add_rene_embalagens_treinamentos.sql (René API, Slice 6).
-- Non-destructive alternative: update public.api_endpoints set ativo = false where escopo in ('embalagens', 'treinamentos');
-- Full rollback drops both endpoints and DELETES the scopes, their credential grants and
-- their audit/failure rows. Read-only slice: no business data is touched.
begin;

drop function if exists public.rene_embalagens(date, date);
drop function if exists public.rene_treinamentos();

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('embalagens', 'treinamentos'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('embalagens', 'treinamentos'));
delete from public.api_credencial_escopos where escopo in ('embalagens', 'treinamentos');
delete from public.api_endpoints where escopo in ('embalagens', 'treinamentos');
delete from public.api_escopos where codigo in ('embalagens', 'treinamentos');

notify pgrst, 'reload schema';

commit;
