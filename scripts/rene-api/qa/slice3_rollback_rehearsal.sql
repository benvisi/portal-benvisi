-- REHEARSAL of supabase/rollback/20261130_501_rene_vendas_desempenho_ROLLBACK.sql (QA ONLY).
-- Same statements plus a QA guard; ends with assertions and ROLLBACK.
-- Expected: "Success. No rows returned".
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception 'REHEARSAL_QA_ONLY';
  end if;
end $$;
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
do $$ begin
  assert not exists (select 1 from pg_proc where proname in ('rene_vendas_periodo', 'rene_vendas_comparativo', 'rene_atendimentos_resumo',
                     'rene_desempenho_individual', 'api_resolver_intervalo', 'api_atendimento_conversao', 'api_percentual')), 'R1 Slice 3 functions left';
  assert not exists (select 1 from public.api_escopos where codigo in ('vendas', 'atendimentos', 'desempenho')), 'R2 scopes left';
  assert not exists (select 1 from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho')), 'R3 endpoints left';
  assert not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'api_config' and column_name = 'codigo_filial'), 'R4 column left';
  assert exists (select 1 from pg_proc where proname = 'vendas_metricas_intervalo') and exists (select 1 from pg_proc where proname = 'get_vendas_metricas_periodo'), 'R5 Portal sales functions affected';
  assert exists (select 1 from pg_proc where proname = 'rene_termos_busca_sugerir') and exists (select 1 from pg_proc where proname = 'rene_catalogo_produto'), 'R6 earlier slices affected';
end $$;
rollback;
