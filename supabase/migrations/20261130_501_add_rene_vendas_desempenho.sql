begin;

-- =============================================================================
-- Portal Benvisi API — Slice 3: sales, conversion and individual performance
-- (read-only).
--
-- Sales reuse the existing internal helpers unchanged (the same ones behind
-- the Gerente/Administrador "Relatório de vendas"):
--   resolver_periodo_vendas, resolver_janelas_comparativo,
--   vendas_metricas_intervalo (net sales, tickets, pieces, ticket médio,
--   PA, PM per mapped seller, "Outros" and store total).
-- Atendimento conversion reuses the approved Card #36 definition
-- (get_atendimento_resumo_hoje + src/lib/atendimentoResumoHoje.ts):
--   concluded atendimentos (status 'concluido') by Manaus date of
--   concluido_em, attributed to the responsible employee (id_funcionario);
--   conversion % = round(100 * convertido outcomes / all customer outcomes),
--   null when there are no outcomes. Generalised from "today" to a period
--   (OPEN DECISION D3.1, see docs).
-- Never returned: legal names, employee ids, customer free text
-- (atendimento_clientes.detalhe), Linx seller codes.
--
-- Endpoints:
--   rene_vendas_periodo          scope 'vendas'
--   rene_vendas_comparativo      scope 'vendas'
--   rene_atendimentos_resumo     scope 'atendimentos'
--   rene_desempenho_individual   scope 'desempenho'
-- Depends on 20261127_101. Sorts after 20261130_401.
-- Rollback: supabase/rollback/20261130_501_rene_vendas_desempenho_ROLLBACK.sql.
-- =============================================================================

-- Store branch used by every sales endpoint; same value as the employee
-- sales RPCs' default p_codigo_filial.
alter table public.api_config
  add column codigo_filial text not null default '060420' check (codigo_filial ~ '^[0-9]{6}$');

insert into public.api_escopos (codigo, descricao) values
  ('vendas', 'Métricas de vendas da loja e por vendedor, e comparativo anual'),
  ('atendimentos', 'Volumes, resultados e conversão de atendimentos'),
  ('desempenho', 'Desempenho individual: vendas e conversão por vendedor');

insert into public.api_endpoints (codigo, escopo, parametros_auditaveis) values
  ('vendas_periodo', 'vendas', array['periodo', 'data_inicio', 'data_fim']),
  ('vendas_comparativo', 'vendas', array['periodo', 'incluir_hoje', 'anos']),
  ('atendimentos_resumo', 'atendimentos', array['data_inicio', 'data_fim']),
  ('desempenho_individual', 'desempenho', array['data_inicio', 'data_fim']);

-- -----------------------------------------------------------------------------
-- Internal: resolve a reporting window. Either a preset p_periodo ('hoje',
-- 'mes', 'ano', 'ultimos_12_meses', via resolver_periodo_vendas) or an explicit
-- [p_data_inicio, p_data_fim] (both required, inicio <= fim <= today Manaus,
-- at most p_max_dias days). Returns no row when invalid.
-- -----------------------------------------------------------------------------
create or replace function public.api_resolver_intervalo(
  p_periodo text,
  p_data_inicio date,
  p_data_fim date,
  p_max_dias integer default 366
)
returns table (data_inicio date, data_fim date)
language plpgsql
stable
set search_path = public, pg_temp
as $$
declare
  v_hoje date := (now() at time zone 'America/Manaus')::date;
begin
  if p_periodo is not null then
    if p_data_inicio is not null or p_data_fim is not null
       or p_periodo not in ('hoje', 'mes', 'ano', 'ultimos_12_meses') then
      return;
    end if;
    return query select r.data_inicio, r.data_fim from public.resolver_periodo_vendas(p_periodo, v_hoje) r;
    return;
  end if;
  if p_data_inicio is null or p_data_fim is null or p_data_inicio > p_data_fim
     or p_data_fim > v_hoje or p_data_fim - p_data_inicio + 1 > p_max_dias then
    return;
  end if;
  data_inicio := p_data_inicio;
  data_fim := p_data_fim;
  return next;
