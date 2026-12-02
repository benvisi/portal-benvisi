-- René API end-to-end, Stage B step B0: read-only pre-flight (one execution, QA only).
-- Writes nothing. Every row must say PASS before the dataset is applied.
-- Paste into the QA SQL Editor (project fupdeihsucacsprunljk).
select * from (
  select 1 as n, 'project is QA' as verificacao,
         case when (select ambiente from public.api_config limit 1) = 'qa' then 'PASS' else 'FAIL' end as resultado,
         (select ambiente from public.api_config limit 1) as detalhe
  union all
  select 2, 'today is Monday to Saturday (Manaus)',
         case when extract(isodow from now() at time zone 'America/Manaus') between 1 and 6 then 'PASS' else 'FAIL' end,
         to_char(now() at time zone 'America/Manaus', 'Dy YYYY-MM-DD HH24:MI')
  union all
  select 3, 'no QA inventory sync running',
         case when not exists (select 1 from public.estoque_sync_execucoes where status = 'executando') then 'PASS' else 'FAIL' end,
         'last run (Manaus): ' || coalesce((select max(iniciado_em) at time zone 'America/Manaus' from public.estoque_sync_execucoes)::text, 'none')
  union all
  select 4, 'dataset not applied (no QA Demo employees)',
         case when not exists (select 1 from public.funcionarios where apelido like 'QA Demo%') then 'PASS' else 'FAIL' end, ''
  union all
  select 5, 'René is active',
         case when exists (select 1 from public.funcionarios where cargo = 'Assistente' and apelido = 'René' and is_active) then 'PASS' else 'FAIL' end, ''
  union all
  select 6, 'no René suggestions yet (cleanup window starts clean)',
         case when not exists (select 1 from public.estoque_termos_busca t join public.funcionarios f on f.id = t.sugerido_por where f.cargo = 'Assistente') then 'PASS' else 'FAIL' end, ''
  union all
  select 7, 'exactly one active Administrador for the temporary moderator grant',
         case when (select count(*) from public.funcionarios where cargo = 'Administrador' and is_active) = 1 then 'PASS' else 'FAIL' end,
         (select count(*) from public.funcionarios where cargo = 'Administrador' and is_active)::text || ' active'
  union all
  select 8, 'no search-term moderator exists (so B10 can restore the baseline)',
         case when not exists (select 1 from public.funcionarios where pode_gerenciar_termos_busca) then 'PASS' else 'FAIL' end, ''
  union all
  select 9, 'exactly one active credential: the Stage A one, status only',
         case when (select count(*) from public.api_credenciais where revogado_em is null and expira_em > now()) = 1
               and (select count(*) from public.api_credencial_escopos s join public.api_credenciais c on c.id = s.id_credencial
                    where c.revogado_em is null and c.expira_em > now()) = 1 then 'PASS' else 'FAIL' end,
         coalesce((select string_agg(identificador, ',') from public.api_credenciais where revogado_em is null and expira_em > now()), 'none')
  union all
  select 10, 'Stage A credential has at least 12 hours left',
         case when exists (select 1 from public.api_credenciais where revogado_em is null and expira_em > now() + interval '12 hours') then 'PASS' else 'FAIL' end,
         coalesce((select max(expira_em)::text from public.api_credenciais where revogado_em is null), 'none')
) x order by n;
