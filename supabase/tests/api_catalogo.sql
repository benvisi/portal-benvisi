-- Verification for 20261130_301_add_rene_catalogo.sql (Portal Benvisi API —
-- Slice 1, catalog and inventory). Run AFTER the migration, as postgres in
-- the QA SQL Editor. One transaction, rolled back. Fixtures are fictional
-- (products ZZQA-TESTE1 / ZZQA2, colours 0QA/1QA/2QA, fictional barcodes,
-- image publications, a fictional Vendedor and fictional credentials);
-- existing QA inventory, barcodes and publications are only READ, to prove
-- the refactored employee RPCs are behaviour-identical to the originals.
--
-- Sections: 0 fixtures · P privileges/attributes · Q old-vs-new equivalence
-- (verbatim pre-refactor copies below) · R authorization · S search ·
-- T product detail · U barcode · V audit · W shared gate (rate limit,
-- revocation). Expected SQL Editor result: "Success. No rows returned".
begin;

-- Verbatim copies of the four employee RPCs as they were before
-- 20261130_301 (extracted from their defining migrations; renamed only).
create function pg_temp.old_buscar_produtos_estoque(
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

create function pg_temp.old_get_produto_estoque_detalhe(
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

create function pg_temp.old_get_estoque_por_codigo_barra(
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

create function pg_temp.old_get_produto_imagens_publicadas(p_session_token text, p_produto text)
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

create function pg_temp.hdr(p_token text)
returns void
language sql
as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.erro_de(p_sql text)
returns text
language plpgsql
as $f$
begin
  execute p_sql;
  return null;
exception when others then
  return sqlerrm;
end;
$f$;

create function pg_temp.chaves(p jsonb)
returns text
language sql
as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000c001.' || repeat('K', 43);
  c_tok_status constant text := 'rene_qa_0000c002.' || repeat('L', 43);
  c_img constant text := '/storage/v1/object/public/produto-imagens-publicadas/';
  v_vend uuid;
  v_sess text;
  v_cred uuid;
  v_exec uuid;
  v_cand uuid;
  v_pub uuid;
  v_r jsonb;
  v_c jsonb;
  v_a text[];
  v_b text[];
  v_t text;
  v_n int;
  v_aud int;
  v_fresh timestamptz;
  r record;
begin
  -- ===========================================================================
  -- 0. Fictional fixtures (rolled back). Products ZZQA-TESTE1 / ZZQA2.
  -- ===========================================================================
  assert (select ambiente from public.api_config where id = 1) = 'qa', '0 not the René QA environment';

  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('QA Ficticio Catalogo API', 'QA Ficticio Catalogo API', '4321', 'Vendedor') returning id into v_vend;
  select session_token into v_sess from public.verify_pin(v_vend, '4321') where success;
  assert v_sess is not null, '0 fictional login';

  insert into public.estoque_atual (produto, desc_produto, tipo_produto, linha, cor_codigo, cor_descricao_linx, grade, tamanho_key, tamanho_venda, quantidade_estoque) values
    ('ZZQA-TESTE1', 'CAMISA POLO FICTICIA QA', 'POLO', 'MASCULINO', '0QA', 'VERDE QA LINX', 'P-M-G', 1, 'P', 2),
    ('ZZQA-TESTE1', 'CAMISA POLO FICTICIA QA', 'POLO', 'MASCULINO', '0QA', 'VERDE QA LINX', 'P-M-G', 2, 'M', 0),
    ('ZZQA-TESTE1', 'CAMISA POLO FICTICIA QA', 'POLO', 'MASCULINO', '0QA', 'VERDE QA LINX', 'P-M-G', 3, 'G', 5),
    ('ZZQA-TESTE1', 'CAMISA POLO FICTICIA QA', 'POLO', 'MASCULINO', '1QA', 'AZUL QA LINX',  'P-M-G', 1, 'P', 1),
    ('ZZQA-TESTE1', 'CAMISA POLO FICTICIA QA', 'POLO', 'MASCULINO', '2QA', 'ROSA QA LINX',  'P-M-G', 2, 'M', 3),
    ('ZZQA2',       'BERMUDA FICTICIA QA',     'BERMUDA', 'MASCULINO', '0QA', 'VERDE QA LINX', '38-40', 1, '38', 4);
  insert into public.estoque_cores_mapeamento (cor_codigo, cor_descricao_linx, cor_nome_portal, cor_familia)
  values ('0QA', 'VERDE QA LINX', 'Verde Fictício', 'Verde');
  insert into public.estoque_precos_atual (produto, cor_codigo, preco) values ('ZZQA-TESTE1', '0QA', 499.90), ('ZZQA2', '0QA', 199.00);
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por, moderado_por, moderado_em)
  values ('ZZQA-TESTE1', public.estoque_termo_busca_canonico('zebraficticia'), public.estoque_termo_busca_canonico('zebraficticia'),
          'aprovado', 'admin', v_vend, v_vend, now());
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por)
  values ('ZZQA-TESTE1', public.estoque_termo_busca_canonico('gatoficticio'), public.estoque_termo_busca_canonico('gatoficticio'),
          'pendente', 'sugestao', v_vend);
  insert into public.estoque_barcodes (codigo_barra, produto, cor_codigo, tamanho_key, tamanho_venda, desc_produto, cor_descricao_linx) values
    ('0001234500017', 'ZZQA-TESTE1', '0QA', 1, 'P', 'CAMISA POLO FICTICIA QA', 'VERDE QA LINX'),
    ('0QA 99887766',  'ZZQA-TESTE1', '0QA', 2, 'M', 'CAMISA POLO FICTICIA QA', 'VERDE QA LINX');

  -- Images: 0QA active with principal + secundaria; 1QA pending (unpublished);
  -- 2QA active with a secondary file only (never shown: no primary).
  insert into public.produto_imagem_execucoes (modo, status) values ('aquisicao', 'executando') returning id into v_exec;
  for r in select * from (values ('0QA', 'ativa', array['principal','secundaria']), ('1QA', 'pendente', array['principal']), ('2QA', 'ativa', array['secundaria'])) v(cor, st, slots) loop
    insert into public.produto_imagem_candidatos (execucao_id, produto, cor_codigo, lacoste_pid, lacoste_color_id, lacoste_color_label, lacoste_product_name, resolved_url, verification_ok, gallery_json)
    values (v_exec, 'ZZQA-TESTE1', r.cor, 'ZZQA-TESTE1', r.cor, 'QA', 'QA', 'https://example.invalid/qa', true, '[]') returning id into v_cand;
    insert into public.produto_imagem_publicacoes (candidato_id, produto, cor_codigo, status, publicado_em)
    values (v_cand, 'ZZQA-TESTE1', r.cor, r.st, case when r.st = 'ativa' then now() end) returning id into v_pub;
    insert into public.produto_imagem_publicacao_arquivos (publicacao_id, slot, source_url, storage_path, source_sha256, content_sha256, bytes, width, height, enviado_em)
    select v_pub, s, 'https://example.invalid/qa/' || s, 'qa-ficticio/ZZQA-TESTE1/' || r.cor || '/' || s || '.webp',
           repeat('a', 64), repeat('b', 64), 1000, 800, 800, now()
    from unnest(r.slots) s;
  end loop;

  v_cred := public.api_provisionar_credencial('rene_qa_0000c001', public.hash_session_token(c_tok), array['catalogo'], 'teste catalogo');
  -- Room for the parity loops below (every catalog call counts toward the limits).
  perform public.api_definir_limites('rene_qa_0000c001', 600, 100000);
  perform public.api_provisionar_credencial('rene_qa_0000c002', public.hash_session_token(c_tok_status), array['status'], 'teste status');
  select f.concluido_em into v_fresh from public.estoque_freshness_atual() f;

  -- ===========================================================================
  -- P. Privileges and attributes
  -- ===========================================================================
  for r in select unnest(array['public.rene_catalogo_buscar(text,integer)', 'public.rene_catalogo_produto(text)', 'public.rene_catalogo_codigo_barra(text)']) as f loop
    assert has_function_privilege('anon', r.f, 'execute'), 'P1 anon cannot execute ' || r.f;
    assert not has_function_privilege('authenticated', r.f, 'execute') and not has_function_privilege('service_role', r.f, 'execute'), 'P1 extra grant on ' || r.f;
    assert (select prosecdef and provolatile = 'v' from pg_proc where oid = r.f::regprocedure), 'P1 attributes ' || r.f;
  end loop;
  for r in select unnest(array['public.estoque_buscar_produtos_dados(text)', 'public.estoque_produto_detalhe_dados(text)',
                                'public.estoque_codigo_barra_dados(text)', 'public.produto_imagens_publicadas_dados(text)',
                                'public.api_meta_catalogo()', 'public.api_url_imagem_publicada(text)']) as f loop
    assert not has_function_privilege('anon', r.f, 'execute') and not has_function_privilege('authenticated', r.f, 'execute')
       and not has_function_privilege('service_role', r.f, 'execute'), 'P2 internal function executable: ' || r.f;
    assert not (select prosecdef from pg_proc where oid = r.f::regprocedure), 'P2 internal function is definer: ' || r.f;
  end loop;
  -- Employee RPCs: identical signature, result type, attributes and ACL to Production (2026-11-30).
  for r in select * from (values
      ('public.buscar_produtos_estoque(text,text)', 'TABLE(produto text, desc_produto text, tipo_produto text, linha text, cores_disponiveis integer, unidades_total bigint)', 'search_path=public'),
      ('public.get_produto_estoque_detalhe(text,text)', 'TABLE(produto text, desc_produto text, tipo_produto text, linha text, grade text, cor_codigo text, cor_nome_portal text, cor_familia text, tamanho_key integer, tamanho_venda text, quantidade_estoque integer, preco numeric, sync_concluido_em timestamp with time zone)', 'search_path=public'),
      ('public.get_estoque_por_codigo_barra(text,text)', 'TABLE(resultado text, codigo_barra text, produto text, desc_produto text, cor_codigo text, cor_nome_portal text, cor_familia text, tamanho_key integer, tamanho_venda text, quantidade_estoque integer, outras_cores_disponiveis integer, sync_concluido_em timestamp with time zone)', 'search_path=public'),
      ('public.get_produto_imagens_publicadas(text,text)', 'TABLE(cor_codigo text, slot text, storage_path text, width integer, height integer, publicado_em timestamp with time zone)', 'search_path=""')
    ) v(f, ret, cfg) loop
    assert (select pg_get_function_result(oid) = r.ret and prosecdef and provolatile = 's'
                   and array_to_string(proconfig, ',') = r.cfg and proacl::text = '{postgres=X/postgres,anon=X/postgres}'
            from pg_proc where oid = r.f::regprocedure), 'P3 employee RPC contract changed: ' || r.f;
  end loop;

  -- ===========================================================================
  -- Q. Behaviour equivalence: refactored employee RPCs vs verbatim
  --    pre-refactor copies (same rows, same order), over all fixtures and all
  --    existing QA inventory, barcodes and publications (read-only).
  -- ===========================================================================
  for v_t in
    select t from unnest(array[null, '', 'a', 'zz', 'zzqa', 'ZZQA-TESTE1', 'zzqateste1', 'zzqa-', 'polo ficticia', 'camisa polo',
                               'polo', 'verde', 'verde fictício', 'zebraficticia', 'gatoficticio', 'bermuda', 'P%', '-',
                               'de da do', '  zzqa   teste1  ']) t
    union all select distinct produto from public.estoque_atual
    union all select distinct left(produto, 3) from public.estoque_atual
    union all select distinct lower(desc_produto) from public.estoque_atual where desc_produto is not null
  loop
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_a from pg_temp.old_buscar_produtos_estoque(v_sess, v_t) with ordinality x;
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_b from public.buscar_produtos_estoque(v_sess, v_t) with ordinality x;
    assert v_a = v_b, format('Q1 buscar_produtos_estoque differs for %L', v_t);
  end loop;

  for v_t in
    select t from unnest(array[null, '', 'zzqa-teste1', ' ZZQA-TESTE1 ', 'ZZQA2', 'NAOEXISTE-QA']) t
    union all select distinct produto from public.estoque_atual
  loop
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_a from pg_temp.old_get_produto_estoque_detalhe(v_sess, v_t) with ordinality x;
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_b from public.get_produto_estoque_detalhe(v_sess, v_t) with ordinality x;
    assert v_a = v_b, format('Q2 get_produto_estoque_detalhe differs for %L', v_t);
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_a from pg_temp.old_get_produto_imagens_publicadas(v_sess, v_t) with ordinality x;
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_b from public.get_produto_imagens_publicadas(v_sess, v_t) with ordinality x;
    assert v_a = v_b, format('Q3 get_produto_imagens_publicadas differs for %L', v_t);
  end loop;
  for v_t in select distinct produto from public.produto_imagem_publicacoes loop
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_a from pg_temp.old_get_produto_imagens_publicadas(v_sess, v_t) with ordinality x;
    select coalesce(array_agg(x::text order by x.ordinality), '{}') into v_b from public.get_produto_imagens_publicadas(v_sess, v_t) with ordinality x;
    assert v_a = v_b, format('Q3 get_produto_imagens_publicadas differs for %L', v_t);
  end loop;

  v_n := 0;
  for v_t in
    select t from unnest(array[null, '', '1234500017', '  0001234500017  ', 'inexistente-qa']) t
    union all select codigo_barra from public.estoque_barcodes
  loop
    select coalesce(array_agg(x::text), '{}') into v_a from pg_temp.old_get_estoque_por_codigo_barra(v_sess, v_t) x;
    select coalesce(array_agg(x::text), '{}') into v_b from public.get_estoque_por_codigo_barra(v_sess, v_t) x;
    assert v_a = v_b, format('Q4 get_estoque_por_codigo_barra differs for %L', v_t);
    v_n := v_n + 1;
  end loop;
  assert v_n >= 7, 'Q4 barcode sample too small';

  -- Session enforcement unchanged.
  assert pg_temp.erro_de('select * from public.buscar_produtos_estoque(''sessao-invalida'', ''polo'')') = 'INVALID_SESSION', 'Q5 buscar session';
  assert pg_temp.erro_de('select * from public.get_produto_estoque_detalhe(''sessao-invalida'', ''ZZQA2'')') = 'INVALID_SESSION', 'Q5 detalhe session';
  assert pg_temp.erro_de('select * from public.get_estoque_por_codigo_barra(''sessao-invalida'', ''0001234500017'')') = 'INVALID_SESSION', 'Q5 barra session';
  assert pg_temp.erro_de('select * from public.get_produto_imagens_publicadas(''sessao-invalida'', ''ZZQA-TESTE1'')') = 'INVALID_SESSION', 'Q5 imagens session';

  -- ===========================================================================
  -- R. René endpoints — authorization
  -- ===========================================================================
  perform pg_temp.hdr(null);
  assert public.rene_catalogo_buscar('polo') ->> 'erro' = 'NAO_AUTENTICADO', 'R1 buscar without credential';
  assert public.rene_catalogo_produto('ZZQA2') ->> 'erro' = 'NAO_AUTENTICADO', 'R1 produto without credential';
  assert public.rene_catalogo_codigo_barra('0001234500017') ->> 'erro' = 'NAO_AUTENTICADO', 'R1 barra without credential';
  perform pg_temp.hdr(c_tok_status);
  assert public.rene_catalogo_buscar('polo') ->> 'erro' = 'ESCOPO_NEGADO', 'R2 status-only credential reached catalog';
  assert public.rene_catalogo_produto('ZZQA2') ->> 'erro' = 'ESCOPO_NEGADO', 'R2 status-only credential reached catalog';
  assert public.rene_catalogo_codigo_barra('0001234500017') ->> 'erro' = 'ESCOPO_NEGADO', 'R2 status-only credential reached catalog';
  perform pg_temp.hdr(c_tok);
  assert public.rene_status() ->> 'erro' = 'ESCOPO_NEGADO', 'R2 catalog-only credential reached status';

  -- ===========================================================================
  -- S. rene_catalogo_buscar
  -- ===========================================================================
  select count(*) into v_aud from public.api_auditoria where id_credencial = v_cred;

  v_r := public.rene_catalogo_buscar('zebraficticia');
  assert (v_r ->> 'ok')::boolean, 'S1 ' || v_r::text;
  assert pg_temp.chaves(v_r) = 'dados,meta,ok', 'S1 envelope keys';
  assert pg_temp.chaves(v_r -> 'meta') = 'estoque_atualizado_em,gerado_em,versao_api', 'S1 meta keys';
  assert (v_r #>> '{meta,estoque_atualizado_em}')::timestamptz is not distinct from v_fresh, 'S1 freshness';
  assert pg_temp.chaves(v_r -> 'dados') = 'itens,quantidade,termo,truncado', 'S1 dados keys';
  assert jsonb_array_length(v_r #> '{dados,itens}') = 1 and v_r #>> '{dados,itens,0,produto}' = 'ZZQA-TESTE1', 'S1 approved search term not used';
  assert pg_temp.chaves(v_r #> '{dados,itens,0}') = 'cores_disponiveis,descricao,linha,produto,tipo,unidades_total', 'S1 item keys';
  assert (v_r #>> '{dados,itens,0,unidades_total}')::int = 11 and (v_r #>> '{dados,itens,0,cores_disponiveis}')::int = 3, 'S1 item values';

  assert jsonb_array_length(public.rene_catalogo_buscar('gatoficticio') #> '{dados,itens}') = 0, 'S2 pending search term used';
  v_r := public.rene_catalogo_buscar('polo ficticia');
  assert (select array_agg(i ->> 'produto') from jsonb_array_elements(v_r #> '{dados,itens}') i) = array['ZZQA-TESTE1'], 'S3 description tokens';
  v_r := public.rene_catalogo_buscar('verde fictício');
  assert exists (select 1 from jsonb_array_elements(v_r #> '{dados,itens}') i where i ->> 'produto' = 'ZZQA2'), 'S3 PT-BR colour name not searchable';

  -- Same matches and order as the employee search.
  v_r := public.rene_catalogo_buscar('  zzqa  ', 50);
  select coalesce(array_agg(i ->> 'produto' order by n), '{}') into v_a from jsonb_array_elements(v_r #> '{dados,itens}') with ordinality e(i, n);
  select coalesce(array_agg(b.produto order by b.ordinality), '{}') into v_b from public.buscar_produtos_estoque(v_sess, 'zzqa') with ordinality b;
  assert v_a = v_b and cardinality(v_a) >= 2, 'S4 order differs from employee search';
  assert v_r #>> '{dados,termo}' = 'zzqa', 'S4 normalised termo';

  v_r := public.rene_catalogo_buscar('zzqa', 1);
  assert jsonb_array_length(v_r #> '{dados,itens}') = 1 and (v_r #>> '{dados,truncado}')::boolean and (v_r #>> '{dados,quantidade}')::int = 1, 'S5 limite/truncado';
  assert v_r #>> '{dados,itens,0,produto}' = v_b[1], 'S5 limite keeps ranking';

  assert public.rene_catalogo_buscar('a') ->> 'erro' = 'PARAMETRO_INVALIDO', 'S6 1-char termo';
  assert public.rene_catalogo_buscar(null) ->> 'erro' = 'PARAMETRO_INVALIDO', 'S6 null termo';
  assert public.rene_catalogo_buscar(repeat('x', 101)) ->> 'erro' = 'PARAMETRO_INVALIDO', 'S6 101-char termo';
  assert public.rene_catalogo_buscar('polo', 0) ->> 'erro' = 'PARAMETRO_INVALIDO', 'S6 limite 0';
  assert public.rene_catalogo_buscar('polo', 51) ->> 'erro' = 'PARAMETRO_INVALIDO', 'S6 limite 51';
  assert public.rene_catalogo_buscar('polo', null) ->> 'erro' = 'PARAMETRO_INVALIDO', 'S6 limite null';
  assert (public.rene_catalogo_buscar('''; drop table public.estoque_atual; --') ->> 'ok')::boolean, 'S7 injection-shaped term rejected';
  assert to_regclass('public.estoque_atual') is not null, 'S7 injection';

  -- ===========================================================================
  -- T. rene_catalogo_produto
  -- ===========================================================================
  v_r := public.rene_catalogo_produto('  zzqa-teste1 ');
  assert (v_r ->> 'ok')::boolean and (v_r #>> '{dados,encontrado}')::boolean, 'T1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'cores,descricao,encontrado,grade,linha,produto,tipo,unidades_total', 'T1 dados keys';
  assert v_r #>> '{dados,produto}' = 'ZZQA-TESTE1' and v_r #>> '{dados,descricao}' = 'CAMISA POLO FICTICIA QA'
     and v_r #>> '{dados,grade}' = 'P-M-G' and (v_r #>> '{dados,unidades_total}')::int = 11, 'T1 header';
  assert (v_r #>> '{meta,estoque_atualizado_em}')::timestamptz is not distinct from v_fresh, 'T1 freshness';
  assert (select array_agg(c ->> 'cor_codigo' order by n) from jsonb_array_elements(v_r #> '{dados,cores}') with ordinality e(c, n)) = array['0QA','1QA','2QA'], 'T2 colour order';

  v_c := v_r #> '{dados,cores,0}';
  assert pg_temp.chaves(v_c) = 'cor_codigo,cor_familia,cor_nome,imagens,preco,tamanhos,unidades_total', 'T2 colour keys';
  assert v_c ->> 'cor_nome' = 'Verde Fictício' and v_c ->> 'cor_familia' = 'Verde', 'T2 PT-BR colour name';
  assert (v_c ->> 'preco')::numeric = 499.90 and (v_c ->> 'unidades_total')::int = 7, 'T2 price/total';
  assert v_c -> 'tamanhos' = '[{"tamanho_key":1,"tamanho":"P","quantidade":2},{"tamanho_key":2,"tamanho":"M","quantidade":0},{"tamanho_key":3,"tamanho":"G","quantidade":5}]'::jsonb, 'T2 sizes';
  assert v_c -> 'imagens' = jsonb_build_object('principal', c_img || 'qa-ficticio/ZZQA-TESTE1/0QA/principal.webp',
                                               'secundaria', c_img || 'qa-ficticio/ZZQA-TESTE1/0QA/secundaria.webp'), 'T2 published images';

  v_c := v_r #> '{dados,cores,1}';
  assert v_c -> 'cor_nome' = 'null'::jsonb and v_c -> 'preco' = 'null'::jsonb, 'T3 unmapped colour/missing price must be null';
  assert v_c -> 'imagens' = 'null'::jsonb, 'T3 unpublished (pending) image exposed';
  assert v_r #> '{dados,cores,2,imagens}' = 'null'::jsonb, 'T3 secondary-only colour shows images';

  assert v_r::text not like '%LINX%', 'T4 raw Linx colour description exposed';
  assert v_r::text not like '%example.invalid%', 'T4 image source URL exposed';
  assert v_r::text not like '%' || v_vend::text || '%' and v_r::text not like '%QA Ficticio%', 'T4 employee data exposed';

  v_r := public.rene_catalogo_produto('NAOEXISTE-QA');
  assert (v_r ->> 'ok')::boolean and v_r -> 'dados' = '{"encontrado": false, "produto": "NAOEXISTE-QA"}'::jsonb, 'T5 not found';
  assert public.rene_catalogo_produto('') ->> 'erro' = 'PARAMETRO_INVALIDO', 'T6 empty produto';
  assert public.rene_catalogo_produto(repeat('X', 31)) ->> 'erro' = 'PARAMETRO_INVALIDO', 'T6 31-char produto';
  assert public.rene_catalogo_produto('ZZ' || chr(10) || 'QA') ->> 'erro' = 'PARAMETRO_INVALIDO', 'T6 control char';

  -- ===========================================================================
  -- U. rene_catalogo_codigo_barra
  -- ===========================================================================
  v_r := public.rene_catalogo_codigo_barra('0001234500017');
  assert (v_r ->> 'ok')::boolean, 'U1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'codigo_barra,cor_codigo,cor_familia,cor_nome,descricao,outras_cores_disponiveis,preco,produto,quantidade,resultado,tamanho,tamanho_key', 'U1 keys';
  assert v_r -> 'dados' ->> 'codigo_barra' = '0001234500017' and jsonb_typeof(v_r #> '{dados,codigo_barra}') = 'string', 'U1 leading zeros';
  assert v_r #>> '{dados,resultado}' = 'DISPONIVEL' and v_r #>> '{dados,produto}' = 'ZZQA-TESTE1' and v_r #>> '{dados,tamanho}' = 'P'
     and (v_r #>> '{dados,quantidade}')::int = 2 and v_r #>> '{dados,cor_nome}' = 'Verde Fictício'
     and (v_r #>> '{dados,preco}')::numeric = 499.90 and (v_r #>> '{dados,outras_cores_disponiveis}')::int = 2, 'U1 values';
  assert (v_r #>> '{meta,estoque_atualizado_em}')::timestamptz is not distinct from v_fresh, 'U1 freshness';

  assert public.rene_catalogo_codigo_barra('1234500017') #>> '{dados,resultado}' = 'NAO_ENCONTRADO', 'U2 leading zeros not significant';
  assert public.rene_catalogo_codigo_barra('  0001234500017  ') #>> '{dados,codigo_barra}' = '0001234500017', 'U2 outer whitespace';
  v_r := public.rene_catalogo_codigo_barra('0QA 99887766');
  assert v_r #>> '{dados,resultado}' = 'TAMANHO_ESGOTADO' and (v_r #>> '{dados,quantidade}')::int = 0, 'U3 internal space / esgotado';
  v_r := public.rene_catalogo_codigo_barra('inexistente-qa');
  assert v_r #>> '{dados,resultado}' = 'NAO_ENCONTRADO' and v_r #> '{dados,produto}' = 'null'::jsonb and v_r #> '{dados,preco}' = 'null'::jsonb, 'U4 not found';
  assert public.rene_catalogo_codigo_barra('') ->> 'erro' = 'PARAMETRO_INVALIDO', 'U5 empty';
  assert public.rene_catalogo_codigo_barra(repeat('9', 65)) ->> 'erro' = 'PARAMETRO_INVALIDO', 'U5 65 chars';

  -- Parity with the employee scanner (first 300 QA barcodes plus fixtures;
  -- full old/new equivalence over every barcode is section Q4).
  for v_t in select codigo_barra from public.estoque_barcodes order by codigo_barra limit 300 loop
    v_r := public.rene_catalogo_codigo_barra(v_t);
    select b.resultado, b.produto, b.quantidade_estoque into r from public.get_estoque_por_codigo_barra(v_sess, v_t) b;
    assert v_r #>> '{dados,resultado}' = r.resultado and v_r #>> '{dados,produto}' is not distinct from r.produto
       and (v_r #>> '{dados,quantidade}')::int is not distinct from r.quantidade_estoque, format('U6 scanner parity %L', v_t);
  end loop;

  -- ===========================================================================
  -- V. Audit (allowlisted parameters, result codes)
  -- ===========================================================================
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'catalogo_buscar' and resultado = 'ok'
                 and parametros = '{"termo": "zebraficticia", "limite": 20}'::jsonb and linhas = 1), 'V1 buscar audit';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'catalogo_produto' and resultado = 'ok'
                 and parametros = '{"produto": "ZZQA-TESTE1"}'::jsonb and linhas = 5), 'V1 produto audit';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'catalogo_codigo_barra' and resultado = 'ok'
                 and parametros = '{"codigo_barra": "0001234500017"}'::jsonb and linhas = 1), 'V1 barra audit';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and endpoint = 'catalogo_buscar' and resultado = 'parametro_invalido'
                 and parametros = '{"termo": "polo", "limite": 51}'::jsonb), 'V2 invalid-parameter audit';
  assert (select max(length(parametros ->> 'termo')) from public.api_auditoria where id_credencial = v_cred) <= 100, 'V3 audit termo not truncated';
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred
                     and exists (select 1 from jsonb_object_keys(parametros) k
                                 where k not in ('termo', 'limite', 'produto', 'codigo_barra'))), 'V4 non-allowlisted audit key';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred) > v_aud, 'V5 no audit rows';

  -- ===========================================================================
  -- W. Shared gate still applies: rate limit and revocation.
  -- ===========================================================================
  select solicitacoes into v_n from public.api_uso_janelas where id_credencial = v_cred and tipo = 'minuto' and janela_inicio = date_trunc('minute', now());
  assert public.api_definir_limites('rene_qa_0000c001', v_n, 3000), 'W1 set limit';
  perform pg_temp.hdr(c_tok);
  assert public.rene_catalogo_buscar('polo') ->> 'erro' = 'LIMITE_EXCEDIDO', 'W1 rate limit not applied to catalog';
  assert public.api_definir_limites('rene_qa_0000c001', 600, 3000), 'W1 reset limit';
  assert public.api_revogar_credencial('rene_qa_0000c001', 'teste'), 'W2 revoke';
  assert public.rene_catalogo_produto('ZZQA2') ->> 'erro' = 'NAO_AUTENTICADO', 'W2 revoked credential reached catalog';

  raise notice 'api_catalogo: ALL CHECKS PASSED';
end;
$$;

rollback;
