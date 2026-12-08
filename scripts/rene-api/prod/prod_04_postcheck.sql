-- GENERATED from prod_04_postcheck.tpl and ledger_versions.json by build_prod_checks.py. Do not edit by hand.
-- René API, Production: read-only POST-CHECK / audit review. Writes nothing.
-- Paste into the PRODUCTION SQL editor after activation (P7), after rotation (P8),
-- after the acceptance run (P9) and for the day-1 and day-7 reviews (P10).
-- A. State and health (every row should say PASS; INFO rows are for reading).
select * from (
  select 1 n, 'environment is prod' v, case when (select ambiente from public.api_config) = 'prod' then 'PASS' else 'FAIL' end r, (select ambiente from public.api_config) d
  union all select 2, '21 rene_* endpoints catalogued (19 + estoque_total, estoque_excecoes from 20261207_101), 11 scopes',
    case when (select count(*) from pg_proc where proname like 'rene\_%' and pronamespace = 'public'::regnamespace) = 21
          and (select count(*) from public.api_endpoints) = 21
          and (select count(*) from public.api_escopos) = 11 then 'PASS' else 'FAIL' end, ''
  union all select 21, 'INFO: endpoints deliberately disabled (phased rollout)', 'INFO',
    coalesce((select string_agg(codigo, ', ' order by codigo) from public.api_endpoints where not ativo), 'none')
  union all select 22, 'migration ledger holds all ten René registrations (fixed version AND name) and at least 10 more rows than the baseline (later releases add rows)',
    case when (select count(*) from supabase_migrations.schema_migrations l join (values ('20261204000001', '20261127_101_add_api_maquina_foundation'), ('20261204000002', '20261130_201_exclude_assistente_from_escala_periodo'), ('20261204000003', '20261130_301_add_rene_catalogo'), ('20261204000004', '20261130_401_add_rene_termos_busca'), ('20261204000005', '20261130_501_add_rene_vendas_desempenho'), ('20261204000006', '20261201_101_add_rene_checklist'), ('20261204000007', '20261201_201_add_rene_operacoes'), ('20261204000008', '20261201_301_add_rene_embalagens_treinamentos'), ('20261204000009', '20261202_101_enable_rene_prod_provisioning'), ('20261204000010', '20261203_101_reconcile_machine_identity_guard_coverage')) m(v, n) on l.version = m.v and l.name = m.n) = 10
          and (select count(*) from supabase_migrations.schema_migrations) >= 108 then 'PASS' else 'FAIL' end,
    (select count(*)::text from supabase_migrations.schema_migrations) || ' rows'
  union all select 25, 'inventory reconciliation release 20261207_101: registered in the ledger, capture tables RLS-protected with no API-role privileges, capture functions service_role only',
    case when exists (select 1 from supabase_migrations.schema_migrations where name = '20261207_101_add_rene_estoque_reconciliacao')
          and (select count(*) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relname in ('estoque_linx_captura', 'estoque_linx_excecoes', 'estoque_linx_captura_tentativas')
                and c.relrowsecurity and not has_table_privilege('anon', c.oid, 'select,insert,update,delete')
                and not has_table_privilege('authenticated', c.oid, 'select,insert,update,delete')
                and not has_table_privilege('service_role', c.oid, 'select,insert,update,delete')) = 3
          and has_function_privilege('service_role', 'public.estoque_reconciliacao_publicar(timestamptz,timestamptz,text,text,jsonb,jsonb)', 'execute')
          and not has_function_privilege('anon', 'public.estoque_reconciliacao_publicar(timestamptz,timestamptz,text,text,jsonb,jsonb)', 'execute')
          and not has_function_privilege('authenticated', 'public.estoque_reconciliacao_publicar(timestamptz,timestamptz,text,text,jsonb,jsonb)', 'execute') then 'PASS' else 'FAIL' end, ''
  union all select 26, 'INFO: current inventory reconciliation capture (source time, age in minutes, signed total) and failed attempts since',
    'INFO',
    coalesce((select to_char(c.fonte_lida_em at time zone 'America/Manaus', 'YYYY-MM-DD HH24:MI') || ' Manaus, '
                     || floor(extract(epoch from now() - c.fonte_lida_em) / 60)::text || ' min old, total ' || c.unidades_total::text
                     || ', failed attempts since: ' || (select count(*) from public.estoque_linx_captura_tentativas t where t.status = 'erro' and t.registrado_em > c.publicado_em)::text
              from public.estoque_linx_captura c where c.id = 1), 'no capture published yet')
  union all select 23, 'Assistente permission guard installed and no Assistente holds a pode_* flag',
    case when exists (select 1 from pg_trigger where tgname = 'trg_assistente_sem_permissoes' and tgrelid = 'public.funcionarios'::regclass and not tgisinternal)
          and not exists (select 1 from public.funcionarios f, jsonb_each(to_jsonb(f)) e
                          where f.cargo = 'Assistente' and e.key like 'pode\_%' and e.value <> 'false'::jsonb) then 'PASS' else 'FAIL' end, ''
  union all select 24, 'every funcionarios foreign-key column is covered by the machine-identity guard (includes tables added by earlier releases, e.g. produto_imagem_eventos_admin)',
    case when not exists (
      select 1 from pg_constraint c
      join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
      where c.contype = 'f' and c.confrelid = 'public.funcionarios'::regclass
        and c.conrelid <> 'public.funcionarios'::regclass
        and not (c.conrelid = 'public.estoque_termos_busca'::regclass and a.attname = 'sugerido_por')
        and c.conrelid <> 'public.api_credenciais'::regclass
        and not exists (select 1 from pg_trigger t
                        where t.tgrelid = c.conrelid and t.tgname = 'trg_bloquear_identidade_maquina'
                          and a.attname::text = any(string_to_array(rtrim(encode(t.tgargs, 'escape'), '\000'), '\000')))
    ) then 'PASS' else 'FAIL' end, ''
  union all select 3, 'René active, exactly one Assistente',
    case when (select count(*) from public.funcionarios where cargo = 'Assistente' and apelido = 'René' and is_active) = 1
          and (select count(*) from public.funcionarios where cargo = 'Assistente') = 1 then 'PASS' else 'FAIL' end, ''
  union all select 4, 'no non-prod credentials',
    case when not exists (select 1 from public.api_credenciais where ambiente <> 'prod') then 'PASS' else 'FAIL' end, ''
  union all select 5, 'at most one ACTIVE credential (rotation overlap aside)',
    case when (select count(*) from public.api_credenciais where revogado_em is null and expira_em > now()) <= 1 then 'PASS' else 'FAIL' end,
    (select count(*)::text from public.api_credenciais where revogado_em is null and expira_em > now())
  union all select 6, 'no active credential expires beyond 90 days',
    case when not exists (select 1 from public.api_credenciais where revogado_em is null and expira_em > now() + interval '90 days 1 minute') then 'PASS' else 'FAIL' end, ''
  union all select 7, 'no audit row for an unknown endpoint',
    case when not exists (select 1 from public.api_auditoria a where not exists (select 1 from public.api_endpoints e where e.codigo = a.endpoint)) then 'PASS' else 'FAIL' end, ''
  union all select 8, 'INFO: failed authentications, last 24 h', 'INFO',
    (select coalesce(sum(contagem), 0)::text from public.api_falhas_autenticacao where janela_inicio > now() - interval '24 hours')
) q order by n;

-- B. Credentials (no secrets are stored): scopes, expiry, last use.
select c.identificador, c.rotulo, c.criado_em, c.expira_em, c.revogado_em, c.ultimo_uso_em,
       (select array_agg(escopo order by escopo) from public.api_credencial_escopos s where s.id_credencial = c.id) as escopos
from public.api_credenciais c order by c.criado_em desc;

-- C. Calls by endpoint and result (last 7 days). Unexpected endpoints or results show here.
select a.endpoint, a.resultado, count(*) as chamadas, max(a.ocorrido_em) as ultima
from public.api_auditoria a
where a.ocorrido_em > now() - interval '7 days'
group by 1, 2 order by 1, 2;

-- D. Failed authentications by reason (last 7 days).
select f.motivo, f.endpoint, sum(f.contagem) as total
from public.api_falhas_autenticacao f
where f.janela_inicio > now() - interval '7 days'
group by 1, 2 order by 3 desc;
