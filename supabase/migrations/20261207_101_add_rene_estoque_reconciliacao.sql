begin;

-- =============================================================================
-- René API: store-wide inventory reconciliation (rene_estoque_total,
-- rene_estoque_excecoes).
--
-- Purpose: René's daily routine fills a manual reconciliation sheet with the
-- ORIGINAL Linx inventory balance of the Manaus store. That figure is not what
-- the Consulta de Estoque publishes: estoque_atual keeps only product/colours
-- whose aggregate ESTOQUE is > 0 and clamps negative size cells to 0 (locked
-- 2026-10-02). This migration therefore adds a SEPARATE, small snapshot that
-- the hourly sync fills from its own Linx read (scripts/sync-estoque,
-- linx-reconciliacao-query.sql). estoque_atual, estoque_aplicar_sync and every
-- existing Consulta output are untouched.
--
--   estoque_linx_captura            one row (id = 1): the CURRENT capture, with
--                                   every aggregate figure, its own source
--                                   timestamp and the category availability
--   estoque_linx_excecoes           the exception details of that SAME capture
--                                   (replaced together with the row above)
--   estoque_linx_captura_tentativas bounded log of capture attempts (last 500),
--                                   the only place a failed capture is visible
--   estoque_reconciliacao_publicar  one atomic function: validates, replaces the
--                                   capture and its exceptions, logs the attempt
--   estoque_reconciliacao_registrar_erro  logs a failed attempt
--   rene_estoque_total / rene_estoque_excecoes   the two read endpoints
--
-- Semantics (verified against Lacoste_60420, see docs/api/rene-api.md):
--   * unidades_total is the signed sum of ESTOQUE_PRODUTOS.ESTOQUE (the
--     aggregate column) over EVERY product/colour row of the store, including
--     accessories and groups whose aggregate is zero or negative.
--   * an AGGREGATE-level negative (ESTOQUE < 0) and a negative SIZE CELL
--     (ES1..ES48 < 0) are different things. The size cells do not necessarily
--     add up to the aggregate, so the two are reported separately and never
--     summed together; aggregate-vs-cells differences are their own list.
--   * reserved, defective and in-transit merchandise: no source was identified
--     in Linx. ESTOQUE_PRODUTOS holds only the per-size balances and the
--     aggregate, and a name search of INFORMATION_SCHEMA (2026-12-07) found no
--     table or column about reserved, defective or in-transit stock. The three
--     categories are therefore reported "indisponivel" (unknown), never as
--     zero: the owner says the store does not use those features, but that is
--     not something this capture verifies.
--
-- Additive only: two endpoints, no new scope (reuses `catalogo`), no new
-- authentication path, no change to any existing function or table.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Storage. RLS on, no policies, no API-role privileges: reachable only
--    through the SECURITY DEFINER functions below.
-- -----------------------------------------------------------------------------
create table public.estoque_linx_captura (
  id smallint primary key default 1 check (id = 1),
  captura_id uuid not null default gen_random_uuid(),
  -- Instant just BEFORE the Linx read was issued (a snapshot is taken at or after
  -- it, so this never overstates freshness). This is the freshness timestamp.
  fonte_lida_em timestamptz not null,
  publicado_em timestamptz not null default now(),
  filial text not null check (length(btrim(filial)) between 1 and 80),
  versao_consulta text not null check (versao_consulta ~ '^[a-z0-9._-]{1,40}$'),
  unidades_total bigint not null,
  unidades_positivas bigint not null check (unidades_positivas >= 0),
  unidades_negativas bigint not null check (unidades_negativas <= 0),
  grupos_total integer not null check (grupos_total >= 0),
  grupos_positivos integer not null check (grupos_positivos >= 0),
  grupos_negativos integer not null check (grupos_negativos >= 0),
  grupos_zero integer not null check (grupos_zero >= 0),
  referencias_com_estoque integer not null check (referencias_com_estoque >= 0),
  skus_com_estoque integer not null check (skus_com_estoque >= 0),
  celulas_negativas integer not null check (celulas_negativas >= 0),
  unidades_celulas_negativas bigint not null check (unidades_celulas_negativas <= 0),
  grupos_divergentes integer not null check (grupos_divergentes >= 0),
  divergencia_liquida bigint not null,
  celulas_sem_rotulo_com_saldo integer not null check (celulas_sem_rotulo_com_saldo >= 0),
  unidades_sem_rotulo bigint not null,
  categorias jsonb not null check (jsonb_typeof(categorias) = 'object'),
  check (unidades_total = unidades_positivas + unidades_negativas),
  check (grupos_total = grupos_positivos + grupos_negativos + grupos_zero),
  check ((grupos_positivos = 0) = (unidades_positivas = 0)),
  check ((grupos_negativos = 0) = (unidades_negativas = 0)),
  check ((celulas_negativas = 0) = (unidades_celulas_negativas = 0)),
  check (skus_com_estoque >= referencias_com_estoque),
  check ((grupos_divergentes = 0) = (divergencia_liquida = 0) or grupos_divergentes > 0)
);

