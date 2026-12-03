begin;

-- =============================================================================
-- Portal Benvisi API — Slice 1: catalog and inventory (read-only).
--
-- Adds three René endpoints behind the Slice 0 gate (api_autorizar):
--   rene_catalogo_buscar        product search (reference, description,
--                                approved search terms, colour names)
--   rene_catalogo_produto       stock by colour and size, PT-BR colour names,
--                                current price, published image paths
--   rene_catalogo_codigo_barra  exact barcode lookup (text, leading zeros kept)
-- Every response carries inventory freshness in meta.estoque_atualizado_em.
--
-- Reuse without duplication: the bodies of the four employee read RPCs below
-- move VERBATIM (minus the employee-session check) into internal *_dados
-- functions. The employee RPCs keep their exact signatures, return types,
-- volatility, SECURITY DEFINER, search_path and grants; they now validate
-- the session and return the internal function's rows in the same order.
-- The René endpoints call the same internal functions, so search ranking,
-- colour mapping, pricing (Linx R3 full/list price, ADR-024), barcode
-- outcomes and the image publication rules exist in exactly one place.
--
--   buscar_produtos_estoque        -> estoque_buscar_produtos_dados
--   get_produto_estoque_detalhe    -> estoque_produto_detalhe_dados
--   get_estoque_por_codigo_barra   -> estoque_codigo_barra_dados
--   get_produto_imagens_publicadas -> produto_imagens_publicadas_dados
--
-- Behaviour equivalence is asserted in supabase/tests/api_catalogo.sql
-- against verbatim copies of the pre-refactor RPCs. The pre-refactor bodies
-- were verified identical (comment/whitespace-normalised md5) in the
-- repository, QA and Production on 2026-11-30.
--
-- Field allowlists: responses are built with jsonb_build_object from named
-- columns only. No cost data exists in these sources; no employee data,
-- Linx raw colour descriptions, sync ids or unpublished images are returned.
--
-- Depends on 20261127_101 (api_autorizar & co). Sorts after 20261130_201.
-- Rollback: supabase/rollback/20261130_301_rene_catalogo_ROLLBACK.sql.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Internal data functions (SECURITY INVOKER, no grants). Always called
--    from a SECURITY DEFINER entry point that has already authorized the
--    caller (employee session or René credential).
-- -----------------------------------------------------------------------------

create or replace function public.estoque_buscar_produtos_dados(p_termo text)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  cores_disponiveis integer,
  unidades_total bigint
)
language plpgsql
set search_path = public
stable
as $$
declare
  v_termo text;
  v_ref text;
  v_tokens text[];