end;
$$;

-- Internal: per-employee atendimento outcomes in a window (approved Card #36
-- definition, generalised to a period). Responsible employee; apelido only.
create or replace function public.api_atendimento_conversao(p_data_inicio date, p_data_fim date)
returns table (
  id_funcionario uuid,
  apelido text,
  atendimentos integer,
  clientes integer,
  convertidos integer
)
language sql
stable
set search_path = public, pg_temp
as $$
  with a as (
    select at.id, at.id_funcionario
    from public.atendimentos at
    where at.status = 'concluido'
      and (at.concluido_em at time zone 'America/Manaus')::date between p_data_inicio and p_data_fim
  )
  select
    a.id_funcionario,
    f.apelido::text,
    count(distinct a.id)::integer,
    count(ac.id)::integer,
    count(ac.id) filter (where ac.categoria = 'convertido')::integer
  from a
  join public.funcionarios f on f.id = a.id_funcionario
  left join public.atendimento_clientes ac on ac.id_atendimento = a.id
  group by a.id_funcionario, f.apelido;
$$;

create or replace function public.api_percentual(p_parte integer, p_total integer)
returns integer
language sql
immutable
set search_path = public, pg_temp
as $$
  select case when coalesce(p_total, 0) <= 0 then null else round(100.0 * p_parte / p_total)::integer end;
$$;

revoke all on function public.api_resolver_intervalo(text, date, date, integer) from public, anon, authenticated, service_role;
revoke all on function public.api_atendimento_conversao(date, date) from public, anon, authenticated, service_role;
revoke all on function public.api_percentual(integer, integer) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- rene_vendas_periodo — sales metrics per seller, "Outros" and store total.
-- -----------------------------------------------------------------------------
create or replace function public.rene_vendas_periodo(
  p_periodo text default null,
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
  v_params jsonb := jsonb_build_object('periodo', left(p_periodo, 20), 'data_inicio', p_data_inicio, 'data_fim', p_data_fim);
  v_linhas jsonb;
  v_n integer;
  v_atualizado timestamptz;
begin
  select * into v_auth from public.api_autorizar('vendas_periodo');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  select r.data_inicio, r.data_fim into v_inicio, v_fim
  from public.api_resolver_intervalo(p_periodo, p_data_inicio, p_data_fim, 366) r;
  if v_inicio is null then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'vendas_periodo', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'vendedor', case when m.eh_total then 'Total da loja' when m.eh_outros then 'Outros' else f.apelido::text end,
           'tipo', case when m.eh_total then 'total' when m.eh_outros then 'outros' else 'vendedor' end,
           'venda_liquida', m.venda_liquida,
           'tickets', m.tickets,
           'pecas_brutas', m.pecas_brutas,
           'pecas_troca', m.pecas_troca,
           'pecas_liquidas', m.pecas_liquidas,
           'ticket_medio', m.ticket_medio,
           'pa', m.pa,
           'pm', m.pm
         ) order by m.ordem), '[]'::jsonb),
         count(*)::integer,
         max(m.atualizado_em)
  into v_linhas, v_n, v_atualizado
  from public.vendas_metricas_intervalo((select c.codigo_filial from public.api_config c where c.id = 1), v_inicio, v_fim)
       with ordinality as m(funcionario_id, vendedor_nome, eh_outros, eh_total, venda_liquida, tickets, pecas_brutas,
                            pecas_troca, pecas_liquidas, ticket_medio, pa, pm, atualizado_em, ordem)
  left join public.funcionarios f on f.id = m.funcionario_id;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'vendas_periodo', 'ok', v_n, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object('data_inicio', v_inicio, 'data_fim', v_fim, 'linhas', v_linhas),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1, 'vendas_atualizado_em', v_atualizado)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- rene_vendas_comparativo — store totals for the same window across years
