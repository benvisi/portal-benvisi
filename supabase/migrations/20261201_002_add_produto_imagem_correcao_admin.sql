-- =============================================================================
-- Trello #64 — administrator audit and correction of product images.
-- Requires 20261201_001 (automatic approval). Neither is applied anywhere yet.
--
-- 1. Capability: funcionarios.pode_corrigir_imagens_produto (explicit boolean,
--    nobody holds it after this migration; granted per employee by a deliberate
--    data change, same precedent as pode_gerenciar_imagens_produto). Corrective
--    actions require BOTH capabilities. Revocation keeps its existing rule
--    (pode_gerenciar_imagens_produto).
--
-- 2. Corrective actions (browser RPCs, session token, re-checked server-side):
--    * corrigir_selecao_imagem: reopens a decided candidate for a new human
--      selection by creating a NEW pending candidate that copies the already
--      acquired images and stored AI notes (no new paid AI call). The decided
--      candidate and its publication rows are never modified.
--    * solicitar_reaquisicao_imagem: queues the colour for a fresh acquisition
--      by the worker (listar_cores_estoque_sem_imagem lists it first). A
--      pending candidate is closed as 'rejeitado' with the administrator and
--      reason recorded.
--    * aprovar_candidato_imagem_excecao: human approval of image(s) WITHOUT a
--      positive AI evaluation (missing, ambiguous or exhausted scoring). Hard
--      rules are never overridable: Lacoste identity (product/variant), gallery
--      entry of type image on a lacoste.com https URL, and an image the AI
--      flagged as containing a person. The administrator must confirm the
--      selected images show only the product.
--    * revogar_publicacao_imagem: unchanged rule, now also logged.
--
-- 3. No automatic-approval loop: every candidate for a colour that already had
--    one (correction, reacquisition, manual re-acquisition) is marked
--    exige_aprovacao_humana by an insert trigger — independent of the worker —
--    and the automatic approver refuses it (APROVACAO_HUMANA_EXIGIDA); a check
--    constraint makes the combination impossible.
--
-- 4. Audit: produto_imagem_eventos_admin, append-only (trigger), records who,
--    when, why and what changed for every corrective action. Read RPCs expose
--    the review queue by state, an approvals audit list and a per-colour
--    timeline.
--
-- Access model unchanged: RLS on, zero policies, no table grants to any API
-- role. Browser RPCs are granted to anon only (PIN/session model); helpers to
-- nobody.
--
-- Rollback (only while no correction, reacquisition or exception exists):
--   drop the functions created below; re-create get_candidatos_imagem_pendentes
--   and revogar_publicacao_imagem from 20261030_001, listar_cores_estoque_sem_imagem
--   from 20261106_001, aprovar_candidato_imagem_automatico and
--   redefinir_tentativas_pontuacao from 20261201_001; drop trigger
--   produto_imagem_candidato_origem; drop table produto_imagem_eventos_admin
--   (after dropping the candidate FK); drop the candidate constraints and
--   columns origem, candidato_anterior_id, evento_origem_id,
--   exige_aprovacao_humana, aprovacao_excecao; drop column
--   funcionarios.pode_corrigir_imagens_produto.
-- =============================================================================

begin;

-- -----------------------------------------------------------------------------
-- Capability
-- -----------------------------------------------------------------------------
alter table public.funcionarios
  add column pode_corrigir_imagens_produto boolean not null default false;

-- -----------------------------------------------------------------------------
-- Administrator event log (append-only)
-- -----------------------------------------------------------------------------
create table public.produto_imagem_eventos_admin (
  id uuid primary key default gen_random_uuid(),
  criado_em timestamptz not null default now(),
  funcionario_id uuid not null references public.funcionarios(id),
  acao text not null
    check (acao in ('revogacao', 'correcao_selecao', 'reaquisicao', 'aprovacao_excecao')),
  produto text not null,
  cor_codigo text not null,
  candidato_id uuid references public.produto_imagem_candidatos(id),
  publicacao_id uuid references public.produto_imagem_publicacoes(id),
  motivo text not null check (btrim(motivo) <> '' and length(motivo) <= 500),
  detalhes jsonb not null default '{}'::jsonb check (jsonb_typeof(detalhes) = 'object')
);

alter table public.produto_imagem_eventos_admin enable row level security;
revoke all on public.produto_imagem_eventos_admin from public, anon, authenticated, service_role;

create index produto_imagem_eventos_admin_cor_idx
  on public.produto_imagem_eventos_admin (produto, cor_codigo, criado_em);

create or replace function public.produto_imagem_eventos_somente_insercao()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = 'P0001', message = 'HISTORICO_IMUTAVEL';
end;
$$;

create trigger produto_imagem_eventos_admin_imutavel
  before update or delete on public.produto_imagem_eventos_admin
  for each row execute function public.produto_imagem_eventos_somente_insercao();
create trigger produto_imagem_eventos_admin_sem_truncate
  before truncate on public.produto_imagem_eventos_admin
  for each statement execute function public.produto_imagem_eventos_somente_insercao();

-- -----------------------------------------------------------------------------
-- Candidate origin and human-approval requirement
-- -----------------------------------------------------------------------------
alter table public.produto_imagem_candidatos
  add column origem text not null default 'aquisicao',
  add column candidato_anterior_id uuid references public.produto_imagem_candidatos(id),
  add column evento_origem_id uuid references public.produto_imagem_eventos_admin(id),
  add column exige_aprovacao_humana boolean not null default false,
  add column aprovacao_excecao boolean not null default false;