begin
  v_termo := trim(regexp_replace(coalesce(p_termo, ''), '\s+', ' ', 'g'));
  if length(v_termo) < 2 then
    return;
  end if;

  -- Reference form of the query: upper-case, hyphens removed.
  v_ref := upper(replace(v_termo, '-', ''));

  -- Natural-language tokens: normalised, reduced to [a-z0-9-], leading
  -- hyphens dropped (\m needs a word character), stop-words and anything
  -- shorter than 2 chars removed (so "P%" cannot become a 1-char "p" token
  -- broader than the 2-char minimum the raw term obeys), then the gender-
  -- variant trim (final a/o dropped from tokens of 4+ chars — the token
  -- stays a valid word prefix of both forms). An empty array disables
  -- tier 3 (reference tiers still apply).
  select coalesce(array_agg(
           case when length(tok) >= 4 and tok ~ '[ao]$' then left(tok, -1) else tok end
         ), '{}'::text[])
  into v_tokens
  from (
    select regexp_replace(regexp_replace(t, '[^a-z0-9-]', '', 'g'), '^-+', '') as tok
    from unnest(string_to_array(public.estoque_normalizar_texto(v_termo), ' ')) as t
  ) x
  where tok ~ '[a-z0-9]'
    and length(tok) >= 2
    and tok not in ('de', 'da', 'do', 'das', 'dos', 'e');

  return query
  with referencias as (
    select
      s.produto,
      min(s.desc_produto) as desc_produto,
      min(s.tipo_produto) as tipo_produto,
      min(s.linha) as linha,
      count(distinct s.cor_codigo)::integer as cores_disponiveis,
      sum(s.quantidade_estoque)::bigint as unidades_total,
      string_agg(distinct concat_ws(' ', m.cor_nome_portal, m.cor_familia), ' ') as cores_texto
    from public.estoque_atual s
    left join public.estoque_cores_mapeamento m
      on m.cor_codigo = s.cor_codigo
     and m.cor_descricao_linx = s.cor_descricao_linx
    group by s.produto
  ),
  corpus as (
    select
      r.*,
      replace(r.produto, '-', '') as ref,
      public.estoque_normalizar_texto(concat_ws(' ',
        r.produto, r.desc_produto, r.tipo_produto, r.linha, r.cores_texto,
        (select string_agg(t.termo, ' ')
         from public.estoque_termos_busca t
         where t.produto = r.produto and t.status = 'aprovado')
      )) as texto
    from referencias r
  )
  select c.produto, c.desc_produto, c.tipo_produto, c.linha, c.cores_disponiveis, c.unidades_total
  from corpus c
  where c.ref = v_ref
     or left(c.ref, length(v_ref)) = v_ref
     or (
       cardinality(v_tokens) > 0
       and (select bool_and(c.texto ~ ('\m' || tok)) from unnest(v_tokens) as tok)
     )
  order by
    (c.ref = v_ref) desc,
    (left(c.ref, length(v_ref)) = v_ref) desc,
    c.produto
  limit 50;
end;
$$;

create or replace function public.estoque_produto_detalhe_dados(p_produto text)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  grade text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  preco numeric(10, 2),
  sync_concluido_em timestamptz
)
language plpgsql
set search_path = public
stable
as $$
declare
  v_produto text;
begin
  v_produto := upper(trim(coalesce(p_produto, '')));
  if length(v_produto) = 0 then
    return;
  end if;

  return query
  select
    s.produto,
    s.desc_produto,
    s.tipo_produto,
    s.linha,
    s.grade,
    s.cor_codigo,
    m.cor_nome_portal,
    m.cor_familia,
    s.tamanho_key,
    s.tamanho_venda,
    s.quantidade_estoque,
    pr.preco,
    f.concluido_em as sync_concluido_em
  from public.estoque_atual s
  cross join public.estoque_freshness_atual() f
  left join public.estoque_cores_mapeamento m
    on m.cor_codigo = s.cor_codigo
   and m.cor_descricao_linx = s.cor_descricao_linx
  left join public.estoque_precos_atual pr
    on pr.produto = s.produto
   and pr.cor_codigo = s.cor_codigo
  where s.produto = v_produto
    and s.tamanho_venda is not null
  order by s.cor_codigo, s.tamanho_key;
end;
$$;

create or replace function public.estoque_codigo_barra_dados(p_codigo_barra text)
returns table (
  resultado text,
  codigo_barra text,
  produto text,
  desc_produto text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  outras_cores_disponiveis integer,
  sync_concluido_em timestamptz
)
language plpgsql
set search_path = public
stable
as $$
declare
  v_codigo text;
  v_b record;
  v_desc text;
  v_label text;
  v_qty integer;
  v_cor_total bigint;
  v_prod_total bigint;
  v_outras integer;
  v_resultado text;
  v_fresh timestamptz;
  v_nome text;
  v_familia text;