-- (same windows as the Portal comparison: weekday-aligned for 'hoje').
-- -----------------------------------------------------------------------------
create or replace function public.rene_vendas_comparativo(
  p_periodo text default null,
  p_incluir_hoje boolean default true,
  p_anos integer default 4
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_temp
as $$
declare
  v_auth record;
  v_params jsonb := jsonb_build_object('periodo', left(p_periodo, 20), 'incluir_hoje', p_incluir_hoje, 'anos', p_anos);
  v_janelas jsonb;
  v_n integer;
  v_atualizado timestamptz;
begin
  select * into v_auth from public.api_autorizar('vendas_comparativo');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  if p_periodo is null or p_periodo not in ('hoje', 'mes', 'ano', 'ultimos_12_meses')
     or p_incluir_hoje is null or p_anos is null or p_anos not between 1 and 10 then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'vendas_comparativo', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'anos_atras', j.anos_atras,
           'data_inicio', j.data_inicio,
           'data_fim', j.data_fim,
           'venda_liquida', t.venda_liquida,
           'tickets', t.tickets,
           'pecas_liquidas', t.pecas_liquidas,
           'ticket_medio', t.ticket_medio,
           'pa', t.pa,
           'pm', t.pm
         ) order by j.anos_atras desc), '[]'::jsonb),
         count(*)::integer,
         max(t.atualizado_em)
  into v_janelas, v_n, v_atualizado
  from public.resolver_janelas_comparativo(p_periodo, p_incluir_hoje, (now() at time zone 'America/Manaus')::date, p_anos) j
  cross join lateral (
    select m.*
    from public.vendas_metricas_intervalo((select c.codigo_filial from public.api_config c where c.id = 1), j.data_inicio, j.data_fim) m
    where m.eh_total
  ) t;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'vendas_comparativo', 'ok', v_n, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object('periodo', p_periodo, 'incluir_hoje', p_incluir_hoje, 'janelas', v_janelas),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1, 'vendas_atualizado_em', v_atualizado)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- rene_atendimentos_resumo — volumes, outcomes and conversion in a window
-- (max 366 days). Store totals, per employee (apelido asc — not a ranking)
-- and outcome counts by category/motive label.
-- -----------------------------------------------------------------------------
create or replace function public.rene_atendimentos_resumo(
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
  v_total jsonb;
  v_por jsonb;
  v_motivos jsonb;
  v_n integer;
begin
  select * into v_auth from public.api_autorizar('atendimentos_resumo');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  select r.data_inicio, r.data_fim into v_inicio, v_fim
  from public.api_resolver_intervalo(null, p_data_inicio, p_data_fim, 366) r;
  if v_inicio is null then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'atendimentos_resumo', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  select
    jsonb_build_object(
      'atendimentos', coalesce(sum(c.atendimentos), 0),
      'clientes', coalesce(sum(c.clientes), 0),
      'convertidos', coalesce(sum(c.convertidos), 0),
      'nao_convertidos', coalesce(sum(c.clientes - c.convertidos), 0),
      'conversao_percentual', public.api_percentual(coalesce(sum(c.convertidos), 0)::integer, coalesce(sum(c.clientes), 0)::integer)
    ),
    coalesce(jsonb_agg(jsonb_build_object(
      'vendedor', c.apelido,
      'atendimentos', c.atendimentos,
      'clientes', c.clientes,
      'convertidos', c.convertidos,
      'conversao_percentual', public.api_percentual(c.convertidos, c.clientes)
    ) order by c.apelido) filter (where c.id_funcionario is not null), '[]'::jsonb),
    count(*)::integer
  into v_total, v_por, v_n
  from public.api_atendimento_conversao(v_inicio, v_fim) c;

  select coalesce(jsonb_agg(jsonb_build_object('categoria', x.categoria, 'motivo', x.motivo_rotulo, 'quantidade', x.n)
                            order by x.categoria, x.n desc, x.motivo_rotulo), '[]'::jsonb)
  into v_motivos
  from (
    select ac.categoria, ac.motivo_rotulo, count(*)::integer as n
    from public.atendimentos at
    join public.atendimento_clientes ac on ac.id_atendimento = at.id
    where at.status = 'concluido'
      and (at.concluido_em at time zone 'America/Manaus')::date between v_inicio and v_fim
    group by ac.categoria, ac.motivo_rotulo
  ) x;

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'atendimentos_resumo', 'ok', v_n, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object('data_inicio', v_inicio, 'data_fim', v_fim, 'loja', v_total,
                                'por_vendedor', v_por, 'resultados', v_motivos),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1)
  );
