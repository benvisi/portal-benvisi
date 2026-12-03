-- R1: revert 20261201_001 (automatic approval backend, scoring leases)
--
-- NON-DESTRUCTIVE: restores the Production behaviour and removes the new entry
-- points. Tables, columns, constraints, indexes, triggers and every row (audit
-- events, candidates, approvals, publications) are kept. Atomic: one transaction.
-- Generated from supabase/migrations and pre-migration-functions.sql; validated
-- by supabase/tests/harness/validate-rollback.mjs.

-- Kept on purpose: the config table (left disabled, cap 0), candidate columns and constraints,
-- the daily-cap index, the config touch trigger. Run R4, R3 and R2 first.
begin;

update public.produto_imagem_aprovacao_automatica_config set habilitada = false, limite_diario = 0 where id;

-- Back to the Production originals.
CREATE OR REPLACE FUNCTION public.registrar_pontuacao_candidato(p_candidato_id uuid, p_primary_url text, p_primary_reason text, p_secondary_url text, p_secondary_reason text, p_scoring_notes jsonb, p_limitacoes text[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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

  -- Stored gallery URLs are protocol-relative ("//host/path"); the worker
  -- sends them as "https://host/path". Compare on the scheme-less form so a
  -- selection must be one of THIS candidate's own gallery entries.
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
         limitacoes                = coalesce(p_limitacoes, '{}')
   where id = p_candidato_id
     and status = 'pendente';
end;
$function$
;

CREATE OR REPLACE FUNCTION public.listar_publicacoes_imagem_pendentes(p_limite integer DEFAULT 5)
 RETURNS TABLE(publicacao_id uuid, candidato_id uuid, produto text, cor_codigo text, tentativas integer, arquivos jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
     and p.falha_permanente_em is null
     and (p.proxima_tentativa_em is null or p.proxima_tentativa_em <= pg_catalog.now())
   order by p.criado_em
   limit p_limite;
end;
$function$
;

CREATE OR REPLACE FUNCTION public.ativar_publicacao_imagem(p_publicacao_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
$function$
;

do $drop$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as f
      from pg_catalog.pg_proc p
      join pg_catalog.pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array['aprovar_candidato_imagem_automatico', 'get_aprovacao_automatica_status', 'iniciar_tentativa_pontuacao', 'encerrar_tentativa_pontuacao', 'redefinir_tentativas_pontuacao', 'produto_imagem_aprovacao_automatica_ativa'])
  loop
    execute 'drop function ' || r.f;
  end loop;
end
$drop$;

commit;
