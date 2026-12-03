-- =============================================================================
-- Trello #10 follow-up — automatic approval of product images (DISABLED by
-- default) and a durable scoring retry limit.
--
-- 1. Automatic approval: aprovar_candidato_imagem_automatico(candidato_id),
--    service_role only. Nothing about the decision is taken from the caller:
--    the RPC re-validates the verdict stored at scoring time
--    (scoring_notes.policy), the accepted policy versions, high confidence,
--    candidate status and Lacoste identity, the selected images (stored index
--    cross-checked against the stored URL, eligible gallery entry, the same
--    no-person/product-only hard rule as human approval, uncropped primary),
--    and refuses to replace a pending or active publication. It then reuses the
--    human approval's publication queue (produto_imagem_publicacoes/arquivos),
--    so publication and revocation work unchanged.
--
-- 2. Audit: an automatic approval has aprovacao_automatica = true, NO reviewer
--    (revisado_por stays null; no fictitious employee), revisado_em as the
--    approval timestamp, the policy version and a decision reason. The
--    internal observation (revisao_observacao) stays blank. Human approvals
--    keep requiring a real reviewer, exactly as before.
--
-- 3. Safeguards (one config row, no API role can read or write the table):
--    habilitada (kill switch, false), limite_diario (0), categorias_permitidas
--    ('{}') and versoes_politica_aceitas ('{}'). All four must be set before a
--    single automatic approval can happen. The daily cap (America/Sao_Paulo
--    day) is enforced under a global transaction lock, so concurrent callers
--    cannot exceed it. Changing the config is a deliberate SQL operation by
--    the database owner; there is no RPC that enables it.
--
-- 4. Durable scoring retry limit: pontuacao_tentativas on the candidate.
--    The worker reserves an attempt BEFORE any paid call
--    (iniciar_tentativa_pontuacao, refused at 3), so interrupted or concurrent
--    runs cannot exceed the limit. A successful registrar_pontuacao_candidato
--    resets it; a systemic credit/auth outage is refunded
--    (encerrar_tentativa_pontuacao 'falha_sistemica'). Exhausted candidates
--    stay 'pendente' for human review. Recovery: redefinir_tentativas_pontuacao.
--    Each reservation is a 15-minute lease with its own id: a second run
--    cannot score the same candidate while the lease is open, and an attempt
--    can be closed (and refunded) only once, by the id it was reserved with.
--
-- 5. Kill switch for queued work: while habilitada = false, publications of
--    automatically approved candidates are held (not listed for the
--    publication worker, and activation refuses them). They resume when
--    re-enabled, or an employee revokes them. Human-approved publications are
--    never affected.
--
-- Access model unchanged: RLS on, zero policies, no new table grants. New
-- functions are SECURITY DEFINER with an empty search_path and are granted
-- to service_role only.
--
-- Rollback (only while no automatic approval exists):
--   drop function public.aprovar_candidato_imagem_automatico(uuid);
--   drop function public.get_aprovacao_automatica_status();
--   drop function public.iniciar_tentativa_pontuacao(uuid);
--   drop function public.encerrar_tentativa_pontuacao(uuid, uuid, text, text);
--   drop function public.produto_imagem_aprovacao_automatica_ativa();
--   re-create listar_publicacoes_imagem_pendentes from 20261103_001 and
--     ativar_publicacao_imagem from 20261030_001;
--   drop function public.redefinir_tentativas_pontuacao(uuid);
--   drop table public.produto_imagem_aprovacao_automatica_config;
--   drop function public.produto_imagem_aprovacao_config_touch();
--   re-create registrar_pontuacao_candidato from 20261007_002;
--   alter table public.produto_imagem_candidatos drop constraint
--     produto_imagem_candidatos_revisor_check, drop constraint
--     produto_imagem_candidatos_aprovacao_automatica_check, add check
--     ((status = 'pendente') = (revisado_por is null)), drop column
--     aprovacao_automatica, aprovacao_politica_versao, aprovacao_motivo,
--     pontuacao_tentativas, pontuacao_ultima_tentativa_em, pontuacao_ultimo_erro,
--     pontuacao_tentativa_id, pontuacao_tentativa_expira_em;
-- =============================================================================

