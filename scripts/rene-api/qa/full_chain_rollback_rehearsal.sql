-- FULL-CHAIN ROLLBACK REHEARSAL (QA ONLY) — every René rollback in reverse
-- order (Slice 6 -> 0) inside ONE transaction, then assertions that the
-- schema is back to the pre-René Production state, then ROLLBACK.
-- Nothing persists. Expected SQL Editor result: "Success. No rows returned".
-- Generated from the committed files in supabase/rollback/ (begin/commit/
-- notify removed). Regenerate if any rollback file changes.
begin;
do $$ begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then raise exception 'REHEARSAL_QA_ONLY'; end if;
end $$;

-- ==================== 20261207_101_rene_estoque_reconciliacao_ROLLBACK.sql (incremental release, rolled back FIRST)
-- The reconciliation release was added after the six-slice chain, so it is undone before the chain.
-- Every statement is idempotent (if exists / delete), so this step also works on a database where the
-- release was never applied. The historical rollbacks below are unchanged.
delete from public.api_auditoria where endpoint in ('estoque_total', 'estoque_excecoes');
delete from public.api_falhas_autenticacao where endpoint in ('estoque_total', 'estoque_excecoes');
delete from public.api_endpoints where codigo in ('estoque_total', 'estoque_excecoes');

drop function if exists public.rene_estoque_total();
drop function if exists public.rene_estoque_excecoes(integer, integer, uuid);
drop function if exists public.api_meta_estoque_reconciliacao(public.estoque_linx_captura);
drop function if exists public.api_estoque_divergencias(public.estoque_linx_captura);
drop function if exists public.api_estoque_categorias(public.estoque_linx_captura);
drop function if exists public.api_estoque_ultima_falha(timestamptz);
drop function if exists public.estoque_reconciliacao_publicar(timestamptz, timestamptz, text, text, jsonb, jsonb);
drop function if exists public.estoque_reconciliacao_registrar_erro(timestamptz, text, text);

drop table if exists public.estoque_linx_excecoes;
drop table if exists public.estoque_linx_captura_tentativas;
drop table if exists public.estoque_linx_captura;

-- Intermediate check: the reconciliation release is fully gone and the original API is intact (19 endpoints,
-- 11 scopes, 19 rene_* functions). The strict end-state assertions at the bottom still run unchanged.
do $$
begin
  assert not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
                     and (p.proname like 'rene\_estoque\_%' or p.proname like 'api\_estoque\_%' or p.proname like 'api\_meta\_estoque\_%'
                          or p.proname like 'estoque\_reconciliacao\_%')), 'C0 reconciliation functions left';
  assert to_regclass('public.estoque_linx_captura') is null and to_regclass('public.estoque_linx_excecoes') is null
         and to_regclass('public.estoque_linx_captura_tentativas') is null, 'C0 reconciliation tables left';
  assert not exists (select 1 from public.api_endpoints where codigo in ('estoque_total', 'estoque_excecoes')), 'C0 reconciliation endpoints left';
  assert (select count(*) from public.api_endpoints) = 19 and (select count(*) from public.api_escopos) = 11, 'C0 original API endpoints/scopes changed';
  assert (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
          where n.nspname = 'public' and p.proname like 'rene\_%') = 19, 'C0 original rene_* functions changed';
end $$;

-- ==================== 20261201_301_rene_embalagens_treinamentos_ROLLBACK.sql
-- Rollback for 20261201_301_add_rene_embalagens_treinamentos.sql (René API, Slice 6).
-- Non-destructive alternative: update public.api_endpoints set ativo = false where escopo in ('embalagens', 'treinamentos');
-- Full rollback drops both endpoints and DELETES the scopes, their credential grants and
-- their audit/failure rows. Read-only slice: no business data is touched.

drop function if exists public.rene_embalagens(date, date);
drop function if exists public.rene_treinamentos();

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('embalagens', 'treinamentos'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('embalagens', 'treinamentos'));
delete from public.api_credencial_escopos where escopo in ('embalagens', 'treinamentos');
delete from public.api_endpoints where escopo in ('embalagens', 'treinamentos');
delete from public.api_escopos where codigo in ('embalagens', 'treinamentos');