begin
  v_codigo := btrim(coalesce(p_codigo_barra, ''));
  if length(v_codigo) = 0 then
    return;
  end if;

  select f.concluido_em into v_fresh from public.estoque_freshness_atual() f;

  select * into v_b from public.estoque_barcodes eb where eb.codigo_barra = v_codigo;
  if not found then
    return query select 'NAO_ENCONTRADO'::text, v_codigo, null::text, null::text, null::text,
      null::text, null::text, null::integer, null::text, null::integer, null::integer, v_fresh;
    return;
  end if;

  select coalesce(sum(greatest(a.quantidade_estoque, 0)), 0) into v_cor_total
  from public.estoque_atual a
  where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo;

  select coalesce(sum(greatest(a.quantidade_estoque, 0)), 0) into v_prod_total
  from public.estoque_atual a
  where a.produto = v_b.produto;

  select count(*)::integer into v_outras
  from (
    select a.cor_codigo
    from public.estoque_atual a
    where a.produto = v_b.produto and a.cor_codigo <> v_b.cor_codigo
    group by a.cor_codigo
    having sum(greatest(a.quantidade_estoque, 0)) > 0
  ) o;

  -- Live inventory row for this exact size (absent when the colour is sold out).
  select a.tamanho_venda, greatest(a.quantidade_estoque, 0) into v_label, v_qty
  from public.estoque_atual a
  where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo
    and a.tamanho_key = v_b.tamanho_key;
  v_qty := coalesce(v_qty, 0);

  select a.desc_produto into v_desc
  from public.estoque_atual a
  where a.produto = v_b.produto
  order by (a.cor_codigo = v_b.cor_codigo) desc, a.cor_codigo
  limit 1;

  v_resultado := case
    when v_qty > 0 then 'DISPONIVEL'
    when v_cor_total > 0 then 'TAMANHO_ESGOTADO'
    when v_prod_total > 0 then 'COR_ESGOTADA'
    else 'REFERENCIA_ESGOTADA'
  end;

  select m.cor_nome_portal, m.cor_familia into v_nome, v_familia
  from public.estoque_cores_mapeamento m
  where m.cor_codigo = v_b.cor_codigo
    and m.cor_descricao_linx = coalesce(
      (select a.cor_descricao_linx from public.estoque_atual a
        where a.produto = v_b.produto and a.cor_codigo = v_b.cor_codigo limit 1),
      v_b.cor_descricao_linx)
  limit 1;

  return query select
    v_resultado, v_b.codigo_barra, v_b.produto,
    coalesce(v_desc, v_b.desc_produto),
    v_b.cor_codigo, v_nome, v_familia,
    v_b.tamanho_key, coalesce(v_label, v_b.tamanho_venda),
    v_qty, v_outras, v_fresh;
end;
$$;

create or replace function public.produto_imagens_publicadas_dados(p_produto text)
returns table (
  cor_codigo text,
  slot text,
  storage_path text,
  width integer,
  height integer,
  publicado_em timestamptz
)
language plpgsql
stable
set search_path = ''
as $$
declare
  v_produto text;
begin
  v_produto := pg_catalog.upper(pg_catalog.btrim(coalesce(p_produto, '')));
  if pg_catalog.length(v_produto) = 0 then
    return;
  end if;

  return query
  select p.cor_codigo, a.slot, a.storage_path, a.width, a.height, p.publicado_em
    from public.produto_imagem_publicacoes p
    join public.produto_imagem_publicacao_arquivos a on a.publicacao_id = p.id
   where p.produto = v_produto
     and p.status = 'ativa'
   order by p.cor_codigo, a.slot;
end;
$$;

revoke all on function public.estoque_buscar_produtos_dados(text) from public, anon, authenticated, service_role;
revoke all on function public.estoque_produto_detalhe_dados(text) from public, anon, authenticated, service_role;
revoke all on function public.estoque_codigo_barra_dados(text) from public, anon, authenticated, service_role;
revoke all on function public.produto_imagens_publicadas_dados(text) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 2. Employee RPCs: same signatures/attributes/grants (CREATE OR REPLACE keeps
--    the ACL); session check unchanged; rows returned in the internal
--    function's emission order (WITH ORDINALITY makes that explicit).
-- -----------------------------------------------------------------------------