end;
$$;

-- -----------------------------------------------------------------------------
-- rene_desempenho_individual — per employee: sales (mapped sellers) and
-- atendimento conversion side by side, apelido asc. Window max 366 days.
-- -----------------------------------------------------------------------------
create or replace function public.rene_desempenho_individual(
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
  v_itens jsonb;
  v_n integer;
  v_atualizado timestamptz;
begin
  select * into v_auth from public.api_autorizar('desempenho_individual');
  if not v_auth.autorizado then
    return public.api_resposta_erro(v_auth.erro);
  end if;

  select r.data_inicio, r.data_fim into v_inicio, v_fim
  from public.api_resolver_intervalo(null, p_data_inicio, p_data_fim, 366) r;
  if v_inicio is null then
    perform public.api_registrar_auditoria(v_auth.id_credencial, 'desempenho_individual', 'parametro_invalido', null, v_params);
    return public.api_resposta_erro('PARAMETRO_INVALIDO');
  end if;

  with v as (
    select m.* from public.vendas_metricas_intervalo((select c.codigo_filial from public.api_config c where c.id = 1), v_inicio, v_fim) m
    where not m.eh_total and not m.eh_outros and m.funcionario_id is not null
  ),
  a as (
    select * from public.api_atendimento_conversao(v_inicio, v_fim)
  ),
  j as (
    select coalesce(v.funcionario_id, a.id_funcionario) as id, v.*, a.atendimentos, a.clientes, a.convertidos
    from v full join a on a.id_funcionario = v.funcionario_id
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'vendedor', f.apelido::text,
           'venda_liquida', j.venda_liquida,
           'tickets', j.tickets,
           'pecas_liquidas', j.pecas_liquidas,
           'ticket_medio', j.ticket_medio,
           'pa', j.pa,
           'pm', j.pm,
           'atendimentos', coalesce(j.atendimentos, 0),
           'clientes', coalesce(j.clientes, 0),
           'convertidos', coalesce(j.convertidos, 0),
           'conversao_percentual', public.api_percentual(j.convertidos, j.clientes)
         ) order by f.apelido), '[]'::jsonb),
         count(*)::integer,
         max(j.atualizado_em)
  into v_itens, v_n, v_atualizado
  from j
  join public.funcionarios f on f.id = j.id
  where f.cargo not in ('Observador', 'Assistente');

  perform public.api_registrar_auditoria(v_auth.id_credencial, 'desempenho_individual', 'ok', v_n, v_params);

  return jsonb_build_object(
    'ok', true,
    'dados', jsonb_build_object('data_inicio', v_inicio, 'data_fim', v_fim, 'vendedores', v_itens),
    'meta', jsonb_build_object('gerado_em', now(), 'versao_api', 1, 'vendas_atualizado_em', v_atualizado)
  );
end;
$$;

revoke all on function public.rene_vendas_periodo(text, date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_vendas_comparativo(text, boolean, integer) from public, anon, authenticated, service_role;
revoke all on function public.rene_atendimentos_resumo(date, date) from public, anon, authenticated, service_role;
revoke all on function public.rene_desempenho_individual(date, date) from public, anon, authenticated, service_role;
grant execute on function public.rene_vendas_periodo(text, date, date) to anon;
grant execute on function public.rene_vendas_comparativo(text, boolean, integer) to anon;
grant execute on function public.rene_atendimentos_resumo(date, date) to anon;
grant execute on function public.rene_desempenho_individual(date, date) to anon;

notify pgrst, 'reload schema';

commit;