-- ==================== 20261201_201_rene_operacoes_ROLLBACK.sql
-- Rollback for 20261201_201_add_rene_operacoes.sql (René API, Slice 5).
-- Non-destructive alternative: update public.api_endpoints set ativo = false where escopo in ('escala', 'operacoes');
-- Restores get_escala_periodo (20261130_201 body) and get_lista_vez_estado
-- (20260923_001 body) verbatim — CREATE OR REPLACE keeps their grants —
-- then drops the Slice 5 functions and DELETES the scopes, credential grants
-- and audit/failure rows of these endpoints. Read-only slice: no business data
-- is touched. Drift check first: regenerate if a later migration changed
-- either employee RPC.

create or replace function public.get_escala_periodo(p_session_token text, p_data_inicio date, p_data_fim date)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_caller_gestao boolean;
  v_pode_ver_gestao boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_data_fim < p_data_inicio or p_data_fim - p_data_inicio > 31 then
    raise exception using errcode = 'P0001', message = 'INTERVALO_INVALIDO';
  end if;

  select f.escala_grupo_gestao into v_caller_gestao
  from public.funcionarios f
  where f.id = v_ctx.id_funcionario;

  v_pode_ver_gestao := (v_ctx.cargo = 'Administrador' or coalesce(v_caller_gestao, false));

  return query
  select
    d.dia::date,
    f.id,
    f.nome::text,
    f.apelido::text,
    case
      when e.status = 'folga' then 'folga'
      when e.status = 'ferias' then 'ferias'
      when e.status = 'trabalho'
        then public.escala_classificar_turno(e.hora_inicio, e.hora_fim, h.abertura, h.fechamento)
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_inicio end as hora_inicio,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_fim end as hora_fim,
    fer.nome as feriado_nome,
    fer.abrangencia as feriado_abrangencia
  from generate_series(p_data_inicio, p_data_fim, interval '1 day') as d(dia)
  cross join public.funcionarios f
  cross join lateral public.loja_horario_do_dia(d.dia::date) h
  left join public.feriados fer on fer.data = d.dia::date
  left join public.escala_publicacoes ep
    on ep.mes_referencia = date_trunc('month', d.dia)::date and ep.ativa = true
  left join public.escala_entradas e
    on e.id_publicacao = ep.id and e.id_funcionario = f.id and e.data = d.dia::date
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.cargo <> 'Observador'
    and f.cargo <> 'Assistente'
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;

create or replace function public.get_lista_vez_estado(
  p_session_token text
)
returns table (
  id_funcionario uuid,
  nome text,
  status text,
  ordem int,
  iniciado_em timestamptz,
  id_atendimento uuid,
  id_funcionario_iniciador uuid,
  prazo_provisorio_em timestamptz
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_dia date;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_dia := (now() at time zone 'America/Manaus')::date;

  return query
    select
      f.id_funcionario,
      coalesce(nullif(btrim(fu.apelido::text), ''), fu.nome::text) as nome,
      case
        when f.disponivel then 'disponivel'
        when a.status = 'finalizando' then 'finalizando'
        else 'em_atendimento'
      end as status,
      case
        when f.disponivel then
          row_number() over (partition by f.disponivel order by f.posicao asc)::int
        else null
      end as ordem,
      case when a.status = 'ativo' then a.iniciado_em else null end as iniciado_em,
      case when a.status in ('ativo', 'finalizando') then a.id else null end as id_atendimento,
      case when a.status = 'ativo' then a.id_funcionario_iniciador else null end
        as id_funcionario_iniciador,
      case
        when a.status = 'ativo' then
          a.iniciado_em + make_interval(
            secs => case when a.id_funcionario_iniciador <> a.id_funcionario then 60 else 20 end
          )
        else null
      end as prazo_provisorio_em
    from public.lista_vez_fila f
    join public.funcionarios fu on fu.id = f.id_funcionario
    left join public.atendimentos a
      on a.id_funcionario = f.id_funcionario and a.status in ('ativo', 'finalizando')
    where f.dia_manaus = v_dia
      and f.na_fila = true
    order by f.disponivel desc, f.posicao asc;
end;
$$;

drop function if exists public.rene_escala(date, date);
drop function if exists public.rene_presenca(date, date);
drop function if exists public.rene_lista_vez(date);
drop function if exists public.rene_limpeza(date, date);
drop function if exists public.rene_organizacao(date);
drop function if exists public.rene_operacoes_controles();
drop function if exists public.api_janela_valida(date, date, integer, integer);
drop function if exists public.escala_periodo_dados(date, date, boolean);
drop function if exists public.lista_vez_estado_dados();

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('escala', 'operacoes'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('escala', 'operacoes'));
delete from public.api_credencial_escopos where escopo in ('escala', 'operacoes');
delete from public.api_endpoints where escopo in ('escala', 'operacoes');
delete from public.api_escopos where codigo in ('escala', 'operacoes');



-- ==================== 20261201_101_rene_checklist_ROLLBACK.sql
-- Rollback for 20261201_101_add_rene_checklist.sql (René API, Slice 4).
-- Non-destructive alternative: update public.api_endpoints set ativo = false where escopo = 'checklist';
-- Full rollback drops the endpoint and helper and DELETES the scope, its credential grants and
-- its audit/failure rows. Read-only slice: no business data is touched.

drop function if exists public.rene_checklist_conformidade(date, date);
drop function if exists public.api_checklist_classificacao(date, date);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'checklist');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'checklist');
delete from public.api_credencial_escopos where escopo = 'checklist';
delete from public.api_endpoints where escopo = 'checklist';
delete from public.api_escopos where codigo = 'checklist';



