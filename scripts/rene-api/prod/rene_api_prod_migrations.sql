-- René API: Production migration runner (generated; do not edit by hand).
-- Paste into the PRODUCTION SQL editor only after prod_01_preflight.sql is all PASS.
-- Nothing is activated: api_config.ambiente stays 'nao_configurado'.
-- Manifest (sources are checked by build_prod_migrations.py --check):
--   20261127_101  ledger 20261204000001  sha256 2205c19fcaa822fd  20261127_101_add_api_maquina_foundation.sql
--   20261130_201  ledger 20261204000002  sha256 162f0ec6ba58cf58  20261130_201_exclude_assistente_from_escala_periodo.sql
--   20261130_301  ledger 20261204000003  sha256 4dd702e72cd966a4  20261130_301_add_rene_catalogo.sql
--   20261130_401  ledger 20261204000004  sha256 a9362a2a1fa633ec  20261130_401_add_rene_termos_busca.sql
--   20261130_501  ledger 20261204000005  sha256 3d0ece22fce3a051  20261130_501_add_rene_vendas_desempenho.sql
--   20261201_101  ledger 20261204000006  sha256 acd6d8eb9ab62e99  20261201_101_add_rene_checklist.sql
--   20261201_201  ledger 20261204000007  sha256 8eb5f479420242d8  20261201_201_add_rene_operacoes.sql
--   20261201_301  ledger 20261204000008  sha256 fcdfbebee5ebfc4d  20261201_301_add_rene_embalagens_treinamentos.sql
--   20261202_101  ledger 20261204000009  sha256 fb21a745dcb1cd59  20261202_101_enable_rene_prod_provisioning.sql
--   20261203_101  ledger 20261204000010  sha256 33c0c94a27d295ba  20261203_101_reconcile_machine_identity_guard_coverage.sql

do $$
declare
  v_n bigint;
  v_max text;
  v_dig text;
begin
  if to_regclass('public.api_config') is not null then
    raise exception 'ABORTADO: the René API is already installed (api_config exists). Do not re-run the migrations; use prod_04_postcheck.sql to inspect.';
  end if;
  if to_regclass('supabase_migrations.schema_migrations') is null then
    raise exception 'ABORTADO: migration ledger not found (supabase_migrations.schema_migrations)';
  end if;
  select count(*), max(version collate "C"), md5(string_agg(version || '|' || coalesce(name, ''), ';' order by version collate "C"))
    into v_n, v_max, v_dig
  from supabase_migrations.schema_migrations;
  if v_n is distinct from 98 or v_max is distinct from '20261203000005' or v_dig is distinct from '72f3d9b322a6ac2ad072e4e11625fcaf' then
    raise exception 'ABORTADO: the migration ledger is not the pinned baseline (rows %, latest %, digest %). Another release may have been registered. Do not paste this runner: review the new rows, then re-baseline ledger_versions.json and rebuild (runbook, "If the baseline changed").', v_n, v_max, v_dig;
  end if;
  if exists (select 1 from supabase_migrations.schema_migrations l join (values ('20261204000001', '20261127_101_add_api_maquina_foundation'), ('20261204000002', '20261130_201_exclude_assistente_from_escala_periodo'), ('20261204000003', '20261130_301_add_rene_catalogo'), ('20261204000004', '20261130_401_add_rene_termos_busca'), ('20261204000005', '20261130_501_add_rene_vendas_desempenho'), ('20261204000006', '20261201_101_add_rene_checklist'), ('20261204000007', '20261201_201_add_rene_operacoes'), ('20261204000008', '20261201_301_add_rene_embalagens_treinamentos'), ('20261204000009', '20261202_101_enable_rene_prod_provisioning'), ('20261204000010', '20261203_101_reconcile_machine_identity_guard_coverage')) m(v, n) on l.version = m.v or l.name = m.n) then
    raise exception 'ABORTADO: a René migration version or name is already in the ledger';
  end if;
  if not exists (select 1 from pg_constraint where conname = 'funcionarios_cargo_check' and pg_get_constraintdef(oid) like '%Observador%') then
    raise exception 'ABORTADO: Card #48 (20261127_001) is not applied';
  end if;
end;
$$;

-- ===== BEGIN 20261127_101_add_api_maquina_foundation.sql =====
begin;

