-- REHEARSAL of supabase/rollback/20261130_401_rene_termos_busca_ROLLBACK.sql (QA ONLY).
-- Same statements as the committed rollback, plus a QA-only guard; NOTIFY and
-- COMMIT replaced by end-state assertions and ROLLBACK. Nothing persists.
-- Valid while Slice 2 is the latest applied slice OR as part of the reverse-
-- order chain in rene_api_qa_package.md. Expected: "Success. No rows returned".
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception 'REHEARSAL_QA_ONLY';
  end if;
end $$;
drop function if exists public.rene_termos_busca_sugerir(text, text);
drop function if exists public.rene_termos_busca_minhas_sugestoes(date, integer);
delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'termos_busca');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'termos_busca');
delete from public.api_credencial_escopos where escopo = 'termos_busca';
delete from public.api_endpoints where escopo = 'termos_busca';
delete from public.api_escopos where codigo = 'termos_busca';
alter table public.api_auditoria drop constraint api_auditoria_resultado_check;
alter table public.api_auditoria add constraint api_auditoria_resultado_check
  check (resultado in ('ok', 'escopo_negado', 'limite_excedido', 'endpoint_indisponivel', 'parametro_invalido', 'limite_negocio_excedido'));
alter table public.api_config drop column limite_sugestoes_dia;
do $$ begin
  assert not exists (select 1 from pg_proc where proname like 'rene_termos_busca%'), 'R1 Slice 2 functions left';
  assert not exists (select 1 from public.api_escopos where codigo = 'termos_busca'), 'R2 scope left';
  assert not exists (select 1 from public.api_endpoints where escopo = 'termos_busca'), 'R3 endpoints left';
  assert not exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'api_config' and column_name = 'limite_sugestoes_dia'), 'R4 column left';
  assert (select pg_get_constraintdef(oid) from pg_constraint where conname = 'api_auditoria_resultado_check') not like '%conflito%', 'R5 constraint not restored';
  assert exists (select 1 from pg_proc where proname = 'rene_catalogo_produto') and exists (select 1 from pg_proc where proname = 'rene_status'), 'R6 earlier slices affected';
end $$;
rollback;