create or replace function public.buscar_produtos_estoque(
  p_session_token text,
  p_termo text
)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  cores_disponiveis integer,
  unidades_total bigint
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  return query
  select d.produto, d.desc_produto, d.tipo_produto, d.linha, d.cores_disponiveis, d.unidades_total
  from public.estoque_buscar_produtos_dados(p_termo) with ordinality as d
  order by d.ordinality;
end;
$$;

create or replace function public.get_produto_estoque_detalhe(
  p_session_token text,
  p_produto text
)
returns table (
  produto text,
  desc_produto text,
  tipo_produto text,
  linha text,
  grade text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  preco numeric(10, 2),
  sync_concluido_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  return query
  select d.produto, d.desc_produto, d.tipo_produto, d.linha, d.grade, d.cor_codigo,
         d.cor_nome_portal, d.cor_familia, d.tamanho_key, d.tamanho_venda,
         d.quantidade_estoque, d.preco, d.sync_concluido_em
  from public.estoque_produto_detalhe_dados(p_produto) with ordinality as d
  order by d.ordinality;
end;
$$;

create or replace function public.get_estoque_por_codigo_barra(
  p_session_token text,
  p_codigo_barra text
)
returns table (
  resultado text,
  codigo_barra text,
  produto text,
  desc_produto text,
  cor_codigo text,
  cor_nome_portal text,
  cor_familia text,
  tamanho_key integer,
  tamanho_venda text,
  quantidade_estoque integer,
  outras_cores_disponiveis integer,
  sync_concluido_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  return query
  select d.resultado, d.codigo_barra, d.produto, d.desc_produto, d.cor_codigo,
         d.cor_nome_portal, d.cor_familia, d.tamanho_key, d.tamanho_venda,
         d.quantidade_estoque, d.outras_cores_disponiveis, d.sync_concluido_em
  from public.estoque_codigo_barra_dados(p_codigo_barra) as d;
end;
$$;

create or replace function public.get_produto_imagens_publicadas(p_session_token text, p_produto text)
returns table (
  cor_codigo text,
  slot text,
  storage_path text,
  width integer,
  height integer,
  publicado_em timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  return query
  select d.cor_codigo, d.slot, d.storage_path, d.width, d.height, d.publicado_em
  from public.produto_imagens_publicadas_dados(p_produto) with ordinality as d
  order by d.ordinality;
end;
$$;

-- -----------------------------------------------------------------------------
-- 3. API catalog: scope, endpoints, audit-parameter allowlists.
-- -----------------------------------------------------------------------------
insert into public.api_escopos (codigo, descricao) values
  ('catalogo', 'Catálogo e estoque: busca, estoque por cor e tamanho, preço, código de barras, imagens publicadas');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('catalogo_buscar', 'catalogo', array['termo', 'limite']),
  ('catalogo_produto', 'catalogo', array['produto']),
  ('catalogo_codigo_barra', 'catalogo', array['codigo_barra']);

-- Catalog meta: envelope meta plus inventory freshness (latest successful
-- sync, never a partial one — ADR-022).
create or replace function public.api_meta_catalogo()
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'gerado_em', now(),
    'versao_api', 1,
    'estoque_atualizado_em', (select f.concluido_em from public.estoque_freshness_atual() f)
  );
$$;

-- Public path of a published image file, relative to the project URL
-- (the same object the employee UI loads via supabase-js getPublicUrl).
-- storage_path segments are restricted to [A-Za-z0-9-] at approval time.
create or replace function public.api_url_imagem_publicada(p_storage_path text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case when p_storage_path is null then null
              else '/storage/v1/object/public/produto-imagens-publicadas/' || p_storage_path end;
$$;

revoke all on function public.api_meta_catalogo() from public, anon, authenticated, service_role;
revoke all on function public.api_url_imagem_publicada(text) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 4. Endpoints.
-- -----------------------------------------------------------------------------

-- Search. termo: 2–100 chars after whitespace normalisation; limite 1–50
-- (default 20). Ranking and matching are exactly the employee search's:
-- exact reference, reference prefix, then all natural-language tokens
-- against reference/description/type/line/colour names/approved search
-- terms; ties by reference. At most 50 matches are considered.
create or replace function public.rene_catalogo_buscar(
  p_termo text default null,
  p_limite integer default 20
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_termo text;
  v_itens jsonb;
  v_encontrados integer;
begin
  select * into v_auth from public.api_autorizar('catalogo_buscar');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_termo := btrim(regexp_replace(coalesce(p_termo, ''), '\s+', ' ', 'g'));
  if length(v_termo) not between 2 and 100 or p_limite is null or p_limite not between 1 and 50 then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_buscar', 'parametro_invalido', null,
      jsonb_build_object('termo', v_termo, 'limite', p_limite));
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select
    coalesce(jsonb_agg(jsonb_build_object(
      'produto', b.produto,
      'descricao', b.desc_produto,
      'tipo', b.tipo_produto,
      'linha', b.linha,
      'cores_disponiveis', b.cores_disponiveis,
      'unidades_total', b.unidades_total
    ) order by b.ordinality) filter (where b.ordinality <= p_limite), '[]'::jsonb),
    count(*)::integer
  into v_itens, v_encontrados
  from public.estoque_buscar_produtos_dados(v_termo) with ordinality as b;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_buscar', 'ok',
    least(v_encontrados, p_limite), jsonb_build_object('termo', v_termo, 'limite', p_limite));

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'termo', v_termo,
      'itens', v_itens,
      'quantidade', least(v_encontrados, p_limite),
      'truncado', v_encontrados > p_limite
    ),
    'meta', public.api_meta_catalogo()
  );
