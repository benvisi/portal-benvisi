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

commit;