-- ==================== 20261130_501_rene_vendas_desempenho_ROLLBACK.sql
-- Rollback for 20261130_501_add_rene_vendas_desempenho.sql (René API, Slice 3).
-- Non-destructive alternative: update public.api_endpoints set ativo = false
--   where escopo in ('vendas', 'atendimentos', 'desempenho');
-- Full rollback drops the four endpoints and three internal helpers and
-- DELETES the scopes, their credential grants and their audit/failure rows.
-- No business data is touched (all Slice 3 endpoints are read-only).

drop function if exists public.rene_vendas_periodo(text, date, date);
drop function if exists public.rene_vendas_comparativo(text, boolean, integer);
drop function if exists public.rene_atendimentos_resumo(date, date);
drop function if exists public.rene_desempenho_individual(date, date);
drop function if exists public.api_resolver_intervalo(text, date, date, integer);
drop function if exists public.api_atendimento_conversao(date, date);
drop function if exists public.api_percentual(integer, integer);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho'));
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho'));
delete from public.api_credencial_escopos where escopo in ('vendas', 'atendimentos', 'desempenho');
delete from public.api_endpoints where escopo in ('vendas', 'atendimentos', 'desempenho');
delete from public.api_escopos where codigo in ('vendas', 'atendimentos', 'desempenho');

alter table public.api_config drop column codigo_filial;



-- ==================== 20261130_401_rene_termos_busca_ROLLBACK.sql
-- Rollback for 20261130_401_add_rene_termos_busca.sql (René API, Slice 2).
--
-- Non-destructive alternative first: disable the endpoints, or set the daily
-- limit to 0 (blocks new suggestions, keeps reads):
--   update public.api_endpoints set ativo = false where escopo = 'termos_busca';
--   update public.api_config set limite_sugestoes_dia = 0 where id = 1;
--
-- This full rollback drops the two endpoints and DELETES the scope, its
-- credential grants and the audit/failure rows recorded for these endpoints.
-- Suggestions René already submitted stay in estoque_termos_busca: they are
-- business data in the moderation workflow, attributed to the Assistente row
-- (and therefore also block the Slice 0 full rollback, by design).

drop function if exists public.rene_termos_busca_sugerir(text, text);
drop function if exists public.rene_termos_busca_minhas_sugestoes(date, integer);

delete from public.api_auditoria where endpoint in (select codigo from public.api_endpoints where escopo = 'termos_busca');
delete from public.api_falhas_autenticacao where endpoint in (select codigo from public.api_endpoints where escopo = 'termos_busca');
delete from public.api_credencial_escopos where escopo = 'termos_busca';
delete from public.api_endpoints where escopo = 'termos_busca';
delete from public.api_escopos where codigo = 'termos_busca';

