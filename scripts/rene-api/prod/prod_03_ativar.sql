-- René API, Production rollout step P4: ACTIVATION (the only statement that lets
-- credentials authenticate in Production). Paste into the PRODUCTION SQL editor.
--
-- It is deliberately inert as committed: both confirmations below are 'NAO' and
-- the script aborts. Change them to the exact words only when the gate is true:
--   v_privacidade: the privacy and data-handling approval is recorded
--                  (docs/api/rene-privacidade-checklist.md, section 6)
--   v_backup:      a Production backup / restore point was taken today
-- Rollback of activation: update public.api_config set ambiente = 'nao_configurado' where id = 1;
do $$
declare
  v_privacidade constant text := 'NAO';  -- set to: APROVADA
  v_backup constant text := 'NAO';       -- set to: FEITO
  v_n int;
begin
  if v_privacidade <> 'APROVADA' or v_backup <> 'FEITO' then
    raise exception 'ABORTADO: confirmations not given (privacy approval and backup). Nothing was changed.';
  end if;
  if to_regclass('public.api_config') is null then
    raise exception 'ABORTADO: migrations not applied';
  end if;
  -- QA is already 'qa', so running this by mistake on QA aborts here.
  if (select ambiente from public.api_config where id = 1) <> 'nao_configurado' then
    raise exception 'ABORTADO: ambiente is not nao_configurado (already activated, or this is not the inactive Production database)';
  end if;
  select count(*) into v_n from pg_proc where proname like 'rene\_%' and pronamespace = 'public'::regnamespace;
  -- 19 = the ten-migration release; 21 = plus 20261207_101 (inventory reconciliation).
  if v_n not in (19, 21) then raise exception 'ABORTADO: expected 19 or 21 rene_* endpoints, found %', v_n; end if;
  select count(*) into v_n from public.api_endpoints where ativo;
  if v_n not in (19, 21) then raise exception 'ABORTADO: expected 19 or 21 active catalogued endpoints, found %', v_n; end if;
  select count(*) into v_n from public.api_escopos;
  if v_n <> 11 then raise exception 'ABORTADO: expected 11 scopes, found %', v_n; end if;
  if position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef('public.api_provisionar_credencial(text,text,text[],text,int,text)'::regprocedure)) = 0 then
    raise exception 'ABORTADO: migration 20261202_101 (Production provisioning) is not applied';
  end if;
  select count(*) into v_n from public.funcionarios where cargo = 'Assistente' and apelido = 'René' and is_active;
  if v_n <> 1 then raise exception 'ABORTADO: René identity must exist exactly once and be active'; end if;
  if exists (select 1 from public.api_credenciais) then
    raise exception 'ABORTADO: credentials already exist before activation';
  end if;
  if exists (select 1 from public.api_auditoria) then
    raise exception 'ABORTADO: audit rows exist before activation';
  end if;
  if not exists (select 1 from public.vendas_diarias_loja where codigo_filial = (select codigo_filial from public.api_config where id = 1)) then
    raise exception 'ABORTADO: no sales rows for the configured branch (run prod_02_configurar.sql)';
  end if;

  update public.api_config set ambiente = 'prod' where id = 1 and ambiente = 'nao_configurado';
  if not found then raise exception 'ABORTADO: activation did not apply'; end if;
end;
$$;

select ambiente, codigo_filial, (select count(*) from public.api_credenciais) as credenciais from public.api_config;
