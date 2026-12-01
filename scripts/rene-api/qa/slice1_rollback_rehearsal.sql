-- REHEARSAL of supabase/rollback/20261130_301_rene_catalogo_ROLLBACK.sql (QA ONLY).
-- Identical to the committed rollback except: a QA-only guard; a pre-rollback
-- snapshot of everything outside Slice 1; NOTIFY and COMMIT replaced by
-- end-state assertions and ROLLBACK. Nothing persists. Valid whether or not
-- Slices 2–6 are installed (fixed 2026-12-01: R3 previously assumed only
-- Slices 0–1 existed and failed as step S14 of the consolidated runner).
-- Expected SQL Editor result: "Success. No rows returned".
-- Rollback for 20261130_301_add_rene_catalogo.sql (René API, Slice 1).
--
-- Non-destructive alternative first: disable the catalog endpoints, keeping
-- functions, audit and the employee RPC refactor in place:
--   update public.api_endpoints set ativo = false where escopo = 'catalogo';
--
-- This full rollback restores the four employee RPCs to their pre-Slice-1
-- definitions (verbatim from their defining migrations; CREATE OR REPLACE
-- keeps their grants), drops the René catalog endpoints and the internal
-- *_dados functions, and DELETES the catalog scope, its credential grants and
-- the audit/failure rows recorded for catalog endpoints. Run as postgres.
-- Drift check first: if a later migration changed one of these RPCs or the
-- *_dados functions, regenerate this file instead.
begin;

do $$
begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception 'REHEARSAL_QA_ONLY: this project is not the configured René QA environment';
  end if;
end;
$$;

-- Rehearsal-only: snapshot everything OUTSIDE Slice 1 before the rollback, so
-- the end-state can prove it is exactly untouched whatever later slices are
-- installed (the rollback is independent of Slices 2–6). Catalog endpoint
-- codes are captured now because the rollback deletes them.
create temp table rehearsal_fora_slice1 on commit drop as
with catalogo as (select codigo from public.api_endpoints where escopo = 'catalogo')
select 'endpoint' as tipo, e.codigo::text as chave, md5(e::text) as h from public.api_endpoints e where e.escopo <> 'catalogo'
union all
select 'escopo', s.codigo::text, md5(s::text) from public.api_escopos s where s.codigo <> 'catalogo'
union all
select 'concessao', c.id_credencial::text || '/' || c.escopo, md5(c::text) from public.api_credencial_escopos c where c.escopo <> 'catalogo'
union all
select 'auditoria', 'linhas', md5(coalesce(string_agg(a::text, '|' order by a::text), '')) from public.api_auditoria a where a.endpoint not in (select codigo from catalogo)
union all
select 'falhas', 'linhas', md5(coalesce(string_agg(f::text, '|' order by f::text), '')) from public.api_falhas_autenticacao f where f.endpoint is null or f.endpoint not in (select codigo from catalogo)
union all
select 'funcao', p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, ''))
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and p.prokind in ('f', 'p')
  and p.proname not in ('rene_catalogo_buscar', 'rene_catalogo_produto', 'rene_catalogo_codigo_barra', 'api_meta_catalogo',
                        'api_url_imagem_publicada', 'estoque_buscar_produtos_dados', 'estoque_produto_detalhe_dados',
                        'estoque_codigo_barra_dados', 'produto_imagens_publicadas_dados',
                        'buscar_produtos_estoque', 'get_produto_estoque_detalhe', 'get_estoque_por_codigo_barra',
                        'get_produto_imagens_publicadas');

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
  v_termo text;
  v_ref text;
  v_tokens text[];
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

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
  v_produto text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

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
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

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
  v_produto text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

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

drop function if exists public.rene_catalogo_buscar(text, integer);
drop function if exists public.rene_catalogo_produto(text);
drop function if exists public.rene_catalogo_codigo_barra(text);
drop function if exists public.api_meta_catalogo();
drop function if exists public.api_url_imagem_publicada(text);
drop function if exists public.estoque_buscar_produtos_dados(text);
drop function if exists public.estoque_produto_detalhe_dados(text);
drop function if exists public.estoque_codigo_barra_dados(text);
drop function if exists public.produto_imagens_publicadas_dados(text);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'catalogo');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'catalogo');
delete from public.api_credencial_escopos where escopo = 'catalogo';
delete from public.api_endpoints where escopo = 'catalogo';
delete from public.api_escopos where codigo = 'catalogo';

