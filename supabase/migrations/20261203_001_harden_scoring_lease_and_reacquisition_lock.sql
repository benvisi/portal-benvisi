-- =============================================================================
-- Concurrency hardening found by the real-PostgreSQL tests (supabase/tests/concurrency).
-- Requires 20261201_001..004. Not applied anywhere yet.
--
-- 1. Scoring lease integrity. registrar_pontuacao_candidato ignored the attempt
--    id issued by iniciar_tentativa_pontuacao, so a worker whose 15-minute lease
--    had expired could overwrite the result of the newer attempt that replaced
--    it. The function now REQUIRES the current attempt id and, under the
--    candidate row lock (validation and write are one statement-level unit),
--    rejects:
--      - a candidate that is not pending                  (existing message)
--      - an already scored candidate                      JA_PONTUADO
--      - no / unknown / superseded attempt id             TENTATIVA_NAO_ABERTA
--      - the current attempt after its lease expired      TENTATIVA_NAO_ABERTA
--    A rejected call changes nothing. Input validation errors (22023) still leave
--    the lease open so the worker closes it with encerrar_tentativa_pontuacao,
--    exactly as before. Retry counting and refunds are untouched.
--    The old 7-argument function is DROPPED (not kept as a bypass): a worker
--    that was not updated fails closed with "function ... does not exist".
--    p_tentativa_id is the second parameter; callers use named arguments.
--
-- 2. Reacquisition vs cancellation. The candidate-origin trigger linked a worker
--    insert to an open reacquisition request WITHOUT the product/colour lock that
--    cancelar_reaquisicao_imagem (and every other mutation) holds, so a request
--    could be cancelled and also fulfilled. The trigger now takes the same
--    advisory lock (produto_imagem_lock) before it reads the open request.
--    The lock is transaction-scoped: the worker's insert holds it until it
--    commits, so a concurrent cancellation waits, then sees the candidate and is
--    refused (REAQUISICAO_NAO_PENDENTE, already re-checked under the lock); a
--    cancellation that commits first makes the later insert a plain acquisition.
--    Lock ordering: automatic approval takes the global lock first and the colour
--    lock second; this trigger takes only a colour lock and never a global lock;
--    the lock is re-entrant inside RPCs that already hold it for the same colour
--    (corrigir_selecao_imagem). No path takes a colour lock and then waits for
--    the global one, so no cycle is introduced. A single INSERT statement that
--    carried several colours in opposite orders could deadlock; the worker
--    inserts one candidate per statement.
--
-- No table, column, constraint or row is touched.
--
-- Rollback (restores the previous behaviour, reopens both defects): re-create the
-- 7-argument registrar_pontuacao_candidato from 20261201_001 (and drop the new
-- one), and re-create produto_imagem_candidato_origem from 20261201_002.
-- =============================================================================

begin;

-- -----------------------------------------------------------------------------
-- 1. registrar_pontuacao_candidato requires the current attempt
-- -----------------------------------------------------------------------------
drop function public.registrar_pontuacao_candidato(uuid, text, text, text, text, jsonb, text[]);

create function public.registrar_pontuacao_candidato(
  p_candidato_id uuid,
  p_tentativa_id uuid,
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
  v_notes jsonb;
  v_tentativa uuid;
  v_expira timestamptz;
  v_gallery_urls text[];
begin
  -- Row lock so concurrent scoring of the same candidate serialises; everything
  -- below is decided on the locked row and written before the lock is released.
  select status, gallery_json, scoring_notes, pontuacao_tentativa_id, pontuacao_tentativa_expira_em
    into v_status, v_gallery, v_notes, v_tentativa, v_expira
    from public.produto_imagem_candidatos
   where id = p_candidato_id
   for update;

  if not found then
    raise exception 'candidato não encontrado' using errcode = 'P0002';
  end if;
  if v_status <> 'pendente' then
    raise exception 'candidato não está pendente (status=%)', v_status using errcode = 'P0001';
  end if;
  if v_notes is not null then
    raise exception using errcode = 'P0001', message = 'JA_PONTUADO';
  end if;
  -- clock_timestamp(): the lock wait above may have been long.
  if p_tentativa_id is null
     or v_tentativa is distinct from p_tentativa_id
     or v_expira is null
     or v_expira <= pg_catalog.clock_timestamp() then
    raise exception using errcode = 'P0001', message = 'TENTATIVA_NAO_ABERTA';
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
     and status = 'pendente'
     and scoring_notes is null
     and pontuacao_tentativa_id = p_tentativa_id;
end;
$$;

revoke all on function public.registrar_pontuacao_candidato(uuid, uuid, text, text, text, text, jsonb, text[])
  from public, anon, authenticated;
grant execute on function public.registrar_pontuacao_candidato(uuid, uuid, text, text, text, text, jsonb, text[])
  to service_role;

-- -----------------------------------------------------------------------------
-- 2. Candidate-origin trigger shares the product/colour lock
-- -----------------------------------------------------------------------------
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
  -- Same lock as every mutation of this colour, taken before the open request is
  -- read and held until this insert commits (see the header).
  perform public.produto_imagem_lock(new.produto, new.cor_codigo);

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

revoke all on function public.produto_imagem_candidato_origem() from public, anon, authenticated, service_role;

commit;