create table public.estoque_linx_excecoes (
  captura_id uuid not null,
  -- 1..n, deterministic (category, level, reference, colour, size position);
  -- assigned by the publish function, used as the pagination cursor.
  ordem integer not null check (ordem >= 1),
  categoria text not null
    check (categoria in ('estoque_negativo', 'divergencia_agregado_tamanhos')),
  nivel text not null check (nivel in ('agregado', 'sku')),
  produto text not null check (length(btrim(produto)) between 1 and 100),
  cor_codigo text not null check (length(btrim(cor_codigo)) between 1 and 100),
  -- Signed. estoque_negativo: the negative balance (aggregate or one cell).
  -- divergencia: aggregate minus the sum of its 48 size cells.
  quantidade integer not null,
  tamanho_key smallint check (tamanho_key between 1 and 48),
  tamanho_venda text check (tamanho_venda is null or length(tamanho_venda) <= 40),
  -- false: the negative cell sits on a position the grade has no label for.
  posicao_rotulada boolean,
  quantidade_agregada integer,
  soma_celulas integer,
  desc_produto text check (desc_produto is null or length(desc_produto) <= 200),
  tipo_produto text check (tipo_produto is null or length(tipo_produto) <= 100),
  linha text check (linha is null or length(linha) <= 100),
  grade text check (grade is null or length(grade) <= 100),
  cor_descricao_linx text check (cor_descricao_linx is null or length(cor_descricao_linx) <= 100),
  primary key (captura_id, ordem),
  check ((nivel = 'sku') = (tamanho_key is not null)),
  check (nivel <> 'sku' or posicao_rotulada is not null),
  check (categoria <> 'estoque_negativo' or quantidade < 0),
  check (categoria <> 'divergencia_agregado_tamanhos'
         or (nivel = 'agregado' and quantidade <> 0
             and quantidade_agregada is not null and soma_celulas is not null
             and quantidade = quantidade_agregada - soma_celulas))
);

-- Duplicate prevention: one exception per category, level and source key.
create unique index estoque_linx_excecoes_chave_idx
  on public.estoque_linx_excecoes
  (captura_id, categoria, nivel, produto, cor_codigo, coalesce(tamanho_key, 0));

create table public.estoque_linx_captura_tentativas (
  id bigint generated always as identity primary key,
  iniciado_em timestamptz not null,
  registrado_em timestamptz not null default now(),
  status text not null check (status in ('sucesso', 'erro')),
  error_code text check (error_code is null or error_code ~ '^[A-Z0-9_]{1,60}$'),
  mensagem text check (mensagem is null or length(mensagem) <= 500),
  captura_id uuid,
  check ((status = 'sucesso') = (captura_id is not null)),
  check ((status = 'erro') = (error_code is not null))
);

create index estoque_linx_captura_tentativas_registrado_idx
  on public.estoque_linx_captura_tentativas (registrado_em desc);

alter table public.estoque_linx_captura enable row level security;
alter table public.estoque_linx_excecoes enable row level security;
alter table public.estoque_linx_captura_tentativas enable row level security;

revoke all on table
  public.estoque_linx_captura, public.estoque_linx_excecoes, public.estoque_linx_captura_tentativas
from public, anon, authenticated, service_role;

