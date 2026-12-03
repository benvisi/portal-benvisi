-- =============================================================================
-- Portal Benvisi API — Production enablement of credential provisioning (René).
--
-- Replaces api_provisionar_credencial (same signature) so that it can
-- provision credentials for the environment currently set in api_config.
-- This migration does NOT activate anything:
--   * api_config.ambiente is not touched. It stays 'nao_configurado' in
--     Production until scripts/rene-api/prod/prod_03_ativar.sql is run
--     deliberately, so after this migration no credential can be provisioned
--     and none can authenticate.
--
-- Guards (all fail closed, errcode P0001):
--   AMBIENTE_NAO_CONFIGURADO               api_config.ambiente is not qa/prod.
--   IDENTIFICADOR_AMBIENTE_INCOMPATIVEL    identifier is not rene_<env>_<8 hex>
--                                          or <env> differs from api_config.ambiente
--                                          (a rene_qa_ key never lands in prod and
--                                          a rene_prod_ key never lands in QA).
--   HASH_INVALIDO / VALIDADE_INVALIDA / ESCOPOS_OBRIGATORIOS   unchanged.
--   IDENTIDADE_MAQUINA_NAO_ENCONTRADA      unchanged.
--   PRODUCAO_ESTAGIO_INICIAL               prod only: until a prod credential has
--                                          authenticated successfully on `status`,
--                                          new prod credentials may carry only the
--                                          'status' scope and at most 7 days of
--                                          validity. Widening scopes therefore
--                                          requires a proven status-only first step.
-- QA behaviour is unchanged (any scope set, 1-90 days).
-- Preserved: hash-only storage, scope table FKs, expiry, revocation, rate limits
-- and audit (this function writes no audit rows and changes none of them).
-- Depends on 20261127_101. Rollback: supabase/rollback/20261202_101_enable_rene_prod_provisioning_ROLLBACK.sql.
-- =============================================================================
begin;

create or replace function public.api_provisionar_credencial(
  p_identificador text,
  p_token_hash text,
  p_escopos text[],
  p_rotulo text,
  p_validade_dias int default 30,
  p_apelido_identidade text default 'René'
)
returns uuid
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_ambiente text;
  v_id_funcionario uuid;
  v_id uuid;
  v_estagio_provado boolean;
begin
  select ambiente into v_ambiente from public.api_config where id = 1;
  if v_ambiente is null or v_ambiente not in ('qa', 'prod') then
    raise exception using errcode = 'P0001', message = 'AMBIENTE_NAO_CONFIGURADO';
  end if;
  if p_identificador is null
     or p_identificador !~ ('^rene_' || v_ambiente || '_[0-9a-f]{8}$') then
    raise exception using errcode = 'P0001', message = 'IDENTIFICADOR_AMBIENTE_INCOMPATIVEL';
  end if;
  if p_token_hash is null or p_token_hash !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = 'P0001', message = 'HASH_INVALIDO';
  end if;
  if p_validade_dias is null or p_validade_dias not between 1 and 90 then
    raise exception using errcode = 'P0001', message = 'VALIDADE_INVALIDA';
  end if;
  if coalesce(cardinality(p_escopos), 0) = 0 then
    raise exception using errcode = 'P0001', message = 'ESCOPOS_OBRIGATORIOS';
  end if;

  if v_ambiente = 'prod' then
    select exists (
      select 1
      from public.api_auditoria a
      join public.api_credenciais c on c.id = a.id_credencial
      where c.ambiente = 'prod' and a.endpoint = 'status' and a.resultado = 'ok'
    ) into v_estagio_provado;
    if not v_estagio_provado
       and (p_validade_dias > 7
            or exists (select 1 from unnest(p_escopos) e where e is distinct from 'status')) then
      raise exception using errcode = 'P0001', message = 'PRODUCAO_ESTAGIO_INICIAL';
    end if;
  end if;

  select f.id into v_id_funcionario
  from public.funcionarios f
  where f.cargo = 'Assistente' and f.is_active = true and f.apelido = p_apelido_identidade;
  if v_id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'IDENTIDADE_MAQUINA_NAO_ENCONTRADA';
  end if;

  insert into public.api_credenciais
    (id_funcionario, identificador, ambiente, token_hash, rotulo, expira_em)
  values
    (v_id_funcionario, p_identificador, v_ambiente, p_token_hash, p_rotulo,
     now() + make_interval(days => p_validade_dias))
  returning id into v_id;

  -- Unknown scopes fail on the foreign key.
  insert into public.api_credencial_escopos (id_credencial, escopo)
  select v_id, e from unnest(p_escopos) as e
  on conflict do nothing;

  return v_id;
end;
$$;

revoke all on function public.api_provisionar_credencial(text, text, text[], text, int, text) from public, anon, authenticated, service_role;

notify pgrst, 'reload schema';

commit;