-- =============================================================================
-- Portal Benvisi API — Slice 0: machine-identity foundation (René).
--
-- Adds a dedicated, non-human API identity (cargo = 'Assistente') plus the
-- credential, scope, rate-limit and audit infrastructure that every future
-- `rene_*` endpoint will sit behind. The only endpoint added here is
-- `rene_status` (authentication / connectivity check). No business data is
-- exposed and no business write is enabled by this migration.
--
-- Depends on 20261127_001_add_observador_role.sql (Card #48): it widens the
-- same cargo check constraint and redefines list_active_employees, which
-- that migration last defined.
--
-- Security model (see docs/api/rene-api.md for the full contract):
--
--   * Transport: the credential travels ONLY in the `X-Rene-Api-Key` HTTP
--     header, read from PostgREST's `request.headers` GUC. Endpoints take no
--     credential parameter, so it can never be sent in a URL query string
--     (Supabase edge logs record full URLs) or in the `Authorization` header
--     (Supabase edge logs record its first 10 characters). Verified
--     empirically on QA before this migration was written.
--   * Storage: only the SHA-256 hex digest of the credential is stored,
--     reusing hash_session_token(). Plaintext is generated client-side by
--     scripts/rene-api/gerar_credencial.py and never reaches the database.
--   * Identity: the Assistente row can never obtain an employee session
--     (trigger on sessoes_funcionario), never matches verify_pin (non-numeric
--     token_pin enforced by constraint), is excluded from the login
--     selector, and is blocked by trigger from every operational table that
--     references funcionarios — with one deliberate exception,
--     estoque_termos_busca.sugerido_por, reserved for the future Slice 7
--     search-term suggestion endpoint.
--   * Errors are returned as `{ok:false, erro}` envelopes rather than raised,
--     so audit and counter rows commit even for denied requests.
--   * Growth bounds: authentication failures are aggregated counters
--     (one row per minute × motivo × credential × endpoint), rate-limit
--     denials are audited at most once per credential per minute, and
--     retention is enforced opportunistically (pg_cron is not installed).
--   * Privileges: every new table has RLS enabled, no policies and no grants
--     to anon/authenticated/service_role. Every new function has EXECUTE
--     revoked from public/anon/authenticated/service_role; only rene_status
--     is granted back, to anon. Internal helpers are SECURITY INVOKER so they
--     are inert if ever called outside a trusted definer context.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Cargo 'Assistente' and the shape a machine identity must have.
-- -----------------------------------------------------------------------------
alter table public.funcionarios
  drop constraint funcionarios_cargo_check;

alter table public.funcionarios
  add constraint funcionarios_cargo_check
  check (cargo in ('Vendedor', 'Caixa', 'Gerente', 'Administrador', 'Observador', 'Assistente'));

-- A machine identity carries no operational, personal or permission
-- attributes, and its token_pin can never be a valid 4-digit PIN.
alter table public.funcionarios
  add constraint funcionarios_assistente_sem_atributos_humanos
  check (
    cargo <> 'Assistente'
    or (
      token_pin !~ '^[0-9]{4}$'
      and escala_nome_planilha is null
      and codigo_vendedor_linx is null
      and escala_grupo_gestao = false
      and pode_gerenciar_termos_busca = false
      and pode_gerenciar_imagens_produto = false
      and email is null
      and data_admissao is null
      and aniversario_dia is null
      and aniversario_mes is null
    )
  );

-- A human row can never become a machine identity and vice versa.
create or replace function public.api_cargo_assistente_imutavel()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if (old.cargo = 'Assistente') is distinct from (new.cargo = 'Assistente') then
    raise exception using errcode = 'P0001', message = 'CARGO_ASSISTENTE_IMUTAVEL';
  end if;
  return new;
end;
$$;

revoke all on function public.api_cargo_assistente_imutavel() from public, anon, authenticated, service_role;

create trigger trg_cargo_assistente_imutavel
  before update of cargo on public.funcionarios
  for each row execute function public.api_cargo_assistente_imutavel();

-- A machine identity can never hold a permission flag, now or later. The check
-- constraint above names today's columns; this trigger inspects the row itself and
-- refuses ANY boolean-like column named pode_* that is not false. So a permission
-- column added by another migration, before or after this one is installed (e.g.
-- pode_corrigir_imagens_produto from 20261201_002), is covered without editing this
-- migration, and it works whether or not that column exists when this runs.
create or replace function public.api_assistente_sem_permissoes()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_flag text;
begin
  if new.cargo = 'Assistente' then
    select e.key into v_flag
    from jsonb_each(to_jsonb(new)) e
    where e.key like 'pode\_%' and e.value <> 'false'::jsonb
    order by e.key
    limit 1;
    if v_flag is not null then
      raise exception using errcode = '23514', message = format('ASSISTENTE_SEM_PERMISSAO: %s', v_flag);
    end if;
  end if;
  return new;
end;
$$;

revoke all on function public.api_assistente_sem_permissoes() from public, anon, authenticated, service_role;

create trigger trg_assistente_sem_permissoes
  before insert or update on public.funcionarios
  for each row execute function public.api_assistente_sem_permissoes();

-- -----------------------------------------------------------------------------
-- 2. Operational exclusion.
--
-- One generic trigger function, attached below to every table holding a
-- foreign key to funcionarios (columns passed as trigger arguments). It
-- rejects any row that would reference an Assistente identity. This covers
-- sessions (sessoes_funcionario — so no employee session can ever be issued,
-- even if verify_pin were somehow satisfied), Lista da Vez, atendimentos,
-- checklists, Escala, Limpeza, Organização Semanal, contagens, treinamentos,
-- vendas and moderation/audit actor columns. SECURITY DEFINER because some
-- of those tables are written directly by service_role (sync jobs), which has
-- no SELECT on funcionarios.
-- -----------------------------------------------------------------------------
create or replace function public.api_bloquear_identidade_maquina()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_novo jsonb := to_jsonb(new);
  v_ids uuid[];
begin
  select array_agg((v_novo ->> c)::uuid)
  into v_ids
  from unnest(tg_argv) as c
  where v_novo ->> c is not null;

  if v_ids is not null and exists (
    select 1 from public.funcionarios f
    where f.id = any(v_ids) and f.cargo = 'Assistente'
  ) then
    raise exception using errcode = 'P0001', message = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL';
  end if;

  return new;
end;
$$;

revoke all on function public.api_bloquear_identidade_maquina() from public, anon, authenticated, service_role;

-- Discovered from the catalog (not hard-coded) so legacy tables that exist in
-- one environment but not another are handled uniformly. Runs before the
-- api_* tables are created, so api_credenciais.id_funcionario (which must
-- reference the Assistente) is never covered. supabase/tests/api_maquina_
-- foundation.sql re-checks coverage; re-run it whenever a new table gains a
-- foreign key to funcionarios.
do $$
declare
  r record;
begin
  for r in
    select
      c.conrelid::regclass as tabela,
      array_agg(distinct a.attname::text) as colunas
    from pg_constraint c
    join pg_attribute a
      on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
    where c.contype = 'f'
      and c.confrelid = 'public.funcionarios'::regclass
      and c.conrelid <> 'public.funcionarios'::regclass
      and not (c.conrelid = 'public.estoque_termos_busca'::regclass and a.attname = 'sugerido_por')
    group by c.conrelid
  loop
    execute format(
      'create trigger trg_bloquear_identidade_maquina before insert or update of %s on %s '
      'for each row execute function public.api_bloquear_identidade_maquina(%s)',
      (select string_agg(quote_ident(x), ', ' order by x) from unnest(r.colunas) x),
      r.tabela,
      (select string_agg(quote_literal(x), ', ' order by x) from unnest(r.colunas) x)
    );
  end loop;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Human login selector excludes Assistente (Observador exclusion kept).
--    Same signature and grants; only the WHERE clause changes.
-- -----------------------------------------------------------------------------
create or replace function public.list_active_employees()
returns table(funcionario_id uuid, nome text)
language sql
stable
security definer
set search_path to 'public'
as $$
    select
        f.id as funcionario_id,
        f.nome::text as nome
    from public.funcionarios f
    where f.is_active = true
      and f.cargo not in ('Observador', 'Assistente')
    order by f.nome;
$$;

-- -----------------------------------------------------------------------------
-- 4. The René identity. token_pin is 64 random hex chars behind a non-numeric
--    prefix: never a valid PIN, never known to anyone, never logged.
-- -----------------------------------------------------------------------------
insert into public.funcionarios (nome, apelido, token_pin, cargo, is_active)
select
  'René',
  'René',
  'sem-pin:' || encode(extensions.gen_random_bytes(32), 'hex'),
  'Assistente',
  true
where not exists (
  select 1 from public.funcionarios where cargo = 'Assistente' and apelido = 'René'
);

-- -----------------------------------------------------------------------------
-- 5. API tables. RLS on, no policies, no Data API grants: reachable only
--    through the SECURITY DEFINER entry points below.
-- -----------------------------------------------------------------------------

-- Environment guard. Stays 'nao_configurado' after migration; set manually
-- per environment (scripts/rene-api/qa_configurar_ambiente.sql). A
-- credential only authenticates when its ambiente matches this value, so
-- nothing authenticates in production until it is deliberately configured.
create table public.api_config (
  id int primary key default 1 check (id = 1),
  ambiente text not null default 'nao_configurado'
    check (ambiente in ('nao_configurado', 'qa', 'prod')),
  retencao_auditoria_dias int not null default 180
    check (retencao_auditoria_dias between 7 and 730),
  retencao_falhas_dias int not null default 30
    check (retencao_falhas_dias between 1 and 365),
  ultima_limpeza_em timestamptz
);

insert into public.api_config (id) values (1);

create table public.api_escopos (
  codigo text primary key check (codigo ~ '^[a-z][a-z0-9_.]{1,48}$'),
  descricao text not null
);

-- Endpoint catalog: each endpoint requires exactly one scope, and declares
-- which request parameters may ever be written to the audit log.
create table public.api_endpoints (
  codigo text primary key check (codigo ~ '^[a-z][a-z0-9_]{1,48}$'),
  escopo text not null references public.api_escopos(codigo),
  ativo boolean not null default true,
  parametros_auditaveis text[] not null default '{}'
);

create table public.api_credenciais (
  id uuid primary key default gen_random_uuid(),
  id_funcionario uuid not null references public.funcionarios(id),
  identificador text not null unique
    check (identificador ~ '^rene_(qa|prod)_[0-9a-f]{8}$'),
  ambiente text not null check (ambiente in ('qa', 'prod')),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  rotulo text not null check (length(rotulo) between 1 and 80),
  limite_por_minuto int not null default 60 check (limite_por_minuto between 1 and 600),
  limite_por_dia int not null default 3000 check (limite_por_dia between 1 and 100000),
  criado_em timestamptz not null default now(),
  expira_em timestamptz not null,
  revogado_em timestamptz,
  revogado_motivo text check (revogado_motivo is null or length(revogado_motivo) <= 200),
  ultimo_uso_em timestamptz,
  check (expira_em > criado_em),
  check (identificador like 'rene_' || ambiente || '_%'),
  check ((revogado_em is null) = (revogado_motivo is null))
);

create table public.api_credencial_escopos (
  id_credencial uuid not null references public.api_credenciais(id) on delete cascade,
  escopo text not null references public.api_escopos(codigo),
  primary key (id_credencial, escopo)
);

-- Rate-limit counters. 'minuto' windows are UTC minutes; 'dia' windows are
-- Manaus calendar days. `solicitacoes` counts admitted requests only;
-- `negadas` counts rate-limit denials (minute rows only).
create table public.api_uso_janelas (
  id_credencial uuid not null references public.api_credenciais(id) on delete cascade,
  tipo text not null check (tipo in ('minuto', 'dia')),
  janela_inicio timestamptz not null,
  solicitacoes int not null default 0 check (solicitacoes >= 0),
  negadas int not null default 0 check (negadas >= 0),
  primary key (id_credencial, tipo, janela_inicio)
);

create index api_uso_janelas_janela_inicio_idx on public.api_uso_janelas (janela_inicio);

-- Per-request audit for authenticated requests. Metadata only: never the
-- credential, never request/response bodies, only allowlisted scalar params.
create table public.api_auditoria (
  id bigint generated always as identity primary key,
  ocorrido_em timestamptz not null default now(),
  id_credencial uuid not null references public.api_credenciais(id),
  endpoint text not null references public.api_endpoints(codigo),
  resultado text not null check (resultado in (
    'ok', 'escopo_negado', 'limite_excedido', 'endpoint_indisponivel',
    'parametro_invalido', 'limite_negocio_excedido'
  )),
  linhas int check (linhas is null or linhas >= 0),
  parametros jsonb not null default '{}'::jsonb
    check (jsonb_typeof(parametros) = 'object' and octet_length(parametros::text) <= 1024)
);

create index api_auditoria_ocorrido_em_idx on public.api_auditoria (ocorrido_em);
create index api_auditoria_credencial_idx on public.api_auditoria (id_credencial, ocorrido_em);

-- Aggregated authentication failures: a counter, not a row per request, so
-- requests with unknown/invalid credentials cannot grow storage unboundedly.
create table public.api_falhas_autenticacao (
  janela_inicio timestamptz not null,
  motivo text not null check (motivo in (
    'formato_invalido', 'credencial_desconhecida', 'credencial_revogada',
    'credencial_expirada', 'identidade_inativa', 'ambiente_incompativel'
  )),
  id_credencial uuid references public.api_credenciais(id) on delete cascade,
  endpoint text not null references public.api_endpoints(codigo),
  contagem int not null check (contagem > 0),
  constraint api_falhas_autenticacao_janela_key
    unique nulls not distinct (janela_inicio, motivo, id_credencial, endpoint)
);

create index api_falhas_autenticacao_janela_inicio_idx on public.api_falhas_autenticacao (janela_inicio);

alter table public.api_config enable row level security;
alter table public.api_escopos enable row level security;
alter table public.api_endpoints enable row level security;
alter table public.api_credenciais enable row level security;
alter table public.api_credencial_escopos enable row level security;
alter table public.api_uso_janelas enable row level security;
alter table public.api_auditoria enable row level security;
alter table public.api_falhas_autenticacao enable row level security;

revoke all on table
  public.api_config, public.api_escopos, public.api_endpoints,
  public.api_credenciais, public.api_credencial_escopos, public.api_uso_janelas,
  public.api_auditoria, public.api_falhas_autenticacao
from public, anon, authenticated, service_role;

revoke all on sequence public.api_auditoria_id_seq from public, anon, authenticated, service_role;

insert into public.api_escopos (codigo, descricao) values
  ('status', 'Verificação de autenticação e conectividade');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('status', 'status', '{}');

-- -----------------------------------------------------------------------------
-- 6. Internal helpers (SECURITY INVOKER, no grants).
-- -----------------------------------------------------------------------------

-- The credential from the X-Rene-Api-Key header, or null. A malformed
-- headers GUC is treated as "no credential"; the caught error is not logged.
create or replace function public.api_token_da_requisicao()
returns text
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_headers jsonb;
begin
  begin
    v_headers := nullif(current_setting('request.headers', true), '')::jsonb;
  exception when others then
    return null;
  end;
  return v_headers ->> 'x-rene-api-key';
end;
$$;

-- Retention, at most once per day, triggered by any API call (authenticated
-- or not). The conditional UPDATE elects a single winner; other callers do
-- not match the predicate and are not blocked.
create or replace function public.api_limpeza_oportunista()
returns void
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_cfg record;
begin
  update public.api_config c
  set ultima_limpeza_em = now()
  where c.id = 1
    and (c.ultima_limpeza_em is null or c.ultima_limpeza_em < now() - interval '1 day')
  returning c.retencao_auditoria_dias, c.retencao_falhas_dias
  into v_cfg;

  if not found then
    return;
  end if;

  delete from public.api_auditoria
  where ocorrido_em < now() - make_interval(days => v_cfg.retencao_auditoria_dias);

  delete from public.api_falhas_autenticacao
  where janela_inicio < now() - make_interval(days => v_cfg.retencao_falhas_dias);

  delete from public.api_uso_janelas
  where janela_inicio < now() - interval '2 days';
end;
$$;

-- Writes one audit row. Parameters are reduced to the endpoint's allowlist,
-- scalar values only, strings truncated to 100 characters; anything else is
-- dropped. External free text is stored only as inert JSON data.
create or replace function public.api_registrar_auditoria(
  p_id_credencial uuid,
  p_endpoint text,
  p_resultado text,
  p_linhas int default null,
  p_parametros jsonb default '{}'::jsonb
)
returns void
language plpgsql
set search_path = public, pg_temp
as $$
declare
  v_permitidos text[];
  v_parametros jsonb;
begin
  select e.parametros_auditaveis into v_permitidos
  from public.api_endpoints e
  where e.codigo = p_endpoint;

  if p_parametros is null or jsonb_typeof(p_parametros) <> 'object' then
    v_parametros := '{}'::jsonb;
  else
    select coalesce(jsonb_object_agg(
      p.key,
      case jsonb_typeof(p.value)
        when 'string' then to_jsonb(left(p.value #>> '{}', 100))
        else p.value
      end
    ), '{}'::jsonb)
    into v_parametros
    from jsonb_each(p_parametros) p
    where p.key = any(coalesce(v_permitidos, '{}'))
      and jsonb_typeof(p.value) in ('string', 'number', 'boolean', 'null');
  end if;

  insert into public.api_auditoria (id_credencial, endpoint, resultado, linhas, parametros)
  values (p_id_credencial, p_endpoint, p_resultado, p_linhas, v_parametros);
end;
$$;

create or replace function public.api_resposta_erro(p_erro text)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'ok', false,
    'erro', p_erro,
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1)
  );
$$;

-- Central authorization gate. Every rene_* endpoint calls this first and
-- returns api_resposta_erro(erro) when autorizado = false. Order:
--   1. credential (format → hash lookup → revoked → expired → identity
--      active and still Assistente → environment) — failures are counted,
--      never individually audited, and all map to the generic NAO_AUTENTICADO;
--   2. rate limit (Manaus day, then UTC minute; atomic conditional upserts,
--      denied requests are not admitted into the counters);
--   3. endpoint active;
--   4. endpoint scope held by the credential.
-- Steps 2–4 are audited. Raises only on programming errors (unknown endpoint).
create or replace function public.api_autorizar(p_endpoint text)
returns table (
  autorizado boolean,
  erro text,
  id_credencial uuid,
  id_funcionario uuid,
  usados_minuto int,
  usados_dia int
)
language plpgsql
volatile
set search_path = public, pg_temp
as $$
declare
  v_token text;
  v_escopo text;
  v_endpoint_ativo boolean;
  v_motivo text;
  v_id_credencial uuid;
  v_id_funcionario uuid;
  v_ambiente text;
  v_expira_em timestamptz;
  v_revogado_em timestamptz;
  v_limite_minuto int;
  v_limite_dia int;
  v_ativo boolean;
  v_cargo text;
  v_minuto timestamptz := date_trunc('minute', now());
  v_dia timestamptz := date_trunc('day', now() at time zone 'America/Manaus') at time zone 'America/Manaus';
  v_usados_minuto int;
  v_usados_dia int;
  v_negadas int;
  v_n int;
begin
  select e.escopo, e.ativo into v_escopo, v_endpoint_ativo
  from public.api_endpoints e
  where e.codigo = p_endpoint;
  if not found then
    raise exception using errcode = 'P0001', message = 'API_ENDPOINT_NAO_CATALOGADO';
  end if;

  perform public.api_limpeza_oportunista();

  -- 1. Credential.
  v_token := public.api_token_da_requisicao();

  if v_token is null
     or v_token !~ '^rene_(qa|prod)_[0-9a-f]{8}\.[A-Za-z0-9_-]{43}$' then
    v_motivo := 'formato_invalido';
  else
    select c.id, c.id_funcionario, c.ambiente, c.expira_em, c.revogado_em,
           c.limite_por_minuto, c.limite_por_dia, f.is_active, f.cargo
    into v_id_credencial, v_id_funcionario, v_ambiente, v_expira_em, v_revogado_em,
         v_limite_minuto, v_limite_dia, v_ativo, v_cargo
    from public.api_credenciais c
    join public.funcionarios f on f.id = c.id_funcionario
    where c.token_hash = public.hash_session_token(v_token);

    if v_id_credencial is null then
      v_motivo := 'credencial_desconhecida';
    elsif v_revogado_em is not null then
      v_motivo := 'credencial_revogada';
    elsif v_expira_em <= now() then
      v_motivo := 'credencial_expirada';
    elsif not v_ativo or v_cargo <> 'Assistente' then
      v_motivo := 'identidade_inativa';
    elsif v_ambiente is distinct from (select ambiente from public.api_config where id = 1) then
      v_motivo := 'ambiente_incompativel';
    end if;
  end if;

  v_token := null;

  if v_motivo is not null then
    insert into public.api_falhas_autenticacao as f
      (janela_inicio, motivo, id_credencial, endpoint, contagem)
    values (v_minuto, v_motivo, v_id_credencial, p_endpoint, 1)
    on conflict on constraint api_falhas_autenticacao_janela_key
    do update set contagem = f.contagem + 1;

    return query select false, 'NAO_AUTENTICADO'::text, null::uuid, null::uuid, null::int, null::int;
    return;
  end if;

  -- 2. Rate limit. Each conditional upsert admits the request only while
  -- under the limit; the row lock serializes concurrent requests of the same
  -- credential, so the limit cannot be overshot.
  insert into public.api_uso_janelas as u (id_credencial, tipo, janela_inicio, solicitacoes)
  values (v_id_credencial, 'dia', v_dia, 1)
  on conflict on constraint api_uso_janelas_pkey
  do update set solicitacoes = u.solicitacoes + 1
  where u.solicitacoes < v_limite_dia
  returning u.solicitacoes into v_usados_dia;
  get diagnostics v_n = row_count;

  if v_n = 1 then
    insert into public.api_uso_janelas as u (id_credencial, tipo, janela_inicio, solicitacoes)
    values (v_id_credencial, 'minuto', v_minuto, 1)
    on conflict on constraint api_uso_janelas_pkey
    do update set solicitacoes = u.solicitacoes + 1
    where u.solicitacoes < v_limite_minuto
    returning u.solicitacoes into v_usados_minuto;
    get diagnostics v_n = row_count;

    if v_n = 0 then
      -- Minute limit hit: give back the day slot taken above.
      update public.api_uso_janelas u
      set solicitacoes = u.solicitacoes - 1
      where u.id_credencial = v_id_credencial and u.tipo = 'dia' and u.janela_inicio = v_dia;
    end if;
  end if;

  if v_n = 0 then
    insert into public.api_uso_janelas as u (id_credencial, tipo, janela_inicio, solicitacoes, negadas)
    values (v_id_credencial, 'minuto', v_minuto, 0, 1)
    on conflict on constraint api_uso_janelas_pkey
    do update set negadas = u.negadas + 1
    returning u.negadas into v_negadas;

    -- At most one audit row per credential per minute for denials.
    if v_negadas = 1 then
      perform public.api_registrar_auditoria(v_id_credencial, p_endpoint, 'limite_excedido');
    end if;

    return query select false, 'LIMITE_EXCEDIDO'::text, null::uuid, null::uuid, null::int, null::int;
    return;
  end if;

  update public.api_credenciais c
  set ultimo_uso_em = now()
  where c.id = v_id_credencial
    and (c.ultimo_uso_em is null or c.ultimo_uso_em < now() - interval '1 minute');

  -- 3. Endpoint availability.
  if not v_endpoint_ativo then
    perform public.api_registrar_auditoria(v_id_credencial, p_endpoint, 'endpoint_indisponivel');
    return query select false, 'ENDPOINT_INDISPONIVEL'::text, null::uuid, null::uuid, null::int, null::int;
    return;
  end if;

  -- 4. Scope.
  if not exists (
    select 1 from public.api_credencial_escopos s
    where s.id_credencial = v_id_credencial and s.escopo = v_escopo
  ) then
    perform public.api_registrar_auditoria(v_id_credencial, p_endpoint, 'escopo_negado');
    return query select false, 'ESCOPO_NEGADO'::text, null::uuid, null::uuid, null::int, null::int;
    return;
  end if;

  return query select true, null::text, v_id_credencial, v_id_funcionario, v_usados_minuto, v_usados_dia;
end;
$$;

revoke all on function public.api_token_da_requisicao() from public, anon, authenticated, service_role;
revoke all on function public.api_limpeza_oportunista() from public, anon, authenticated, service_role;
revoke all on function public.api_registrar_auditoria(uuid, text, text, int, jsonb) from public, anon, authenticated, service_role;
revoke all on function public.api_resposta_erro(text) from public, anon, authenticated, service_role;
revoke all on function public.api_autorizar(text) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 7. Endpoint: rene_status. POST /rest/v1/rpc/rene_status, body {}, header
--    X-Rene-Api-Key. Response fields are an explicit allowlist.
-- -----------------------------------------------------------------------------
create or replace function public.rene_status()
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_resposta jsonb;
begin
  select * into v_auth from public.api_autorizar('status');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  select jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'identidade', jsonb_build_object(
        'apelido', f.apelido::text,
        'cargo', f.cargo
      ),
      'credencial', jsonb_build_object(
        'identificador', c.identificador,
        'ambiente', c.ambiente,
        'expira_em', c.expira_em,
        'escopos', (
          select coalesce(jsonb_agg(s.escopo order by s.escopo), '[]'::jsonb)
          from public.api_credencial_escopos s
          where s.id_credencial = c.id
        )
      ),
      'limites', jsonb_build_object(
        'por_minuto', c.limite_por_minuto,
        'por_dia', c.limite_por_dia,
        'usados_minuto', v_auth.usados_minuto,
        'usados_dia', v_auth.usados_dia
      )
    ),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1)
  )
  into v_resposta
  from public.api_credenciais c
  join public.funcionarios f on f.id = c.id_funcionario
  where c.id = v_auth.id_credencial;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'status', 'ok', 1);

  return v_resposta;
end;
$$;

revoke all on function public.rene_status() from public, anon, authenticated, service_role;
grant execute on function public.rene_status() to anon;