alter table public.api_auditoria drop constraint api_auditoria_resultado_check;
alter table public.api_auditoria add constraint api_auditoria_resultado_check
  check (resultado in (
    'ok', 'escopo_negado', 'limite_excedido', 'endpoint_indisponivel',
    'parametro_invalido', 'limite_negocio_excedido'
  ));

alter table public.api_config drop column limite_sugestoes_dia;



-- ==================== 20261130_301_rene_catalogo_ROLLBACK.sql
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



-- ==================== 20261127_101_api_maquina_ROLLBACK.sql
-- Rollback for 20261127_101_add_api_maquina_foundation.sql and
-- 20261130_201_exclude_assistente_from_escala_periodo.sql (René API, Slice 0).
--
-- Prefer the non-destructive kill switch first (see scripts/rene-api/qa_operacoes.sql):
--   update public.funcionarios set is_active = false where cargo = 'Assistente';
-- which stops every credential immediately and keeps the audit trail.
--
-- This full rollback DELETES the API audit trail and the René identity. It
-- aborts if René is referenced by any business row (e.g. a Slice 7 search-term
-- suggestion), so attributed history is never silently lost. Run as postgres.

do $$
begin
  if exists (
    select 1 from public.estoque_termos_busca t
    join public.funcionarios f on f.id = t.sugerido_por
    where f.cargo = 'Assistente'
  ) then
    raise exception 'ROLLBACK_ABORTADO: Assistente identity is referenced by estoque_termos_busca; deactivate instead';
  end if;
end;
$$;

drop function if exists public.rene_status();
drop function if exists public.api_provisionar_credencial(text, text, text[], text, int, text);
drop function if exists public.api_revogar_credencial(text, text);
drop function if exists public.api_definir_limites(text, int, int);
drop function if exists public.api_autorizar(text);
drop function if exists public.api_registrar_auditoria(uuid, text, text, int, jsonb);
drop function if exists public.api_resposta_erro(text);
drop function if exists public.api_limpeza_oportunista();
drop function if exists public.api_token_da_requisicao();

drop table if exists public.api_auditoria;
drop table if exists public.api_falhas_autenticacao;
drop table if exists public.api_uso_janelas;
drop table if exists public.api_credencial_escopos;
drop table if exists public.api_credenciais;
drop table if exists public.api_endpoints;
drop table if exists public.api_escopos;
drop table if exists public.api_config;

-- Operational-exclusion triggers, wherever they were attached.
do $$
declare
  r record;
begin
  for r in
    select t.tgrelid::regclass as tabela
    from pg_trigger t
    where t.tgname = 'trg_bloquear_identidade_maquina' and not t.tgisinternal
  loop
    execute format('drop trigger trg_bloquear_identidade_maquina on %s', r.tabela);
  end loop;
end;
$$;
drop function if exists public.api_bloquear_identidade_maquina();

drop trigger if exists trg_assistente_sem_permissoes on public.funcionarios;
drop function if exists public.api_assistente_sem_permissoes();

drop trigger if exists trg_cargo_assistente_imutavel on public.funcionarios;
drop function if exists public.api_cargo_assistente_imutavel();

delete from public.funcionarios where cargo = 'Assistente';

alter table public.funcionarios drop constraint if exists funcionarios_assistente_sem_atributos_humanos;
alter table public.funcionarios drop constraint funcionarios_cargo_check;
alter table public.funcionarios
  add constraint funcionarios_cargo_check
  check (cargo in ('Vendedor', 'Caixa', 'Gerente', 'Administrador', 'Observador'));

-- list_active_employees back to its 20261127_001 (Observador) definition.
create or replace function public.list_active_employees()
returns table(funcionario_id uuid, nome text)
language sql
stable
security definer
set search_path to 'public'
as $$
    select
        f.id as funcionario_id,
        f.nome::text as nome
    from public.funcionarios f
    where f.is_active = true
      and f.cargo <> 'Observador'
    order by f.nome;
$$;

