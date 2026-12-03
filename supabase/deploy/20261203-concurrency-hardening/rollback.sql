-- Rollback of 20261203_001_harden_scoring_lease_and_reacquisition_lock: restores the
-- previous behaviour (and REOPENS both concurrency defects). No data is touched.
-- Idempotent. Roll back the worker first (it must call the 7-argument function again).
begin;

drop function if exists public.registrar_pontuacao_candidato(uuid, uuid, text, text, text, text, jsonb, text[]);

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

revoke all on function public.registrar_pontuacao_candidato(uuid, text, text, text, text, jsonb, text[])
  from public, anon, authenticated;
grant execute on function public.registrar_pontuacao_candidato(uuid, text, text, text, text, jsonb, text[])
  to service_role;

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

revoke all on function public.produto_imagem_candidato_origem() from public, anon, authenticated, service_role;

commit;