-- -----------------------------------------------------------------------------
-- 8. Credential administration. Owner-only (no grants): run as postgres in
--    the SQL editor via scripts/rene-api/*.sql. They accept only a hash —
--    plaintext credentials never reach the database.
--
--    Slice 0 restriction: provisioning is QA-only. Production provisioning
--    is blocked until the privacy prerequisites in docs/api/rene-api.md are
--    met and a later migration lifts this guard.
-- -----------------------------------------------------------------------------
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

create or replace function public.api_revogar_credencial(
  p_identificador text,
  p_motivo text
)
returns boolean
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if p_motivo is null or length(btrim(p_motivo)) = 0 then
    raise exception using errcode = 'P0001', message = 'MOTIVO_OBRIGATORIO';
  end if;

  update public.api_credenciais
  set revogado_em = now(), revogado_motivo = left(btrim(p_motivo), 200)
  where identificador = p_identificador and revogado_em is null;

  return found;
end;
$$;

create or replace function public.api_definir_limites(
  p_identificador text,
  p_por_minuto int,
  p_por_dia int
)
returns boolean
language plpgsql
set search_path = public, pg_temp
as $$
begin
  update public.api_credenciais
  set limite_por_minuto = p_por_minuto, limite_por_dia = p_por_dia
  where identificador = p_identificador;

  return found;
end;
$$;

revoke all on function public.api_provisionar_credencial(text, text, text[], text, int, text) from public, anon, authenticated, service_role;
revoke all on function public.api_revogar_credencial(text, text) from public, anon, authenticated, service_role;
revoke all on function public.api_definir_limites(text, int, int) from public, anon, authenticated, service_role;

notify pgrst, 'reload schema';

-- ledger entry: same transaction as the migration; commits with it or not at all
do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261204000001' or name = '20261127_101_add_api_maquina_foundation') then
    raise exception 'ABORTADO: ledger already holds version 20261204000001 or name 20261127_101_add_api_maquina_foundation; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('20261204000001', '20261127_101_add_api_maquina_foundation');
commit;
-- ===== END 20261127_101_add_api_maquina_foundation.sql =====

-- ===== BEGIN 20261130_201_exclude_assistente_from_escala_periodo.sql =====
begin;

-- =============================================================================
-- René API (Slice 0): keep the Assistente machine identity out of the
-- store-wide Escala.
--
-- get_escala_periodo builds its rows from `funcionarios cross join` the date
-- range, filtered by is_active, cargo and the Gestão visibility rule. The
-- Assistente row (20261127_101) is active and neither Administrador nor
-- Observador, so without this change every employee would see René listed
-- as "A confirmar" on every day, even though it can never hold an Escala
-- entry (no escala_nome_planilha, enforced by
-- funcionarios_assistente_sem_atributos_humanos; escala_entradas rejects it
-- via trg_bloquear_identidade_maquina).
--
-- Body: identical to 20261130_101_exclude_observador_from_escala_periodo.sql
-- (the current Production definition) with exactly one added predicate:
--     and f.cargo <> 'Assistente'
-- René never calls this function (it holds no employee session).
--
-- Ordering: must sort after 20261130_101 (and therefore after 20261130_001),
-- both of which redefine this function; otherwise a replay in filename order
-- would drop this exclusion or the Observador one. Depends on 20261127_101
-- only conceptually (the predicate is harmless without an Assistente row).
-- Rollback: supabase/rollback/20261127_101_api_maquina_ROLLBACK.sql restores
-- the 20261130_101 body.
-- =============================================================================

create or replace function public.get_escala_periodo(p_session_token text, p_data_inicio date, p_data_fim date)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_caller_gestao boolean;
  v_pode_ver_gestao boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_data_fim < p_data_inicio or p_data_fim - p_data_inicio > 31 then
    raise exception using errcode = 'P0001', message = 'INTERVALO_INVALIDO';
  end if;

  select f.escala_grupo_gestao into v_caller_gestao
  from public.funcionarios f
  where f.id = v_ctx.id_funcionario;

  v_pode_ver_gestao := (v_ctx.cargo = 'Administrador' or coalesce(v_caller_gestao, false));

  return query
  select
    d.dia::date,
    f.id,
    f.nome::text,
    f.apelido::text,
    case
      when e.status = 'folga' then 'folga'
      when e.status = 'ferias' then 'ferias'
      when e.status = 'trabalho'
        then public.escala_classificar_turno(e.hora_inicio, e.hora_fim, h.abertura, h.fechamento)
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_inicio end as hora_inicio,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_fim end as hora_fim,
    fer.nome as feriado_nome,
    fer.abrangencia as feriado_abrangencia
  from generate_series(p_data_inicio, p_data_fim, interval '1 day') as d(dia)
  cross join public.funcionarios f
  cross join lateral public.loja_horario_do_dia(d.dia::date) h
  left join public.feriados fer on fer.data = d.dia::date
  left join public.escala_publicacoes ep
    on ep.mes_referencia = date_trunc('month', d.dia)::date and ep.ativa = true
  left join public.escala_entradas e
    on e.id_publicacao = ep.id and e.id_funcionario = f.id and e.data = d.dia::date
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.cargo <> 'Observador'
    and f.cargo <> 'Assistente'
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

-- Unchanged grants (CREATE OR REPLACE keeps them; restated to match
-- 20261130_101 exactly).
revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;

-- ledger entry: same transaction as the migration; commits with it or not at all
do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261204000002' or name = '20261130_201_exclude_assistente_from_escala_periodo') then
    raise exception 'ABORTADO: ledger already holds version 20261204000002 or name 20261130_201_exclude_assistente_from_escala_periodo; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('20261204000002', '20261130_201_exclude_assistente_from_escala_periodo');
commit;
-- ===== END 20261130_201_exclude_assistente_from_escala_periodo.sql =====

-- ===== BEGIN 20261130_301_add_rene_catalogo.sql =====
begin;

-- =============================================================================
-- Portal Benvisi API — Slice 1: catalog and inventory (read-only).
--
-- Adds three René endpoints behind the Slice 0 gate (api_autorizar):
--   rene_catalogo_buscar        product search (reference, description,
--                                approved search terms, colour names)
--   rene_catalogo_produto       stock by colour and size, PT-BR colour names,
--                                current price, published image paths
--   rene_catalogo_codigo_barra  exact barcode lookup (text, leading zeros kept)
-- Every response carries inventory freshness in meta.estoque_atualizado_em.
--
-- Reuse without duplication: the bodies of the four employee read RPCs below
-- move VERBATIM (minus the employee-session check) into internal *_dados
-- functions. The employee RPCs keep their exact signatures, return types,
-- volatility, SECURITY DEFINER, search_path and grants; they now validate
-- the session and return the internal function's rows in the same order.
-- The René endpoints call the same internal functions, so search ranking,
-- colour mapping, pricing (Linx R3 full/list price, ADR-024), barcode
-- outcomes and the image publication rules exist in exactly one place.
--
--   buscar_produtos_estoque        -> estoque_buscar_produtos_dados
--   get_produto_estoque_detalhe    -> estoque_produto_detalhe_dados
--   get_estoque_por_codigo_barra   -> estoque_codigo_barra_dados
--   get_produto_imagens_publicadas -> produto_imagens_publicadas_dados
--
-- Behaviour equivalence is asserted in supabase/tests/api_catalogo.sql
-- against verbatim copies of the pre-refactor RPCs. The pre-refactor bodies
-- were verified identical (comment/whitespace-normalised md5) in the
-- repository, QA and Production on 2026-11-30.
--
-- Field allowlists: responses are built with jsonb_build_object from named
-- columns only. No cost data exists in these sources; no employee data,
-- Linx raw colour descriptions, sync ids or unpublished images are returned.
--
-- Depends on 20261127_101 (api_autorizar & co). Sorts after 20261130_201.
-- Rollback: supabase/rollback/20261130_301_rene_catalogo_ROLLBACK.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Internal data functions (SECURITY INVOKER, no grants). Always called
--    from a SECURITY DEFINER entry point that has already authorized the
--    caller (employee session or René credential).
-- -----------------------------------------------------------------------------

create or replace function public.estoque_buscar_produtos_dados(p_termo text)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  cores_disponiveis integer,
  unidades_total bigint
)
language plpgsql
set search_path = public
stable
as $$
declare
  v_termo text;
  v_ref text;
  v_tokens text[];
begin
  v_termo := trim(regexp_replace(coalesce(p_termo, ''), '\s+', ' ', 'g'));
  if length(v_termo) < 2 then
    return;
  end if;

  -- Reference form of the query: upper-case, hyphens removed.
  v_ref := upper(replace(v_termo, '-', ''));

  -- Natural-language tokens: normalised, reduced to [a-z0-9-], leading
  -- hyphens dropped (\m needs a word character), stop-words and anything
  -- shorter than 2 chars removed (so "P%" cannot become a 1-char "p" token
  -- broader than the 2-char minimum the raw term obeys), then the gender-
  -- variant trim (final a/o dropped from tokens of 4+ chars — the token
  -- stays a valid word prefix of both forms). An empty array disables
  -- tier 3 (reference tiers still apply).
  select coalesce(array_agg(
           case when length(tok) >= 4 and tok ~ '[ao]$' then left(tok, -1) else tok end
         ), '{}'::text[])
  into v_tokens
  from (
    select regexp_replace(regexp_replace(t, '[^a-z0-9-]', '', 'g'), '^-+', '') as tok
    from unnest(string_to_array(public.estoque_normalizar_texto(v_termo), ' ')) as t
  ) x
  where tok ~ '[a-z0-9]'
    and length(tok) >= 2
    and tok not in ('de', 'da', 'do', 'das', 'dos', 'e');

  return query
  with referencias as (
    select
      s.produto,
      min(s.desc_produto) as desc_produto,
      min(s.tipo_produto) as tipo_produto,
      min(s.linha) as linha,
      count(distinct s.cor_codigo)::integer as cores_disponiveis,
      sum(s.quantidade_estoque)::bigint as unidades_total,
      string_agg(distinct concat_ws(' ', m.cor_nome_portal, m.cor_familia), ' ') as cores_texto
    from public.estoque_atual s
    left join public.estoque_cores_mapeamento m
      on m.cor_codigo = s.cor_codigo
     and m.cor_descricao_linx = s.cor_descricao_linx
    group by s.produto
  ),
  corpus as (
    select
      r.*,
      replace(r.produto, '-', '') as ref,
      public.estoque_normalizar_texto(concat_ws(' ',
        r.produto, r.desc_produto, r.tipo_produto, r.linha, r.cores_texto,
        (select string_agg(t.termo, ' ')
         from public.estoque_termos_busca t
         where t.produto = r.produto and t.status = 'aprovado')
      )) as texto
    from referencias r
  )
  select c.produto, c.desc_produto, c.tipo_produto, c.linha, c.cores_disponiveis, c.unidades_total
  from corpus c
  where c.ref = v_ref
     or left(c.ref, length(v_ref)) = v_ref
     or (
       cardinality(v_tokens) > 0
       and (select bool_and(c.texto ~ ('\m' || tok)) from unnest(v_tokens) as tok)
     )
  order by
    (c.ref = v_ref) desc,
    (left(c.ref, length(v_ref)) = v_ref) desc,
    c.produto
  limit 50;
end;
$$;

create or replace function public.estoque_produto_detalhe_dados(p_produto text)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  grade text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  preco numeric(10, 2),
  sync_concluido_em timestamptz
)
language plpgsql
set search_path = public
stable
as $$
declare
  v_produto text;
begin
  v_produto := upper(trim(coalesce(p_produto, '')));
  if length(v_produto) = 0 then
    return;
  end if;

  return query
  select
    s.produto,
    s.desc_produto,
    s.tipo_produto,
    s.linha,
    s.grade,
    s.cor_codigo,
    m.cor_nome_portal,
    m.cor_familia,
    s.tamanho_key,
    s.tamanho_venda,
    s.quantidade_estoque,
    pr.preco,
    f.concluido_em as sync_concluido_em
  from public.estoque_atual s
  cross join public.estoque_freshness_atual() f
  left join public.estoque_cores_mapeamento m
    on m.cor_codigo = s.cor_codigo
   and m.cor_descricao_linx = s.cor_descricao_linx
  left join public.estoque_precos_atual pr
    on pr.produto = s.produto
   and pr.cor_codigo = s.cor_codigo
  where s.produto = v_produto
    and s.tamanho_venda is not null
  order by s.cor_codigo, s.tamanho_key;
end;
$$;

create or replace function public.estoque_codigo_barra_dados(p_codigo_barra text)
returns table (
  resultado text,
  codigo_barra text,
  produto text,
  desc_produto text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  outras_cores_disponiveis integer,
  sync_concluido_em timestamptz
)
language plpgsql
set search_path = public
stable
as $$
declare
  v_codigo text;
  v_b record;
  v_desc text;
  v_label text;
  v_qty integer;
  v_cor_total bigint;
  v_prod_total bigint;
  v_outras integer;
  v_resultado text;
  v_fresh timestamptz;
  v_nome text;
  v_familia text;
begin
  v_codigo := btrim(coalesce(p_codigo_barra, ''));
  if length(v_codigo) = 0 then
    return;
  end if;

  select f.concluido_em into v_fresh from public.estoque_freshness_atual() f;

  select * into v_b from public.estoque_barcodes eb where eb.codigo_barra = v_codigo;
  if not found then
    return query select 'NAO_ENCONTRADO'::text, v_codigo, null::text, null::text, null::text,
      null::text, null::text, null::integer, null::text, null::integer, null::integer, v_fresh;
    return;
  end if;

  select coalesce(sum(greatest(a.quantidade_estoque, 0)), 0) into v_cor_total
  from public.estoque_atual a
  where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo;

  select coalesce(sum(greatest(a.quantidade_estoque, 0)), 0) into v_prod_total
  from public.estoque_atual a
  where a.produto = v_b.produto;

  select count(*)::integer into v_outras
  from (
    select a.cor_codigo
    from public.estoque_atual a
    where a.produto = v_b.produto and a.cor_codigo <> v_b.cor_codigo
    group by a.cor_codigo
    having sum(greatest(a.quantidade_estoque, 0)) > 0
  ) o;

  -- Live inventory row for this exact size (absent when the colour is sold out).
  select a.tamanho_venda, greatest(a.quantidade_estoque, 0) into v_label, v_qty
  from public.estoque_atual a
  where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo
    and a.tamanho_key = v_b.tamanho_key;
  v_qty := coalesce(v_qty, 0);

  select a.desc_produto into v_desc
  from public.estoque_atual a
  where a.produto = v_b.produto
  order by (a.cor_codigo = v_b.cor_codigo) desc, a.cor_codigo
  limit 1;

  v_resultado := case
    when v_qty > 0 then 'DISPONIVEL'
    when v_cor_total > 0 then 'TAMANHO_ESGOTADO'
    when v_prod_total > 0 then 'COR_ESGOTADA'
    else 'REFERENCIA_ESGOTADA'
  end;

  select m.cor_nome_portal, m.cor_familia into v_nome, v_familia
  from public.estoque_cores_mapeamento m
  where m.cor_codigo = v_b.cor_codigo
    and m.cor_descricao_linx = coalesce(
      (select a.cor_descricao_linx from public.estoque_atual a
        where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo limit 1),
      v_b.cor_descricao_linx)
  limit 1;

  return query select
    v_resultado, v_b.codigo_barra, v_b.produto,
    coalesce(v_desc, v_b.desc_produto),
    v_b.cor_codigo, v_nome, v_familia,
    v_b.tamanho_key, coalesce(v_label, v_b.tamanho_venda),
    v_qty, v_outras, v_fresh;
end;
$$;

create or replace function public.produto_imagens_publicadas_dados(p_produto text)
returns table (
  cor_codigo text,
  slot text,
  storage_path text,
  width integer,
  height integer,
  publicado_em timestamptz
)
language plpgsql
stable
set search_path = ''
as $$
declare
  v_produto text;
begin
  v_produto := pg_catalog.upper(pg_catalog.btrim(coalesce(p_produto, '')));
  if pg_catalog.length(v_produto) = 0 then
    return;
  end if;

  return query
  select p.cor_codigo, a.slot, a.storage_path, a.width, a.height, p.publicado_em
    from public.produto_imagem_publicacoes p
    join public.produto_imagem_publicacao_arquivos a on a.publicacao_id = p.id
   where p.produto = v_produto
     and p.status = 'ativa'
   order by p.cor_codigo, a.slot;
end;
$$;

revoke all on function public.estoque_buscar_produtos_dados(text) from public, anon, authenticated, service_role;
revoke all on function public.estoque_produto_detalhe_dados(text) from public, anon, authenticated, service_role;
revoke all on function public.estoque_codigo_barra_dados(text) from public, anon, authenticated, service_role;
revoke all on function public.produto_imagens_publicadas_dados(text) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 2. Employee RPCs: same signatures/attributes/grants (CREATE OR REPLACE keeps
--    the ACL); session check unchanged; rows returned in the internal
--    function's emission order (WITH ORDINALITY makes that explicit).
-- -----------------------------------------------------------------------------

create or replace function public.buscar_produtos_estoque(
  p_session_token text,
  p_termo text
)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  cores_disponiveis integer,
  unidades_total bigint
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  return query
  select d.produto, d.desc_produto, d.tipo_produto, d.linha, d.cores_disponiveis, d.unidades_total
  from public.estoque_buscar_produtos_dados(p_termo) with ordinality as d
  order by d.ordinality;
end;
$$;

create or replace function public.get_produto_estoque_detalhe(
  p_session_token text,
  p_produto text
)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  grade text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  preco numeric(10, 2),
  sync_concluido_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  return query
  select d.produto, d.desc_produto, d.tipo_produto, d.linha, d.grade, d.cor_codigo,
         d.cor_nome_portal, d.cor_familia, d.tamanho_key, d.tamanho_venda,
         d.quantidade_estoque, d.preco, d.sync_concluido_em
  from public.estoque_produto_detalhe_dados(p_produto) with ordinality as d
  order by d.ordinality;
end;
$$;

create or replace function public.get_estoque_por_codigo_barra(
  p_session_token text,
  p_codigo_barra text
)
returns table (
  resultado text,
  codigo_barra text,
  produto text,
  desc_produto text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  outras_cores_disponiveis integer,
  sync_concluido_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  return query
  select d.resultado, d.codigo_barra, d.produto, d.desc_produto, d.cor_codigo,
         d.cor_nome_portal, d.cor_familia, d.tamanho_key, d.tamanho_venda,
         d.quantidade_estoque, d.outras_cores_disponiveis, d.sync_concluido_em
  from public.estoque_codigo_barra_dados(p_codigo_barra) as d;
end;
$$;

create or replace function public.get_produto_imagens_publicadas(p_session_token text, p_produto text)
returns table (
  cor_codigo text,
  slot text,
  storage_path text,
  width integer,
  height integer,
  publicado_em timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  return query
  select d.cor_codigo, d.slot, d.storage_path, d.width, d.height, d.publicado_em
  from public.produto_imagens_publicadas_dados(p_produto) with ordinality as d
  order by d.ordinality;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. API catalog: scope, endpoints, audit-parameter allowlists.
-- -----------------------------------------------------------------------------
insert into public.api_escopos (codigo, descricao) values
  ('catalogo', 'Catálogo e estoque: busca, estoque por cor e tamanho, preço, código de barras, imagens publicadas');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('catalogo_buscar', 'catalogo', array['termo', 'limite']),
  ('catalogo_produto', 'catalogo', array['produto']),
  ('catalogo_codigo_barra', 'catalogo', array['codigo_barra']);

-- Catalog meta: envelope meta plus inventory freshness (latest successful
-- sync, never a partial one — ADR-022).
create or replace function public.api_meta_catalogo()
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'gerado_em', now(),
    'versao_api', 1,
    'estoque_atualizado_em', (select f.concluido_em from public.estoque_freshness_atual() f)
  );
$$;

-- Public path of a published image file, relative to the project URL
-- (the same object the employee UI loads via supabase-js getPublicUrl).
-- storage_path segments are restricted to [A-Za-z0-9-] at approval time.
create or replace function public.api_url_imagem_publicada(p_storage_path text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case when p_storage_path is null then null
              else '/storage/v1/object/public/produto-imagens-publicadas/' || p_storage_path end;
$$;

revoke all on function public.api_meta_catalogo() from public, anon, authenticated, service_role;
revoke all on function public.api_url_imagem_publicada(text) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 4. Endpoints.
-- -----------------------------------------------------------------------------

-- Search. termo: 2–100 chars after whitespace normalisation; limite 1–50
-- (default 20). Ranking and matching are exactly the employee search's:
-- exact reference, reference prefix, then all natural-language tokens
-- against reference/description/type/line/colour names/approved search
-- terms; ties by reference. At most 50 matches are considered.
create or replace function public.rene_catalogo_buscar(
  p_termo text default null,
  p_limite integer default 20
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_termo text;
  v_itens jsonb;
  v_encontrados integer;
begin
  select * into v_auth from public.api_autorizar('catalogo_buscar');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_termo := btrim(regexp_replace(coalesce(p_termo, ''), '\s+', ' ', 'g'));
  if length(v_termo) not between 2 and 100 or p_limite is null or p_limite not between 1 and 50 then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_buscar', 'parametro_invalido', null,
      jsonb_build_object('termo', v_termo, 'limite', p_limite));
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select
    coalesce(jsonb_agg(jsonb_build_object(
      'produto', b.produto,
      'descricao', b.desc_produto,
      'tipo', b.tipo_produto,
      'linha', b.linha,
      'cores_disponiveis', b.cores_disponiveis,
      'unidades_total', b.unidades_total
    ) order by b.ordinality) filter (where b.ordinality <= p_limite), '[]'::jsonb),
    count(*)::integer
  into v_itens, v_encontrados
  from public.estoque_buscar_produtos_dados(v_termo) with ordinality as b;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_buscar', 'ok',
    least(v_encontrados, p_limite), jsonb_build_object('termo', v_termo, 'limite', p_limite));

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'termo', v_termo,
      'itens', v_itens,
      'quantidade', least(v_encontrados, p_limite),
      'truncado', v_encontrados > p_limite
    ),
    'meta', public.api_meta_catalogo()
  );
end;
$$;

-- Product detail. produto: 1–30 printable chars (case-insensitive, trimmed).
-- Stock by colour and size exactly as the employee stock matrix shows it
-- (labelled grade positions only), PT-BR colour name/family from the curated
-- mapping (null when unmapped), current price (Linx R3 full/list price,
-- ADR-024; null when missing — never invented), and published images:
-- a colour lists images only when it has a primary image, as in the UI.
create or replace function public.rene_catalogo_produto(p_produto text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_produto text;
  v_dados jsonb;
  v_linhas integer;
begin
  select * into v_auth from public.api_autorizar('catalogo_produto');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_produto := upper(btrim(coalesce(p_produto, '')));
  if v_produto !~ '^[[:print:]]{1,30}$' then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_produto', 'parametro_invalido', null,
      jsonb_build_object('produto', v_produto));
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  with d as (
    select x.*
    from public.estoque_produto_detalhe_dados(v_produto) with ordinality as x
  ),
  img as (
    select i.cor_codigo,
           min(i.storage_path) filter (where i.slot = 'principal') as principal,
           min(i.storage_path) filter (where i.slot = 'secundaria') as secundaria
    from public.produto_imagens_publicadas_dados(v_produto) as i
    group by i.cor_codigo
  ),
  cores as (
    select
      d.cor_codigo,
      min(d.ordinality) as ordem,
      jsonb_build_object(
        'cor_codigo', d.cor_codigo,
        'cor_nome', min(d.cor_nome_portal),
        'cor_familia', min(d.cor_familia),
        'preco', min(d.preco),
        'unidades_total', sum(d.quantidade_estoque),
        'tamanhos', jsonb_agg(jsonb_build_object(
          'tamanho_key', d.tamanho_key,
          'tamanho', d.tamanho_venda,
          'quantidade', d.quantidade_estoque
        ) order by d.ordinality),
        'imagens', (
          select case when img.principal is null then null else jsonb_build_object(
            'principal', public.api_url_imagem_publicada(img.principal),
            'secundaria', public.api_url_imagem_publicada(img.secundaria)
          ) end
          from img where img.cor_codigo = d.cor_codigo
        )
      ) as cor
    from d
    group by d.cor_codigo
  )
  select
    case when count(*) = 0 then null else jsonb_build_object(
      'encontrado', true,
      'produto', (select d.produto from d order by d.ordinality limit 1),
      'descricao', (select d.desc_produto from d order by d.ordinality limit 1),
      'tipo', (select d.tipo_produto from d order by d.ordinality limit 1),
      'linha', (select d.linha from d order by d.ordinality limit 1),
      'grade', (select d.grade from d order by d.ordinality limit 1),
      'unidades_total', (select sum(d.quantidade_estoque) from d),
      'cores', jsonb_agg(c.cor order by c.ordem)
    ) end,
    (select count(*)::integer from d)
  into v_dados, v_linhas
  from cores c;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_produto', 'ok',
    v_linhas, jsonb_build_object('produto', v_produto));

  return jsonb_build_object(
    'ok', true,
    'dados', coalesce(v_dados, jsonb_build_object('encontrado', false, 'produto', v_produto)),
    'meta', public.api_meta_catalogo()
  );
end;
$$;

-- Exact barcode lookup. codigo_barra: 1–64 printable chars, compared exactly
-- after trimming outer whitespace (leading zeros and internal spaces are
-- significant; always send it as a JSON string). Outcome semantics are the
-- employee scanner's: NAO_ENCONTRADO, DISPONIVEL, TAMANHO_ESGOTADO,
-- COR_ESGOTADA, REFERENCIA_ESGOTADA. Adds the colour's current price.
create or replace function public.rene_catalogo_codigo_barra(p_codigo_barra text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_codigo text;
  v_dados jsonb;
begin
  select * into v_auth from public.api_autorizar('catalogo_codigo_barra');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_codigo := btrim(coalesce(p_codigo_barra, ''));
  if v_codigo !~ '^[[:print:]]{1,64}$' then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_codigo_barra', 'parametro_invalido', null,
      jsonb_build_object('codigo_barra', v_codigo));
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select jsonb_build_object(
    'resultado', b.resultado,
    'codigo_barra', b.codigo_barra,
    'produto', b.produto,
    'descricao', b.desc_produto,
    'cor_codigo', b.cor_codigo,
    'cor_nome', b.cor_nome_portal,
    'cor_familia', b.cor_familia,
    'tamanho_key', b.tamanho_key,
    'tamanho', b.tamanho_venda,
    'quantidade', b.quantidade_estoque,
    'outras_cores_disponiveis', b.outras_cores_disponiveis,
    'preco', (select pr.preco from public.estoque_precos_atual pr
              where pr.produto = b.produto and pr.cor_codigo = b.cor_codigo)
  )
  into v_dados
  from public.estoque_codigo_barra_dados(v_codigo) as b;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_codigo_barra', 'ok',
    case when v_dados ->> 'resultado' = 'NAO_ENCONTRADO' then 0 else 1 end,
    jsonb_build_object('codigo_barra', v_codigo));

  return jsonb_build_object('ok', true, 'dados', v_dados, 'meta', public.api_meta_catalogo());
end;
$$;

revoke all on function public.rene_catalogo_buscar(text, integer) from public, anon, authenticated, service_role;
revoke all on function public.rene_catalogo_produto(text) from public, anon, authenticated, service_role;
revoke all on function public.rene_catalogo_codigo_barra(text) from public, anon, authenticated, service_role;
grant execute on function public.rene_catalogo_buscar(text, integer) to anon;
grant execute on function public.rene_catalogo_produto(text) to anon;
grant execute on function public.rene_catalogo_codigo_barra(text) to anon;

notify pgrst, 'reload schema';

-- ledger entry: same transaction as the migration; commits with it or not at all
do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261204000003' or name = '20261130_301_add_rene_catalogo') then
    raise exception 'ABORTADO: ledger already holds version 20261204000003 or name 20261130_301_add_rene_catalogo; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('20261204000003', '20261130_301_add_rene_catalogo');
commit;
-- ===== END 20261130_301_add_rene_catalogo.sql =====

-- ===== BEGIN 20261130_401_add_rene_termos_busca.sql =====
begin;

-- =============================================================================
-- Portal Benvisi API — Slice 2: moderated search-term suggestions.
--
-- The ONLY business write René may perform. Suggestions enter the existing
-- moderation queue exactly like an employee's sugerir_termo_busca:
-- status 'pendente', origem 'sugestao', sugerido_por = the Assistente row
-- (so moderators see "René" as the author). Reuses the existing helpers
-- unchanged: estoque_termo_busca_produto_key, estoque_termo_busca_canonico
-- (3–30 chars, [a-z0-9 accented letters space -]) and
-- estoque_termos_busca_verificar_slot (duplicate prevention), plus the
-- table's unique live-slot index for races.
--
-- Machine-only additions (documented in docs/api/rene-api.md §1B):
--   * daily limit of successful submissions per Assistente identity,
--     Manaus calendar day, configurable in api_config.limite_sugestoes_dia
--     (default 20); serialized with an advisory transaction lock so
--     concurrent requests cannot overshoot;
--   * the reference must be a KNOWN catalog reference (DECISION D2.1,
--     approved 2026-12-01): present in current inventory (estoque_atual)
--     OR in the Linx barcode catalog (estoque_barcodes). estoque_atual drops
--     a reference entirely when it sells out, while estoque_barcodes keeps
--     out-of-stock references, so known-but-out-of-stock references are
--     accepted and unknown references are rejected (PRODUTO_NAO_ENCONTRADO).
--     Employees have no such check (terms outlive stock); the machine client
--     gets this input guard against hallucinated references.
-- Rejected attempts (invalid, duplicate, over limit) are audited and do not
-- count toward the limit.
--
-- Endpoints (scope 'termos_busca'):
--   rene_termos_busca_sugerir(p_produto, p_termo)
--   rene_termos_busca_minhas_sugestoes(p_desde, p_limite)
-- Depends on 20261127_101. Sorts after 20261130_301.
-- Rollback: supabase/rollback/20261130_401_rene_termos_busca_ROLLBACK.sql.
-- =============================================================================

alter table public.api_config
  add column limite_sugestoes_dia integer not null default 20
    check (limite_sugestoes_dia between 0 and 200);

-- Business-rule rejections get their own audit result.
alter table public.api_auditoria drop constraint api_auditoria_resultado_check;
alter table public.api_auditoria add constraint api_auditoria_resultado_check
  check (resultado in (
    'ok', 'escopo_negado', 'limite_excedido', 'endpoint_indisponivel',
    'parametro_invalido', 'limite_negocio_excedido', 'conflito'
  ));

insert into public.api_escopos (codigo, descricao) values
  ('termos_busca', 'Sugestão de termos de busca (fila de moderação existente) e consulta das próprias sugestões');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('termos_busca_sugerir', 'termos_busca', array['produto', 'termo']),
  ('termos_busca_minhas', 'termos_busca', array['desde', 'limite']);

-- -----------------------------------------------------------------------------
-- Suggest a search term for a reference.
-- -----------------------------------------------------------------------------
create or replace function public.rene_termos_busca_sugerir(
  p_produto text default null,
  p_termo text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_produto text;
  v_termo text;
  v_erro text;
  v_limite integer;
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_feitas integer;
  v_id uuid;
  v_params jsonb;
begin
  select * into v_auth from public.api_autorizar('termos_busca_sugerir');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_params := jsonb_build_object('produto', left(coalesce(p_produto, ''), 30), 'termo', left(coalesce(p_termo, ''), 30));

  -- 1. Input, through the existing canonicalisation helpers.
  begin
    v_produto := public.estoque_termo_busca_produto_key(p_produto);
    v_termo := public.estoque_termo_busca_canonico(p_termo);
  exception when sqlstate 'P0001' then
    v_erro := sqlerrm;
  end;
  if v_erro is not null then
    if v_erro not in ('PRODUTO_INVALIDO', 'TERMO_INVALIDO') then
      raise exception using errcode = 'P0001', message = v_erro;
    end if;
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'termos_busca_sugerir', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro(v_erro);
  end if;
  v_params := jsonb_build_object('produto', v_produto, 'termo', v_termo);

  -- Known catalog reference (D2.1): in stock, or known to the Linx barcode
  -- catalog even when out of stock. Both lookups use the produto indexes.
  if not exists (select 1 from public.estoque_atual a where a.produto = v_produto)
     and not exists (select 1 from public.estoque_barcodes b where b.produto = v_produto) then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'termos_busca_sugerir', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PRODUTO_NAO_ENCONTRADO');
  end if;

  -- 2. Daily limit (successful submissions, Manaus day), serialized per identity.
  perform pg_advisory_xact_lock(hashtext('rene_termos_busca_sugerir'), hashtext(v_auth.id_funcionario::text));
  select c.limite_sugestoes_dia into v_limite from public.api_config c where c.id = 1;
  select count(*)::integer into v_feitas
  from public.estoque_termos_busca t
  where t.sugerido_por = v_auth.id_funcionario
    and t.origem = 'sugestao'
    and (t.sugerido_em at time zone 'America/Manaus')::date = v_hoje;
  if v_feitas >= v_limite then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'termos_busca_sugerir', 'limite_negocio_excedido', null, v_params);
    return public.api_resposta_erro('LIMITE_SUGESTOES_EXCEDIDO');
  end if;

  -- 3. Duplicate prevention (existing helper) and insert, exactly as
  --    sugerir_termo_busca does.
  begin
    perform public.estoque_termos_busca_verificar_slot(v_produto, public.estoque_normalizar_texto(v_termo));
    insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por)
    values (v_produto, v_termo, v_termo, 'pendente', 'sugestao', v_auth.id_funcionario)
    returning id into v_id;
  exception
    when unique_violation then
      v_erro := 'TERMO_JA_PENDENTE';
    when sqlstate 'P0001' then
      v_erro := sqlerrm;
  end;
  if v_erro is not null then
    if v_erro not in ('TERMO_JA_APROVADO', 'TERMO_JA_PENDENTE', 'TERMO_DESATIVADO_PELA_GESTAO') then
      raise exception using errcode = 'P0001', message = v_erro;
    end if;
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'termos_busca_sugerir', 'conflito', null, v_params);
    return public.api_resposta_erro(v_erro);
  end if;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'termos_busca_sugerir', 'ok', 1, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'id', v_id,
      'produto', v_produto,
      'termo', v_termo,
      'status', 'pendente',
      'sugestoes_hoje', v_feitas + 1,
      'limite_dia', v_limite
    ),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- René's own suggestions and their moderation outcome (no moderator identity).
-- p_desde: optional Manaus date (default: 30 days ago, max 366 days back);
-- p_limite: 1–200 (default 50). Newest first.
-- -----------------------------------------------------------------------------
create or replace function public.rene_termos_busca_minhas_sugestoes(
  p_desde date default null,
  p_limite integer default 50
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_desde date;
  v_itens jsonb;
  v_n integer;
  v_feitas integer;
  v_limite integer;
begin
  select * into v_auth from public.api_autorizar('termos_busca_minhas');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_desde := coalesce(p_desde, v_hoje - 30);
  if v_desde > v_hoje or v_desde < v_hoje - 366 or p_limite is null or p_limite not between 1 and 200 then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'termos_busca_minhas', 'parametro_invalido', null,
      jsonb_build_object('desde', p_desde, 'limite', p_limite));
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(x.item order by x.sugerido_em desc, x.id), '[]'::jsonb), count(*)::integer
  into v_itens, v_n
  from (
    select t.id, t.sugerido_em,
           jsonb_build_object(
             'id', t.id,
             'produto', t.produto,
             'termo_sugerido', t.termo_sugerido,
             'termo', t.termo,
             'status', t.status,
             'sugerido_em', t.sugerido_em,
             'moderado_em', t.moderado_em
           ) as item
    from public.estoque_termos_busca t
    where t.sugerido_por = v_auth.id_funcionario
      and t.origem = 'sugestao'
      and (t.sugerido_em at time zone 'America/Manaus')::date >= v_desde
    order by t.sugerido_em desc, t.id
    limit p_limite
  ) x;

  select c.limite_sugestoes_dia into v_limite from public.api_config c where c.id = 1;
  select count(*)::integer into v_feitas
  from public.estoque_termos_busca t
  where t.sugerido_por = v_auth.id_funcionario and t.origem = 'sugestao'
    and (t.sugerido_em at time zone 'America/Manaus')::date = v_hoje;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'termos_busca_minhas', 'ok', v_n,
    jsonb_build_object('desde', v_desde, 'limite', p_limite));

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'desde', v_desde,
      'itens', v_itens,
      'quantidade', v_n,
      'sugestoes_hoje', v_feitas,
      'limite_dia', v_limite
    ),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1)
  );
end;
$$;

revoke all on function public.rene_termos_busca_sugerir(text, text) from public, anon, authenticated, service_role;
revoke all on function public.rene_termos_busca_minhas_sugestoes(date, integer) from public, anon, authenticated, service_role;
grant execute on function public.rene_termos_busca_sugerir(text, text) to anon;
grant execute on function public.rene_termos_busca_minhas_sugestoes(date, integer) to anon;

notify pgrst, 'reload schema';

-- ledger entry: same transaction as the migration; commits with it or not at all
do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261204000004' or name = '20261130_401_add_rene_termos_busca') then
    raise exception 'ABORTADO: ledger already holds version 20261204000004 or name 20261130_401_add_rene_termos_busca; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('20261204000004', '20261130_401_add_rene_termos_busca');
commit;
-- ===== END 20261130_401_add_rene_termos_busca.sql =====

-- ===== BEGIN 20261130_501_add_rene_vendas_desempenho.sql =====
begin;

-- =============================================================================
-- Portal Benvisi API — Slice 3: sales, conversion and individual performance
-- (read-only).
--
-- Sales reuse the existing internal helpers unchanged (the same ones behind
-- the Gerente/Administrador "Relatório de vendas"):
--   resolver_periodo_vendas, resolver_janelas_comparativo,
--   vendas_metricas_intervalo (net sales, tickets, pieces, ticket médio,
--   PA, PM per mapped seller, "Outros" and store total).
-- Atendimento conversion reuses the approved Card #36 definition
-- (get_atendimento_resumo_hoje + src/lib/atendimentoResumoHoje.ts):
--   concluded atendimentos (status 'concluido') by Manaus date of
--   concluido_em, attributed to the responsible employee (id_funcionario);
--   conversion % = round(100 * convertido outcomes / all customer outcomes),
--   null when there are no outcomes. Generalised from "today" to a period
--   (OPEN DECISION D3.1, see docs).
-- Never returned: legal names, employee ids, customer free text
-- (atendimento_clientes.detalhe), Linx seller codes.
--
-- Endpoints:
--   rene_vendas_periodo          scope 'vendas'
--   rene_vendas_comparativo      scope 'vendas'
--   rene_atendimentos_resumo     scope 'atendimentos'
--   rene_desempenho_individual   scope 'desempenho'
-- Depends on 20261127_101. Sorts after 20261130_401.
-- Rollback: supabase/rollback/20261130_501_rene_vendas_desempenho_ROLLBACK.sql.
-- =============================================================================

-- Store branch used by every sales endpoint; same value as the employee
-- sales RPCs' default p_codigo_filial.
alter table public.api_config
  add column codigo_filial text not null default '060420' check (codigo_filial ~ '^[0-9]{6}$');

insert into public.api_escopos (codigo, descricao) values
  ('vendas', 'Métricas de vendas da loja e por vendedor, e comparativo anual'),
  ('atendimentos', 'Volumes, resultados e conversão de atendimentos'),
  ('desempenho', 'Desempenho individual: vendas e conversão por vendedor');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('vendas_periodo', 'vendas', array['periodo', 'data_inicio', 'data_fim']),
  ('vendas_comparativo', 'vendas', array['periodo', 'incluir_hoje', 'anos']),
  ('atendimentos_resumo', 'atendimentos', array['data_inicio', 'data_fim']),
  ('desempenho_individual', 'desempenho', array['data_inicio', 'data_fim']);

-- -----------------------------------------------------------------------------
-- Internal: resolve a reporting window. Either a preset p_periodo ('hoje',
-- 'mes', 'ano', 'ultimos_12_meses', via resolver_periodo_vendas) or an explicit
-- [p_data_inicio, p_data_fim] (both required, inicio <= fim <= today Manaus,
-- at most p_max_dias days). Returns no row when invalid.
-- -----------------------------------------------------------------------------
create or replace function public.api_resolver_intervalo(
  p_periodo text,
  p_data_inicio date,
  p_data_fim date,
  p_max_dias integer default 366
)
returns table (data_inicio date, data_fim date)
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_hoje date := (now() at time zone 'America/Manaus')::date;
begin
  if p_periodo is not null then
    if p_data_inicio is not null or p_data_fim is not null
       or p_periodo not in ('hoje', 'mes', 'ano', 'ultimos_12_meses') then
      return;
    end if;
    return query select r.data_inicio, r.data_fim from public.resolver_periodo_vendas(p_periodo, v_hoje) r;
    return;
  end if;
  if p_data_inicio is null or p_data_fim is null or p_data_inicio > p_data_fim
     or p_data_fim > v_hoje or p_data_fim - p_data_inicio + 1 > p_max_dias then
    return;
  end if;
  data_inicio := p_data_inicio;
  data_fim := p_data_fim;
  return next;
end;
$$;

-- Internal: per-employee atendimento outcomes in a window (approved Card #36
-- definition, generalised to a period). Responsible employee; apelido only.
create or replace function public.api_atendimento_conversao(p_data_inicio date, p_data_fim date)
returns table (
  id_funcionario uuid,
  apelido text,
  atendimentos integer,
  clientes integer,
  convertidos integer
)
language sql
stable
set search_path = public, pg_temp
as $$
  with a as (
    select at.id, at.id_funcionario
    from public.atendimentos at
    where at.status = 'concluido'
      and (at.concluido_em at time zone 'America/Manaus')::date between p_data_inicio and p_data_fim
  )
  select
    a.id_funcionario,
    f.apelido::text,
    count(distinct a.id)::integer,
    count(ac.id)::integer,
    count(ac.id) filter (where ac.categoria = 'convertido')::integer
  from a
  join public.funcionarios f on f.id = a.id_funcionario
  left join public.atendimento_clientes ac on ac.id_atendimento = a.id
  group by a.id_funcionario, f.apelido;
$$;

create or replace function public.api_percentual(p_parte integer, p_total integer)
returns integer
language sql
immutable
set search_path = public, pg_temp
as $$
  select case when coalesce(p_total, 0) <= 0 then null else round(100.0 * p_parte / p_total)::integer end;
$$;

revoke all on function public.api_resolver_intervalo(text, date, date, integer) from public, anon, authenticated, service_role;
revoke all on function public.api_atendimento_conversao(date, date) from public, anon, authenticated, service_role;
revoke all on function public.api_percentual(integer, integer) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- rene_vendas_periodo — sales metrics per seller, "Outros" and store total.
-- -----------------------------------------------------------------------------
create or replace function public.rene_vendas_periodo(
  p_periodo text default null,
  p_data_inicio date default null,
  p_data_fim date default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_inicio date;
  v_fim date;
  v_params jsonb := jsonb_build_object('periodo', left(p_periodo, 20), 'data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_linhas jsonb;
  v_n integer;
  v_atualizado timestamptz;
begin
  select * into v_auth from public.api_autorizar('vendas_periodo');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  select r.data_inicio, r.data_fim into v_inicio, v_fim
  from public.api_resolver_intervalo(p_periodo, p_data_inicio, p_data_fim, 366) r;
  if v_inicio is null then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'vendas_periodo', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'vendedor', case when m.eh_total then 'Total da loja' when m.eh_outros then 'Outros' else f.apelido::text end,
           'tipo', case when m.eh_total then 'total' when m.eh_outros then 'outros' else 'vendedor' end,
           'venda_liquida', m.venda_liquida,
           'tickets', m.tickets,
           'pecas_brutas', m.pecas_brutas,
           'pecas_troca', m.pecas_troca,
           'pecas_liquidas', m.pecas_liquidas,
           'ticket_medio', m.ticket_medio,
           'pa', m.pa,
           'pm', m.pm
         ) order by m.ordem), '[]'::jsonb),
         count(*)::integer,
         max(m.atualizado_em)
  into v_linhas, v_n, v_atualizado
  from public.vendas_metricas_intervalo((select c.codigo_filial from public.api_config c where c.id = 1), v_inicio, v_fim)
       with ordinality as m(funcionario_id, vendedor_nome, eh_outros, eh_total, venda_liquida, tickets, pecas_brutas,
                            pecas_troca, pecas_liquidas, ticket_medio, pa, pm, atualizado_em, ordem)
  left join public.funcionarios f on f.id = m.funcionario_id;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'vendas_periodo', 'ok', v_n, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object('data_inicio', v_inicio, 'data_fim', v_fim, 'linhas', v_linhas),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1, 'vendas_atualizado_em', v_atualizado)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- rene_vendas_comparativo — store totals for the same window across years
-- (same windows as the Portal comparison: weekday-aligned for 'hoje').
-- -----------------------------------------------------------------------------
create or replace function public.rene_vendas_comparativo(
  p_periodo text default null,
  p_incluir_hoje boolean default true,
  p_anos integer default 4
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_params jsonb := jsonb_build_object('periodo', left(p_periodo, 20), 'incluir_hoje', p_incluir_hoje, 'anos', p_anos);
  v_janelas jsonb;
  v_n integer;
  v_atualizado timestamptz;
begin
  select * into v_auth from public.api_autorizar('vendas_comparativo');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  if p_periodo is null or p_periodo not in ('hoje', 'mes', 'ano', 'ultimos_12_meses')
     or p_incluir_hoje is null or p_anos is null or p_anos not between 1 and 10 then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'vendas_comparativo', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'anos_atras', j.anos_atras,
           'data_inicio', j.data_inicio,
           'data_fim', j.data_fim,
           'venda_liquida', t.venda_liquida,
           'tickets', t.tickets,
           'pecas_liquidas', t.pecas_liquidas,
           'ticket_medio', t.ticket_medio,
           'pa', t.pa,
           'pm', t.pm
         ) order by j.anos_atras desc), '[]'::jsonb),
         count(*)::integer,
         max(t.atualizado_em)
  into v_janelas, v_n, v_atualizado
  from public.resolver_janelas_comparativo(p_periodo, p_incluir_hoje, (now() at time zone 'America/Manaus')::date, p_anos) j
  cross join lateral (
    select m.*
    from public.vendas_metricas_intervalo((select c.codigo_filial from public.api_config c where c.id = 1), j.data_inicio, j.data_fim) m
    where m.eh_total
  ) t;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'vendas_comparativo', 'ok', v_n, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object('periodo', p_periodo, 'incluir_hoje', p_incluir_hoje, 'janelas', v_janelas),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1, 'vendas_atualizado_em', v_atualizado)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- rene_atendimentos_resumo — volumes, outcomes and conversion in a window
-- (max 366 days). Store totals, per employee (apelido asc — not a ranking)
-- and outcome counts by category/motive label.
-- -----------------------------------------------------------------------------
create or replace function public.rene_atendimentos_resumo(
  p_data_inicio date default null,
  p_data_fim date default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_inicio date;
  v_fim date;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_total jsonb;
  v_por jsonb;
  v_motivos jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('atendimentos_resumo');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  select r.data_inicio, r.data_fim into v_inicio, v_fim
  from public.api_resolver_intervalo(null, p_data_inicio, p_data_fim, 366) r;
  if v_inicio is null then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'atendimentos_resumo', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select
    jsonb_build_object(
      'atendimentos', coalesce(sum(c.atendimentos), 0),
      'clientes', coalesce(sum(c.clientes), 0),
      'convertidos', coalesce(sum(c.convertidos), 0),
      'nao_convertidos', coalesce(sum(c.clientes - c.convertidos), 0),
      'conversao_percentual', public.api_percentual(coalesce(sum(c.convertidos), 0)::integer, coalesce(sum(c.clientes), 0)::integer)
    ),
    coalesce(jsonb_agg(jsonb_build_object(
      'vendedor', c.apelido,
      'atendimentos', c.atendimentos,
      'clientes', c.clientes,
      'convertidos', c.convertidos,
      'conversao_percentual', public.api_percentual(c.convertidos, c.clientes)
    ) order by c.apelido) filter (where c.id_funcionario is not null), '[]'::jsonb),
    count(*)::integer
  into v_total, v_por, v_n
  from public.api_atendimento_conversao(v_inicio, v_fim) c;

  select coalesce(jsonb_agg(jsonb_build_object('categoria', x.categoria, 'motivo', x.motivo_rotulo, 'quantidade', x.n)
                            order by x.categoria, x.n desc, x.motivo_rotulo), '[]'::jsonb)
  into v_motivos
  from (
    select ac.categoria, ac.motivo_rotulo, count(*)::integer as n
    from public.atendimentos at
    join public.atendimento_clientes ac on ac.id_atendimento = at.id
    where at.status = 'concluido'
      and (at.concluido_em at time zone 'America/Manaus')::date between v_inicio and v_fim
    group by ac.categoria, ac.motivo_rotulo
  ) x;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'atendimentos_resumo', 'ok', v_n, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object('data_inicio', v_inicio, 'data_fim', v_fim, 'loja', v_total,
                                'por_vendedor', v_por, 'resultados', v_motivos),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- rene_desempenho_individual — per employee: sales (mapped sellers) and
-- atendimento conversion side by side, apelido asc. Window max 366 days.
-- -----------------------------------------------------------------------------
create or replace function public.rene_desempenho_individual(
  p_data_inicio date default null,
  p_data_fim date default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_inicio date;
  v_fim date;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_itens jsonb;
  v_n integer;
  v_atualizado timestamptz;
begin
  select * into v_auth from public.api_autorizar('desempenho_individual');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  select r.data_inicio, r.data_fim into v_inicio, v_fim
  from public.api_resolver_intervalo(null, p_data_inicio, p_data_fim, 366) r;
  if v_inicio is null then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'desempenho_individual', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  with v as (
    select m.* from public.vendas_metricas_intervalo((select c.codigo_filial from public.api_config c where c.id = 1), v_inicio, v_fim) m
    where not m.eh_total and not m.eh_outros and m.funcionario_id is not null
  ),
  a as (
    select * from public.api_atendimento_conversao(v_inicio, v_fim)
  ),
  j as (
    select coalesce(v.funcionario_id, a.id_funcionario) as id, v.*, a.atendimentos, a.clientes, a.convertidos
    from v full join a on a.id_funcionario = v.funcionario_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'vendedor', f.apelido::text,
           'venda_liquida', j.venda_liquida,
           'tickets', j.tickets,
           'pecas_liquidas', j.pecas_liquidas,
           'ticket_medio', j.ticket_medio,
           'pa', j.pa,
           'pm', j.pm,
           'atendimentos', coalesce(j.atendimentos, 0),
           'clientes', coalesce(j.clientes, 0),
           'convertidos', coalesce(j.convertidos, 0),
           'conversao_percentual', public.api_percentual(j.convertidos, j.clientes)
         ) order by f.apelido), '[]'::jsonb),
         count(*)::integer,
         max(j.atualizado_em)
  into v_itens, v_n, v_atualizado
  from j
  join public.funcionarios f on f.id = j.id
  where f.cargo not in ('Observador', 'Assistente');

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'desempenho_individual', 'ok', v_n, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object('data_inicio', v_inicio, 'data_fim', v_fim, 'vendedores', v_itens),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1, 'vendas_atualizado_em', v_atualizado)
  );
end;
$$;

revoke all on function public.rene_vendas_periodo(text, date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_vendas_comparativo(text, boolean, integer) from public, anon, authenticated, service_role;
revoke all on function public.rene_atendimentos_resumo(date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_desempenho_individual(date, date) from public, anon, authenticated, service_role;
grant execute on function public.rene_vendas_periodo(text, date, date) to anon;
grant execute on function public.rene_vendas_comparativo(text, boolean, integer) to anon;
grant execute on function public.rene_atendimentos_resumo(date, date) to anon;
grant execute on function public.rene_desempenho_individual(date, date) to anon;

notify pgrst, 'reload schema';

-- ledger entry: same transaction as the migration; commits with it or not at all
do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261204000005' or name = '20261130_501_add_rene_vendas_desempenho') then
    raise exception 'ABORTADO: ledger already holds version 20261204000005 or name 20261130_501_add_rene_vendas_desempenho; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('20261204000005', '20261130_501_add_rene_vendas_desempenho');
commit;
-- ===== END 20261130_501_add_rene_vendas_desempenho.sql =====

-- ===== BEGIN 20261201_101_add_rene_checklist.sql =====
begin;

-- =============================================================================
-- Portal Benvisi API — Slice 4: post-atendimento checklist compliance
-- (read-only, several complementary metrics — deliberately NO single
-- compliance percentage, per the approved decision).
--
-- Every concluded atendimento in the window (Manaus date of concluido_em,
-- responsible employee) is classified into exactly ONE category, from
-- recorded evidence only (definitions: 20260821_001..004, 20260924_001):
--   concluido_no_fechamento        atendimento_checklists row, validado,
--                                  completed by the responsible employee
--                                  (actor null on pre-2026-09-24 rows = self)
--   concluido_pela_gestao          row, validado, actor <> responsible
--   excecao_gestao_sem_validacao   row with checklist_validado = false
--   adiado_resolvido_no_fechamento checklist_pendencias resolved by a later
--                                  atendimento's checklist
--   adiado_resolvido_avulso        resolved by a standalone completion
--   adiado_pendente                pendencia still pending
--   dispensado_verificacao_periodica  no checklist / pendencia and the
--                                  atendimento was sampled NOT mandatory
--                                  under periodic_verification
--   sem_registro                   none of the above (data gap, e.g. history
--                                  before the checklist existed)
-- Complementary metrics: periodic-verification sampling reasons, deferral
-- resolution latency (median / max hours), currently open pendencias per
-- employee, standalone completions, items left unconfirmed in management
-- exceptions, current policy and policy changes in the window (no actor).
--
-- Endpoint: rene_checklist_conformidade (scope 'checklist').
-- Depends on 20261127_101 and 20261130_501 (api_resolver_intervalo).
-- Rollback: supabase/rollback/20261201_101_rene_checklist_ROLLBACK.sql.
-- =============================================================================

insert into public.api_escopos (codigo, descricao) values
  ('checklist', 'Conformidade do checklist pós-atendimento (métricas complementares)');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('checklist_conformidade', 'checklist', array['data_inicio', 'data_fim']);

-- One row per concluded atendimento in the window, classified.
create or replace function public.api_checklist_classificacao(p_data_inicio date, p_data_fim date)
returns table (
  id_atendimento uuid,
  id_funcionario uuid,
  categoria text,
  motivo_decisao text,
  horas_resolucao numeric
)
language sql
stable
set search_path = public, pg_temp
as $$
  select
    a.id,
    a.id_funcionario,
    case
      when ck.id is not null and ck.checklist_validado = false then 'excecao_gestao_sem_validacao'
      when ck.id is not null and ck.id_funcionario_ator is not null and ck.id_funcionario_ator <> a.id_funcionario then 'concluido_pela_gestao'
      when ck.id is not null then 'concluido_no_fechamento'
      when p.id is not null and p.status = 'pending' then 'adiado_pendente'
      when p.id is not null and p.tipo_resolucao = 'checklist_avulso' then 'adiado_resolvido_avulso'
      when p.id is not null then 'adiado_resolvido_no_fechamento'
      when a.checklist_obrigatorio = false then 'dispensado_verificacao_periodica'
      else 'sem_registro'
    end,
    a.checklist_decisao_motivo,
    case when p.status = 'resolved' then round(extract(epoch from (p.resolvido_em - p.adiado_em)) / 3600.0, 1) end
  from public.atendimentos a
  left join public.atendimento_checklists ck on ck.id_atendimento = a.id
  left join public.checklist_pendencias p on p.id_atendimento = a.id
  where a.status = 'concluido'
    and (a.concluido_em at time zone 'America/Manaus')::date between p_data_inicio and p_data_fim;
$$;

revoke all on function public.api_checklist_classificacao(date, date) from public, anon, authenticated, service_role;

create or replace function public.rene_checklist_conformidade(
  p_data_inicio date default null,
  p_data_fim date default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_inicio date;
  v_fim date;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  c_categorias constant text[] := array['concluido_no_fechamento', 'concluido_pela_gestao', 'excecao_gestao_sem_validacao',
    'adiado_resolvido_no_fechamento', 'adiado_resolvido_avulso', 'adiado_pendente',
    'dispensado_verificacao_periodica', 'sem_registro'];
  c_motivos constant text[] := array['sorteio', 'gap_maximo', 'pos_obrigatorio', 'nao_selecionado'];
  v_loja jsonb;
  v_por jsonb;
  v_itens jsonb;
  v_politicas jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('checklist_conformidade');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  select r.data_inicio, r.data_fim into v_inicio, v_fim
  from public.api_resolver_intervalo(null, p_data_inicio, p_data_fim, 366) r;
  if v_inicio is null then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'checklist_conformidade', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  -- One statement: the classification is computed once (materialized CTE)
  -- and reused by every metric.
  with k as materialized (
    select * from public.api_checklist_classificacao(v_inicio, v_fim)
  ),
  emp as (
    select f.id, f.apelido::text as apelido
    from public.funcionarios f
    where f.cargo not in ('Observador', 'Assistente')
      and (exists (select 1 from k where k.id_funcionario = f.id)
           or exists (select 1 from public.checklist_pendencias p where p.id_funcionario = f.id and p.status = 'pending'))
  ),
  itens as (
    select ck.versao, r.value ->> 'codigo' as codigo, min(ci.titulo) as titulo, count(*)::integer as n
    from k
    join public.atendimento_checklists ck on ck.id_atendimento = k.id_atendimento
    cross join lateral jsonb_array_elements(ck.respostas) r
    left join public.atendimento_checklist_itens ci on ci.versao = ck.versao and ci.codigo = r.value ->> 'codigo'
    where k.categoria = 'excecao_gestao_sem_validacao'
      and coalesce((r.value ->> 'concluido')::boolean, false) = false
    group by ck.versao, r.value ->> 'codigo'
  )
  select
    (select count(*)::integer from k),
    jsonb_build_object(
      'atendimentos_concluidos', (select count(*) from k),
      'categorias', (select jsonb_object_agg(cat, (select count(*) from k where k.categoria = cat)) from unnest(c_categorias) cat),
      'verificacao_periodica', (select jsonb_object_agg(mot, (select count(*) from k where k.motivo_decisao = mot)) from unnest(c_motivos) mot),
      'adiamentos_resolvidos', jsonb_build_object(
        'quantidade', (select count(*) from k where k.horas_resolucao is not null),
        'horas_mediana', (select percentile_cont(0.5) within group (order by k.horas_resolucao) from k where k.horas_resolucao is not null),
        'horas_maximo', (select max(k.horas_resolucao) from k)
      ),
      'pendencias_abertas_agora', jsonb_build_object(
        'quantidade', (select count(*) from public.checklist_pendencias p where p.status = 'pending'),
        'horas_mais_antiga', (select round(extract(epoch from (now() - min(p.adiado_em))) / 3600.0, 1)
                              from public.checklist_pendencias p where p.status = 'pending')
      ),
      'checklists_avulsos', (select count(*) from public.checklist_conclusoes_avulsas cv
                             where (cv.completado_em at time zone 'America/Manaus')::date between v_inicio and v_fim)
    ),
    (select coalesce(jsonb_agg(jsonb_build_object(
        'vendedor', e.apelido,
        'atendimentos_concluidos', (select count(*) from k where k.id_funcionario = e.id),
        'categorias', (select jsonb_object_agg(cat, (select count(*) from k where k.id_funcionario = e.id and k.categoria = cat)) from unnest(c_categorias) cat),
        'pendencias_abertas_agora', (select count(*) from public.checklist_pendencias p where p.id_funcionario = e.id and p.status = 'pending'),
        'checklists_avulsos', (select count(*) from public.checklist_conclusoes_avulsas cv
                               where cv.id_funcionario = e.id and (cv.completado_em at time zone 'America/Manaus')::date between v_inicio and v_fim)
      ) order by e.apelido), '[]'::jsonb) from emp e),
    (select coalesce(jsonb_agg(jsonb_build_object('versao', i.versao, 'codigo', i.codigo, 'titulo', i.titulo, 'quantidade', i.n)
                               order by i.n desc, i.versao, i.codigo), '[]'::jsonb) from itens i)
  into v_n, v_loja, v_por, v_itens;

  select coalesce(jsonb_agg(jsonb_build_object('em', e.criado_em, 'anterior', e.politica_anterior, 'nova', e.politica_nova)
                            order by e.criado_em, e.id), '[]'::jsonb)
  into v_politicas
  from public.checklist_policy_eventos e
  where (e.criado_em at time zone 'America/Manaus')::date between v_inicio and v_fim;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'checklist_conformidade', 'ok', v_n, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'data_inicio', v_inicio,
      'data_fim', v_fim,
      'politica_atual', (select c.policy from public.checklist_config c where c.id = 1),
      'mudancas_politica', v_politicas,
      'loja', v_loja,
      'por_vendedor', v_por,
      'itens_nao_confirmados_em_excecoes', v_itens
    ),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1)
  );
end;
$$;

revoke all on function public.rene_checklist_conformidade(date, date) from public, anon, authenticated, service_role;
grant execute on function public.rene_checklist_conformidade(date, date) to anon;

notify pgrst, 'reload schema';

-- ledger entry: same transaction as the migration; commits with it or not at all
do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261204000006' or name = '20261201_101_add_rene_checklist') then
    raise exception 'ABORTADO: ledger already holds version 20261204000006 or name 20261201_101_add_rene_checklist; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('20261204000006', '20261201_101_add_rene_checklist');
commit;
-- ===== END 20261201_101_add_rene_checklist.sql =====

-- ===== BEGIN 20261201_201_add_rene_operacoes.sql =====
begin;

-- =============================================================================
-- Portal Benvisi API — Slice 5: operations (read-only): Escala, attendance
-- check-ins, Lista da Vez, Limpeza, Organização de Estoque and an
-- operational-controls overview.
--
-- Reuse without duplication (same pattern as Slice 1):
--   get_escala_periodo   -> escala_periodo_dados(inicio, fim, pode_ver_gestao)
--   get_lista_vez_estado -> lista_vez_estado_dados()
-- Bodies move VERBATIM minus the employee-session check (the Escala caller
-- now passes the Gestão-visibility decision in). The employee RPCs keep
-- their exact signatures, attributes, grants and behaviour (equivalence
-- asserted in supabase/tests/api_operacoes.sql against verbatim copies).
-- Organização reuses the existing internal estoque_organizacao_linhas_semana.
-- Limpeza mirrors the one-line "requires attention" rule of
-- get_limpeza_gerencial_mes (conflito / sem_candidato / bloqueada /
-- pending on a past day = atrasada).
--
-- René sees Escala with Administrador-equivalent visibility (Gestão group
-- included, approved). Gestão members' shift hours stay withheld exactly as
-- in the Portal. Observador and Assistente never appear (existing predicates).
-- Apelido only; no legal names, employee ids, atendimento ids, actors.
--
-- Endpoints:
--   rene_escala                 scope 'escala'
--   rene_presenca               scope 'escala'
--   rene_lista_vez              scope 'operacoes'
--   rene_limpeza                scope 'operacoes'
--   rene_organizacao            scope 'operacoes'
--   rene_operacoes_controles    scope 'operacoes'
-- Depends on 20261127_101, 20261130_201 (current get_escala_periodo body).
-- Rollback: supabase/rollback/20261201_201_rene_operacoes_ROLLBACK.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Internal data functions (SECURITY INVOKER, no grants).
-- -----------------------------------------------------------------------------
create or replace function public.escala_periodo_dados(p_data_inicio date, p_data_fim date, p_pode_ver_gestao boolean)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable
 set search_path to 'public'
as $function$
declare
  v_pode_ver_gestao boolean := coalesce(p_pode_ver_gestao, false);
begin
  return query
  select
    d.dia::date,
    f.id,
    f.nome::text,
    f.apelido::text,
    case
      when e.status = 'folga' then 'folga'
      when e.status = 'ferias' then 'ferias'
      when e.status = 'trabalho'
        then public.escala_classificar_turno(e.hora_inicio, e.hora_fim, h.abertura, h.fechamento)
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_inicio end as hora_inicio,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_fim end as hora_fim,
    fer.nome as feriado_nome,
    fer.abrangencia as feriado_abrangencia
  from generate_series(p_data_inicio, p_data_fim, interval '1 day') as d(dia)
  cross join public.funcionarios f
  cross join lateral public.loja_horario_do_dia(d.dia::date) h
  left join public.feriados fer on fer.data = d.dia::date
  left join public.escala_publicacoes ep
    on ep.mes_referencia = date_trunc('month', d.dia)::date and ep.ativa = true
  left join public.escala_entradas e
    on e.id_publicacao = ep.id and e.id_funcionario = f.id and e.data = d.dia::date
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.cargo <> 'Observador'
    and f.cargo <> 'Assistente'
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

create or replace function public.lista_vez_estado_dados()
 returns table(id_funcionario uuid, nome text, status text, ordem integer, iniciado_em timestamp with time zone, id_atendimento uuid, id_funcionario_iniciador uuid, prazo_provisorio_em timestamp with time zone)
 language plpgsql
 stable
 set search_path to 'public'
as $function$
declare
  v_dia date;
begin
  v_dia := (now() at time zone 'America/Manaus')::date;
  return query
  select
    f.id_funcionario,
    coalesce(nullif(btrim(fu.apelido::text), ''), fu.nome::text) as nome,
    case
      when f.disponivel then 'disponivel'
      when a.status = 'finalizando' then 'finalizando'
      else 'em_atendimento'
    end as status,
    case when f.disponivel then row_number() over (partition by f.disponivel order by f.posicao asc)::int else null end as ordem,
    case when a.status = 'ativo' then a.iniciado_em else null end as iniciado_em,
    case when a.status in ('ativo', 'finalizando') then a.id else null end as id_atendimento,
    case when a.status = 'ativo' then a.id_funcionario_iniciador else null end as id_funcionario_iniciador,
    case when a.status = 'ativo' then a.iniciado_em + make_interval(
      secs => case when a.id_funcionario_iniciador <> a.id_funcionario then 60 else 20 end
    ) else null end as prazo_provisorio_em
  from public.lista_vez_fila f
  join public.funcionarios fu on fu.id = f.id_funcionario
  left join public.atendimentos a on a.id_funcionario = f.id_funcionario and a.status in ('ativo', 'finalizando')
  where f.dia_manaus = v_dia and f.na_fila = true
  order by f.disponivel desc, f.posicao asc;
end;
$function$;

revoke all on function public.escala_periodo_dados(date, date, boolean) from public, anon, authenticated, service_role;
revoke all on function public.lista_vez_estado_dados() from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 2. Employee RPCs: same signatures/attributes/grants; session check and
--    Gestão-visibility rule unchanged.
-- -----------------------------------------------------------------------------
create or replace function public.get_escala_periodo(p_session_token text, p_data_inicio date, p_data_fim date)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_caller_gestao boolean;
  v_pode_ver_gestao boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_data_fim < p_data_inicio or p_data_fim - p_data_inicio > 31 then
    raise exception using errcode = 'P0001', message = 'INTERVALO_INVALIDO';
  end if;

  select f.escala_grupo_gestao into v_caller_gestao
  from public.funcionarios f
  where f.id = v_ctx.id_funcionario;

  v_pode_ver_gestao := (v_ctx.cargo = 'Administrador' or coalesce(v_caller_gestao, false));

  return query
  select d.data, d.id_funcionario, d.nome, d.apelido, d.secao, d.hora_inicio, d.hora_fim, d.feriado_nome, d.feriado_abrangencia
  from public.escala_periodo_dados(p_data_inicio, p_data_fim, v_pode_ver_gestao) with ordinality as d
  order by d.ordinality;
end;
$function$;

create or replace function public.get_lista_vez_estado(p_session_token text)
 returns table(id_funcionario uuid, nome text, status text, ordem integer, iniciado_em timestamp with time zone, id_atendimento uuid, id_funcionario_iniciador uuid, prazo_provisorio_em timestamp with time zone)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  return query
  select d.id_funcionario, d.nome, d.status, d.ordem, d.iniciado_em, d.id_atendimento, d.id_funcionario_iniciador, d.prazo_provisorio_em
  from public.lista_vez_estado_dados() with ordinality as d
  order by d.ordinality;
end;
$function$;

-- -----------------------------------------------------------------------------
-- 3. API catalog.
-- -----------------------------------------------------------------------------
insert into public.api_escopos (codigo, descricao) values
  ('escala', 'Escala (incluindo o grupo Gestão) e registros de início de atividades'),
  ('operacoes', 'Lista da Vez, Limpeza, Organização de Estoque e controles operacionais');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('escala', 'escala', array['data_inicio', 'data_fim']),
  ('presenca', 'escala', array['data_inicio', 'data_fim']),
  ('lista_vez', 'operacoes', array['data']),
  ('limpeza', 'operacoes', array['data_inicio', 'data_fim']),
  ('organizacao', 'operacoes', array['semana_inicio']),
  ('operacoes_controles', 'operacoes', '{}');

-- Internal: explicit Manaus date window, inicio <= fim <= today + p_futuro_dias,
-- at most p_max_dias days. Returns false when invalid.
create or replace function public.api_janela_valida(p_inicio date, p_fim date, p_max_dias integer, p_futuro_dias integer default 0)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select p_inicio is not null and p_fim is not null and p_inicio <= p_fim
     and p_fim <= (now() at time zone 'America/Manaus')::date + p_futuro_dias
     and p_fim - p_inicio + 1 <= p_max_dias;
$$;

revoke all on function public.api_janela_valida(date, date, integer, integer) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 4. Endpoints.
-- -----------------------------------------------------------------------------

-- Escala: up to 31 days, may extend up to 62 days into the future (published
-- schedules). One row per day per employee, ordered by day then apelido.
create or replace function public.rene_escala(p_data_inicio date default null, p_data_fim date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_itens jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('escala');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  if not public.api_janela_valida(p_data_inicio, p_data_fim, 31, 62) then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'escala', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'data', e.data,
           'vendedor', e.apelido,
           'secao', e.secao,
           'hora_inicio', e.hora_inicio,
           'hora_fim', e.hora_fim,
           'feriado', e.feriado_nome
         ) order by e.data, e.apelido), '[]'::jsonb), count(*)::integer
  into v_itens, v_n
  from public.escala_periodo_dados(p_data_inicio, p_data_fim, true) e;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'escala', 'ok', v_n, v_params);
  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'data_inicio', p_data_inicio, 'data_fim', p_data_fim, 'itens', v_itens,
      'meses_publicados', (select coalesce(jsonb_agg(jsonb_build_object('mes', ep.mes_referencia, 'publicado_em', ep.publicado_em)
                                                     order by ep.mes_referencia), '[]'::jsonb)
                           from public.escala_publicacoes ep
                           where ep.ativa and ep.mes_referencia between date_trunc('month', p_data_inicio)::date and p_data_fim)
    ),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1)
  );
end;
$$;

-- Attendance check-ins ("Iniciar atividades" / turno_presenca): first and
-- last check-in per employee per Manaus day. Up to 31 days, not future.
create or replace function public.rene_presenca(p_data_inicio date default null, p_data_fim date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_itens jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('presenca');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  if not public.api_janela_valida(p_data_inicio, p_data_fim, 31, 0) then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'presenca', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'data', x.dia, 'vendedor', x.apelido, 'primeiro_registro_em', x.primeiro, 'ultimo_registro_em', x.ultimo, 'registros', x.n
         ) order by x.dia, x.apelido), '[]'::jsonb), count(*)::integer
  into v_itens, v_n
  from (
    select (t.checked_in_at at time zone 'America/Manaus')::date as dia, f.apelido::text as apelido,
           min(t.checked_in_at) as primeiro, max(t.checked_in_at) as ultimo, count(*)::integer as n
    from public.turno_presenca t
    join public.funcionarios f on f.id = t.id_funcionario
    where f.cargo not in ('Observador', 'Assistente')
      and (t.checked_in_at at time zone 'America/Manaus')::date between p_data_inicio and p_data_fim
    group by 1, 2
  ) x;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'presenca', 'ok', v_n, v_params);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim, 'itens', v_itens),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

-- Lista da Vez: live state (today only, Portal rules) and the day's
-- membership events (who left/re-entered/was removed — no actor).
create or replace function public.rene_lista_vez(p_data date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_dia date := coalesce(p_data, (now() at time zone 'America/Manaus')::date);
  v_params jsonb := jsonb_build_object('data', p_data);
  v_estado jsonb;
  v_eventos jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('lista_vez');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  if v_dia > v_hoje or v_dia < v_hoje - 366 then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'lista_vez', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  if v_dia = v_hoje then
    select coalesce(jsonb_agg(jsonb_build_object(
             'vendedor', fu.apelido::text, 'status', s.status, 'ordem', s.ordem,
             'em_atendimento_desde', s.iniciado_em
           ) order by s.ordinality), '[]'::jsonb)
    into v_estado
    from public.lista_vez_estado_dados() with ordinality as s
    join public.funcionarios fu on fu.id = s.id_funcionario;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object('em', e.criado_em, 'vendedor', f.apelido::text, 'tipo', e.tipo)
                            order by e.criado_em, e.id), '[]'::jsonb), count(*)::integer
  into v_eventos, v_n
  from public.lista_vez_eventos e
  join public.funcionarios f on f.id = e.id_funcionario
  where e.dia_manaus = v_dia;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'lista_vez', 'ok', coalesce(jsonb_array_length(v_estado), 0) + v_n, v_params);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('data', v_dia, 'estado_atual', v_estado, 'eventos', v_eventos),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

-- Limpeza: assignments and completion in a window (up to 62 days, may
-- include up to 31 future days), summary and open sync failures.
create or replace function public.rene_limpeza(p_data_inicio date default null, p_data_fim date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_itens jsonb;
  v_resumo jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('limpeza');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  if not public.api_janela_valida(p_data_inicio, p_data_fim, 62, 31) then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'limpeza', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  with a as (
    select l.*, f.apelido::text as apelido, fc.apelido::text as concluido_por_apelido,
           (l.data < v_hoje and l.status = 'pendente') as atrasada
    from public.limpeza_atribuicoes l
    left join public.funcionarios f on f.id = l.funcionario_id
    left join public.funcionarios fc on fc.id = l.concluido_por
    where l.data between p_data_inicio and p_data_fim
  )
  select
    coalesce(jsonb_agg(jsonb_build_object(
      'data', a.data, 'turno', a.turno, 'tarefa', a.tarefa, 'vendedor', a.apelido, 'origem', a.origem,
      'status', a.status, 'bloqueada', a.bloqueada, 'atrasada', a.atrasada,
      'requer_atencao', (a.status in ('conflito', 'sem_candidato') or a.bloqueada or a.atrasada),
      'concluido_por', a.concluido_por_apelido, 'concluido_em', a.concluido_em
    ) order by a.data, case a.turno when 'manha' then 0 else 1 end, a.tarefa), '[]'::jsonb),
    jsonb_build_object(
      'total', count(*),
      'concluidas', count(*) filter (where a.status = 'concluida'),
      'pendentes', count(*) filter (where a.status = 'pendente'),
      'atrasadas', count(*) filter (where a.atrasada),
      'conflitos', count(*) filter (where a.status = 'conflito'),
      'sem_candidato', count(*) filter (where a.status = 'sem_candidato'),
      'requer_atencao', count(*) filter (where a.status in ('conflito', 'sem_candidato') or a.bloqueada or a.atrasada)
    ),
    count(*)::integer
  into v_itens, v_resumo, v_n
  from a;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'limpeza', 'ok', v_n, v_params);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim, 'resumo', v_resumo, 'itens', v_itens,
      'falhas_sincronizacao_abertas', (select count(*) from public.limpeza_sync_falhas s where s.resolvido_em is null)),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

-- Organização de Estoque: one week (semana_inicio must be a Sunday), via
-- the existing internal estoque_organizacao_linhas_semana.
create or replace function public.rene_organizacao(p_semana_inicio date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_params jsonb := jsonb_build_object('semana_inicio', p_semana_inicio);
  v_itens jsonb;
  v_resumo jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('organizacao');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  if p_semana_inicio is null or extract(dow from p_semana_inicio) <> 0
     or p_semana_inicio > v_hoje + 7 or p_semana_inicio < v_hoje - 371 then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'organizacao', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select
    coalesce(jsonb_agg(jsonb_build_object(
      'estante', o.numero_estante, 'vendedor', o.funcionario_apelido,
      'prateleiras_concluidas', o.prateleiras_concluidas, 'prateleiras_total', 5,
      'concluida', o.concluido_em is not null, 'concluido_por', o.concluido_por_apelido, 'concluido_em', o.concluido_em
    ) order by o.ordinality), '[]'::jsonb),
    jsonb_build_object(
      'estantes', count(*),
      'estantes_concluidas', count(*) filter (where o.concluido_em is not null),
      'prateleiras_concluidas', coalesce(sum(o.prateleiras_concluidas), 0),
      'prateleiras_total', count(*) * 5
    ),
    count(*)::integer
  into v_itens, v_resumo, v_n
  from public.estoque_organizacao_linhas_semana(p_semana_inicio) with ordinality as o;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'organizacao', 'ok', v_n, v_params);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('semana_inicio', p_semana_inicio, 'resumo', v_resumo, 'itens', v_itens,
      'falhas_sincronizacao_abertas', (select count(*) from public.estoque_organizacao_sync_falhas s where s.resolvido_em is null)),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

-- Operational controls: health/status signals across modules, today.
create or replace function public.rene_operacoes_controles()
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_hoje date := (now() at time zone 'America/Manaus')::date;
  v_dados jsonb;
begin
  select * into v_auth from public.api_autorizar('operacoes_controles');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_dados := jsonb_build_object(
    'data', v_hoje,
    'estoque_atualizado_em', (select f.concluido_em from public.estoque_freshness_atual() f),
    'escala', jsonb_build_object(
      'mes_atual_publicado', exists (select 1 from public.escala_publicacoes ep where ep.ativa and ep.mes_referencia = date_trunc('month', v_hoje)::date),
      'proximo_mes_publicado', exists (select 1 from public.escala_publicacoes ep where ep.ativa and ep.mes_referencia = (date_trunc('month', v_hoje) + interval '1 month')::date)
    ),
    'lista_vez', jsonb_build_object(
      'na_fila', (select count(*) from public.lista_vez_fila f where f.dia_manaus = v_hoje and f.na_fila),
      'disponiveis', (select count(*) from public.lista_vez_fila f where f.dia_manaus = v_hoje and f.na_fila and f.disponivel)
    ),
    'presenca_hoje', (select count(distinct t.id_funcionario) from public.turno_presenca t
                      join public.funcionarios fu on fu.id = t.id_funcionario
                      where fu.cargo not in ('Observador', 'Assistente')
                        and (t.checked_in_at at time zone 'America/Manaus')::date = v_hoje),
    'limpeza_hoje', jsonb_build_object(
      'total', (select count(*) from public.limpeza_atribuicoes l where l.data = v_hoje),
      'concluidas', (select count(*) from public.limpeza_atribuicoes l where l.data = v_hoje and l.status = 'concluida'),
      'requer_atencao', (select count(*) from public.limpeza_atribuicoes l where l.data <= v_hoje and l.data >= v_hoje - 30
                         and (l.status in ('conflito', 'sem_candidato') or l.bloqueada or (l.data < v_hoje and l.status = 'pendente')))
    ),
    'checklist', jsonb_build_object(
      'politica_atual', (select c.policy from public.checklist_config c where c.id = 1),
      'pendencias_abertas', (select count(*) from public.checklist_pendencias p where p.status = 'pending')
    ),
    'falhas_sincronizacao_abertas', jsonb_build_object(
      'limpeza', (select count(*) from public.limpeza_sync_falhas s where s.resolvido_em is null),
      'organizacao', (select count(*) from public.estoque_organizacao_sync_falhas s where s.resolvido_em is null)
    )
  );

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'operacoes_controles', 'ok', 1);
  return jsonb_build_object('ok', true, 'dados', v_dados, 'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

revoke all on function public.rene_escala(date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_presenca(date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_lista_vez(date) from public, anon, authenticated, service_role;
revoke all on function public.rene_limpeza(date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_organizacao(date) from public, anon, authenticated, service_role;
revoke all on function public.rene_operacoes_controles() from public, anon, authenticated, service_role;
grant execute on function public.rene_escala(date, date) to anon;
grant execute on function public.rene_presenca(date, date) to anon;
grant execute on function public.rene_lista_vez(date) to anon;
grant execute on function public.rene_limpeza(date, date) to anon;
grant execute on function public.rene_organizacao(date) to anon;
grant execute on function public.rene_operacoes_controles() to anon;

notify pgrst, 'reload schema';

-- ledger entry: same transaction as the migration; commits with it or not at all
do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261204000007' or name = '20261201_201_add_rene_operacoes') then
    raise exception 'ABORTADO: ledger already holds version 20261204000007 or name 20261201_201_add_rene_operacoes; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('20261204000007', '20261201_201_add_rene_operacoes');
commit;
-- ===== END 20261201_201_add_rene_operacoes.sql =====

-- ===== BEGIN 20261201_301_add_rene_embalagens_treinamentos.sql =====
begin;

-- =============================================================================
-- Portal Benvisi API — Slice 6: packaging counts and training progress
-- (read-only).
--
-- Packaging: reviewed counts (status 'revisada', as in the Administrador
-- "Histórico" — get_contagem_historico), per-item totals with the Portal's
-- definition from get_contagem_detalhe:
--   total_unidades = pacotes_fechados * unidades_por_pacote + unidades_avulsas
-- The employee free-text observação is NOT returned.
-- Training: published modules (current published version) and, per active
-- employee (Observador/Assistente excluded), the most recent attempt per
-- module (OPEN DECISION D6.1: an attempt on an older version is reported
-- with versao_atual = false rather than counted as current completion).
-- Scenario answers are not returned.
--
-- Endpoints:
--   rene_embalagens     scope 'embalagens'
--   rene_treinamentos   scope 'treinamentos'
-- Depends on 20261127_101, 20261130_501 (api_resolver_intervalo).
-- Rollback: supabase/rollback/20261201_301_rene_embalagens_treinamentos_ROLLBACK.sql.
-- =============================================================================

insert into public.api_escopos (codigo, descricao) values
  ('embalagens', 'Contagens de embalagens revisadas e histórico'),
  ('treinamentos', 'Módulos de treinamento publicados e progresso por funcionário');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('embalagens', 'embalagens', array['data_inicio', 'data_fim']),
  ('treinamentos', 'treinamentos', '{}');

-- Reviewed packaging counts with reviewed_at (Manaus date) in the window
-- (max 366 days), newest first, at most 100 counts, plus the number of
-- counts awaiting review.
create or replace function public.rene_embalagens(p_data_inicio date default null, p_data_fim date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_inicio date;
  v_fim date;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_contagens jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('embalagens');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  select r.data_inicio, r.data_fim into v_inicio, v_fim
  from public.api_resolver_intervalo(null, p_data_inicio, p_data_fim, 366) r;
  if v_inicio is null then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'embalagens', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(x.item order by x.revisada_em desc, x.id), '[]'::jsonb), count(*)::integer
  into v_contagens, v_n
  from (
    select c.id, c.revisada_em, jsonb_build_object(
      'submetido_em', c.submetido_em,
      'submetido_por', f.apelido::text,
      'revisada_em', c.revisada_em,
      'revisada_por', rf.apelido::text,
      'itens', (select coalesce(jsonb_agg(jsonb_build_object(
                  'familia', cei.familia, 'tamanho', cei.tamanho, 'rotulo', cei.rotulo,
                  'unidades_por_pacote', cei.unidades_por_pacote,
                  'pacotes_fechados', ci.pacotes_fechados, 'unidades_avulsas', ci.unidades_avulsas,
                  'total_unidades', (ci.pacotes_fechados::bigint * cei.unidades_por_pacote + ci.unidades_avulsas)::bigint
                ) order by cei.ordem_exibicao, cei.rotulo), '[]'::jsonb)
                from public.contagem_itens ci
                join public.contagem_embalagem_itens cei on cei.id = ci.id_item
                where ci.id_contagem = c.id)
    ) as item
    from public.contagens c
    join public.funcionarios f on f.id = c.submetido_por
    left join public.funcionarios rf on rf.id = c.revisada_por
    where c.status = 'revisada'
      and (c.revisada_em at time zone 'America/Manaus')::date between v_inicio and v_fim
    order by c.revisada_em desc, c.id
    limit 100
  ) x;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'embalagens', 'ok', v_n, v_params);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('data_inicio', v_inicio, 'data_fim', v_fim, 'contagens', v_contagens, 'quantidade', v_n,
      'pendentes_revisao', (select count(*) from public.contagens c where c.status = 'pendente_revisao')),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

-- Training: published modules and per-employee progress (latest attempt).
create or replace function public.rene_treinamentos()
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_modulos jsonb;
  v_progresso jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('treinamentos');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  with modulos as (
    select m.id, m.slug, m.ordem_exibicao, v.id as id_versao, v.versao, v.titulo, v.duracao_estimada_min, v.publicado_em
    from public.treinamento_modulos m
    join lateral (
      select tv.* from public.treinamento_versoes tv
      where tv.id_modulo = m.id and tv.status = 'publicada'
      order by tv.versao desc limit 1
    ) v on true
    where m.arquivado_em is null
  ),
  emp as (
    select f.id, f.apelido::text as apelido
    from public.funcionarios f
    where f.is_active and f.cargo not in ('Observador', 'Assistente')
  ),
  ultima as (
    select distinct on (p.id_funcionario, p.id_modulo)
      p.id_funcionario, p.id_modulo, p.id_versao, p.tentativa, p.status, p.iniciado_em, p.concluido_em
    from public.treinamento_progresso p
    order by p.id_funcionario, p.id_modulo, p.iniciado_em desc, p.tentativa desc
  ),
  grade as (
    select e.apelido, mo.slug, mo.ordem_exibicao, mo.id_versao as versao_publicada_id,
           u.status, u.tentativa, u.iniciado_em, u.concluido_em, tv.versao as versao_tentativa
    from emp e
    cross join modulos mo
    left join ultima u on u.id_funcionario = e.id and u.id_modulo = mo.id
    left join public.treinamento_versoes tv on tv.id = u.id_versao
  )
  select
    (select coalesce(jsonb_agg(jsonb_build_object(
       'modulo', mo.slug, 'titulo', mo.titulo, 'versao_publicada', mo.versao, 'publicado_em', mo.publicado_em,
       'duracao_estimada_min', mo.duracao_estimada_min,
       'concluidos', (select count(*) from grade g where g.slug = mo.slug and g.status = 'concluido'),
       'em_andamento', (select count(*) from grade g where g.slug = mo.slug and g.status = 'em_andamento'),
       'nao_iniciados', (select count(*) from grade g where g.slug = mo.slug and g.status is null)
     ) order by mo.ordem_exibicao, mo.slug), '[]'::jsonb) from modulos mo),
    (select coalesce(jsonb_agg(jsonb_build_object('vendedor', e.apelido, 'modulos', (
       select coalesce(jsonb_agg(jsonb_build_object(
         'modulo', g.slug,
         'status', coalesce(g.status, 'nao_iniciado'),
         'versao', g.versao_tentativa,
         'versao_atual', case when g.status is null then null else g.versao_tentativa = (select mo.versao from modulos mo where mo.slug = g.slug) end,
         'tentativa', g.tentativa,
         'iniciado_em', g.iniciado_em,
         'concluido_em', g.concluido_em
       ) order by g.ordem_exibicao, g.slug), '[]'::jsonb)
       from grade g where g.apelido = e.apelido)
     ) order by e.apelido), '[]'::jsonb) from emp e),
    (select count(*)::integer from grade)
  into v_modulos, v_progresso, v_n;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'treinamentos', 'ok', v_n);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('modulos', v_modulos, 'progresso', v_progresso),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

revoke all on function public.rene_embalagens(date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_treinamentos() from public, anon, authenticated, service_role;
grant execute on function public.rene_embalagens(date, date) to anon;
grant execute on function public.rene_treinamentos() to anon;

notify pgrst, 'reload schema';

-- ledger entry: same transaction as the migration; commits with it or not at all
do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261204000008' or name = '20261201_301_add_rene_embalagens_treinamentos') then
    raise exception 'ABORTADO: ledger already holds version 20261204000008 or name 20261201_301_add_rene_embalagens_treinamentos; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('20261204000008', '20261201_301_add_rene_embalagens_treinamentos');
commit;
-- ===== END 20261201_301_add_rene_embalagens_treinamentos.sql =====

-- ===== BEGIN 20261202_101_enable_rene_prod_provisioning.sql =====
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

-- ledger entry: same transaction as the migration; commits with it or not at all
do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261204000009' or name = '20261202_101_enable_rene_prod_provisioning') then
    raise exception 'ABORTADO: ledger already holds version 20261204000009 or name 20261202_101_enable_rene_prod_provisioning; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('20261204000009', '20261202_101_enable_rene_prod_provisioning');
commit;
-- ===== END 20261202_101_enable_rene_prod_provisioning.sql =====

-- ===== BEGIN 20261203_101_reconcile_machine_identity_guard_coverage.sql =====
-- =============================================================================
-- René API: reconcile machine-identity guard coverage (20261203_101)
-- Requires 20261127_101 (the guard function api_bloquear_identidade_maquina and
-- the trg_bloquear_identidade_maquina triggers). Idempotent; changes no data.
--
-- Why. 20261127_101 installs trg_bloquear_identidade_maquina on every table that
-- has a foreign key to funcionarios, discovered from the catalog AT INSTALL TIME.
-- A table created later (for example produto_imagem_eventos_admin from
-- 20261201_002, when the migrations are built in filename order) is therefore not
-- covered, and the foundation test (B4) reports it. In Production the table
-- already exists when 20261127_101 runs, so it is covered there and this migration
-- changes nothing; it exists so that every installation order ends in the same,
-- fully covered state, and so that a later release can be reconciled by re-running it.
--
-- What it does. For every funcionarios foreign-key column (same selection as the
-- foundation and as supabase/tests/api_maquina_foundation.sql B4: the reserved
-- estoque_termos_busca.sugerido_por and the credential owner api_credenciais are
-- excluded) it makes sure the table's guard trigger names that column. A table
-- without the trigger gets it; a trigger that misses a column is replaced by one
-- that names the union of its columns and the foreign-key columns (never narrower);
-- a table that is already fully covered is left untouched. It ends by failing the
-- migration if any column is still uncovered.
--
-- Rollback: supabase/rollback/20261203_101_reconcile_machine_identity_guard_coverage_ROLLBACK.sql
-- (removes the marker comment only; the guards themselves are a safety property and
-- 20261127_101's rollback removes every one of them).
-- =============================================================================

begin;

do $$
declare
  r record;
  v_existentes text[];
  v_colunas text[];
  v_restantes int;
begin
  if to_regprocedure('public.api_bloquear_identidade_maquina()') is null then
    raise exception 'ABORTADO: 20261127_101 (api_bloquear_identidade_maquina) is not installed';
  end if;

  for r in
    select c.conrelid as oid_tabela,
           c.conrelid::regclass::text as tabela,
           array_agg(distinct a.attname::text) as colunas
    from pg_constraint c
    join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
    where c.contype = 'f'
      and c.confrelid = 'public.funcionarios'::regclass
      and c.conrelid <> 'public.funcionarios'::regclass
      and c.conrelid is distinct from to_regclass('public.api_credenciais')::oid
      and not (c.conrelid is not distinct from to_regclass('public.estoque_termos_busca')::oid and a.attname = 'sugerido_por')
    group by c.conrelid
  loop
    select string_to_array(rtrim(encode(t.tgargs, 'escape'), '\000'), '\000')
      into v_existentes
    from pg_trigger t
    where t.tgrelid = r.oid_tabela and t.tgname = 'trg_bloquear_identidade_maquina' and not t.tgisinternal;

    if v_existentes is not null and r.colunas <@ v_existentes then
      continue;  -- already fully covered
    end if;

    select array_agg(distinct x order by x) into v_colunas
    from unnest(r.colunas || coalesce(v_existentes, '{}'::text[])) x;

    if v_existentes is not null then
      execute format('drop trigger trg_bloquear_identidade_maquina on %s', r.tabela);
    end if;
    execute format(
      'create trigger trg_bloquear_identidade_maquina before insert or update of %s on %s '
      'for each row execute function public.api_bloquear_identidade_maquina(%s)',
      (select string_agg(quote_ident(x), ', ' order by x) from unnest(v_colunas) x),
      r.tabela,
      (select string_agg(quote_literal(x), ', ' order by x) from unnest(v_colunas) x)
    );
  end loop;

  select count(*) into v_restantes
  from pg_constraint c
  join pg_attribute a on a.attrelid = c.conrelid and a.attnum = any(c.conkey)
  where c.contype = 'f'
    and c.confrelid = 'public.funcionarios'::regclass
    and c.conrelid <> 'public.funcionarios'::regclass
    and c.conrelid is distinct from to_regclass('public.api_credenciais')::oid
    and not (c.conrelid is not distinct from to_regclass('public.estoque_termos_busca')::oid and a.attname = 'sugerido_por')
    and not exists (
      select 1 from pg_trigger t
      where t.tgrelid = c.conrelid and t.tgname = 'trg_bloquear_identidade_maquina'
        and a.attname::text = any(string_to_array(rtrim(encode(t.tgargs, 'escape'), '\000'), '\000'))
    );
  if v_restantes > 0 then
    raise exception 'ABORTADO: % funcionarios foreign-key column(s) remain uncovered by the machine-identity guard', v_restantes;
  end if;
end;
$$;

-- Marker for the recovery report: the only effect that proves this migration ran (the coverage
-- itself is already complete in Production before it runs, so it cannot be probed).
comment on function public.api_bloquear_identidade_maquina()
  is 'Machine-identity guard. funcionarios foreign-key coverage reconciled by 20261203_101.';

-- ledger entry: same transaction as the migration; commits with it or not at all
do $registro$
begin
  if exists (select 1 from supabase_migrations.schema_migrations where version = '20261204000010' or name = '20261203_101_reconcile_machine_identity_guard_coverage') then
    raise exception 'ABORTADO: ledger already holds version 20261204000010 or name 20261203_101_reconcile_machine_identity_guard_coverage; this migration is rolled back';
  end if;
end
$registro$;
insert into supabase_migrations.schema_migrations (version, name)
values ('20261204000010', '20261203_101_reconcile_machine_identity_guard_coverage');
commit;
-- ===== END 20261203_101_reconcile_machine_identity_guard_coverage.sql =====

-- Read-only verification of the install (nothing here activates anything).
select (select count(*) from pg_proc where proname like 'rene\_%' and pronamespace = 'public'::regnamespace) as rene_endpoints_esperado_19,
       (select count(*) from public.api_endpoints where ativo) as endpoints_ativos_esperado_19,
       (select count(*) from public.api_escopos) as escopos_esperado_11,
       (select ambiente from public.api_config) as ambiente_esperado_nao_configurado,
       (select count(*) from public.api_credenciais) as credenciais_esperado_0,
       position('PRODUCAO_ESTAGIO_INICIAL' in pg_get_functiondef('public.api_provisionar_credencial(text,text,text[],text,int,text)'::regprocedure)) > 0 as provisionamento_prod_ok,
       (select count(*) from supabase_migrations.schema_migrations l join (values ('20261204000001', '20261127_101_add_api_maquina_foundation'), ('20261204000002', '20261130_201_exclude_assistente_from_escala_periodo'), ('20261204000003', '20261130_301_add_rene_catalogo'), ('20261204000004', '20261130_401_add_rene_termos_busca'), ('20261204000005', '20261130_501_add_rene_vendas_desempenho'), ('20261204000006', '20261201_101_add_rene_checklist'), ('20261204000007', '20261201_201_add_rene_operacoes'), ('20261204000008', '20261201_301_add_rene_embalagens_treinamentos'), ('20261204000009', '20261202_101_enable_rene_prod_provisioning'), ('20261204000010', '20261203_101_reconcile_machine_identity_guard_coverage')) m(v, n) on l.version = m.v and l.name = m.n) as ledger_esperado_10,
       (select count(*) from supabase_migrations.schema_migrations) as ledger_linhas_esperado_108;