alter table public.produto_imagem_candidatos
  add constraint produto_imagem_candidatos_origem_check check (
    origem in ('aquisicao', 'reaquisicao', 'correcao')
    and (origem = 'aquisicao') = (evento_origem_id is null)
    and (origem = 'aquisicao' or (exige_aprovacao_humana and candidato_anterior_id is not null))
  ),
  -- A correction never spends scoring attempts: without stored notes its
  -- counter sits at the limit, so no worker path can score it.
  add constraint produto_imagem_candidatos_correcao_pontuacao_check check (
    origem <> 'correcao' or scoring_notes is not null or pontuacao_tentativas = 3
  ),
  add constraint produto_imagem_candidatos_aprovacao_humana_check check (
    not (aprovacao_automatica and exige_aprovacao_humana)
  ),
  add constraint produto_imagem_candidatos_excecao_check check (
    not aprovacao_excecao
    or (status = 'aprovado' and not aprovacao_automatica and revisado_por is not null)
  );

-- One candidate per originating event (one fulfilment per reacquisition).
create unique index produto_imagem_candidatos_evento_origem_uidx
  on public.produto_imagem_candidatos (evento_origem_id)
  where evento_origem_id is not null;

-- Existing pending candidates of colours that already had a candidate.
update public.produto_imagem_candidatos c
   set exige_aprovacao_humana = true
 where c.status = 'pendente'
   and exists (select 1 from public.produto_imagem_candidatos o
                where o.produto = c.produto and o.cor_codigo = c.cor_codigo
                  and o.id <> c.id and o.criado_em <= c.criado_em);

-- -----------------------------------------------------------------------------
-- Internal helpers (not executable by any API role)
-- -----------------------------------------------------------------------------