begin;

-- -----------------------------------------------------------------------------
-- Candidate columns
-- -----------------------------------------------------------------------------
alter table public.produto_imagem_candidatos
  add column aprovacao_automatica boolean not null default false,
  add column aprovacao_politica_versao text,
  add column aprovacao_motivo text,
  add column pontuacao_tentativas integer not null default 0,
  add column pontuacao_ultima_tentativa_em timestamptz,
  add column pontuacao_ultimo_erro text,
  add column pontuacao_tentativa_id uuid,
  add column pontuacao_tentativa_expira_em timestamptz;

-- Replace "(status = 'pendente') = (revisado_por is null)" (unnamed, from
-- 20261007_001): an automatic approval is the one non-pending state without a
-- reviewer. Located by definition so the generated name does not matter.
do $drop$
declare
  v_names text[];
begin
  select pg_catalog.array_agg(c.conname) into v_names
    from pg_catalog.pg_constraint c
   where c.conrelid = 'public.produto_imagem_candidatos'::regclass
     and c.contype = 'c'
     and pg_catalog.pg_get_constraintdef(c.oid) = 'CHECK (((status = ''pendente''::text) = (revisado_por IS NULL)))';
  if pg_catalog.cardinality(v_names) is distinct from 1 then
    raise exception 'expected exactly one revisado_por check constraint, found %', v_names;
  end if;
  execute pg_catalog.format('alter table public.produto_imagem_candidatos drop constraint %I', v_names[1]);
end
$drop$;

alter table public.produto_imagem_candidatos
  add constraint produto_imagem_candidatos_revisor_check check (
    case
      when status = 'pendente' then revisado_por is null and not aprovacao_automatica
      when aprovacao_automatica then status = 'aprovado' and revisado_por is null
      else revisado_por is not null
    end
  ),
  add constraint produto_imagem_candidatos_aprovacao_automatica_check check (
    aprovacao_automatica = (aprovacao_politica_versao is not null)
    and aprovacao_automatica = (aprovacao_motivo is not null)
    and (not aprovacao_automatica or revisao_observacao is null)
  ),
  add constraint produto_imagem_candidatos_pontuacao_tentativas_check check (
    pontuacao_tentativas between 0 and 3
  ),
  add constraint produto_imagem_candidatos_pontuacao_lease_check check (
    (pontuacao_tentativa_id is null) = (pontuacao_tentativa_expira_em is null)
  );

-- Daily-cap count.
create index produto_imagem_candidatos_aprov_auto_idx
  on public.produto_imagem_candidatos (revisado_em)
  where aprovacao_automatica;

-- -----------------------------------------------------------------------------
-- Configuration: a single row, disabled by default.
-- -----------------------------------------------------------------------------
create table public.produto_imagem_aprovacao_automatica_config (
  id boolean primary key default true check (id),
  habilitada boolean not null default false,
  limite_diario integer not null default 0 check (limite_diario between 0 and 500),
  categorias_permitidas text[] not null default '{}' check (
    categorias_permitidas <@ array['sneaker', 'cap', 'polo', 'tshirt', 'pants', 'shirt',
                                   'accessory', 'other']::text[]
  ),
  versoes_politica_aceitas text[] not null default '{}',
  atualizado_em timestamptz not null default now()
);

alter table public.produto_imagem_aprovacao_automatica_config enable row level security;
revoke all on public.produto_imagem_aprovacao_automatica_config
  from public, anon, authenticated, service_role;

insert into public.produto_imagem_aprovacao_automatica_config (id) values (true);

create or replace function public.produto_imagem_aprovacao_config_touch()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.atualizado_em := pg_catalog.now();
  return new;
end;
$$;

revoke all on function public.produto_imagem_aprovacao_config_touch()
  from public, anon, authenticated, service_role;