revoke all on sequence public.estoque_linx_captura_tentativas_id_seq
from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 2. Capture functions, called by the sync script with the service_role key
--    (like estoque_claim_sync / estoque_aplicar_sync). The publish function is
--    ONE transaction: the capture row, its exceptions and the attempt log move
--    together, so freshness, aggregate and exceptions always describe the same
--    generation, and a rejected payload changes nothing.
-- -----------------------------------------------------------------------------
create or replace function public.estoque_reconciliacao_registrar_erro(
  p_iniciado_em timestamptz,
  p_error_code text,
  p_mensagem text default null
)
returns void
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_code text;
begin
  v_code := left(regexp_replace(upper(coalesce(nullif(btrim(p_error_code), ''), 'ERRO_DESCONHECIDO')),
                                '[^A-Z0-9_]', '_', 'g'), 60);

  insert into public.estoque_linx_captura_tentativas (iniciado_em, status, error_code, mensagem)
  values (coalesce(p_iniciado_em, now()), 'erro', v_code, left(p_mensagem, 500));

  -- Bounded history: the last 500 attempts.
  delete from public.estoque_linx_captura_tentativas t
  where t.id <= (select max(x.id) from public.estoque_linx_captura_tentativas x) - 500;
end;
$$;

create or replace function public.estoque_reconciliacao_publicar(
  p_iniciado_em timestamptz,
  p_fonte_lida_em timestamptz,
  p_filial text,
  p_versao_consulta text,
  p_resumo jsonb,
  p_excecoes jsonb
)
returns table (captura_id uuid, publicado_em timestamptz, excecoes_gravadas integer)
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
#variable_conflict use_column
declare
  c_max_excecoes constant integer := 10000;
  v_chave text;
  v_cat text;
  v_atual timestamptz;
  v_id uuid := gen_random_uuid();
  v_publicado timestamptz := now();
  v_n integer;
  v_n_neg_agr integer; v_n_neg_sku integer; v_n_div integer; v_n_total integer;
  v_u_neg_agr bigint; v_u_neg_sku bigint; v_u_div bigint;
  v_categorias jsonb;
