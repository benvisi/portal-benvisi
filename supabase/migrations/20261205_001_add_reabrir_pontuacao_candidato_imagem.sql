-- =============================================================================
-- Product-image pipeline: reopen the scoring of a pending candidate that stopped ONLY because of
-- "confidence-not-high" (confidence calibration, 2026-12-05). Requires 20261201_001..004 and
-- 20261203_001. Not applied anywhere yet.
--
-- Why. registrar_pontuacao_candidato refuses an already scored candidate (JA_PONTUADO) and
-- aprovar_candidato_imagem_automatico refuses confidence other than 'high'. The scoring prompt was
-- recalibrated (confidence now means identity + primary suitability only), so the 110-odd candidates
-- that were stopped solely by a medium confidence need a fresh score under the new prompt. The
-- normal pipeline already scores pending candidates that have no scoring_notes, within the shared AI
-- budget, and the automatic approval RPC stays the only way to approve them (every gate unchanged).
--
-- What it does, one candidate per call, service_role only:
--   * accepts ONLY a pending candidate with no human-review requirement, verified identity, a stored
--     score whose policy verdict is human_review with the single reason 'confidence-not-high' and a
--     'medium' confidence (a 'low' confidence, any other reason, or human review is refused);
--   * archives the previous evaluation (urls, reasons, scoring_notes, limitacoes) in
--     produto_imagem_pontuacoes_arquivadas, at most ONCE per candidate (unique candidato_id), so the
--     reopening is bounded, idempotent-safe and auditable;
--   * clears the score fields exactly as an unscored pending candidate looks (the next scoring uses the
--     normal lease/attempt mechanism).
-- It never approves, rejects, publishes or deletes anything and touches no other candidate.
--
-- Rollback: supabase/rollback/20261205_001_add_reabrir_pontuacao_candidato_imagem_ROLLBACK.sql
-- =============================================================================

begin;

create table public.produto_imagem_pontuacoes_arquivadas (
  id uuid primary key default gen_random_uuid(),
  candidato_id uuid not null unique references public.produto_imagem_candidatos (id),
  motivo text not null check (pg_catalog.btrim(motivo) <> '' and pg_catalog.length(motivo) <= 200),
  arquivado_em timestamptz not null default now(),
  primary_candidate_url text,
  primary_candidate_reason text,
  secondary_candidate_url text,
  secondary_candidate_reason text,
  scoring_notes jsonb not null,
  limitacoes text[] not null default '{}'
);

alter table public.produto_imagem_pontuacoes_arquivadas enable row level security;
revoke all on public.produto_imagem_pontuacoes_arquivadas
  from public, anon, authenticated, service_role;

create function public.reabrir_pontuacao_candidato_imagem(p_candidato_id uuid, p_motivo text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_produto text;
  v_cor text;
  v_c public.produto_imagem_candidatos%rowtype;
  v_pol jsonb;
begin
  if p_motivo is null or pg_catalog.btrim(p_motivo) = '' or pg_catalog.length(p_motivo) > 200 then
    raise exception using errcode = 'P0001', message = 'MOTIVO_INVALIDO';
  end if;

  select c.produto, c.cor_codigo into v_produto, v_cor
    from public.produto_imagem_candidatos c where c.id = p_candidato_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'CANDIDATO_NAO_ENCONTRADO';
  end if;

  perform public.produto_imagem_lock(v_produto, v_cor);
  select * into v_c from public.produto_imagem_candidatos c where c.id = p_candidato_id for update;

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
  if v_c.scoring_notes is null or pg_catalog.jsonb_typeof(v_c.scoring_notes) <> 'object' then
    raise exception using errcode = 'P0001', message = 'SEM_PONTUACAO';
  end if;

  v_pol := v_c.scoring_notes -> 'policy';
  if v_pol is null
     or pg_catalog.jsonb_typeof(v_pol) <> 'object'
     or (v_pol ->> 'decision') is distinct from 'human_review'
     or pg_catalog.jsonb_typeof(v_pol -> 'reasons') is distinct from 'array'
     or v_pol -> 'reasons' is distinct from pg_catalog.jsonb_build_array('confidence-not-high')
     or (v_c.scoring_notes ->> 'confidence') is distinct from 'medium' then
    raise exception using errcode = 'P0001', message = 'NAO_ELEGIVEL_REAVALIACAO';
  end if;

  if exists (select 1 from public.produto_imagem_pontuacoes_arquivadas a
              where a.candidato_id = v_c.id) then
    raise exception using errcode = 'P0001', message = 'JA_REABERTO';
  end if;

  insert into public.produto_imagem_pontuacoes_arquivadas (
    candidato_id, motivo, primary_candidate_url, primary_candidate_reason,
    secondary_candidate_url, secondary_candidate_reason, scoring_notes, limitacoes)
  values (
    v_c.id, pg_catalog.btrim(p_motivo), v_c.primary_candidate_url, v_c.primary_candidate_reason,
    v_c.secondary_candidate_url, v_c.secondary_candidate_reason, v_c.scoring_notes, v_c.limitacoes);

  update public.produto_imagem_candidatos
     set primary_candidate_url = null,
         primary_candidate_reason = null,
         secondary_candidate_url = null,
         secondary_candidate_reason = null,
         scoring_notes = null,
         limitacoes = '{}',
         pontuacao_tentativas = 0,
         pontuacao_ultimo_erro = null,
         pontuacao_tentativa_id = null,
         pontuacao_tentativa_expira_em = null
   where id = v_c.id
     and status = 'pendente';
end;
$$;

revoke all on function public.reabrir_pontuacao_candidato_imagem(uuid, text)
  from public, anon, authenticated;
grant execute on function public.reabrir_pontuacao_candidato_imagem(uuid, text) to service_role;

commit;
