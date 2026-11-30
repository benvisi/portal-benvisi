begin;

-- =============================================================================
-- Escala — closed-holiday FERIADO support + December 2026 date-level config
--
-- 1. Date-level configuration for December 2026 (additive data only; dates
--    whose hours equal loja_horario_padrao are deliberately not seeded):
--      - feriados: 08/12 Nossa Senhora da Conceição (municipal, Manaus —
--        store OPEN with reduced hours) and 25/12 Natal (nacional — store
--        CLOSED);
--      - loja_horario_excecao: the store-hour exceptions from the final
--        December workbook ("Horário da loja" row). 23/12 closes at 23:59:
--        23:59 is the internal sentinel for "closes at midnight" — the
--        employee-facing UI renders an END time of 23:59 as 00:00. No
--        general overnight-shift support exists or is implied.
--
-- 2. escala_processar_importacao learns the literal cell value FERIADO.
--    It is valid ONLY when the date is registered in feriados AND the
--    effective store hours (loja_horario_do_dia) report fechada = true;
--    anything else blocks the import (FERIADO_INVALIDO) instead of guessing.
--    A valid FERIADO cell is a confirmation that the date-level closed
--    holiday is intentional — it is NOT persisted (escala_entradas.status
--    keeps its trabalho/folga/ferias constraint) and is excluded from the
--    persisted-row counter, the revision diff and the insert. It still
--    counts as "filled" for DUPLICADO / FUNCIONARIO_SEM_ESCALA checks.
--    Everything else is unchanged since 20260927_103 (which, like every
--    earlier Escala migration, remains immutable history).
--
-- 3. get_escala_periodo / get_minha_escala_mes derive secao = 'feriado' for
--    a date with no escala_entradas row when: the month has an ACTIVE
--    publication, the date is in feriados, and the store is closed. This
--    sits before the missing-row => 'a_confirmar' fallback, so:
--      - an explicit persisted row (trabalho/folga/ferias) still wins;
--      - an OPEN holiday keeps showing each employee's real schedule;
--      - an UNPUBLISHED month is still returned as a_confirmar at the RPC
--        level (internal only — every employee-facing view gates on
--        list_escala_meses_publicados and shows "não publicada" instead),
--        so seeding feriados/exceptions never exposes an unpublished month.
--    Only the secao CASE changes; session/visibility/gerência logic, grants
--    and output columns are identical to 20260826_002.
--
-- Downstream (Limpeza, Estoque — Organização Semanal) needs no change: both
-- only ever consider escala_entradas rows with status = 'trabalho', and a
-- closed holiday persists none.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. December 2026 date-level configuration
-- -----------------------------------------------------------------------------
insert into public.feriados (data, nome, abrangencia) values
  (date '2026-12-08', 'Nossa Senhora da Conceição', 'municipal'),
  (date '2026-12-25', 'Natal', 'nacional');

insert into public.loja_horario_excecao (data, abertura, fechamento, fechada, motivo) values
  (date '2026-12-08', time '14:00', time '21:00', false, 'Feriado municipal — Nossa Senhora da Conceição'),
  (date '2026-12-18', time '10:00', time '23:00', false, 'Horário estendido de Natal'),
  (date '2026-12-19', time '10:00', time '23:00', false, 'Horário estendido de Natal'),
  (date '2026-12-20', time '10:00', time '23:00', false, 'Horário estendido de Natal'),
  (date '2026-12-21', time '10:00', time '23:00', false, 'Horário estendido de Natal'),
  (date '2026-12-22', time '10:00', time '23:00', false, 'Horário estendido de Natal'),
  (date '2026-12-23', time '10:00', time '23:59', false, 'Horário estendido de Natal (fecha à meia-noite; 23:59 = 00:00)'),
  (date '2026-12-24', time '09:00', time '18:00', false, 'Véspera de Natal'),
  (date '2026-12-25', null, null, true, 'Natal — loja fechada'),
  (date '2026-12-31', time '09:00', time '18:00', false, 'Véspera de Ano-Novo');

