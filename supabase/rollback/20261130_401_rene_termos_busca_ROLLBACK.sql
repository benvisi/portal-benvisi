-- Rollback for 20261130_401_add_rene_termos_busca.sql (René API, Slice 2).
--
-- Non-destructive alternative first: disable the endpoints, or set the daily
-- limit to 0 (blocks new suggestions, keeps reads):
--   update public.api_endpoints set ativo = false where escopo = 'termos_busca';
--   update public.api_config set limite_sugestoes_dia = 0 where id = 1;
--
-- This full rollback drops the two endpoints and DELETES the scope, its
-- credential grants and the audit/failure rows recorded for these endpoints.
-- Suggestions René already submitted stay in estoque_termos_busca: they are
-- business data in the moderation workflow, attributed to the Assistente row
-- (and therefore also block the Slice 0 full rollback, by design).
begin;

drop function if exists public.rene_termos_busca_sugerir(text, text);
drop function if exists public.rene_termos_busca_minhas_sugestoes(date, integer);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'termos_busca');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'termos_busca');
delete from public.api_credencial_escopos where escopo = 'termos_busca';
delete from public.api_endpoints where escopo = 'termos_busca';
delete from public.api_escopos where codigo = 'termos_busca';

alter table public.api_auditoria drop constraint api_auditoria_resultado_check;
alter table public.api_auditoria add constraint api_auditoria_resultado_check
  check (resultado in (
    'ok', 'escopo_negado', 'limite_excedido', 'endpoint_indisponivel',
    'parametro_invalido', 'limite_negocio_excedido'
  ));

alter table public.api_config drop column limite_sugestoes_dia;

notify pgrst, 'reload schema';

commit;