-- Session -> employee id, requiring both image capabilities.
create or replace function public.produto_imagens_exigir_corretor(p_session_token text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_pode boolean;
begin
  v_id := public.produto_imagens_exigir_gestor(p_session_token);
  select f.pode_corrigir_imagens_produto into v_pode
    from public.funcionarios f where f.id = v_id;
  if not coalesce(v_pode, false) then
    raise exception using errcode = 'P0001', message = 'SEM_PERMISSAO_CORRECAO_IMAGENS';
  end if;
  return v_id;
end;
$$;

-- Validated, trimmed reason (1..500 characters) or raises.
create or replace function public.produto_imagem_motivo(p_motivo text)
returns text
language plpgsql
immutable
set search_path = ''
as $$
declare
  v text := nullif(pg_catalog.btrim(p_motivo), '');
begin
  if v is null then
    raise exception using errcode = 'P0001', message = 'MOTIVO_OBRIGATORIO';
  end if;
  if pg_catalog.length(v) > 500 then
    raise exception using errcode = 'P0001', message = 'MOTIVO_MUITO_LONGO';
  end if;
  return v;
end;
$$;

-- True when any stored AI evaluation of the index says it shows a person.
-- Never overridable (same reading as produto_imagem_elegivel).
create or replace function public.produto_imagem_tem_pessoa(p_scoring_notes jsonb, p_indice integer)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select exists (
    select 1 from pg_catalog.jsonb_array_elements(
             case when pg_catalog.jsonb_typeof(p_scoring_notes -> 'images') = 'array'
                  then p_scoring_notes -> 'images' else '[]'::jsonb end) e
     where (e ->> 'index') = p_indice::text
       and (e ->> 'has_person') = 'true');
$$;

-- True when at least one gallery entry is approvable through normal approval.
create or replace function public.produto_imagem_tem_elegivel(p_galeria jsonb, p_scoring_notes jsonb)
returns boolean
language sql
immutable
set search_path = ''
as $$
  select exists (
    select 1 from pg_catalog.jsonb_array_elements(
             case when pg_catalog.jsonb_typeof(p_galeria) = 'array' then p_galeria else '[]'::jsonb end)
             with ordinality g(item, n)
     where (g.item ->> 'type') = 'image'
       and (g.item ->> 'desktopUrl') ~* '^(https:)?//([a-z0-9-]+\.)*lacoste\.com/[^@[:space:]]+$'
       and public.produto_imagem_elegivel(p_scoring_notes, (g.n - 1)::integer));
$$;

-- The open reacquisition request of a colour (no candidate has fulfilled it yet).
create or replace function public.produto_imagem_reaquisicao_pendente(p_produto text, p_cor_codigo text)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select e.id
    from public.produto_imagem_eventos_admin e
   where e.acao = 'reaquisicao'
     and e.produto = p_produto and e.cor_codigo = p_cor_codigo
     and not exists (select 1 from public.produto_imagem_candidatos c where c.evento_origem_id = e.id)
   order by e.criado_em desc
   limit 1;
$$;

-- True when the candidate is the most recent one of its colour: nothing was
-- created after it, and no candidate was derived from it.
create or replace function public.produto_imagem_candidato_mais_recente(p_candidato_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not exists (
    select 1
      from public.produto_imagem_candidatos c
      join public.produto_imagem_candidatos d
        on d.produto = c.produto and d.cor_codigo = c.cor_codigo and d.id <> c.id
     where c.id = p_candidato_id
       and (d.criado_em > c.criado_em or d.candidato_anterior_id = c.id));
$$;

-- Insert trigger: a candidate for a colour that already had one always needs a
-- human decision, whoever inserts it (worker or RPC). A worker insert that
-- fulfils an open reacquisition request is linked to it.
create or replace function public.produto_imagem_candidato_origem()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_anterior uuid;
  v_evento uuid;
begin
  select c.id into v_anterior
    from public.produto_imagem_candidatos c
   where c.produto = new.produto and c.cor_codigo = new.cor_codigo
     and not exists (select 1 from public.produto_imagem_candidatos d
                      where d.candidato_anterior_id = c.id)
   order by c.criado_em desc, c.id desc
   limit 1;

  if v_anterior is null then
    return new;
  end if;

  new.exige_aprovacao_humana := true;
  new.candidato_anterior_id := coalesce(new.candidato_anterior_id, v_anterior);
  if new.origem = 'aquisicao' then
    v_evento := public.produto_imagem_reaquisicao_pendente(new.produto, new.cor_codigo);
    if v_evento is not null then
      new.origem := 'reaquisicao';
      new.evento_origem_id := v_evento;
    end if;
  end if;
  return new;
end;
$$;

create trigger produto_imagem_candidato_origem
  before insert on public.produto_imagem_candidatos
  for each row execute function public.produto_imagem_candidato_origem();

revoke all on function public.produto_imagem_eventos_somente_insercao() from public, anon, authenticated, service_role;
revoke all on function public.produto_imagens_exigir_corretor(text) from public, anon, authenticated, service_role;
revoke all on function public.produto_imagem_motivo(text) from public, anon, authenticated, service_role;
revoke all on function public.produto_imagem_tem_pessoa(jsonb, integer) from public, anon, authenticated, service_role;
revoke all on function public.produto_imagem_tem_elegivel(jsonb, jsonb) from public, anon, authenticated, service_role;
revoke all on function public.produto_imagem_reaquisicao_pendente(text, text) from public, anon, authenticated, service_role;
revoke all on function public.produto_imagem_candidato_mais_recente(uuid) from public, anon, authenticated, service_role;
revoke all on function public.produto_imagem_candidato_origem() from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- Browser read RPCs
-- -----------------------------------------------------------------------------

create or replace function public.get_produto_imagens_permissao_correcao(p_session_token text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ctx record;
  v_pode boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;
  select f.pode_gerenciar_imagens_produto and f.pode_corrigir_imagens_produto into v_pode
    from public.funcionarios f where f.id = v_ctx.id_funcionario;
  return coalesce(v_pode, false);
end;
$$;

-- Review queue with an explicit state per candidate (replaces 20261030_001):
--   pronta               ready for human review (at least one approvable image,
--                        or a correction reopened by an administrator)
--   aguardando_avaliacao not evaluated by the AI yet (NOT a rejection)
--   avaliacao_esgotada   AI evaluation failed 3 times (NOT a rejection)
--   sem_imagem_elegivel  evaluated; no image passed the no-person/product-only rule
drop function public.get_candidatos_imagem_pendentes(text);

create function public.get_candidatos_imagem_pendentes(p_session_token text)
returns table (
  id uuid,
  produto text,
  cor_codigo text,
  lacoste_product_name text,
  lacoste_color_label text,
  resolved_url text,
  galeria jsonb,
  primary_candidate_url text,
  primary_candidate_reason text,
  secondary_candidate_url text,
  secondary_candidate_reason text,
  confianca text,
  avaliacoes_ia jsonb,
  limitacoes text[],
  criado_em timestamptz,
  estado text,
  pontuacao_tentativas integer,
  origem text,
  origem_motivo text,
  exige_aprovacao_humana boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.produto_imagens_exigir_gestor(p_session_token);

  return query
  select c.id, c.produto, c.cor_codigo, c.lacoste_product_name, c.lacoste_color_label,
         c.resolved_url, c.gallery_json,
         c.primary_candidate_url, c.primary_candidate_reason,
         c.secondary_candidate_url, c.secondary_candidate_reason,
         c.scoring_notes ->> 'confidence',
         c.scoring_notes -> 'images',
         c.limitacoes, c.criado_em,
         case
           when c.origem = 'correcao' then 'pronta'
           when c.scoring_notes is null and c.pontuacao_tentativas >= 3 then 'avaliacao_esgotada'
           when c.scoring_notes is null then 'aguardando_avaliacao'
           when not public.produto_imagem_tem_elegivel(c.gallery_json, c.scoring_notes)
             then 'sem_imagem_elegivel'
           else 'pronta'
         end,
         c.pontuacao_tentativas, c.origem,
         (select e.motivo from public.produto_imagem_eventos_admin e where e.id = c.evento_origem_id),
         c.exige_aprovacao_humana
    from public.produto_imagem_candidatos c
   where c.status = 'pendente'
   order by c.criado_em, c.produto, c.cor_codigo;
end;
$$;

-- Approvals audit list, newest first. Filters (all optional): origin
-- ('automatica' | 'humana' | 'excecao'), approval date range (America/Manaus
-- calendar days), AI category and policy version.
create or replace function public.get_aprovacoes_imagem_auditoria(
  p_session_token text,
  p_origem text default null,
  p_de date default null,
  p_ate date default null,
  p_categoria text default null,
  p_versao text default null,
  p_limite integer default 100
)
returns table (
  candidato_id uuid,
  produto text,
  cor_codigo text,
  lacoste_product_name text,
  lacoste_color_label text,
  origem_aprovacao text,
  aprovado_em timestamptz,
  aprovado_por text,
  politica_versao text,
  categoria text,
  aprovacao_motivo text,
  revisao_observacao text,
  final_primary_url text,
  final_secondary_url text,
  candidato_origem text,
  publicacao_id uuid,
  publicacao_status text,
  publicado_em timestamptz,
  publicacao_encerrada_em timestamptz,
  publicacao_motivo_encerramento text,
  mais_recente boolean,
  correcao_em_andamento boolean
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.produto_imagens_exigir_gestor(p_session_token);

  if p_origem is not null and p_origem not in ('automatica', 'humana', 'excecao') then
    raise exception using errcode = 'P0001', message = 'FILTRO_INVALIDO';
  end if;
  if p_limite is null or p_limite < 1 or p_limite > 500
     or (p_de is not null and p_ate is not null and p_de > p_ate) then
    raise exception using errcode = 'P0001', message = 'FILTRO_INVALIDO';
  end if;

  return query
  select c.id, c.produto, c.cor_codigo, c.lacoste_product_name, c.lacoste_color_label,
         case when c.aprovacao_automatica then 'automatica'
              when c.aprovacao_excecao then 'excecao'
              else 'humana' end,
         c.revisado_em,
         (select f.apelido::text from public.funcionarios f where f.id = c.revisado_por),
         coalesce(c.aprovacao_politica_versao, c.scoring_notes -> 'policy' ->> 'version'),
         c.scoring_notes -> 'policy' ->> 'category',
         c.aprovacao_motivo, c.revisao_observacao,
         c.final_primary_url, c.final_secondary_url, c.origem,
         p.id, p.status, p.publicado_em, p.encerrado_em, p.motivo_encerramento,
         public.produto_imagem_candidato_mais_recente(c.id),
         exists (select 1 from public.produto_imagem_candidatos o
                  where o.produto = c.produto and o.cor_codigo = c.cor_codigo
                    and o.status = 'pendente')
           or public.produto_imagem_reaquisicao_pendente(c.produto, c.cor_codigo) is not null
    from public.produto_imagem_candidatos c
    left join public.produto_imagem_publicacoes p on p.candidato_id = c.id
   where c.status = 'aprovado'
     and (p_origem is null
          or (p_origem = 'automatica' and c.aprovacao_automatica)
          or (p_origem = 'excecao' and c.aprovacao_excecao)
          or (p_origem = 'humana' and not c.aprovacao_automatica and not c.aprovacao_excecao))
     and (p_de is null or (c.revisado_em at time zone 'America/Manaus')::date >= p_de)
     and (p_ate is null or (c.revisado_em at time zone 'America/Manaus')::date <= p_ate)
     and (p_categoria is null or (c.scoring_notes -> 'policy' ->> 'category') = p_categoria)
     and (p_versao is null
          or coalesce(c.aprovacao_politica_versao, c.scoring_notes -> 'policy' ->> 'version') = p_versao)
   order by c.revisado_em desc, c.produto, c.cor_codigo
   limit p_limite;
end;
$$;

-- Full timeline of one colour, newest first: acquisitions, decisions,
-- publication changes and administrator actions. Read-only.
create or replace function public.get_historico_imagem_cor(
  p_session_token text,
  p_produto text,
  p_cor_codigo text
)
returns table (
  ocorrido_em timestamptz,
  tipo text,
  funcionario text,
  motivo text,
  candidato_id uuid,
  publicacao_id uuid,
  detalhes jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.produto_imagens_exigir_gestor(p_session_token);

  return query
  select h.ocorrido_em, h.tipo, h.funcionario, h.motivo, h.candidato_id, h.publicacao_id, h.detalhes
    from (
      select c.criado_em as ocorrido_em, 'candidato_' || c.origem as tipo, null::text as funcionario,
             null::text as motivo, c.id as candidato_id, null::uuid as publicacao_id,
             pg_catalog.jsonb_build_object('status', c.status) as detalhes
        from public.produto_imagem_candidatos c
       where c.produto = p_produto and c.cor_codigo = p_cor_codigo
      union all
      select c.revisado_em,
             case when c.status = 'rejeitado' then 'rejeicao'
                  when c.aprovacao_automatica then 'aprovacao_automatica'
                  when c.aprovacao_excecao then 'aprovacao_excecao'
                  else 'aprovacao_humana' end,
             (select f.apelido::text from public.funcionarios f where f.id = c.revisado_por),
             coalesce(c.revisao_observacao, c.aprovacao_motivo), c.id, null::uuid,
             pg_catalog.jsonb_build_object('principal', c.final_primary_url,
                                           'secundaria', c.final_secondary_url,
                                           'politica_versao', c.aprovacao_politica_versao)
        from public.produto_imagem_candidatos c
       where c.produto = p_produto and c.cor_codigo = p_cor_codigo and c.status <> 'pendente'
      union all
      select p.publicado_em, 'publicacao_ativada', null::text, null::text, p.candidato_id, p.id,
             '{}'::jsonb
        from public.produto_imagem_publicacoes p
       where p.produto = p_produto and p.cor_codigo = p_cor_codigo and p.publicado_em is not null
      union all
      -- Revocations logged as events below are not repeated here.
      select p.encerrado_em, 'publicacao_' || p.status,
             (select f.apelido::text from public.funcionarios f where f.id = p.revogado_por),
             p.motivo_encerramento, p.candidato_id, p.id, '{}'::jsonb
        from public.produto_imagem_publicacoes p
       where p.produto = p_produto and p.cor_codigo = p_cor_codigo and p.encerrado_em is not null
         and not exists (select 1 from public.produto_imagem_eventos_admin e
                          where e.publicacao_id = p.id and e.acao = 'revogacao')
      union all
      select e.criado_em, e.acao,
             (select f.apelido::text from public.funcionarios f where f.id = e.funcionario_id),
             e.motivo, e.candidato_id, e.publicacao_id, e.detalhes
        from public.produto_imagem_eventos_admin e
       where e.produto = p_produto and e.cor_codigo = p_cor_codigo
    ) h
   order by h.ocorrido_em desc, h.tipo;
end;
$$;

-- -----------------------------------------------------------------------------
-- Browser corrective RPCs
-- -----------------------------------------------------------------------------

-- Same as 20261030_001 plus the audit event.
create or replace function public.revogar_publicacao_imagem(
  p_session_token text,
  p_publicacao_id uuid,
  p_motivo text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_gestor uuid;
  v_p public.produto_imagem_publicacoes%rowtype;
  v_motivo text;
begin
  v_gestor := public.produto_imagens_exigir_gestor(p_session_token);
  v_motivo := public.produto_imagem_motivo(p_motivo);

  select * into v_p from public.produto_imagem_publicacoes p where p.id = p_publicacao_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'PUBLICACAO_NAO_ENCONTRADA';
  end if;

  perform public.produto_imagem_lock(v_p.produto, v_p.cor_codigo);

  select * into v_p from public.produto_imagem_publicacoes p where p.id = p_publicacao_id for update;
  if v_p.status not in ('ativa', 'pendente') then
    raise exception using errcode = 'P0001', message = 'TRANSICAO_INVALIDA';
  end if;

  update public.produto_imagem_publicacoes
     set status = 'revogada',
         revogado_por = v_gestor,
         encerrado_em = pg_catalog.now(),
         motivo_encerramento = v_motivo
   where id = p_publicacao_id;

  insert into public.produto_imagem_eventos_admin
    (funcionario_id, acao, produto, cor_codigo, candidato_id, publicacao_id, motivo, detalhes)
  values (v_gestor, 'revogacao', v_p.produto, v_p.cor_codigo, v_p.candidato_id, v_p.id, v_motivo,
          pg_catalog.jsonb_build_object('status_anterior', v_p.status));
end;
$$;

-- Reopens a decided candidate (approved or rejected) for a new human
-- selection from the images already acquired. Returns the new candidate id.
create or replace function public.corrigir_selecao_imagem(
  p_session_token text,
  p_candidato_id uuid,
  p_motivo text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid;
  v_motivo text;
  v_c public.produto_imagem_candidatos%rowtype;
  v_pub_id uuid;
  v_pub_status text;
  v_evento uuid;
  v_novo uuid;
begin
  v_admin := public.produto_imagens_exigir_corretor(p_session_token);
  v_motivo := public.produto_imagem_motivo(p_motivo);

  select * into v_c from public.produto_imagem_candidatos c where c.id = p_candidato_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'CANDIDATO_NAO_ENCONTRADO';
  end if;

  perform public.produto_imagem_lock(v_c.produto, v_c.cor_codigo);

  select * into v_c from public.produto_imagem_candidatos c where c.id = p_candidato_id for update;
  if v_c.status not in ('aprovado', 'rejeitado') then
    raise exception using errcode = 'P0001', message = 'TRANSICAO_INVALIDA';
  end if;
  if not public.produto_imagem_candidato_mais_recente(v_c.id)
     or exists (select 1 from public.produto_imagem_candidatos o
                 where o.produto = v_c.produto and o.cor_codigo = v_c.cor_codigo
                   and o.status = 'pendente') then
    raise exception using errcode = 'P0001', message = 'CANDIDATO_NAO_E_O_MAIS_RECENTE';
  end if;
  if public.produto_imagem_reaquisicao_pendente(v_c.produto, v_c.cor_codigo) is not null then
    raise exception using errcode = 'P0001', message = 'REAQUISICAO_PENDENTE';
  end if;
  if v_c.verification_ok is not true
     or v_c.lacoste_pid is distinct from v_c.produto
     or v_c.lacoste_color_id is distinct from v_c.cor_codigo then
    raise exception using errcode = 'P0001', message = 'IDENTIDADE_NAO_VERIFICADA';
  end if;
  if pg_catalog.jsonb_typeof(v_c.gallery_json) is distinct from 'array'
     or pg_catalog.jsonb_array_length(v_c.gallery_json) = 0 then
    raise exception using errcode = 'P0001', message = 'SEM_IMAGENS';
  end if;

  select p.id, p.status into v_pub_id, v_pub_status
    from public.produto_imagem_publicacoes p where p.candidato_id = v_c.id;

  insert into public.produto_imagem_eventos_admin
    (funcionario_id, acao, produto, cor_codigo, candidato_id, publicacao_id, motivo, detalhes)
  values (v_admin, 'correcao_selecao', v_c.produto, v_c.cor_codigo, v_c.id, v_pub_id, v_motivo,
          pg_catalog.jsonb_build_object(
            'status_anterior', v_c.status,
            'principal_anterior', v_c.final_primary_url,
            'secundaria_anterior', v_c.final_secondary_url,
            'publicacao_status', v_pub_status))
  returning id into v_evento;

  insert into public.produto_imagem_candidatos (
    execucao_id, produto, cor_codigo, status, lacoste_pid, lacoste_color_id, lacoste_color_label,
    lacoste_product_name, resolved_url, verification_ok, gallery_json,
    primary_candidate_url, primary_candidate_reason, secondary_candidate_url,
    secondary_candidate_reason, scoring_notes, limitacoes,
    origem, candidato_anterior_id, evento_origem_id, exige_aprovacao_humana, pontuacao_tentativas)
  values (
    v_c.execucao_id, v_c.produto, v_c.cor_codigo, 'pendente', v_c.lacoste_pid, v_c.lacoste_color_id,
    v_c.lacoste_color_label, v_c.lacoste_product_name, v_c.resolved_url, v_c.verification_ok,
    v_c.gallery_json, v_c.primary_candidate_url, v_c.primary_candidate_reason,
    v_c.secondary_candidate_url, v_c.secondary_candidate_reason, v_c.scoring_notes, v_c.limitacoes,
    'correcao', v_c.id, v_evento, true,
    case when v_c.scoring_notes is null then 3 else 0 end)
  returning id into v_novo;

  return v_novo;
end;
$$;

-- Queues the colour for a fresh acquisition. The candidate must be the most
-- recent of its colour; a pending one is closed as rejected. Returns the
-- request (event) id.
create or replace function public.solicitar_reaquisicao_imagem(
  p_session_token text,
  p_candidato_id uuid,
  p_motivo text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid;
  v_motivo text;
  v_c public.produto_imagem_candidatos%rowtype;
  v_evento uuid;
begin
  v_admin := public.produto_imagens_exigir_corretor(p_session_token);
  v_motivo := public.produto_imagem_motivo(p_motivo);

  select * into v_c from public.produto_imagem_candidatos c where c.id = p_candidato_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'CANDIDATO_NAO_ENCONTRADO';
  end if;

  perform public.produto_imagem_lock(v_c.produto, v_c.cor_codigo);

  select * into v_c from public.produto_imagem_candidatos c where c.id = p_candidato_id for update;
  if not public.produto_imagem_candidato_mais_recente(v_c.id) then
    raise exception using errcode = 'P0001', message = 'CANDIDATO_NAO_E_O_MAIS_RECENTE';
  end if;
  if public.produto_imagem_reaquisicao_pendente(v_c.produto, v_c.cor_codigo) is not null then
    raise exception using errcode = 'P0001', message = 'REAQUISICAO_PENDENTE';
  end if;
  -- Identity values are passed to the acquisition worker.
  if v_c.produto !~ '^[A-Za-z0-9-]+$' or v_c.cor_codigo !~ '^[A-Za-z0-9-]+$' then
    raise exception using errcode = 'P0001', message = 'IDENTIDADE_INVALIDA';
  end if;

  if v_c.status = 'pendente' then
    if v_c.pontuacao_tentativa_id is not null and v_c.pontuacao_tentativa_expira_em > pg_catalog.now() then
      raise exception using errcode = 'P0001', message = 'PONTUACAO_EM_ANDAMENTO';
    end if;
    update public.produto_imagem_candidatos
       set status = 'rejeitado',
           revisado_por = v_admin,
           revisado_em = pg_catalog.now(),
           revisao_observacao = pg_catalog.left('Nova aquisição solicitada: ' || v_motivo, 500),
           pontuacao_tentativa_id = null,
           pontuacao_tentativa_expira_em = null
     where id = v_c.id;
  end if;

  insert into public.produto_imagem_eventos_admin
    (funcionario_id, acao, produto, cor_codigo, candidato_id, motivo, detalhes)
  values (v_admin, 'reaquisicao', v_c.produto, v_c.cor_codigo, v_c.id, v_motivo,
          pg_catalog.jsonb_build_object('status_anterior', v_c.status,
                                        'candidato_encerrado', v_c.status = 'pendente'))
  returning id into v_evento;

  return v_evento;
end;
$$;

-- Human approval of image(s) without a positive AI evaluation. Hard rules are
-- enforced exactly as in aprovar_candidato_imagem except the AI-evaluation
-- requirement, which the administrator replaces with an explicit
-- product-only confirmation. Returns the new publication id.
create or replace function public.aprovar_candidato_imagem_excecao(
  p_session_token text,
  p_candidato_id uuid,
  p_indice_principal integer,
  p_indice_secundaria integer,
  p_motivo text,
  p_confirmo_somente_produto boolean
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid;
  v_motivo text;
  v_c public.produto_imagem_candidatos%rowtype;
  v_url_p text;
  v_url_s text;
  v_sem integer[] := '{}';
  v_canceladas uuid[];
  v_pub uuid := pg_catalog.gen_random_uuid();
begin
  v_admin := public.produto_imagens_exigir_corretor(p_session_token);
  v_motivo := public.produto_imagem_motivo(p_motivo);

  select * into v_c from public.produto_imagem_candidatos c where c.id = p_candidato_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'CANDIDATO_NAO_ENCONTRADO';
  end if;

  perform public.produto_imagem_lock(v_c.produto, v_c.cor_codigo);

  select * into v_c from public.produto_imagem_candidatos c where c.id = p_candidato_id for update;
  if v_c.status <> 'pendente' then
    raise exception using errcode = 'P0001', message = 'TRANSICAO_INVALIDA';
  end if;
  if v_c.pontuacao_tentativa_id is not null and v_c.pontuacao_tentativa_expira_em > pg_catalog.now() then
    raise exception using errcode = 'P0001', message = 'PONTUACAO_EM_ANDAMENTO';
  end if;

  -- Hard: exact product/variant identity verified against Lacoste.
  if v_c.verification_ok is not true
     or v_c.lacoste_pid is distinct from v_c.produto
     or v_c.lacoste_color_id is distinct from v_c.cor_codigo then
    raise exception using errcode = 'P0001', message = 'IDENTIDADE_NAO_VERIFICADA';
  end if;
  if v_c.produto !~ '^[A-Za-z0-9-]+$' or v_c.cor_codigo !~ '^[A-Za-z0-9-]+$' then
    raise exception using errcode = 'P0001', message = 'IDENTIDADE_INVALIDA';
  end if;

  -- Hard: gallery photo on a lacoste.com https URL.
  v_url_p := public.produto_imagem_url_galeria(v_c.gallery_json, p_indice_principal);
  if p_indice_secundaria is not null then
    if p_indice_secundaria = p_indice_principal then
      raise exception using errcode = 'P0001', message = 'INDICE_INVALIDO';
    end if;
    v_url_s := public.produto_imagem_url_galeria(v_c.gallery_json, p_indice_secundaria);
    if v_url_s = v_url_p then
      raise exception using errcode = 'P0001', message = 'INDICE_INVALIDO';
    end if;
  end if;

  -- Hard: an image the AI flagged as showing a person is never approvable.
  if public.produto_imagem_tem_pessoa(v_c.scoring_notes, p_indice_principal)
     or (p_indice_secundaria is not null
         and public.produto_imagem_tem_pessoa(v_c.scoring_notes, p_indice_secundaria)) then
    raise exception using errcode = 'P0001', message = 'IMAGEM_COM_PESSOA';
  end if;

  if not public.produto_imagem_elegivel(v_c.scoring_notes, p_indice_principal) then
    v_sem := v_sem || p_indice_principal;
  end if;
  if p_indice_secundaria is not null
     and not public.produto_imagem_elegivel(v_c.scoring_notes, p_indice_secundaria) then
    v_sem := v_sem || p_indice_secundaria;
  end if;
  -- Images the AI already cleared go through the normal approval.
  if pg_catalog.cardinality(v_sem) = 0 then
    raise exception using errcode = 'P0001', message = 'EXCECAO_DESNECESSARIA';
  end if;
  if p_confirmo_somente_produto is not true then
    raise exception using errcode = 'P0001', message = 'CONFIRMACAO_SOMENTE_PRODUTO_OBRIGATORIA';
  end if;

  update public.produto_imagem_candidatos
     set status = 'aprovado',
         revisado_por = v_admin,
         revisado_em = pg_catalog.now(),
         final_primary_url = v_url_p,
         final_secondary_url = v_url_s,
         revisao_observacao = v_motivo,
         aprovacao_excecao = true
   where id = v_c.id;

  -- A newer approval supersedes a publication that never went live.
  with canceladas as (
    update public.produto_imagem_publicacoes
       set status = 'cancelada',
           encerrado_em = pg_catalog.now(),
           motivo_encerramento = 'Substituída por nova aprovação antes da publicação'
     where produto = v_c.produto and cor_codigo = v_c.cor_codigo and status = 'pendente'
    returning id)
  select pg_catalog.array_agg(id) into v_canceladas from canceladas;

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

  insert into public.produto_imagem_eventos_admin
    (funcionario_id, acao, produto, cor_codigo, candidato_id, publicacao_id, motivo, detalhes)
  values (v_admin, 'aprovacao_excecao', v_c.produto, v_c.cor_codigo, v_c.id, v_pub, v_motivo,
          pg_catalog.jsonb_build_object(
            'indice_principal', p_indice_principal,
            'indice_secundaria', p_indice_secundaria,
            'principal', v_url_p,
            'secundaria', v_url_s,
            'indices_sem_avaliacao_positiva', pg_catalog.to_jsonb(v_sem),
            'confirmou_somente_produto', true,
            'publicacoes_canceladas', coalesce(pg_catalog.to_jsonb(v_canceladas), '[]'::jsonb)));

  return v_pub;
end;
$$;

-- -----------------------------------------------------------------------------
-- Worker-facing redefinitions
-- -----------------------------------------------------------------------------

-- Same as 20261106_001 plus: open reacquisition requests come first (whatever
-- the stock), once the previous pending candidate is closed.
create or replace function public.listar_cores_estoque_sem_imagem(p_limite integer default 25)
returns table (
  produto text,
  cor_codigo text,
  estoque_total bigint,
  sync_concluido_em timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_sync timestamptz;
begin
  if p_limite is null or p_limite < 1 or p_limite > 200 then
    raise exception using errcode = 'P0001', message = 'LIMITE_INVALIDO';
  end if;

  select f.concluido_em into v_sync from public.estoque_freshness_atual() f;
  if v_sync is null then
    raise exception using errcode = 'P0001', message = 'SEM_SYNC_ESTOQUE';
  end if;

  return query
  select x.produto, x.cor_codigo, x.estoque_total, v_sync
    from (
      select r.produto, r.cor_codigo,
             coalesce((select pg_catalog.sum(s.quantidade_estoque) from public.estoque_atual s
                        where s.produto = r.produto and s.cor_codigo = r.cor_codigo), 0)::bigint
               as estoque_total,
             0 as prioridade
        from (select distinct e.produto, e.cor_codigo
                from public.produto_imagem_eventos_admin e
               where e.acao = 'reaquisicao'
                 and not exists (select 1 from public.produto_imagem_candidatos c
                                  where c.evento_origem_id = e.id)) r
       where not exists (select 1 from public.produto_imagem_candidatos c
                          where c.produto = r.produto and c.cor_codigo = r.cor_codigo
                            and c.status = 'pendente')
      union all
      select e.produto, e.cor_codigo, pg_catalog.sum(e.quantidade_estoque)::bigint, 1
        from public.estoque_atual e
       where not exists (select 1 from public.produto_imagem_candidatos c
                          where c.produto = e.produto and c.cor_codigo = e.cor_codigo)
         and not exists (select 1 from public.produto_imagem_publicacoes p
                          where p.produto = e.produto and p.cor_codigo = e.cor_codigo
                            and p.status in ('pendente', 'ativa'))
       group by e.produto, e.cor_codigo
      having pg_catalog.sum(e.quantidade_estoque) > 0
    ) x
   order by x.prioridade, x.estoque_total desc, x.produto, x.cor_codigo
   limit p_limite;
end;
$$;

-- Same as 20261201_001 plus: a correction is never scored.
create or replace function public.redefinir_tentativas_pontuacao(p_candidato_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_c record;
begin
  select c.status, c.scoring_notes, c.origem, c.pontuacao_tentativa_id, c.pontuacao_tentativa_expira_em
    into v_c
    from public.produto_imagem_candidatos c where c.id = p_candidato_id for update;
  if not found or v_c.status <> 'pendente' or v_c.scoring_notes is not null
     or v_c.origem = 'correcao' then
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

-- Same as 20261201_001 plus: refuses a candidate that requires a human
-- decision (corrections, reacquisitions, any later candidate of a colour).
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

  if v_c.status = 'aprovado' and v_c.aprovacao_automatica then
    select p.id into v_pub from public.produto_imagem_publicacoes p where p.candidato_id = v_c.id;
    return v_pub;
  end if;
  if v_c.status <> 'pendente' then
    raise exception using errcode = 'P0001', message = 'TRANSICAO_INVALIDA';
  end if;
  if v_c.exige_aprovacao_humana then
    raise exception using errcode = 'P0001', message = 'APROVACAO_HUMANA_EXIGIDA';
  end if;

  if v_c.verification_ok is not true
     or v_c.lacoste_pid is distinct from v_c.produto
     or v_c.lacoste_color_id is distinct from v_c.cor_codigo then
    raise exception using errcode = 'P0001', message = 'IDENTIDADE_NAO_VERIFICADA';
  end if;
  if v_c.produto !~ '^[A-Za-z0-9-]+$' or v_c.cor_codigo !~ '^[A-Za-z0-9-]+$' then
    raise exception using errcode = 'P0001', message = 'IDENTIDADE_INVALIDA';
  end if;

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

  if not public.produto_imagem_elegivel(v_notes, v_ip)
     or (v_is is not null and not public.produto_imagem_elegivel(v_notes, v_is)) then
    raise exception using errcode = 'P0001', message = 'IMAGEM_NAO_ELEGIVEL_PESSOA_OU_AVALIACAO_AUSENTE';
  end if;
  if not exists (
    select 1 from pg_catalog.jsonb_array_elements(
                    case when pg_catalog.jsonb_typeof(v_notes -> 'images') = 'array'
                         then v_notes -> 'images' else '[]'::jsonb end) e
     where (e ->> 'index') = v_ip::text
       and (e ->> 'shows_full_product') = 'true'
       and (e ->> 'is_crop_or_detail') = 'false') then
    raise exception using errcode = 'P0001', message = 'PRINCIPAL_RECORTADA_OU_INCOMPLETA';
  end if;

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

-- -----------------------------------------------------------------------------
-- Grants
-- -----------------------------------------------------------------------------
revoke all on function public.get_produto_imagens_permissao_correcao(text) from public, authenticated, service_role;
revoke all on function public.get_candidatos_imagem_pendentes(text) from public, authenticated, service_role;
revoke all on function public.get_aprovacoes_imagem_auditoria(text, text, date, date, text, text, integer) from public, authenticated, service_role;
revoke all on function public.get_historico_imagem_cor(text, text, text) from public, authenticated, service_role;
revoke all on function public.revogar_publicacao_imagem(text, uuid, text) from public, authenticated, service_role;
revoke all on function public.corrigir_selecao_imagem(text, uuid, text) from public, authenticated, service_role;
revoke all on function public.solicitar_reaquisicao_imagem(text, uuid, text) from public, authenticated, service_role;
revoke all on function public.aprovar_candidato_imagem_excecao(text, uuid, integer, integer, text, boolean) from public, authenticated, service_role;
grant execute on function public.get_produto_imagens_permissao_correcao(text) to anon;
grant execute on function public.get_candidatos_imagem_pendentes(text) to anon;
grant execute on function public.get_aprovacoes_imagem_auditoria(text, text, date, date, text, text, integer) to anon;
grant execute on function public.get_historico_imagem_cor(text, text, text) to anon;
grant execute on function public.revogar_publicacao_imagem(text, uuid, text) to anon;
grant execute on function public.corrigir_selecao_imagem(text, uuid, text) to anon;
grant execute on function public.solicitar_reaquisicao_imagem(text, uuid, text) to anon;
grant execute on function public.aprovar_candidato_imagem_excecao(text, uuid, integer, integer, text, boolean) to anon;

revoke all on function public.listar_cores_estoque_sem_imagem(integer) from public, anon, authenticated;
revoke all on function public.redefinir_tentativas_pontuacao(uuid) from public, anon, authenticated;
revoke all on function public.aprovar_candidato_imagem_automatico(uuid) from public, anon, authenticated;
grant execute on function public.listar_cores_estoque_sem_imagem(integer) to service_role;
grant execute on function public.redefinir_tentativas_pontuacao(uuid) to service_role;
grant execute on function public.aprovar_candidato_imagem_automatico(uuid) to service_role;

commit;
