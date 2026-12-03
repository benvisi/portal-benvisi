-- R2: revert 20261201_002 (administrator audit and correction)
--
-- NON-DESTRUCTIVE: restores the Production behaviour and removes the new entry
-- points. Tables, columns, constraints, indexes, triggers and every row (audit
-- events, candidates, approvals, publications) are kept. Atomic: one transaction.
-- Generated from supabase/migrations and pre-migration-functions.sql; validated
-- by supabase/tests/harness/validate-rollback.mjs.

-- Kept on purpose: produto_imagem_eventos_admin (audit log), funcionarios.pode_corrigir_imagens_produto,
-- the candidate origin columns and trigger (the trigger still needs its helper functions).
-- Run R4 and R3 first.
begin;

do $drop$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as f
      from pg_catalog.pg_proc p
      join pg_catalog.pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array['corrigir_selecao_imagem', 'solicitar_reaquisicao_imagem', 'aprovar_candidato_imagem_excecao', 'get_aprovacoes_imagem_auditoria', 'get_historico_imagem_cor', 'get_produto_imagens_permissao_correcao'])
  loop
    execute 'drop function ' || r.f;
  end loop;
end
$drop$;

-- Back to the 001 versions of the two functions 002 replaced.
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

-- Back to the Production originals.
drop function if exists public.get_candidatos_imagem_pendentes(text);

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

commit;