end;
$$;

-- Product detail. produto: 1–30 printable chars (case-insensitive, trimmed).
-- Stock by colour and size exactly as the employee stock matrix shows it
-- (labelled grade positions only), PT-BR colour name/family from the curated
-- mapping (null when unmapped), current price (Linx R3 full/list price,
-- ADR-024; null when missing — never invented), and published images:
-- a colour lists images only when it has a primary image, as in the UI.
create or replace function public.rene_catalogo_produto(p_produto text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_produto text;
  v_dados jsonb;
  v_linhas integer;
begin
  select * into v_auth from public.api_autorizar('catalogo_produto');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_produto := upper(btrim(coalesce(p_produto, '')));
  if v_produto !~ '^[[:print:]]{1,30}$' then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_produto', 'parametro_invalido', null,
      jsonb_build_object('produto', v_produto));
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  with d as (
    select x.*
    from public.estoque_produto_detalhe_dados(v_produto) with ordinality as x
  ),
  img as (
    select i.cor_codigo,
           min(i.storage_path) filter (where i.slot = 'principal') as principal,
           min(i.storage_path) filter (where i.slot = 'secundaria') as secundaria
    from public.produto_imagens_publicadas_dados(v_produto) as i
    group by i.cor_codigo
  ),
  cores as (
    select
      d.cor_codigo,
      min(d.ordinality) as ordem,
      jsonb_build_object(
        'cor_codigo', d.cor_codigo,
        'cor_nome', min(d.cor_nome_portal),
        'cor_familia', min(d.cor_familia),
        'preco', min(d.preco),
        'unidades_total', sum(d.quantidade_estoque),
        'tamanhos', jsonb_agg(jsonb_build_object(
          'tamanho_key', d.tamanho_key,
          'tamanho', d.tamanho_venda,
          'quantidade', d.quantidade_estoque
        ) order by d.ordinality),
        'imagens', (
          select case when img.principal is null then null else jsonb_build_object(
            'principal', public.api_url_imagem_publicada(img.principal),
            'secundaria', public.api_url_imagem_publicada(img.secundaria)
          ) end
          from img where img.cor_codigo = d.cor_codigo
        )
      ) as cor
    from d
    group by d.cor_codigo
  )
  select
    case when count(*) = 0 then null else jsonb_build_object(
      'encontrado', true,
      'produto', (select d.produto from d order by d.ordinality limit 1),
      'descricao', (select d.desc_produto from d order by d.ordinality limit 1),
      'tipo', (select d.tipo_produto from d order by d.ordinality limit 1),
      'linha', (select d.linha from d order by d.ordinality limit 1),
      'grade', (select d.grade from d order by d.ordinality limit 1),
      'unidades_total', (select sum(d.quantidade_estoque) from d),
      'cores', jsonb_agg(c.cor order by c.ordem)
    ) end,
    (select count(*)::integer from d)
  into v_dados, v_linhas
  from cores c;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_produto', 'ok',
    v_linhas, jsonb_build_object('produto', v_produto));

  return jsonb_build_object(
    'ok', true,
    'dados', coalesce(v_dados, jsonb_build_object('encontrado', false, 'produto', v_produto)),
    'meta', public.api_meta_catalogo()
  );