-- -----------------------------------------------------------------------------
-- 2. escala_processar_importacao — FERIADO support
-- -----------------------------------------------------------------------------
create or replace function public.escala_processar_importacao(
  p_session_token text,
  p_mes_referencia date,
  p_nome_arquivo text,
  p_funcionarios_planilha text[],
  p_entradas jsonb,
  p_publicar boolean default false
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ctx record;
  v_mes date := date_trunc('month', p_mes_referencia)::date;
  v_bloqueios jsonb := '[]'::jsonb;
  v_avisos jsonb := '[]'::jsonb;
  v_diff jsonb := '[]'::jsonb;
  v_publicacao_ativa_id uuid;
  v_is_revisao boolean;
  v_nova_publicacao_id uuid := null;
  v_registros bigint := 0;
  v_funcionarios bigint := 0;
  v_dias integer;
  v_status text := 'pronto';
  v_datas_afetadas date[];
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if v_ctx.cargo <> 'Administrador' then
    raise exception using errcode = 'P0001', message = 'SEM_PERMISSAO_ESCALA';
  end if;

  if p_mes_referencia is null then
    raise exception using errcode = 'P0001', message = 'MES_REFERENCIA_OBRIGATORIO';
  end if;

  drop table if exists tmp_escala_raw;
  drop table if exists tmp_escala_resolvida;

  create temporary table tmp_escala_raw on commit drop as
  select
    (elem->>'nome_planilha') as nome_planilha,
    nullif(elem->>'data', '')::date as data,
    (elem->>'valor') as valor
  from jsonb_array_elements(coalesce(p_entradas, '[]'::jsonb)) as elem;

  create temporary table tmp_escala_resolvida on commit drop as
  with normalizado as (
    select
      r.nome_planilha,
      r.data,
      upper(btrim(r.valor)) as valor_norm,
      f.id as id_funcionario,
      f.apelido::text as apelido
    from tmp_escala_raw r
    left join public.funcionarios f
      on f.escala_nome_planilha = r.nome_planilha
      and f.is_active = true
      and f.cargo <> 'Administrador'
  ),
  classificado as (
    select
      n.*,
      h.abertura,
      h.fechamento,
      h.fechada,
      case
        when n.data is null or n.valor_norm is null or n.valor_norm = '' then 'VALOR_VAZIO'
        when n.id_funcionario is null then 'FUNCIONARIO_NAO_MAPEADO'
        when n.data < v_mes or n.data >= (v_mes + interval '1 month')::date then 'DATA_FORA_DO_MES'
        when n.valor_norm = 'FOLGA' then null
        when n.valor_norm in ('FÉRIAS', 'FERIAS') then null
        -- FERIADO only confirms a registered holiday on which the store is
        -- closed; any other date blocks rather than guessing a meaning.
        when n.valor_norm = 'FERIADO' then
          case
            when fer.data is not null and coalesce(h.fechada, false) then null
            else 'FERIADO_INVALIDO'
          end
        when n.valor_norm ~ '^[0-9]{1,2}:[0-9]{2}-[0-9]{1,2}:[0-9]{2}$' then
          case
            when split_part(n.valor_norm, '-', 2)::time <= split_part(n.valor_norm, '-', 1)::time
              then 'HORARIO_INCOERENTE'
            else null
          end
        when n.valor_norm in ('MANHÃ', 'MANHA', 'TARDE') then
          case
            when coalesce(h.fechada, true) or h.abertura is null or h.fechamento is null
              then 'TURNO_NAO_DERIVAVEL'
            else null
          end
        else 'VALOR_NAO_RECONHECIDO'
      end as problema
    from normalizado n
    left join lateral public.loja_horario_do_dia(n.data) h on true
    left join public.feriados fer on fer.data = n.data
  )
  select
    c.nome_planilha,
    c.data,
    c.valor_norm,
    c.id_funcionario,
    c.apelido,
    c.problema,
    case
      when c.problema is not null then null
      when c.valor_norm = 'FOLGA' then 'folga'
      when c.valor_norm in ('FÉRIAS', 'FERIAS') then 'ferias'
      -- Internal-only marker: never persisted (see the status <> 'feriado'
      -- filters on the counter, diff and insert below).
      when c.valor_norm = 'FERIADO' then 'feriado'
      else 'trabalho'
    end as status,
    case
      when c.problema is not null then null
      when c.valor_norm ~ '^[0-9]{1,2}:[0-9]{2}-[0-9]{1,2}:[0-9]{2}$'
        then split_part(c.valor_norm, '-', 1)::time
      when c.valor_norm in ('MANHÃ', 'MANHA') then c.abertura
      when c.valor_norm = 'TARDE' then c.abertura + (c.fechamento - c.abertura) / 2
      else null
    end as hora_inicio,
    case
      when c.problema is not null then null
      when c.valor_norm ~ '^[0-9]{1,2}:[0-9]{2}-[0-9]{1,2}:[0-9]{2}$'
        then split_part(c.valor_norm, '-', 2)::time
      when c.valor_norm in ('MANHÃ', 'MANHA') then c.abertura + (c.fechamento - c.abertura) / 2
      when c.valor_norm = 'TARDE' then c.fechamento
      else null
    end as hora_fim
  from classificado c;

  select coalesce(
    jsonb_agg(jsonb_build_object('codigo', problema, 'mensagem', mensagem)
      order by problema, nome_planilha, data),
    '[]'::jsonb
  )
  into v_bloqueios
  from (
    select distinct
      problema,
      nome_planilha,
      data,
      case problema
        when 'FUNCIONARIO_NAO_MAPEADO' then
          format('Funcionário "%s" não foi encontrado no Portal (%s).',
            nome_planilha, to_char(data, 'DD/MM/YYYY'))
        when 'DATA_FORA_DO_MES' then
          format('%s: data %s está fora do mês selecionado.',
            nome_planilha, to_char(data, 'DD/MM/YYYY'))
        when 'HORARIO_INCOERENTE' then
          format('%s em %s: horário "%s" é inválido.',
            nome_planilha, to_char(data, 'DD/MM/YYYY'), valor_norm)
        when 'TURNO_NAO_DERIVAVEL' then
          format('%s em %s: não foi possível calcular o horário de "%s" (loja fechada nesse dia).',
            nome_planilha, to_char(data, 'DD/MM/YYYY'), valor_norm)
        when 'VALOR_NAO_RECONHECIDO' then
          format('%s em %s: valor "%s" não é reconhecido.',
            nome_planilha, to_char(data, 'DD/MM/YYYY'), valor_norm)
        when 'FERIADO_INVALIDO' then
          format('%s em %s: "FERIADO" só é aceito em feriado cadastrado com a loja fechada.',
            nome_planilha, to_char(data, 'DD/MM/YYYY'))
        when 'VALOR_VAZIO' then
          format('%s: célula sem data ou valor válido.', nome_planilha)
      end as mensagem
    from tmp_escala_resolvida
    where problema is not null
  ) t;

  select v_bloqueios || coalesce(
    jsonb_agg(jsonb_build_object(
      'codigo', 'DUPLICADO',
      'mensagem', format('%s: mais de um valor encontrado para %s.', apelido, to_char(data, 'DD/MM/YYYY'))
    ) order by apelido, data),
    '[]'::jsonb
  )
  into v_bloqueios
  from (
    select apelido, data
    from tmp_escala_resolvida
    where problema is null
    group by id_funcionario, apelido, data
    having count(*) > 1
  ) d;

  if jsonb_array_length(v_bloqueios) = 0 then
    select count(*) into v_registros
    from tmp_escala_resolvida
    where problema is null and status <> 'feriado';
    if v_registros = 0 then
      v_bloqueios := v_bloqueios || jsonb_build_array(jsonb_build_object(
        'codigo', 'NENHUM_DADO_VALIDO',
        'mensagem', 'Nenhum dado de escala válido foi encontrado para o mês selecionado.'
      ));
    end if;
  end if;

  if jsonb_array_length(v_bloqueios) > 0 then
    return jsonb_build_object(
      'status', 'bloqueado',
      'mes_referencia', v_mes,
      'bloqueios', v_bloqueios,
      'avisos', '[]'::jsonb,
      'diff', '[]'::jsonb,
      'contadores', jsonb_build_object('funcionarios', 0, 'dias', 0, 'registros', 0),
      'is_revisao', null,
      'publicacao_id', null,
      'publicacao_anterior_id', null
    );
  end if;

  -- registros = rows that will actually be persisted (FERIADO excluded).
  select count(distinct id_funcionario), count(*) filter (where status <> 'feriado')
  into v_funcionarios, v_registros
  from tmp_escala_resolvida
  where problema is null;

  v_dias := extract(day from ((v_mes + interval '1 month' - interval '1 day')))::int;

  select coalesce(
    jsonb_agg(jsonb_build_object(
      'codigo', 'FUNCIONARIO_AUSENTE',
      'mensagem', format('%s não aparece na escala deste mês.', f.apelido)
    ) order by f.apelido),
    '[]'::jsonb
  )
  into v_avisos
  from public.funcionarios f
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.escala_nome_planilha is not null
    and not exists (
      select 1 from unnest(coalesce(p_funcionarios_planilha, array[]::text[])) np
      where f.escala_nome_planilha = np
    );

  select v_avisos || coalesce(
    jsonb_agg(jsonb_build_object(
      'codigo', 'FUNCIONARIO_SEM_ESCALA',
      'mensagem', format('%s está na planilha, mas sem nenhum dia preenchido neste mês.', f.apelido)
    ) order by f.apelido),
    '[]'::jsonb
  )
  into v_avisos
  from public.funcionarios f
  where f.is_active = true
    and f.cargo <> 'Administrador'
    and f.escala_nome_planilha is not null
    and exists (
      select 1 from unnest(coalesce(p_funcionarios_planilha, array[]::text[])) np
      where f.escala_nome_planilha = np
    )
    and not exists (
      select 1 from tmp_escala_resolvida t
      where t.id_funcionario = f.id and t.problema is null
    );

  select id into v_publicacao_ativa_id
  from public.escala_publicacoes
  where mes_referencia = v_mes and ativa = true;

  v_is_revisao := v_publicacao_ativa_id is not null;

  select coalesce(
    jsonb_agg(jsonb_build_object(
      'tipo', tipo,
      'id_funcionario', id_funcionario,
      'apelido', apelido,
      'data', data,
      'de_status', de_status,
      'de_hora_inicio', de_hora_inicio,
      'de_hora_fim', de_hora_fim,
      'para_status', para_status,
      'para_hora_inicio', para_hora_inicio,
      'para_hora_fim', para_hora_fim
    ) order by apelido, data),
    '[]'::jsonb
  )
  into v_diff
  from (
    select
      f.id as id_funcionario,
      f.apelido::text as apelido,
      coalesce(novo.data, antigo.data) as data,
      antigo.status as de_status,
      antigo.hora_inicio as de_hora_inicio,
      antigo.hora_fim as de_hora_fim,
      novo.status as para_status,
      novo.hora_inicio as para_hora_inicio,
      novo.hora_fim as para_hora_fim,
      case
        when antigo.id_funcionario is null then 'adicionado'
        when novo.id_funcionario is null then 'removido'
        else 'alterado'
      end as tipo
    from (
      select * from tmp_escala_resolvida
      where problema is null and status <> 'feriado'
    ) novo
    full outer join (
      select e.id_funcionario, e.data, e.status, e.hora_inicio, e.hora_fim
      from public.escala_entradas e
      where e.id_publicacao = v_publicacao_ativa_id
    ) antigo
      on antigo.id_funcionario = novo.id_funcionario and antigo.data = novo.data
    join public.funcionarios f on f.id = coalesce(novo.id_funcionario, antigo.id_funcionario)
    where v_publicacao_ativa_id is not null
      and (
        antigo.id_funcionario is null
        or novo.id_funcionario is null
        or antigo.status is distinct from novo.status
        or antigo.hora_inicio is distinct from novo.hora_inicio
        or antigo.hora_fim is distinct from novo.hora_fim
      )
  ) diff_rows;

  -- The zero-diff revision guard: even a forced p_publicar = true never
  -- writes anything when this month is already published identically.
  if p_publicar and not (v_is_revisao and jsonb_array_length(v_diff) = 0) then
    select id into v_publicacao_ativa_id
    from public.escala_publicacoes
    where mes_referencia = v_mes and ativa = true
    for update;

    if v_publicacao_ativa_id is not null then
      update public.escala_publicacoes
      set ativa = false
      where id = v_publicacao_ativa_id;
    end if;

    insert into public.escala_publicacoes
      (mes_referencia, publicado_por, ativa, nome_arquivo, publicacao_anterior_id)
    values
      (v_mes, v_ctx.id_funcionario, true, p_nome_arquivo, v_publicacao_ativa_id)
    returning id into v_nova_publicacao_id;

    insert into public.escala_entradas (id_publicacao, id_funcionario, data, status, hora_inicio, hora_fim)
    select v_nova_publicacao_id, id_funcionario, data, status, hora_inicio, hora_fim
    from tmp_escala_resolvida
    where problema is null and status <> 'feriado';

    v_status := 'publicado';

    if v_is_revisao then
      select coalesce(array_agg(distinct (elem->>'data')::date), array[]::date[])
      into v_datas_afetadas
      from jsonb_array_elements(v_diff) elem;
    else
      select array_agg(d::date)
      into v_datas_afetadas
      from generate_series(v_mes, (v_mes + interval '1 month' - interval '1 day')::date, interval '1 day') d;
    end if;

    -- Limpeza sync hook (2026-09-25). See 20260925_103's header comment for
    -- the full transaction-semantics/SAVEPOINT rationale — unchanged here.
    begin
      perform public.limpeza_sincronizar_datas_afetadas(v_datas_afetadas);
    exception when others then
      null;
    end;

    -- Estoque — Organização Semanal sync hook (2026-09-27). Same isolation
    -- pattern as Limpeza above, and independent of it: a failure here
    -- cannot affect Limpeza's sync or the Escala publication itself, and
    -- vice versa. Recovery path: estoque_organizacao_sincronizar_manual
    -- (a future Gerenciar-tab "Sincronizar" action, mirroring Limpeza's).
    begin
      perform public.estoque_organizacao_sincronizar_datas_afetadas(v_datas_afetadas);
    exception when others then
      null;
    end;
  end if;

  return jsonb_build_object(
    'status', v_status,
    'mes_referencia', v_mes,
    'bloqueios', '[]'::jsonb,
    'avisos', v_avisos,
    'diff', v_diff,
    'contadores', jsonb_build_object('funcionarios', v_funcionarios, 'dias', v_dias, 'registros', v_registros),
    'is_revisao', v_is_revisao,
    'publicacao_id', v_nova_publicacao_id,
    'publicacao_anterior_id', v_publicacao_ativa_id
  );
end;
$$;

revoke all on function public.escala_processar_importacao(text, date, text, text[], jsonb, boolean) from public;
grant execute on function public.escala_processar_importacao(text, date, text, text[], jsonb, boolean) to anon;

-- -----------------------------------------------------------------------------
-- 3. Read RPCs — derived 'feriado' section for registered closed holidays
-- -----------------------------------------------------------------------------
create or replace function public.get_escala_periodo(
  p_session_token text,
  p_data_inicio date,
  p_data_fim date
)
returns table (
  data date,
  id_funcionario uuid,
  nome text,
  apelido text,
  secao text,
  hora_inicio time,
  hora_fim time,
  feriado_nome text,
  feriado_abrangencia text
)
language plpgsql
security definer
set search_path = public
stable
as $$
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

  -- Server-owned visibility rule (Blueprint section 16.2): Administrador can
  -- view gerência rows without personally being a Gestão member; a Gestão
  -- member can view them because they are one. Nobody else can. Unchanged.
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
      -- Registered holiday with the store closed, in a published month:
      -- derived date-level FERIADO, checked before the missing-row fallback.
      -- An open holiday never reaches this branch (h.fechada = false).
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    -- Gerência hours are withheld (manager defines them flexibly); the real
    -- stored times are still used above to classify the section.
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
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$$;

revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;

-- ---------------------------------------------------------------------------
-- get_minha_escala_mes — the caller's own schedule for one month (Mês)
-- ---------------------------------------------------------------------------
create or replace function public.get_minha_escala_mes(
  p_session_token text,
  p_mes date
)
returns table (
  data date,
  secao text,
  hora_inicio time,
  hora_fim time,
  feriado_nome text,
  feriado_abrangencia text
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_ctx record;
  v_mes_ref date;
  v_gestao boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_mes_ref := date_trunc('month', p_mes)::date;

  select f.escala_grupo_gestao into v_gestao
  from public.funcionarios f
  where f.id = v_ctx.id_funcionario;

  return query
  select
    d.dia::date,
    case
      when e.status = 'folga' then 'folga'
      when e.status = 'ferias' then 'ferias'
      when e.status = 'trabalho'
        then public.escala_classificar_turno(e.hora_inicio, e.hora_fim, h.abertura, h.fechamento)
      -- Registered holiday with the store closed, in a published month:
      -- derived date-level FERIADO, checked before the missing-row fallback.
      -- An open holiday never reaches this branch (h.fechada = false).
      when e.id is null and ep.id is not null and fer.data is not null and h.fechada
        then 'feriado'
      else 'a_confirmar'
    end as secao,
    -- A gerência caller's own hours are withheld here too, for consistency
    -- with the team view; the section label still reflects the real shift.
    case when e.status = 'trabalho' and coalesce(v_gestao, false) then null else e.hora_inicio end,
    case when e.status = 'trabalho' and coalesce(v_gestao, false) then null else e.hora_fim end,
    fer.nome as feriado_nome,
    fer.abrangencia as feriado_abrangencia
  from generate_series(
    v_mes_ref,
    (v_mes_ref + interval '1 month' - interval '1 day')::date,
    interval '1 day'
  ) as d(dia)
  cross join lateral public.loja_horario_do_dia(d.dia::date) h
  left join public.feriados fer on fer.data = d.dia::date
  left join public.escala_publicacoes ep
    on ep.mes_referencia = v_mes_ref and ep.ativa = true
  left join public.escala_entradas e
    on e.id_publicacao = ep.id and e.id_funcionario = v_ctx.id_funcionario and e.data = d.dia::date
  order by d.dia;
end;
$$;

revoke all on function public.get_minha_escala_mes(text, date) from public;
grant execute on function public.get_minha_escala_mes(text, date) to anon;

commit;
