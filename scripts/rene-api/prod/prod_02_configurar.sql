-- René API, Production rollout step P3: configuration. Run AFTER the migrations.
-- This does NOT activate anything: api_config.ambiente stays 'nao_configurado',
-- so no credential can be provisioned or authenticate yet (activation is the
-- separate, guarded prod_03_ativar.sql). Safe to re-run until activation.
--
-- Review the two values below. They are the only settings to decide.
do $$
declare
  v_codigo_filial constant text := '060420';  -- store branch used by every sales endpoint
  v_limite_sugestoes constant int := 20;      -- suggestions per Manaus day (0 disables)
begin
  if to_regclass('public.api_config') is null then
    raise exception 'ABORTADO: migrations not applied (no api_config)';
  end if;
  if (select ambiente from public.api_config where id = 1) <> 'nao_configurado' then
    raise exception 'ABORTADO: api_config.ambiente is not nao_configurado; this script only configures an inactive environment';
  end if;
  if not exists (select 1 from public.funcionarios where cargo = 'Assistente' and apelido = 'René' and is_active) then
    raise exception 'ABORTADO: René identity missing or inactive';
  end if;
  if not exists (select 1 from public.vendas_diarias_loja where codigo_filial = v_codigo_filial) then
    raise exception 'ABORTADO: no sales rows for branch %', v_codigo_filial;
  end if;

  update public.api_config
  set codigo_filial = v_codigo_filial, limite_sugestoes_dia = v_limite_sugestoes
  where id = 1;
end;
$$;

select ambiente, codigo_filial, limite_sugestoes_dia, retencao_auditoria_dias, retencao_falhas_dias,
       (select count(*) from public.api_credenciais) as credenciais
from public.api_config;