begin
  -- Serialize captures: the monotonic-source-time rule below needs it.
  perform pg_advisory_xact_lock(hashtext('estoque_linx_captura'));

  if p_resumo is null or jsonb_typeof(p_resumo) <> 'object' then
    raise exception using errcode = 'P0001', message = 'RESUMO_INVALIDO';
  end if;
  if p_excecoes is null or jsonb_typeof(p_excecoes) <> 'array' then
    raise exception using errcode = 'P0001', message = 'EXCECOES_INVALIDAS';
  end if;
  if jsonb_array_length(p_excecoes) > c_max_excecoes then
    raise exception using errcode = 'P0001', message = 'EXCECOES_EXCEDEM_LIMITE';
  end if;

  -- The source read must be recent and not from the future (clock sanity);
  -- an older capture never replaces a newer one.
  if p_fonte_lida_em is null
     or p_fonte_lida_em > v_publicado + interval '2 minutes'
     or p_fonte_lida_em < v_publicado - interval '30 minutes' then
    raise exception using errcode = 'P0001', message = 'CAPTURA_FONTE_FORA_DA_JANELA';
  end if;
  select c.fonte_lida_em into v_atual from public.estoque_linx_captura c where c.id = 1;
  if v_atual is not null and p_fonte_lida_em <= v_atual then
    raise exception using errcode = 'P0001', message = 'CAPTURA_ANTIGA';
  end if;

  -- Every numeric figure must be present and an integer.
  foreach v_chave in array array[
    'unidades_total', 'unidades_positivas', 'unidades_negativas',
    'grupos_total', 'grupos_positivos', 'grupos_negativos', 'grupos_zero',
    'referencias_com_estoque', 'skus_com_estoque',
    'celulas_negativas', 'unidades_celulas_negativas',
    'grupos_divergentes', 'divergencia_liquida',
    'celulas_sem_rotulo_com_saldo', 'unidades_sem_rotulo'
  ] loop
    if jsonb_typeof(p_resumo -> v_chave) is distinct from 'number'
       or (p_resumo ->> v_chave) !~ '^-?[0-9]{1,15}$' then
      raise exception using errcode = 'P0001', message = 'RESUMO_INVALIDO';
    end if;
  end loop;

  -- Category availability: exactly the four standard categories. Only
  -- estoque_negativo is detectable in this version; the other three have no
  -- source in Linx and must be declared unavailable (never zero).
  v_categorias := p_resumo -> 'categorias';
  if jsonb_typeof(v_categorias) is distinct from 'object'
     or (select count(*) from jsonb_object_keys(v_categorias)) <> 4 then
    raise exception using errcode = 'P0001', message = 'CATEGORIAS_INVALIDAS';
  end if;
  foreach v_cat in array array['estoque_negativo', 'estoque_reservado', 'estoque_defeituoso', 'estoque_em_transito'] loop
    if jsonb_typeof(v_categorias -> v_cat) is distinct from 'object'
       or (v_categorias -> v_cat ->> 'status') is distinct from
          (case when v_cat = 'estoque_negativo' then 'disponivel' else 'indisponivel' end)
       or length(coalesce(v_categorias -> v_cat ->> 'motivo', '')) > 200 then
      raise exception using errcode = 'P0001', message = 'CATEGORIAS_INVALIDAS';
    end if;
  end loop;

  -- The exception list must be COMPLETE: counts and signed sums have to match
  -- the summary exactly, so a truncated or inconsistent list is rejected.
  select
    count(*) filter (where x.categoria = 'estoque_negativo' and x.nivel = 'agregado'),
    count(*) filter (where x.categoria = 'estoque_negativo' and x.nivel = 'sku'),
    count(*) filter (where x.categoria = 'divergencia_agregado_tamanhos' and x.nivel = 'agregado'),
    count(*),
    coalesce(sum(x.quantidade) filter (where x.categoria = 'estoque_negativo' and x.nivel = 'agregado'), 0),
    coalesce(sum(x.quantidade) filter (where x.categoria = 'estoque_negativo' and x.nivel = 'sku'), 0),
    coalesce(sum(x.quantidade) filter (where x.categoria = 'divergencia_agregado_tamanhos' and x.nivel = 'agregado'), 0)
  into v_n_neg_agr, v_n_neg_sku, v_n_div, v_n_total, v_u_neg_agr, v_u_neg_sku, v_u_div
  from jsonb_to_recordset(p_excecoes) as x(categoria text, nivel text, quantidade integer);

  if v_n_neg_agr <> (p_resumo ->> 'grupos_negativos')::integer
     or v_n_neg_sku <> (p_resumo ->> 'celulas_negativas')::integer
     or v_n_div <> (p_resumo ->> 'grupos_divergentes')::integer
     or v_n_total <> v_n_neg_agr + v_n_neg_sku + v_n_div
     or v_u_neg_agr <> (p_resumo ->> 'unidades_negativas')::bigint
     or v_u_neg_sku <> (p_resumo ->> 'unidades_celulas_negativas')::bigint
     or v_u_div <> (p_resumo ->> 'divergencia_liquida')::bigint then
    raise exception using errcode = 'P0001', message = 'EXCECOES_INCONSISTENTES';
  end if;

  -- One generation: the previous capture's exceptions go, the new ones arrive
  -- with the new capture row, all in this transaction.
  delete from public.estoque_linx_excecoes where captura_id is not null;

  insert into public.estoque_linx_captura (
    id, captura_id, fonte_lida_em, publicado_em, filial, versao_consulta,
    unidades_total, unidades_positivas, unidades_negativas,
    grupos_total, grupos_positivos, grupos_negativos, grupos_zero,
    referencias_com_estoque, skus_com_estoque,
    celulas_negativas, unidades_celulas_negativas,
    grupos_divergentes, divergencia_liquida,
    celulas_sem_rotulo_com_saldo, unidades_sem_rotulo, categorias
  ) values (
    1, v_id, p_fonte_lida_em, v_publicado, btrim(p_filial), p_versao_consulta,
    (p_resumo ->> 'unidades_total')::bigint, (p_resumo ->> 'unidades_positivas')::bigint,
    (p_resumo ->> 'unidades_negativas')::bigint,
    (p_resumo ->> 'grupos_total')::integer, (p_resumo ->> 'grupos_positivos')::integer,
    (p_resumo ->> 'grupos_negativos')::integer, (p_resumo ->> 'grupos_zero')::integer,
    (p_resumo ->> 'referencias_com_estoque')::integer, (p_resumo ->> 'skus_com_estoque')::integer,
    (p_resumo ->> 'celulas_negativas')::integer, (p_resumo ->> 'unidades_celulas_negativas')::bigint,
    (p_resumo ->> 'grupos_divergentes')::integer, (p_resumo ->> 'divergencia_liquida')::bigint,
    (p_resumo ->> 'celulas_sem_rotulo_com_saldo')::integer, (p_resumo ->> 'unidades_sem_rotulo')::bigint,
    v_categorias
  )
  on conflict (id) do update set
    captura_id = excluded.captura_id,
    fonte_lida_em = excluded.fonte_lida_em,
    publicado_em = excluded.publicado_em,
    filial = excluded.filial,
    versao_consulta = excluded.versao_consulta,
    unidades_total = excluded.unidades_total,
    unidades_positivas = excluded.unidades_positivas,
    unidades_negativas = excluded.unidades_negativas,
    grupos_total = excluded.grupos_total,
    grupos_positivos = excluded.grupos_positivos,
    grupos_negativos = excluded.grupos_negativos,
    grupos_zero = excluded.grupos_zero,
    referencias_com_estoque = excluded.referencias_com_estoque,
    skus_com_estoque = excluded.skus_com_estoque,
    celulas_negativas = excluded.celulas_negativas,
    unidades_celulas_negativas = excluded.unidades_celulas_negativas,
    grupos_divergentes = excluded.grupos_divergentes,
    divergencia_liquida = excluded.divergencia_liquida,
    celulas_sem_rotulo_com_saldo = excluded.celulas_sem_rotulo_com_saldo,
    unidades_sem_rotulo = excluded.unidades_sem_rotulo,
    categorias = excluded.categorias;

  insert into public.estoque_linx_excecoes (
    captura_id, ordem, categoria, nivel, produto, cor_codigo, quantidade,
    tamanho_key, tamanho_venda, posicao_rotulada, quantidade_agregada, soma_celulas,
    desc_produto, tipo_produto, linha, grade, cor_descricao_linx
  )
  select
    v_id,
    (row_number() over (
       order by x.categoria collate "C", x.nivel collate "C", x.produto collate "C",
                x.cor_codigo collate "C", coalesce(x.tamanho_key, 0)
     ))::integer,
    x.categoria, x.nivel, x.produto, x.cor_codigo, x.quantidade,
    x.tamanho_key, x.tamanho_venda, x.posicao_rotulada, x.quantidade_agregada, x.soma_celulas,
    x.desc_produto, x.tipo_produto, x.linha, x.grade, x.cor_descricao_linx
  from jsonb_to_recordset(p_excecoes) as x(
    categoria text, nivel text, produto text, cor_codigo text, quantidade integer,
    tamanho_key smallint, tamanho_venda text, posicao_rotulada boolean,
    quantidade_agregada integer, soma_celulas integer,
    desc_produto text, tipo_produto text, linha text, grade text, cor_descricao_linx text
  );
  get diagnostics v_n = row_count;

  insert into public.estoque_linx_captura_tentativas (iniciado_em, status, captura_id)
  values (coalesce(p_iniciado_em, v_publicado), 'sucesso', v_id);

  delete from public.estoque_linx_captura_tentativas t
  where t.id <= (select max(x.id) from public.estoque_linx_captura_tentativas x) - 500;

  return query select v_id, v_publicado, v_n;