-- get_escala_periodo back to its 20261130_101 (Observador Escala exclusion)
-- definition, i.e. without the `f.cargo <> 'Assistente'` predicate added by
-- 20261130_201. Drift check first: if a later migration changed this
-- function, regenerate this section from the live definition instead.
create or replace function public.get_escala_periodo(p_session_token text, p_data_inicio date, p_data_fim date)
 returns table(data date, id_funcionario uuid, nome text, apelido text, secao text, hora_inicio time without time zone, hora_fim time without time zone, feriado_nome text, feriado_abrangencia text)
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_caller_gestao boolean;
  v_pode_ver_gestao boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_data_fim < p_data_inicio or p_data_fim - p_data_inicio > 31 then
    raise exception using errcode = 'P0001', message = 'INTERVALO_INVALIDO';
  end if;

  select f.escala_grupo_gestao into v_caller_gestao
  from public.funcionarios f
  where f.id = v_ctx.id_funcionario;

  v_pode_ver_gestao := (v_ctx.cargo = 'Administrador' or coalesce(v_caller_gestao, false));

  return query
  select
    d.dia::date,
    f.id,
    f.nome::text,
    f.apelido::text,
    case
      when e.status = 'folga' then 'folga'
      when e.status = 'ferias' then 'ferias'
      when e.status = 'trabalho'
        then public.escala_classificar_turno(e.hora_inicio, e.hora_fim, h.abertura, h.fechamento)
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_inicio end as hora_inicio,
    case when e.status = 'trabalho' and f.escala_grupo_gestao then null else e.hora_fim end as hora_fim,
    fer.nome as feriado_nome,
    fer.abrangencia as feriado_abrangencia
  from generate_series(p_data_inicio, p_data_fim, interval '1 day') as d(dia)
  cross join public.funcionarios f
  cross join lateral public.loja_horario_do_dia(d.dia::date) h
  left join public.feriados fer on fer.data = d.dia::date
  left join public.escala_publicacoes ep
    on ep.mes_referencia = date_trunc('month', d.dia)::date and ep.ativa = true
  left join public.escala_entradas e
    on e.id_publicacao = ep.id and e.id_funcionario = f.id and e.data = d.dia::date
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.cargo <> 'Observador'
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;



-- ==================== End-state assertions: pre-René Production state.
do $$
declare
  r record;
begin
  assert not exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
                     and (p.proname like 'api\_%' or p.proname like 'rene\_%' or p.proname like '%\_dados')), 'C1 René functions left';
  assert not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relname like 'api\_%'), 'C2 api tables left';
  assert not exists (select 1 from pg_trigger where tgname in ('trg_bloquear_identidade_maquina', 'trg_cargo_assistente_imutavel', 'trg_assistente_sem_permissoes')), 'C3 triggers left';
  assert not exists (select 1 from public.funcionarios where cargo = 'Assistente'), 'C4 Assistente left';
  assert (select pg_get_constraintdef(oid) from pg_constraint where conname = 'funcionarios_cargo_check') not like '%Assistente%', 'C5 cargo check';
  -- Employee RPC bodies equal the Production snapshots (comment/whitespace-normalised md5).
  for r in select * from (values
      ('buscar_produtos_estoque',        'cd7b3ad015e886878baadf2c70ffaabc'),
      ('get_produto_estoque_detalhe',    '484d153d80b970605f2c608db5fa2cfd'),
      ('get_estoque_por_codigo_barra',   '43b32b777dc97a79303183e0015212ed'),
      ('get_produto_imagens_publicadas', '1bb1102bd94dd7cc7f5d3234205da61b'),
      ('get_lista_vez_estado',           '834db0ec2071cb2e0bef59499aba9586'),
      ('get_escala_periodo',             '86c757ef03d3c84fb7aad66f8c28949d')) v(fn, h) loop
    assert (select md5(regexp_replace(regexp_replace(p.prosrc, '--[^\n]*', '', 'g'), '\s+', '', 'g')) = r.h
                   and p.proacl::text = '{postgres=X/postgres,anon=X/postgres}' and p.prosecdef and p.provolatile = 's'
            from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = r.fn), 'C6 not Production body/contract: ' || r.fn;
  end loop;
  assert (select md5(regexp_replace(prosrc, '\s+', '', 'g')) from pg_proc where proname = 'list_active_employees') = 'c7c81a1b1410948d9f7d995e86d00ced', 'C7 list_active_employees not the Production body';
  assert (select count(*) from public.list_observadores()) = 2 and exists (select 1 from pg_proc where proname = 'assert_not_observador'), 'C8 Observador affected';
end $$;

rollback;
