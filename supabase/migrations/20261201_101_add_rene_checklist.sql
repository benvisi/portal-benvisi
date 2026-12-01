begin;

-- =============================================================================
-- Portal Benvisi API — Slice 4: post-atendimento checklist compliance
-- (read-only, several complementary metrics — deliberately NO single
-- compliance percentage, per the approved decision).
--
-- Every concluded atendimento in the window (Manaus date of concluido_em,
-- responsible employee) is classified into exactly ONE category, from
-- recorded evidence only (definitions: 20260821_001..004, 20260924_001):
--   concluido_no_fechamento        atendimento_checklists row, validado,
--                                  completed by the responsible employee
--                                  (actor null on pre-2026-09-24 rows = self)
--   concluido_pela_gestao          row, validado, actor <> responsible
--   excecao_gestao_sem_validacao   row with checklist_validado = false
--   adiado_resolvido_no_fechamento checklist_pendencias resolved by a later
--                                  atendimento's checklist
--   adiado_resolvido_avulso        resolved by a standalone completion
--   adiado_pendente                pendencia still pending
--   dispensado_verificacao_periodica  no checklist / pendencia and the
--                                  atendimento was sampled NOT mandatory
--                                  under periodic_verification
--   sem_registro                   none of the above (data gap, e.g. history
--                                  before the checklist existed)
-- Complementary metrics: periodic-verification sampling reasons, deferral
-- resolution latency (median / max hours), currently open pendencias per
-- employee, standalone completions, items left unconfirmed in management
-- exceptions, current policy and policy changes in the window (no actor).
--
-- Endpoint: rene_checklist_conformidade (scope 'checklist').
-- Depends on 20261127_101 and 20261130_501 (api_resolver_intervalo).
-- Rollback: supabase/rollback/20261201_101_rene_checklist_ROLLBACK.sql.
-- =============================================================================

insert into public.api_escopos (codigo, descricao) values
  ('checklist', 'Conformidade do checklist pós-atendimento (métricas complementares)');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('checklist_conformidade', 'checklist', array['data_inicio', 'data_fim']);

-- One row per concluded atendimento in the window, classified.
create or replace function public.api_checklist_classificacao(p_data_inicio date, p_data_fim date)
returns table (
  id_atendimento uuid,
  id_funcionario uuid,
  categoria text,
  motivo_decisao text,
  horas_resolucao numeric
)
language sql
stable
set search_path = public, pg_temp
as $$
  select
    a.id,
    a.id_funcionario,
    case
      when ck.id is not null and ck.checklist_validado = false then 'excecao_gestao_sem_validacao'
      when ck.id is not null and ck.id_funcionario_ator is not null and ck.id_funcionario_ator <> a.id_funcionario then 'concluido_pela_gestao'
      when ck.id is not null then 'concluido_no_fechamento'
      when p.id is not null and p.status = 'pending' then 'adiado_pendente'
      when p.id is not null and p.tipo_resolucao = 'checklist_avulso' then 'adiado_resolvido_avulso'
      when p.id is not null then 'adiado_resolvido_no_fechamento'
      when a.checklist_obrigatorio = false then 'dispensado_verificacao_periodica'
      else 'sem_registro'
    end,
    a.checklist_decisao_motivo,
    case when p.status = 'resolved' then round(extract(epoch from (p.resolvido_em - p.adiado_em)) / 3600.0, 1) end
  from public.atendimentos a
  left join public.atendimento_checklists ck on ck.id_atendimento = a.id
  left join public.checklist_pendencias p on p.id_atendimento = a.id
  where a.status = 'concluido'
    and (a.concluido_em at time zone 'America/Manaus')::date between p_data_inicio and p_data_fim;
$$;

revoke all on function public.api_checklist_classificacao(date, date) from public, anon, authenticated, service_role;

