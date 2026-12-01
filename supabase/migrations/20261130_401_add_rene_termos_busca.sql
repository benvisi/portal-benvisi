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

commit;