end;
$$;

revoke all on function public.estoque_reconciliacao_registrar_erro(timestamptz, text, text)
  from public, anon, authenticated, service_role;
revoke all on function public.estoque_reconciliacao_publicar(timestamptz, timestamptz, text, text, jsonb, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.estoque_reconciliacao_registrar_erro(timestamptz, text, text) to service_role;
grant execute on function public.estoque_reconciliacao_publicar(timestamptz, timestamptz, text, text, jsonb, jsonb) to service_role;

-- -----------------------------------------------------------------------------
-- 3. Internal helpers (SECURITY INVOKER, no grants; called from the definer
--    endpoints below).
-- -----------------------------------------------------------------------------

-- True when a capture attempt OR an inventory sync run failed after the
-- current capture was published (database clock on both sides). A failure that
-- happened before it, and was followed by a good capture, is not reported.
create or replace function public.api_estoque_ultima_falha(p_publicado_em timestamptz)
returns boolean
language sql
stable
set search_path = public, pg_temp
as $$
  select exists (
           select 1 from public.estoque_linx_captura_tentativas t
           where t.status = 'erro' and t.registrado_em > p_publicado_em
         )
         or exists (
           select 1 from public.estoque_sync_execucoes s
           where s.status = 'erro' and s.iniciado_em > p_publicado_em
         );
$$;

-- The four standard categories with availability. detectado / zero describe a
-- category the source can report; indisponivel means no Linx source was identified
-- (null counts, never 0). Aggregate-level and size-level negatives stay in
-- separate levels and are never added together.
create or replace function public.api_estoque_categorias(p_c public.estoque_linx_captura)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select jsonb_build_array(
    jsonb_build_object(
      'codigo', 'estoque_negativo',
      'status', case when p_c.grupos_negativos + p_c.celulas_negativas > 0 then 'detectado' else 'zero' end,
      'ocorrencias', p_c.grupos_negativos + p_c.celulas_negativas,
      'niveis', jsonb_build_object(
        'agregado', jsonb_build_object('ocorrencias', p_c.grupos_negativos, 'unidades', p_c.unidades_negativas),
        'sku', jsonb_build_object('ocorrencias', p_c.celulas_negativas, 'unidades', p_c.unidades_celulas_negativas)
      ),
      'motivo', null
    ),
    jsonb_build_object('codigo', 'estoque_reservado', 'status', 'indisponivel', 'ocorrencias', null, 'niveis', null,
      'motivo', coalesce(p_c.categorias -> 'estoque_reservado' ->> 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero')),
    jsonb_build_object('codigo', 'estoque_defeituoso', 'status', 'indisponivel', 'ocorrencias', null, 'niveis', null,
      'motivo', coalesce(p_c.categorias -> 'estoque_defeituoso' ->> 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero')),
    jsonb_build_object('codigo', 'estoque_em_transito', 'status', 'indisponivel', 'ocorrencias', null, 'niveis', null,
      'motivo', coalesce(p_c.categorias -> 'estoque_em_transito' ->> 'motivo', 'sem fonte identificada no Linx: quantidade desconhecida, nunca zero'))
  );
$$;

create or replace function public.api_estoque_divergencias(p_c public.estoque_linx_captura)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'status', case when p_c.grupos_divergentes > 0 then 'detectado' else 'zero' end,
    'ocorrencias', p_c.grupos_divergentes,
    'diferenca_liquida', p_c.divergencia_liquida
  );
$$;

-- Envelope meta of the reconciliation endpoints: the capture's own source
-- timestamp (NOT the Consulta de Estoque sync freshness) and its identifier.
create or replace function public.api_meta_estoque_reconciliacao(p_c public.estoque_linx_captura)
returns jsonb
language sql
stable
set search_path = public, pg_temp
as $$
  select jsonb_build_object(
    'gerado_em', now(),
    'versao_api', 1,
    'estoque_atualizado_em', p_c.fonte_lida_em,
    'captura_id', p_c.captura_id
  );
$$;

revoke all on function public.api_estoque_ultima_falha(timestamptz) from public, anon, authenticated, service_role;
revoke all on function public.api_estoque_categorias(public.estoque_linx_captura) from public, anon, authenticated, service_role;
revoke all on function public.api_estoque_divergencias(public.estoque_linx_captura) from public, anon, authenticated, service_role;
revoke all on function public.api_meta_estoque_reconciliacao(public.estoque_linx_captura) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 4. Catalog: existing scope `catalogo`, two new endpoints.
-- -----------------------------------------------------------------------------
insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('estoque_total', 'catalogo', '{}'),
  ('estoque_excecoes', 'catalogo', array['limite', 'apos', 'captura_id']);

-- -----------------------------------------------------------------------------
-- 5. Endpoints.
-- -----------------------------------------------------------------------------

-- No parameters. The signed Linx aggregate of the whole store plus freshness,
-- failure indicator and exception summaries. ESTOQUE_INDISPONIVEL while no
-- valid capture exists (a successful capture of an empty inventory is a
-- valid zero and is returned as such).
create or replace function public.rene_estoque_total()
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_c public.estoque_linx_captura%rowtype;
  v_idade integer;
begin
  select * into v_auth from public.api_autorizar('estoque_total');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  select * into v_c from public.estoque_linx_captura c where c.id = 1;
  if not found then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'estoque_total', 'endpoint_indisponivel', 0);
    return public.api_resposta_erro('ESTOQUE_INDISPONIVEL');
  end if;

  v_idade := greatest(0, floor(extract(epoch from (now() - v_c.fonte_lida_em)) / 60))::integer;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'estoque_total', 'ok', 1);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'unidades_total', v_c.unidades_total,
      'unidades_positivas', v_c.unidades_positivas,
      'unidades_negativas', v_c.unidades_negativas,
      'referencias_com_estoque', v_c.referencias_com_estoque,
      'skus_com_estoque', v_c.skus_com_estoque,
      'estoque_atualizado_em', v_c.fonte_lida_em,
      'idade_minutos', v_idade,
      'desatualizado', v_idade > 1440,
      'ultima_sincronizacao_falhou', public.api_estoque_ultima_falha(v_c.publicado_em),
      'captura_id', v_c.captura_id,
      'fonte', jsonb_build_object(
        'sistema', 'linx',
        'tabela', 'ESTOQUE_PRODUTOS',
        'filial', v_c.filial,
        'versao_consulta', v_c.versao_consulta
      ),
      'grupos', jsonb_build_object(
        'total', v_c.grupos_total,
        'positivos', v_c.grupos_positivos,
        'negativos', v_c.grupos_negativos,
        'zero', v_c.grupos_zero
      ),
      'excecoes', jsonb_build_object(
        'total_ocorrencias', v_c.grupos_negativos + v_c.celulas_negativas + v_c.grupos_divergentes,
        'categorias', public.api_estoque_categorias(v_c),
        'divergencias_agregado_tamanhos', public.api_estoque_divergencias(v_c)
      )
    ),
    'meta', public.api_meta_estoque_reconciliacao(v_c)
  );