create or replace function public.rene_checklist_conformidade(
  p_data_inicio date default null,
  p_data_fim date default null
)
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
  c_categorias constant text[] := array['concluido_no_fechamento', 'concluido_pela_gestao', 'excecao_gestao_sem_validacao',
    'adiado_resolvido_no_fechamento', 'adiado_resolvido_avulso', 'adiado_pendente',
    'dispensado_verificacao_periodica', 'sem_registro'];
  c_motivos constant text[] := array['sorteio', 'gap_maximo', 'pos_obrigatorio', 'nao_selecionado'];
  v_loja jsonb;
  v_por jsonb;
  v_itens jsonb;
  v_politicas jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('checklist_conformidade');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  select r.data_inicio, r.data_fim into v_inicio, v_fim
  from public.api_resolver_intervalo(null, p_data_inicio, p_data_fim, 366) r;
  if v_inicio is null then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'checklist_conformidade', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  -- One statement: the classification is computed once (materialized CTE)
  -- and reused by every metric.
  with k as materialized (
    select * from public.api_checklist_classificacao(v_inicio, v_fim)
  ),
  emp as (
    select f.id, f.apelido::text as apelido
    from public.funcionarios f
    where f.cargo not in ('Observador', 'Assistente')
      and (exists (select 1 from k where k.id_funcionario = f.id)
           or exists (select 1 from public.checklist_pendencias p where p.id_funcionario = f.id and p.status = 'pending'))
  ),
  itens as (
    select ck.versao, r.value ->> 'codigo' as codigo, min(ci.titulo) as titulo, count(*)::integer as n
    from k
    join public.atendimento_checklists ck on ck.id_atendimento = k.id_atendimento
    cross join lateral jsonb_array_elements(ck.respostas) r
    left join public.atendimento_checklist_itens ci on ci.versao = ck.versao and ci.codigo = r.value ->> 'codigo'
    where k.categoria = 'excecao_gestao_sem_validacao'
      and coalesce((r.value ->> 'concluido')::boolean, false) = false
    group by ck.versao, r.value ->> 'codigo'
  )
  select
    (select count(*)::integer from k),
    jsonb_build_object(
      'atendimentos_concluidos', (select count(*) from k),
      'categorias', (select jsonb_object_agg(cat, (select count(*) from k where k.categoria = cat)) from unnest(c_categorias) cat),
      'verificacao_periodica', (select jsonb_object_agg(mot, (select count(*) from k where k.motivo_decisao = mot)) from unnest(c_motivos) mot),
      'adiamentos_resolvidos', jsonb_build_object(
        'quantidade', (select count(*) from k where k.horas_resolucao is not null),
        'horas_mediana', (select percentile_cont(0.5) within group (order by k.horas_resolucao) from k where k.horas_resolucao is not null),
        'horas_maximo', (select max(k.horas_resolucao) from k)
      ),
      'pendencias_abertas_agora', jsonb_build_object(
        'quantidade', (select count(*) from public.checklist_pendencias p where p.status = 'pending'),
        'horas_mais_antiga', (select round(extract(epoch from (now() - min(p.adiado_em))) / 3600.0, 1)
                              from public.checklist_pendencias p where p.status = 'pending')
      ),
      'checklists_avulsos', (select count(*) from public.checklist_conclusoes_avulsas cv
                             where (cv.completado_em at time zone 'America/Manaus')::date between v_inicio and v_fim)
    ),
    (select coalesce(jsonb_agg(jsonb_build_object(
        'vendedor', e.apelido,
        'atendimentos_concluidos', (select count(*) from k where k.id_funcionario = e.id),
        'categorias', (select jsonb_object_agg(cat, (select count(*) from k where k.id_funcionario = e.id and k.categoria = cat)) from unnest(c_categorias) cat),
        'pendencias_abertas_agora', (select count(*) from public.checklist_pendencias p where p.id_funcionario = e.id and p.status = 'pending'),
        'checklists_avulsos', (select count(*) from public.checklist_conclusoes_avulsas cv
                               where cv.id_funcionario = e.id and (cv.completado_em at time zone 'America/Manaus')::date between v_inicio and v_fim)
      ) order by e.apelido), '[]'::jsonb) from emp e),
    (select coalesce(jsonb_agg(jsonb_build_object('versao', i.versao, 'codigo', i.codigo, 'titulo', i.titulo, 'quantidade', i.n)
                               order by i.n desc, i.versao, i.codigo), '[]'::jsonb) from itens i)
  into v_n, v_loja, v_por, v_itens;

  select coalesce(jsonb_agg(jsonb_build_object('em', e.criado_em, 'anterior', e.politica_anterior, 'nova', e.politica_nova)
                            order by e.criado_em, e.id), '[]'::jsonb)
  into v_politicas
  from public.checklist_policy_eventos e
  where (e.criado_em at time zone 'America/Manaus')::date between v_inicio and v_fim;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'checklist_conformidade', 'ok', v_n, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object(
      'data_inicio', v_inicio,
      'data_fim', v_fim,
      'politica_atual', (select c.policy from public.checklist_config c where c.id = 1),
      'mudancas_politica', v_politicas,
      'loja', v_loja,
      'por_vendedor', v_por,
      'itens_nao_confirmados_em_excecoes', v_itens
    ),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1)
  );
end;
$$;

revoke all on function public.rene_checklist_conformidade(date, date) from public, anon, authenticated, service_role;
grant execute on function public.rene_checklist_conformidade(date, date) to anon;

notify pgrst, 'reload schema';

commit;