create trigger produto_imagem_aprovacao_config_touch
  before update on public.produto_imagem_aprovacao_automatica_config
  for each row execute function public.produto_imagem_aprovacao_config_touch();

-- -----------------------------------------------------------------------------
-- Automatic approval
-- -----------------------------------------------------------------------------

-- Start of the current America/Sao_Paulo day, for the daily cap.
create or replace function public.produto_imagem_inicio_dia_operacional()
returns timestamptz
language sql
stable
set search_path = ''
as $$
  select pg_catalog.date_trunc('day', pg_catalog.now() at time zone 'America/Sao_Paulo')
           at time zone 'America/Sao_Paulo';
$$;

revoke all on function public.produto_imagem_inicio_dia_operacional()
  from public, anon, authenticated, service_role;

create or replace function public.aprovar_candidato_imagem_automatico(p_candidato_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_cfg public.produto_imagem_aprovacao_automatica_config%rowtype;
  v_produto text;
  v_cor text;
  v_c public.produto_imagem_candidatos%rowtype;
  v_notes jsonb;
  v_pol jsonb;
  v_ip integer;
  v_is integer;
  v_url_p text;
  v_url_s text;
  v_usadas integer;
  v_pub uuid;
begin
  -- Global lock first (then the per-colour lock): serialises the daily cap.
  -- Nothing else takes this lock, and nothing takes it after a colour lock,
  -- so the lock order cannot deadlock with human approval or activation.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('produto_imagem:aprovacao_automatica', 0));

  select * into v_cfg from public.produto_imagem_aprovacao_automatica_config where id for share;
  if not found or not v_cfg.habilitada then
    raise exception using errcode = 'P0001', message = 'APROVACAO_AUTOMATICA_DESATIVADA';
  end if;

  select c.produto, c.cor_codigo into v_produto, v_cor
    from public.produto_imagem_candidatos c where c.id = p_candidato_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'CANDIDATO_NAO_ENCONTRADO';
  end if;

  perform public.produto_imagem_lock(v_produto, v_cor);

  select * into v_c from public.produto_imagem_candidatos c where c.id = p_candidato_id for update;

  -- Idempotent: a repeated call for an already auto-approved candidate returns
  -- its publication and changes nothing (and does not count against the cap).
  if v_c.status = 'aprovado' and v_c.aprovacao_automatica then
    select p.id into v_pub from public.produto_imagem_publicacoes p where p.candidato_id = v_c.id;
    return v_pub;
  end if;
  if v_c.status <> 'pendente' then
    raise exception using errcode = 'P0001', message = 'TRANSICAO_INVALIDA';
  end if;

  -- Same identity rules as human approval.
  if v_c.verification_ok is not true
     or v_c.lacoste_pid is distinct from v_c.produto
     or v_c.lacoste_color_id is distinct from v_c.cor_codigo then
    raise exception using errcode = 'P0001', message = 'IDENTIDADE_NAO_VERIFICADA';
  end if;
  if v_c.produto !~ '^[A-Za-z0-9-]+$' or v_c.cor_codigo !~ '^[A-Za-z0-9-]+$' then
    raise exception using errcode = 'P0001', message = 'IDENTIDADE_INVALIDA';
  end if;

  -- Stored verdict.
  v_notes := v_c.scoring_notes;
  if v_notes is null or pg_catalog.jsonb_typeof(v_notes) <> 'object' then
    raise exception using errcode = 'P0001', message = 'SEM_PONTUACAO';
  end if;
  v_pol := v_notes -> 'policy';
  if v_pol is null or pg_catalog.jsonb_typeof(v_pol) <> 'object'
     or (v_pol ->> 'decision') is distinct from 'auto_approve' then
    raise exception using errcode = 'P0001', message = 'VEREDITO_NAO_AUTOMATICO';
  end if;
  if pg_catalog.jsonb_typeof(v_pol -> 'reasons') is distinct from 'array'
     or pg_catalog.jsonb_array_length(v_pol -> 'reasons') <> 0 then
    raise exception using errcode = 'P0001', message = 'VEREDITO_COM_RESSALVAS';
  end if;
  if (v_pol ->> 'version') is null
     or not ((v_pol ->> 'version') = any (v_cfg.versoes_politica_aceitas)) then
    raise exception using errcode = 'P0001', message = 'VERSAO_POLITICA_NAO_ACEITA';
  end if;
  if (v_pol ->> 'category') is null
     or not ((v_pol ->> 'category') = any (v_cfg.categorias_permitidas)) then
    raise exception using errcode = 'P0001', message = 'CATEGORIA_NAO_HABILITADA';
  end if;
  if (v_notes ->> 'confidence') is distinct from 'high' then
    raise exception using errcode = 'P0001', message = 'CONFIANCA_INSUFICIENTE';
  end if;

  -- Selected images: the stored index must point at the stored URL.
  if pg_catalog.jsonb_typeof(v_notes -> 'primary_index') is distinct from 'number'
     or v_c.primary_candidate_url is null then
    raise exception using errcode = 'P0001', message = 'SEM_PRINCIPAL';
  end if;
  v_ip := (v_notes ->> 'primary_index')::integer;
  v_url_p := public.produto_imagem_url_galeria(v_c.gallery_json, v_ip);
  if pg_catalog.regexp_replace(v_url_p, '^https:', '')
     <> pg_catalog.regexp_replace(v_c.primary_candidate_url, '^https:', '') then
    raise exception using errcode = 'P0001', message = 'SELECAO_INCONSISTENTE';
  end if;

  if v_c.secondary_candidate_url is not null then
    if pg_catalog.jsonb_typeof(v_notes -> 'secondary_index') is distinct from 'number' then
      raise exception using errcode = 'P0001', message = 'SELECAO_INCONSISTENTE';
    end if;
    v_is := (v_notes ->> 'secondary_index')::integer;
    if v_is = v_ip then
      raise exception using errcode = 'P0001', message = 'INDICE_INVALIDO';
    end if;
    v_url_s := public.produto_imagem_url_galeria(v_c.gallery_json, v_is);
    if v_url_s = v_url_p
       or pg_catalog.regexp_replace(v_url_s, '^https:', '')
          <> pg_catalog.regexp_replace(v_c.secondary_candidate_url, '^https:', '') then
      raise exception using errcode = 'P0001', message = 'SELECAO_INCONSISTENTE';
    end if;
  elsif v_notes ? 'secondary_index' and pg_catalog.jsonb_typeof(v_notes -> 'secondary_index') <> 'null' then
    raise exception using errcode = 'P0001', message = 'SELECAO_INCONSISTENTE';
  end if;

  -- Hard rule shared with human approval (no person, product-only).
  if not public.produto_imagem_elegivel(v_notes, v_ip)
     or (v_is is not null and not public.produto_imagem_elegivel(v_notes, v_is)) then
    raise exception using errcode = 'P0001', message = 'IMAGEM_NAO_ELEGIVEL_PESSOA_OU_AVALIACAO_AUSENTE';
  end if;
  -- Automatic only: the primary must show the whole product, uncropped.
  if not exists (
    select 1 from pg_catalog.jsonb_array_elements(
                    case when pg_catalog.jsonb_typeof(v_notes -> 'images') = 'array'
                         then v_notes -> 'images' else '[]'::jsonb end) e
     where (e ->> 'index') = v_ip::text
       and (e ->> 'shows_full_product') = 'true'
       and (e ->> 'is_crop_or_detail') = 'false') then
    raise exception using errcode = 'P0001', message = 'PRINCIPAL_RECORTADA_OU_INCOMPLETA';
  end if;

  -- Never replaces images that are live or already queued: humans decide that.
  if exists (select 1 from public.produto_imagem_publicacoes p
              where p.produto = v_c.produto and p.cor_codigo = v_c.cor_codigo
                and p.status in ('pendente', 'ativa')) then
    raise exception using errcode = 'P0001', message = 'PUBLICACAO_EXISTENTE';
  end if;

  select pg_catalog.count(*) into v_usadas
    from public.produto_imagem_candidatos c
   where c.aprovacao_automatica
     and c.revisado_em >= public.produto_imagem_inicio_dia_operacional();
  if v_usadas >= v_cfg.limite_diario then
    raise exception using errcode = 'P0001', message = 'LIMITE_DIARIO_ATINGIDO';
  end if;

  v_pub := pg_catalog.gen_random_uuid();

  update public.produto_imagem_candidatos
     set status = 'aprovado',
         revisado_por = null,
         revisado_em = pg_catalog.now(),
         final_primary_url = v_url_p,
         final_secondary_url = v_url_s,
         revisao_observacao = null,
         aprovacao_automatica = true,
         aprovacao_politica_versao = v_pol ->> 'version',
         aprovacao_motivo = pg_catalog.format(
           'Política %s: aprovação automática (categoria %s, confiança alta, sem ressalvas)',
           v_pol ->> 'version', v_pol ->> 'category')
   where id = v_c.id;

  insert into public.produto_imagem_publicacoes (id, candidato_id, produto, cor_codigo)
  values (v_pub, v_c.id, v_c.produto, v_c.cor_codigo);

  insert into public.produto_imagem_publicacao_arquivos (publicacao_id, slot, source_url, storage_path)
  values (v_pub, 'principal', v_url_p,
          v_c.produto || '/' || v_c.cor_codigo || '/' || v_pub::text || '/principal.webp');

  if v_url_s is not null then
    insert into public.produto_imagem_publicacao_arquivos (publicacao_id, slot, source_url, storage_path)
    values (v_pub, 'secundaria', v_url_s,
            v_c.produto || '/' || v_c.cor_codigo || '/' || v_pub::text || '/secundaria.webp');
  end if;

  return v_pub;