end;
$$;

-- Exception details of the current capture, in a stable order, with keyset
-- pagination: limite 1-200 (default 100); apos = the `proxima_apos` of the
-- previous page (null for the first page); captura_id = the capture the caller
-- started with, so a capture published mid-pagination is reported
-- (CAPTURA_ALTERADA) instead of silently mixing generations.
-- paginacao.completo is true only when no item remains after this page.
create or replace function public.rene_estoque_excecoes(
  p_limite integer default 100,
  p_apos integer default null,
  p_captura_id uuid default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_c public.estoque_linx_captura%rowtype;
  v_idade integer;
  v_itens jsonb;
  v_total integer;
  v_quantidade integer;
  v_proxima integer;
  v_tem_mais boolean;
  v_parametros jsonb;
begin
  select * into v_auth from public.api_autorizar('estoque_excecoes');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  v_parametros := jsonb_build_object('limite', p_limite, 'apos', p_apos, 'captura_id', p_captura_id::text);

  if p_limite is null or p_limite not between 1 and 200 or (p_apos is not null and p_apos < 0) then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'estoque_excecoes', 'parametro_invalido', null, v_parametros);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select * into v_c from public.estoque_linx_captura c where c.id = 1;
  if not found then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'estoque_excecoes', 'endpoint_indisponivel', 0, v_parametros);
    return public.api_resposta_erro('ESTOQUE_INDISPONIVEL');
  end if;

  if p_captura_id is not null and p_captura_id <> v_c.captura_id then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'estoque_excecoes', 'conflito', 0, v_parametros);
    return public.api_resposta_erro('CAPTURA_ALTERADA');
  end if;

  -- [concurrency hook point]
  -- Each statement of this volatile function takes its own
  -- snapshot (READ COMMITTED), so a capture replacement can commit between the
  -- capture read above and the page read below. The page query then finds no rows
  -- for the old generation; it is revalidated right after it (see below).
  -- One statement, one snapshot for the page and the total of THIS generation:
  with pagina as (
    select e.*
    from public.estoque_linx_excecoes e
    where e.captura_id = v_c.captura_id and e.ordem > coalesce(p_apos, 0)
    order by e.ordem
    limit p_limite + 1
  ),
  exibidas as (
    select * from pagina order by ordem limit p_limite
  )
  select
    coalesce(jsonb_agg(jsonb_build_object(
      'ordem', x.ordem,
      'categoria', x.categoria,
      'nivel', x.nivel,
      'produto', x.produto,
      'descricao', x.desc_produto,
      'tipo', x.tipo_produto,
      'linha', x.linha,
      'grade', x.grade,
      'cor_codigo', x.cor_codigo,
      'cor_descricao_linx', x.cor_descricao_linx,
      'cor_nome', m.cor_nome_portal,
      'cor_familia', m.cor_familia,
      'tamanho_key', x.tamanho_key,
      'tamanho', x.tamanho_venda,
      'posicao_rotulada', x.posicao_rotulada,
      'quantidade', x.quantidade,
      'quantidade_agregada', x.quantidade_agregada,
      'soma_celulas', x.soma_celulas,
      'codigos_barra', case when x.nivel = 'sku' then (
          select coalesce(jsonb_agg(b.codigo_barra order by b.codigo_barra), '[]'::jsonb)
          from public.estoque_barcodes b
          where b.produto = x.produto and b.cor_codigo = x.cor_codigo and b.tamanho_key = x.tamanho_key
        ) end
    ) order by x.ordem), '[]'::jsonb),
    count(*)::integer,
    max(x.ordem),
    (select count(*) from pagina) > p_limite,
    (select count(*)::integer from public.estoque_linx_excecoes t where t.captura_id = v_c.captura_id)
  into v_itens, v_quantidade, v_proxima, v_tem_mais, v_total
  from exibidas x
  left join public.estoque_cores_mapeamento m
    on m.cor_codigo = x.cor_codigo and m.cor_descricao_linx = x.cor_descricao_linx;

  -- [revalidation begin] Capture ids are unique and never reused, and a replacement
  -- swaps the capture row and its exceptions in ONE transaction. If the current
  -- capture is still the one read at the start, no replacement happened between
  -- the two reads, so the page above belongs to it. Otherwise the page may be empty
  -- or foreign: never return it as a successful page of the old capture.
  if not exists (select 1 from public.estoque_linx_captura c where c.id = 1 and c.captura_id = v_c.captura_id) then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'estoque_excecoes', 'conflito', 0, v_parametros);
    return public.api_resposta_erro('CAPTURA_ALTERADA');
  end if;
  -- [revalidation end]

  v_idade := greatest(0, floor(extract(epoch from (now() - v_c.fonte_lida_em)) / 60))::integer;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'estoque_excecoes', 'ok', v_quantidade, v_parametros);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'captura_id', v_c.captura_id,
      'estoque_atualizado_em', v_c.fonte_lida_em,
      'idade_minutos', v_idade,
      'desatualizado', v_idade > 1440,
      'ultima_sincronizacao_falhou', public.api_estoque_ultima_falha(v_c.publicado_em),
      'unidades_total', v_c.unidades_total,
      'categorias', public.api_estoque_categorias(v_c),
      'divergencias_agregado_tamanhos', public.api_estoque_divergencias(v_c),
      'paginacao', jsonb_build_object(
        'limite', p_limite,
        'apos', coalesce(p_apos, 0),
        'quantidade', v_quantidade,
        'total', v_total,
        'proxima_apos', case when v_tem_mais then v_proxima end,
        'completo', not v_tem_mais
      ),
      'itens', v_itens
    ),
    'meta', public.api_meta_estoque_reconciliacao(v_c)
  );
end;
$$;

revoke all on function public.rene_estoque_total() from public, anon, authenticated, service_role;
revoke all on function public.rene_estoque_excecoes(integer, integer, uuid) from public, anon, authenticated, service_role;
grant execute on function public.rene_estoque_total() to anon;
grant execute on function public.rene_estoque_excecoes(integer, integer, uuid) to anon;

notify pgrst, 'reload schema';

commit;
