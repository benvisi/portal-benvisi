begin;

-- =============================================================================
-- Portal Benvisi API — Slice 6: packaging counts and training progress
-- (read-only).
--
-- Packaging: reviewed counts (status 'revisada', as in the Administrador
-- "Histórico" — get_contagem_historico), per-item totals with the Portal's
-- definition from get_contagem_detalhe:
--   total_unidades = pacotes_fechados * unidades_por_pacote + unidades_avulsas
-- The employee free-text observação is NOT returned.
-- Training: published modules (current published version) and, per active
-- employee (Observador/Assistente excluded), the most recent attempt per
-- module (OPEN DECISION D6.1: an attempt on an older version is reported
-- with versao_atual = false rather than counted as current completion).
-- Scenario answers are not returned.
--
-- Endpoints:
--   rene_embalagens     scope 'embalagens'
--   rene_treinamentos   scope 'treinamentos'
-- Depends on 20261127_101, 20261130_501 (api_resolver_intervalo).
-- Rollback: supabase/rollback/20261201_301_rene_embalagens_treinamentos_ROLLBACK.sql.
-- =============================================================================

insert into public.api_escopos (codigo, descricao) values
  ('embalagens', 'Contagens de embalagens revisadas e histórico'),
  ('treinamentos', 'Módulos de treinamento publicados e progresso por funcionário');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('embalagens', 'embalagens', array['data_inicio', 'data_fim']),
  ('treinamentos', 'treinamentos', '{}');

-- Reviewed packaging counts with reviewed_at (Manaus date) in the window
-- (max 366 days), newest first, at most 100 counts, plus the number of
-- counts awaiting review.
create or replace function public.rene_embalagens(p_data_inicio date default null, p_data_fim date default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_inicio date;
  v_fim date;
  v_params jsonb := jsonb_build_object('data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_contagens jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('embalagens');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;
  select r.data_inicio, r.data_fim into v_inicio, v_fim
  from public.api_resolver_intervalo(null, p_data_inicio, p_data_fim, 366) r;
  if v_inicio is null then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'embalagens', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(x.item order by x.revisada_em desc, x.id), '[]'::jsonb), count(*)::integer
  into v_contagens, v_n
  from (
    select c.id, c.revisada_em, jsonb_build_object(
      'submetido_em', c.submetido_em,
      'submetido_por', f.apelido::text,
      'revisada_em', c.revisada_em,
      'revisada_por', rf.apelido::text,
      'itens', (select coalesce(jsonb_agg(jsonb_build_object(
                  'familia', cei.familia, 'tamanho', cei.tamanho, 'rotulo', cei.rotulo,
                  'unidades_por_pacote', cei.unidades_por_pacote,
                  'pacotes_fechados', ci.pacotes_fechados, 'unidades_avulsas', ci.unidades_avulsas,
                  'total_unidades', (ci.pacotes_fechados::bigint * cei.unidades_por_pacote + ci.unidades_avulsas)::bigint
                ) order by cei.ordem_exibicao, cei.rotulo), '[]'::jsonb)
                from public.contagem_itens ci
                join public.contagem_embalagem_itens cei on cei.id = ci.id_item
                where ci.id_contagem = c.id)
    ) as item
    from public.contagens c
    join public.funcionarios f on f.id = c.submetido_por
    left join public.funcionarios rf on rf.id = c.revisada_por
    where c.status = 'revisada'
      and (c.revisada_em at time zone 'America/Manaus')::date between v_inicio and v_fim
    order by c.revisada_em desc, c.id
    limit 100
  ) x;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'embalagens', 'ok', v_n, v_params);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('data_inicio', v_inicio, 'data_fim', v_fim, 'contagens', v_contagens, 'quantidade', v_n,
      'pendentes_revisao', (select count(*) from public.contagens c where c.status = 'pendente_revisao')),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

-- Training: published modules and per-employee progress (latest attempt).
create or replace function public.rene_treinamentos()
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_modulos jsonb;
  v_progresso jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('treinamentos');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  with modulos as (
    select m.id, m.slug, m.ordem_exibicao, v.id as id_versao, v.versao, v.titulo, v.duracao_estimada_min, v.publicado_em
    from public.treinamento_modulos m
    join lateral (
      select tv.* from public.treinamento_versoes tv
      where tv.id_modulo = m.id and tv.status = 'publicada'
      order by tv.versao desc limit 1
    ) v on true
    where m.arquivado_em is null
  ),
  emp as (
    select f.id, f.apelido::text as apelido
    from public.funcionarios f
    where f.is_active and f.cargo not in ('Observador', 'Assistente')
  ),
  ultima as (
    select distinct on (p.id_funcionario, p.id_modulo)
      p.id_funcionario, p.id_modulo, p.id_versao, p.tentativa, p.status, p.iniciado_em, p.concluido_em
    from public.treinamento_progresso p
    order by p.id_funcionario, p.id_modulo, p.iniciado_em desc, p.tentativa desc
  ),
  grade as (
    select e.apelido, mo.slug, mo.ordem_exibicao, mo.id_versao as versao_publicada_id,
           u.status, u.tentativa, u.iniciado_em, u.concluido_em, tv.versao as versao_tentativa
    from emp e
    cross join modulos mo
    left join ultima u on u.id_funcionario = e.id and u.id_modulo = mo.id
    left join public.treinamento_versoes tv on tv.id = u.id_versao
  )
  select
    (select coalesce(jsonb_agg(jsonb_build_object(
       'modulo', mo.slug, 'titulo', mo.titulo, 'versao_publicada', mo.versao, 'publicado_em', mo.publicado_em,
       'duracao_estimada_min', mo.duracao_estimada_min,
       'concluidos', (select count(*) from grade g where g.slug = mo.slug and g.status = 'concluido'),
       'em_andamento', (select count(*) from grade g where g.slug = mo.slug and g.status = 'em_andamento'),
       'nao_iniciados', (select count(*) from grade g where g.slug = mo.slug and g.status is null)
     ) order by mo.ordem_exibicao, mo.slug), '[]'::jsonb) from modulos mo),
    (select coalesce(jsonb_agg(jsonb_build_object('vendedor', e.apelido, 'modulos', (
       select coalesce(jsonb_agg(jsonb_build_object(
         'modulo', g.slug,
         'status', coalesce(g.status, 'nao_iniciado'),
         'versao', g.versao_tentativa,
         'versao_atual', case when g.status is null then null else g.versao_tentativa = (select mo.versao from modulos mo where mo.slug = g.slug) end,
         'tentativa', g.tentativa,
         'iniciado_em', g.iniciado_em,
         'concluido_em', g.concluido_em
       ) order by g.ordem_exibicao, g.slug), '[]'::jsonb)
       from grade g where g.apelido = e.apelido)
     ) order by e.apelido), '[]'::jsonb) from emp e),
    (select count(*)::integer from grade)
  into v_modulos, v_progresso, v_n;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'treinamentos', 'ok', v_n);
  return jsonb_build_object('ok', true,
    'dados', jsonb_build_object('modulos', v_modulos, 'progresso', v_progresso),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1));
end;
$$;

revoke all on function public.rene_embalagens(date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_treinamentos() from public, anon, authenticated, service_role;
grant execute on function public.rene_embalagens(date, date) to anon;
grant execute on function public.rene_treinamentos() to anon;

notify pgrst, 'reload schema';

commit;