-- Rehearsal end-state assertions (instead of NOTIFY/COMMIT).
do $$
declare
  r record;
  v_dif text;
begin
  assert not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
                     and p.proname in ('rene_catalogo_buscar', 'rene_catalogo_produto', 'rene_catalogo_codigo_barra', 'api_meta_catalogo',
                                       'api_url_imagem_publicada', 'estoque_buscar_produtos_dados', 'estoque_produto_detalhe_dados',
                                       'estoque_codigo_barra_dados', 'produto_imagens_publicadas_dados')), 'R1 Slice 1 functions left';
  -- Employee RPCs restored to the Production-verified pre-Slice-1 bodies and contracts.
  for r in select * from (values
      ('buscar_produtos_estoque',        'cd7b3ad015e886878baadf2c70ffaabc'),
      ('get_produto_estoque_detalhe',    '484d153d80b970605f2c608db5fa2cfd'),
      ('get_estoque_por_codigo_barra',   '43b32b777dc97a79303183e0015212ed'),
      ('get_produto_imagens_publicadas', '1bb1102bd94dd7cc7f5d3234205da61b')) v(fn, h) loop
    assert (select md5(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', '', 'g')) = r.h
                   and p.prosecdef and p.proacl::text = '{postgres=X/postgres,anon=X/postgres}'
            from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = r.fn),
           'R2 not restored: ' || r.fn;
  end loop;
  assert not exists (select 1 from public.api_escopos where codigo = 'catalogo'), 'R3 catalog scope left';
  assert not exists (select 1 from public.api_endpoints where escopo = 'catalogo'), 'R3 catalog endpoints left';
  -- Everything outside Slice 1 exactly as before the rollback (holds with only
  -- Slice 0 installed and with Slices 2–6 installed). Replaces the earlier
  -- hard-coded "only 'status' remains", which assumed Slices 0–1 only.
  select string_agg(coalesce(a.tipo, d.tipo) || ':' || coalesce(a.chave, d.chave), ', ') into v_dif
  from rehearsal_fora_slice1 a
  full join (
    select 'endpoint' as tipo, e.codigo::text as chave, md5(e::text) as h from public.api_endpoints e where e.escopo <> 'catalogo'
    union all
    select 'escopo', s.codigo::text, md5(s::text) from public.api_escopos s where s.codigo <> 'catalogo'
    union all
    select 'concessao', c.id_credencial::text || '/' || c.escopo, md5(c::text) from public.api_credencial_escopos c where c.escopo <> 'catalogo'
    union all
    select 'auditoria', 'linhas', md5(coalesce(string_agg(x::text, '|' order by x::text), '')) from public.api_auditoria x
    union all
    select 'falhas', 'linhas', md5(coalesce(string_agg(f::text, '|' order by f::text), '')) from public.api_falhas_autenticacao f
    union all
    select 'funcao', p.oid::regprocedure::text, md5(pg_get_functiondef(p.oid) || coalesce(p.proacl::text, ''))
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prokind in ('f', 'p')
      and p.proname not in ('buscar_produtos_estoque', 'get_produto_estoque_detalhe', 'get_estoque_por_codigo_barra',
                            'get_produto_imagens_publicadas')
  ) d on d.tipo = a.tipo and d.chave = a.chave
  where a.h is distinct from d.h;
  assert v_dif is null, 'R3 objects outside Slice 1 affected: ' || v_dif;
  assert (select count(*) from rehearsal_fora_slice1 where tipo = 'endpoint') = (select count(*) from public.api_endpoints)
     and exists (select 1 from public.api_endpoints where codigo = 'status'), 'R3 Slice 0 endpoint affected';
  assert exists (select 1 from pg_proc where proname = 'rene_status' and prosecdef), 'R4 Slice 0 affected';
  assert exists (select 1 from public.funcionarios where cargo = 'Assistente'), 'R4 René identity affected';
end;
$$;

rollback;