end;
$$;

-- Read-only status for the worker (dry runs, reports). Exposes no candidate data.
create or replace function public.get_aprovacao_automatica_status()
returns table (
  habilitada boolean,
  limite_diario integer,
  usadas_hoje integer,
  categorias_permitidas text[],
  versoes_politica_aceitas text[],
  publicacoes_automaticas_pendentes integer
)
language sql
stable
security definer
set search_path = ''
as $$
  select k.habilitada, k.limite_diario,
         (select pg_catalog.count(*)::integer from public.produto_imagem_candidatos c
           where c.aprovacao_automatica
             and c.revisado_em >= public.produto_imagem_inicio_dia_operacional()),
         k.categorias_permitidas, k.versoes_politica_aceitas,
         (select pg_catalog.count(*)::integer
            from public.produto_imagem_publicacoes p
            join public.produto_imagem_candidatos c on c.id = p.candidato_id
           where p.status = 'pendente' and c.aprovacao_automatica)
    from public.produto_imagem_aprovacao_automatica_config k
   where k.id;
$$;

-- -----------------------------------------------------------------------------
-- Durable scoring retry limit
-- -----------------------------------------------------------------------------

-- Reserves one scoring attempt before any paid call, as a 15-minute lease.
-- Returns the attempt number (1..3) and the attempt id needed to close it.
-- Refuses an exhausted, already-scored or non-pending candidate, and one whose
-- previous attempt is still open (another run is scoring it). An expired
-- lease (interrupted run) stays counted and is replaced.
create or replace function public.iniciar_tentativa_pontuacao(p_candidato_id uuid)
returns table (tentativa integer, tentativa_id uuid)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
  v_id uuid := pg_catalog.gen_random_uuid();