end;
$$;

-- Exact barcode lookup. codigo_barra: 1–64 printable chars, compared exactly
-- after trimming outer whitespace (leading zeros and internal spaces are
-- significant; always send it as a JSON string). Outcome semantics are the
-- employee scanner's: NAO_ENCONTRADO, DISPONIVEL, TAMANHO_ESGOTADO,
-- COR_ESGOTADA, REFERENCIA_ESGOTADA. Adds the colour's current price.
create or replace function public.rene_catalogo_codigo_barra(p_codigo_barra text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_codigo text;
  v_dados jsonb;
begin
  select * into v_auth from public.api_autorizar('catalogo_codigo_barra');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_codigo := btrim(coalesce(p_codigo_barra, ''));
  if v_codigo !~ '^[[:print:]]{1,64}$' then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_codigo_barra', 'parametro_invalido', null,
      jsonb_build_object('codigo_barra', v_codigo));
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select jsonb_build_object(
    'resultado', b.resultado,
    'codigo_barra', b.codigo_barra,
    'produto', b.produto,
    'descricao', b.desc_produto,
    'cor_codigo', b.cor_codigo,
    'cor_nome', b.cor_nome_portal,
    'cor_familia', b.cor_familia,
    'tamanho_key', b.tamanho_key,
    'tamanho', b.tamanho_venda,
    'quantidade', b.quantidade_estoque,
    'outras_cores_disponiveis', b.outras_cores_disponiveis,
    'preco', (select pr.preco from public.estoque_precos_atual pr
              where pr.produto = b.produto and pr.cor_codigo = b.cor_codigo)
  )
  into v_dados
  from public.estoque_codigo_barra_dados(v_codigo) as b;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'catalogo_codigo_barra', 'ok',
    case when v_dados ->> 'resultado' = 'NAO_ENCONTRADO' then 0 else 1 end,
    jsonb_build_object('codigo_barra', v_codigo));

  return jsonb_build_object('ok', true, 'dados', v_dados, 'meta', public.api_meta_catalogo());
end;
$$;

revoke all on function public.rene_catalogo_buscar(text, integer) from public, anon, authenticated, service_role;
revoke all on function public.rene_catalogo_produto(text) from public, anon, authenticated, service_role;
revoke all on function public.rene_catalogo_codigo_barra(text) from public, anon, authenticated, service_role;
grant execute on function public.rene_catalogo_buscar(text, integer) to anon;
grant execute on function public.rene_catalogo_produto(text) to anon;
grant execute on function public.rene_catalogo_codigo_barra(text) to anon;

notify pgrst, 'reload schema';

commit;
