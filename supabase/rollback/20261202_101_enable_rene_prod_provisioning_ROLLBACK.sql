-- Rollback for 20261202_101_enable_rene_prod_provisioning.sql: restores the
-- QA-only provisioning guard of 20261127_101 (byte-identical function body; verified by
-- scripts/rene-api/qa/prod_rehearsals.sql section B). Existing credentials
-- are untouched; a prod credential, if one exists, keeps working until revoked
-- (revoke it first: select public.api_revogar_credencial('<id>', 'rollback');).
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
begin
  select ambiente into v_ambiente from public.api_config where id = 1;
  if v_ambiente is distinct from 'qa' or p_identificador !~ '^rene_qa_[0-9a-f]{8}$' then
    raise exception using errcode = 'P0001', message = 'PROVISIONAMENTO_SOMENTE_QA';
  end if;
  if p_token_hash !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = 'P0001', message = 'HASH_INVALIDO';
  end if;
  if p_validade_dias is null or p_validade_dias not between 1 and 90 then
    raise exception using errcode = 'P0001', message = 'VALIDADE_INVALIDA';
  end if;
  if coalesce(cardinality(p_escopos), 0) = 0 then
    raise exception using errcode = 'P0001', message = 'ESCOPOS_OBRIGATORIOS';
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
    (v_id_funcionario, p_identificador, 'qa', p_token_hash, p_rotulo,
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