begin
  select c.status, c.scoring_notes, c.pontuacao_tentativas, c.pontuacao_tentativa_id,
         c.pontuacao_tentativa_expira_em into v_c
    from public.produto_imagem_candidatos c where c.id = p_candidato_id for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'CANDIDATO_NAO_ENCONTRADO';
  end if;
  if v_c.status <> 'pendente' then
    raise exception using errcode = 'P0001', message = 'TRANSICAO_INVALIDA';
  end if;
  if v_c.scoring_notes is not null then
    raise exception using errcode = 'P0001', message = 'JA_PONTUADO';
  end if;
  if v_c.pontuacao_tentativa_id is not null and v_c.pontuacao_tentativa_expira_em > pg_catalog.now() then
    raise exception using errcode = 'P0001', message = 'PONTUACAO_EM_ANDAMENTO';
  end if;
  if v_c.pontuacao_tentativas >= 3 then
    raise exception using errcode = 'P0001', message = 'TENTATIVAS_PONTUACAO_ESGOTADAS';
  end if;

  update public.produto_imagem_candidatos
     set pontuacao_tentativas = pontuacao_tentativas + 1,
         pontuacao_ultima_tentativa_em = pg_catalog.now(),
         pontuacao_tentativa_id = v_id,
         pontuacao_tentativa_expira_em = pg_catalog.now() + interval '15 minutes'
   where id = p_candidato_id;
  return query select v_c.pontuacao_tentativas + 1, v_id;
