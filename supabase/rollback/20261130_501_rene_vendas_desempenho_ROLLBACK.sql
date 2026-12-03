-- Rollback for 20261130_501_add_rene_vendas_desempenho.sql (René API, Slice 3).
-- Non-destructive alternative: update public.api_endpoints set ativo = false
--   where escopo in ('vendas', 'atendimentos', 'desempenho');
-- Full rollback drops the four endpoints and three internal helpers and
-- DELETES the scopes, their credential grants and their audit/failure rows.
-- No business data is touched (all Slice 3 endpoints are read-only).
begin;

drop function if exists public.rene_vendas_periodo(text, date, date);
drop function if exists public.rene_vendas_comparativo(text, boolean, integer);
drop function if exists public.rene_atendimentos_resumo(date, date);
drop function if exists public.rene_desempenho_individual(date, date);
drop function if exists public.api_resolver_intervalo(text, date, date, integer);
drop function if exists public.api_atendimento_conversao(date, date);
drop function if exists public.api_percentual(integer, integer);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho'));
delete from public.api_credencial_escopos where escopo in ('vendas', 'atendimentos', 'desempenho');
delete from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho');
delete from public.api_escopos where codigo in ('vendas', 'atendimentos', 'desempenho');

alter table public.api_config drop column codigo_filial;

notify pgrst, 'reload schema';

commit;
