-- Definitions of the six functions that migrations 20261201_001/002/004 replace,
-- captured read-only from Production on 2026-12-02 (pg_get_functiondef) BEFORE
-- the migrations. The rollback scripts re-apply these bodies. Each definition
-- (CREATE ... through the closing $function$ line) must hash to the md5 recorded
-- in README.md "Pre-flight"; re-check it against Production right before applying.
--
-- This file is only executed by the rollback scripts (R1/R2/R4 include its
-- statements by copy); it is also valid to run on its own to restore all six
-- functions (do NOT run it while the migrations are still partially applied).
--
-- ACLs captured from Production:
--   ativar_publicacao_imagem(uuid)                 postgres, service_role
--   get_candidatos_imagem_pendentes(text)          postgres, anon
--   listar_cores_estoque_sem_imagem(integer)       postgres, service_role
--   listar_publicacoes_imagem_pendentes(integer)   postgres, service_role
--   registrar_pontuacao_candidato(uuid, text x4, jsonb, text[])  postgres, service_role
--   revogar_publicacao_imagem(text, uuid, text)    postgres, anon
-- CREATE OR REPLACE keeps the existing ACL; get_candidatos_imagem_pendentes is
-- dropped and recreated (different return type) so its ACL is set explicitly.

begin;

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

DROP FUNCTION IF EXISTS public.get_candidatos_imagem_pendentes(text);

CREATE OR REPLACE FUNCTION public.get_candidatos_imagem_pendentes(p_session_token text)
 RETURNS TABLE(id uuid, produto text, cor_codigo text, lacoste_product_name text, lacoste_color_label text, resolved_url text, galeria jsonb, primary_candidate_url text, primary_candidate_reason text, secondary_candidate_url text, secondary_candidate_reason text, confianca text, avaliacoes_ia jsonb, limitacoes text[], criado_em timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform public.produto_imagens_exigir_gestor(p_session_token);

  return query
  select c.id, c.produto, c.cor_codigo, c.lacoste_product_name, c.lacoste_color_label,
         c.resolved_url, c.gallery_json,
         c.primary_candidate_url, c.primary_candidate_reason,
         c.secondary_candidate_url, c.secondary_candidate_reason,
         c.scoring_notes ->> 'confidence',
         c.scoring_notes -> 'images',
         c.limitacoes, c.criado_em
    from public.produto_imagem_candidatos c
   where c.status = 'pendente'
   order by c.criado_em, c.produto, c.cor_codigo;
end;
$function$
;

revoke all on function public.get_candidatos_imagem_pendentes(text) from public, authenticated, service_role;
grant execute on function public.get_candidatos_imagem_pendentes(text) to anon;

CREATE OR REPLACE FUNCTION public.listar_cores_estoque_sem_imagem(p_limite integer DEFAULT 25)
 RETURNS TABLE(produto text, cor_codigo text, estoque_total bigint, sync_concluido_em timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_sync timestamptz;
begin
 if p_limite is null or p_limite < 1 or p_limite > 200 then raise exception using errcode = 'P0001', message = 'LIMITE_INVALIDO'; end if;
 select f.concluido_em into v_sync from public.estoque_freshness_atual() f;
 if v_sync is null then raise exception using errcode = 'P0001', message = 'SEM_SYNC_ESTOQUE'; end if;
 return query
 select e.produto, e.cor_codigo, pg_catalog.sum(e.quantidade_estoque)::bigint, v_sync
 from public.estoque_atual e
 where not exists (select 1 from public.produto_imagem_candidatos c where c.produto = e.produto and c.cor_codigo = e.cor_codigo)
 and not exists (select 1 from public.produto_imagem_publicacoes p where p.produto = e.produto and p.cor_codigo = e.cor_codigo and p.status in ('pendente','ativa'))
 group by e.produto,e.cor_codigo
 having pg_catalog.sum(e.quantidade_estoque)>0
 order by 3 desc,e.produto,e.cor_codigo limit p_limite;
end; $function$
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

CREATE OR REPLACE FUNCTION public.revogar_publicacao_imagem(p_session_token text, p_publicacao_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_gestor uuid;
  v_produto text;
  v_cor text;
  v_status text;
  v_motivo text := nullif(pg_catalog.btrim(p_motivo), '');
begin
  v_gestor := public.produto_imagens_exigir_gestor(p_session_token);

  if v_motivo is null then
    raise exception using errcode = 'P0001', message = 'MOTIVO_OBRIGATORIO';
  end if;

  select p.produto, p.cor_codigo into v_produto, v_cor
    from public.produto_imagem_publicacoes p where p.id = p_publicacao_id;
  if not found then
    raise exception using errcode = 'P0001', message = 'PUBLICACAO_NAO_ENCONTRADA';
  end if;

  perform public.produto_imagem_lock(v_produto, v_cor);

  select p.status into v_status
    from public.produto_imagem_publicacoes p where p.id = p_publicacao_id for update;
  if v_status not in ('ativa', 'pendente') then
    raise exception using errcode = 'P0001', message = 'TRANSICAO_INVALIDA';
  end if;

  update public.produto_imagem_publicacoes
     set status = 'revogada',
         revogado_por = v_gestor,
         encerrado_em = pg_catalog.now(),
         motivo_encerramento = v_motivo
   where id = p_publicacao_id;
end;
$function$
;

commit;