end;
$$;

-- Closes the reserved attempt p_tentativa_id when it did not score: 'falha'
-- keeps it counted; 'falha_sistemica' (Anthropic credits/auth outage) refunds
-- it. Works once per attempt: a second close, or a close with a stale id,
-- raises TENTATIVA_NAO_ABERTA.
create or replace function public.encerrar_tentativa_pontuacao(
  p_candidato_id uuid,
  p_tentativa_id uuid,
  p_resultado text,
  p_erro text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_resultado is null or p_resultado not in ('falha', 'falha_sistemica') then
    raise exception using errcode = 'P0001', message = 'RESULTADO_INVALIDO';
  end if;

  update public.produto_imagem_candidatos
     set pontuacao_tentativas = case when p_resultado = 'falha_sistemica'
                                     then greatest(pontuacao_tentativas - 1, 0)
                                     else pontuacao_tentativas end,
         pontuacao_ultimo_erro = pg_catalog.left(nullif(pg_catalog.btrim(p_erro), ''), 500),
         pontuacao_tentativa_id = null,
         pontuacao_tentativa_expira_em = null
   where id = p_candidato_id
     and status = 'pendente'
     and scoring_notes is null
     and p_tentativa_id is not null
     and pontuacao_tentativa_id = p_tentativa_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'TENTATIVA_NAO_ABERTA';
  end if;
end;
$$;

-- Controlled recovery after the cause was fixed: allows 3 new attempts.
-- Refused while an attempt is in progress.
create or replace function public.redefinir_tentativas_pontuacao(p_candidato_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
begin
  select c.status, c.scoring_notes, c.pontuacao_tentativa_id, c.pontuacao_tentativa_expira_em
    into v_c
    from public.produto_imagem_candidatos c where c.id = p_candidato_id for update;
  if not found or v_c.status <> 'pendente' or v_c.scoring_notes is not null then
    raise exception using errcode = 'P0001', message = 'CANDIDATO_NAO_PENDENTE_SEM_PONTUACAO';
  end if;
  if v_c.pontuacao_tentativa_id is not null and v_c.pontuacao_tentativa_expira_em > pg_catalog.now() then
    raise exception using errcode = 'P0001', message = 'PONTUACAO_EM_ANDAMENTO';
  end if;

  update public.produto_imagem_candidatos
     set pontuacao_tentativas = 0,
         pontuacao_ultimo_erro = null,
         pontuacao_tentativa_id = null,
         pontuacao_tentativa_expira_em = null
   where id = p_candidato_id;
end;
$$;

-- Same as 20261007_002 plus the success reset of the retry counter and lease.
create or replace function public.registrar_pontuacao_candidato(
  p_candidato_id uuid,
  p_primary_url text,
  p_primary_reason text,
  p_secondary_url text,
  p_secondary_reason text,
  p_scoring_notes jsonb,
  p_limitacoes text[]
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_status text;
  v_gallery jsonb;
  v_gallery_urls text[];
begin
  -- Row lock so concurrent scoring of the same candidate serialises.
  select status, gallery_json
    into v_status, v_gallery
    from public.produto_imagem_candidatos
   where id = p_candidato_id
   for update;

  if not found then
    raise exception 'candidato não encontrado' using errcode = 'P0002';
  end if;
  if v_status <> 'pendente' then
    raise exception 'candidato não está pendente (status=%)', v_status using errcode = 'P0001';
  end if;

  if p_primary_url is null and p_secondary_url is not null then
    raise exception 'secundária exige primária' using errcode = '22023';
  end if;
  if p_primary_url is not null and (p_primary_reason is null or pg_catalog.btrim(p_primary_reason) = '') then
    raise exception 'primária exige justificativa' using errcode = '22023';
  end if;
  if p_secondary_url is not null and (p_secondary_reason is null or pg_catalog.btrim(p_secondary_reason) = '') then
    raise exception 'secundária exige justificativa' using errcode = '22023';
  end if;
  if p_secondary_url is not null and p_primary_url = p_secondary_url then
    raise exception 'primária e secundária não podem ser iguais' using errcode = '22023';
  end if;

  select coalesce(pg_catalog.array_agg(pg_catalog.regexp_replace(g ->> 'desktopUrl', '^https:', '')), '{}')
    into v_gallery_urls
    from pg_catalog.jsonb_array_elements(v_gallery) g;

  if p_primary_url is not null
     and not (pg_catalog.regexp_replace(p_primary_url, '^https:', '') = any (v_gallery_urls)) then
    raise exception 'URL primária não pertence à galeria do candidato' using errcode = '22023';
  end if;
  if p_secondary_url is not null
     and not (pg_catalog.regexp_replace(p_secondary_url, '^https:', '') = any (v_gallery_urls)) then
    raise exception 'URL secundária não pertence à galeria do candidato' using errcode = '22023';
  end if;

  update public.produto_imagem_candidatos
     set primary_candidate_url     = p_primary_url,
         primary_candidate_reason  = p_primary_reason,
         secondary_candidate_url   = p_secondary_url,
         secondary_candidate_reason = p_secondary_reason,
         scoring_notes             = p_scoring_notes,
         limitacoes                = coalesce(p_limitacoes, '{}'),
         pontuacao_tentativas      = 0,
         pontuacao_ultimo_erro     = null,
         pontuacao_tentativa_id    = null,
         pontuacao_tentativa_expira_em = null
   where id = p_candidato_id
     and status = 'pendente';
end;
$$;

-- -----------------------------------------------------------------------------
-- Kill switch for queued automatic publications
-- -----------------------------------------------------------------------------

-- True when automatic approval is enabled (queued automatic work may proceed).
create or replace function public.produto_imagem_aprovacao_automatica_ativa()
returns boolean
language sql
stable
set search_path = ''
as $$
  select coalesce((select k.habilitada from public.produto_imagem_aprovacao_automatica_config k
                    where k.id), false);
$$;

revoke all on function public.produto_imagem_aprovacao_automatica_ativa()
  from public, anon, authenticated, service_role;

-- Same as 20261103_001 plus: automatic publications are held while disabled.
create or replace function public.listar_publicacoes_imagem_pendentes(p_limite integer default 5)
returns table (
  publicacao_id uuid,
  candidato_id uuid,
  produto text,
  cor_codigo text,
  tentativas integer,
  arquivos jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_limite is null or p_limite < 1 or p_limite > 20 then
    raise exception using errcode = 'P0001', message = 'LIMITE_INVALIDO';
  end if;

  return query
  select p.id, p.candidato_id, p.produto, p.cor_codigo, p.tentativas,
         (select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
                   'arquivo_id', a.id,
                   'slot', a.slot,
                   'source_url', a.source_url,
                   'storage_path', a.storage_path,
                   'content_sha256', a.content_sha256) order by a.slot)
            from public.produto_imagem_publicacao_arquivos a
           where a.publicacao_id = p.id)
    from public.produto_imagem_publicacoes p
    join public.produto_imagem_candidatos c on c.id = p.candidato_id
   where p.status = 'pendente'
     and c.status = 'aprovado'
     and (not c.aprovacao_automatica or public.produto_imagem_aprovacao_automatica_ativa())
     and p.falha_permanente_em is null
     and (p.proxima_tentativa_em is null or p.proxima_tentativa_em <= pg_catalog.now())
   order by p.criado_em
   limit p_limite;
end;
$$;

-- Same as 20261030_001 plus: refuses an automatic publication while disabled.
create or replace function public.ativar_publicacao_imagem(p_publicacao_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_produto text;
  v_cor text;
  v_status text;
  v_candidato_id uuid;
begin
  select p.produto, p.cor_codigo into v_produto, v_cor
    from public.produto_imagem_publicacoes p where p.id = p_publicacao_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'PUBLICACAO_NAO_ENCONTRADA';
  end if;

  perform public.produto_imagem_lock(v_produto, v_cor);

  select p.status, p.candidato_id into v_status, v_candidato_id
    from public.produto_imagem_publicacoes p where p.id = p_publicacao_id for update;
  if v_status = 'ativa' then
    return;
  end if;
  if v_status <> 'pendente' then
    raise exception using errcode = 'P0001', message = 'PUBLICACAO_NAO_PENDENTE';
  end if;

  if not exists (select 1 from public.produto_imagem_candidatos c
                  where c.id = v_candidato_id and c.status = 'aprovado') then
    raise exception using errcode = 'P0001', message = 'CANDIDATO_NAO_APROVADO';
  end if;
  if exists (select 1 from public.produto_imagem_candidatos c
              where c.id = v_candidato_id and c.aprovacao_automatica)
     and not public.produto_imagem_aprovacao_automatica_ativa() then
    raise exception using errcode = 'P0001', message = 'APROVACAO_AUTOMATICA_DESATIVADA';
  end if;

  if not exists (select 1 from public.produto_imagem_publicacao_arquivos a
                  where a.publicacao_id = p_publicacao_id and a.slot = 'principal')
     or exists (select 1 from public.produto_imagem_publicacao_arquivos a
                 where a.publicacao_id = p_publicacao_id and a.enviado_em is null) then
    raise exception using errcode = 'P0001', message = 'ARQUIVOS_INCOMPLETOS';
  end if;

  update public.produto_imagem_publicacoes
     set status = 'substituida',
         substituida_por = p_publicacao_id,
         encerrado_em = pg_catalog.now(),
         motivo_encerramento = 'Substituída por nova publicação'
   where produto = v_produto and cor_codigo = v_cor and status = 'ativa';

  update public.produto_imagem_publicacoes
     set status = 'ativa',
         publicado_em = pg_catalog.now(),
         ultimo_erro = null,
         ultimo_erro_em = null
   where id = p_publicacao_id;
end;
$$;

-- -----------------------------------------------------------------------------
-- Grants: service_role only. Browser roles get nothing.
-- -----------------------------------------------------------------------------
revoke all on function public.aprovar_candidato_imagem_automatico(uuid) from public, anon, authenticated;
revoke all on function public.get_aprovacao_automatica_status() from public, anon, authenticated;
revoke all on function public.iniciar_tentativa_pontuacao(uuid) from public, anon, authenticated;
revoke all on function public.encerrar_tentativa_pontuacao(uuid, uuid, text, text) from public, anon, authenticated;
revoke all on function public.redefinir_tentativas_pontuacao(uuid) from public, anon, authenticated;
revoke all on function public.registrar_pontuacao_candidato(uuid, text, text, text, text, jsonb, text[]) from public, anon, authenticated;

grant execute on function public.aprovar_candidato_imagem_automatico(uuid) to service_role;
grant execute on function public.get_aprovacao_automatica_status() to service_role;
grant execute on function public.iniciar_tentativa_pontuacao(uuid) to service_role;
grant execute on function public.encerrar_tentativa_pontuacao(uuid, uuid, text, text) to service_role;
grant execute on function public.redefinir_tentativas_pontuacao(uuid) to service_role;
grant execute on function public.registrar_pontuacao_candidato(uuid, text, text, text, text, jsonb, text[]) to service_role;

commit;
