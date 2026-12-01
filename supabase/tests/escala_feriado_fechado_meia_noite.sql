-- Behaviour tests for 20261130_001_escala_feriado_fechado_e_configuracao_dezembro_2026.
-- Run on QA (or another rollback-safe target) AFTER that migration, as postgres.
-- Assumes December 2026 has no active publication yet (true in QA).
-- Rollback-safe: everything runs inside one DO block that ends by raising
-- 'ALL_TESTS_PASSED_ROLLBACK'. Any failed assertion raises a different error.
-- Uses only synthetic employees and sessions.
do $$
declare
  v_adm uuid;
  v_a uuid;
  v_b uuid;
  v_c uuid;
  v_d uuid;
  v_tok_adm text;
  v_tok_a text;
  v_tok_b text;
  v_tok_d text;
  v_payload jsonb;
  v_res jsonb;
  v_pub uuid;
  v_n integer;
  v_secao text;
  v_fim time;
  v_fer text;
begin
  -- 0. Date-level configuration seeded by the migration.
  assert (select abrangencia from public.feriados where data = '2026-12-25') = 'nacional', '0a Natal nacional';
  assert (select nome from public.feriados where data = '2026-12-25') = 'Natal', '0b Natal name';
  assert (select abrangencia from public.feriados where data = '2026-12-08') = 'municipal', '0c 08/12 municipal';
  assert (select fechada from public.loja_horario_do_dia('2026-12-25')), '0d 25/12 closed';
  assert not (select fechada from public.loja_horario_do_dia('2026-12-08')), '0e 08/12 open';
  assert (select fechamento from public.loja_horario_do_dia('2026-12-23')) = '23:59', '0f 23/12 closes 23:59';
  assert (select count(*) from public.loja_horario_excecao
          where data between '2026-12-01' and '2026-12-31') = 10, '0g ten December exceptions';
  -- Previously published months are untouched: before December 2026 there is
  -- no registered closed holiday, so the new 'feriado' branch is unreachable.
  assert not exists (
    select 1 from public.feriados f
    join public.loja_horario_excecao x on x.data = f.data and x.fechada
    where f.data < '2026-12-01'
  ), '0h no closed holiday before December 2026';
  assert not exists (
    select 1 from public.escala_publicacoes where mes_referencia = '2026-12-01'
  ), '0i precondition: December not published';

  -- Synthetic employees. D is never in the sheet (no rows at all).
  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('Teste Escala Adm', 'tst-esc-adm', 'x', 'Administrador') returning id into v_adm;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, escala_nome_planilha)
  values ('Teste Escala A', 'tst-esc-a', 'x', 'Vendedor', 'TST_ESC_A') returning id into v_a;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, escala_nome_planilha)
  values ('Teste Escala B', 'tst-esc-b', 'x', 'Caixa', 'TST_ESC_B') returning id into v_b;
  insert into public.funcionarios (nome, apelido, token_pin, cargo, escala_nome_planilha)
  values ('Teste Escala C', 'tst-esc-c', 'x', 'Vendedor', 'TST_ESC_C') returning id into v_c;
  insert into public.funcionarios (nome, apelido, token_pin, cargo)
  values ('Teste Escala D', 'tst-esc-d', 'x', 'Vendedor') returning id into v_d;
  v_tok_adm := public.issue_employee_session(v_adm);
  v_tok_a := public.issue_employee_session(v_a);
  v_tok_b := public.issue_employee_session(v_b);
  v_tok_d := public.issue_employee_session(v_d);

  -- Full December for A, B, C (31 cells each, FERIADO on 25/12 for all).
  select jsonb_agg(jsonb_build_object('nome_planilha', n, 'data', d, 'valor', v))
  into v_payload
  from (
    select 'TST_ESC_A' as n, d::date as d,
      case d::date
        when '2026-12-08' then '14:00-20:00'
        when '2026-12-10' then 'FÉRIAS'
        when '2026-12-24' then '09:00-15:00'
        when '2026-12-25' then 'FERIADO'
        else '10:00-16:00'
      end as v
    from generate_series('2026-12-01'::date, '2026-12-31'::date, interval '1 day') d
    union all
    select 'TST_ESC_B', d::date,
      case d::date
        when '2026-12-08' then 'FOLGA'
        when '2026-12-23' then '18:00-23:59'
        when '2026-12-24' then '12:00-18:00'
        when '2026-12-25' then 'feriado'
        else '16:00-22:00'
      end
    from generate_series('2026-12-01'::date, '2026-12-31'::date, interval '1 day') d
    union all
    select 'TST_ESC_C', d::date,
      case
        when d::date = '2026-12-25' then 'FERIADO'
        when d::date between '2026-12-20' and '2026-12-26' then 'FOLGA'
        else '10:00-16:00'
      end
    from generate_series('2026-12-01'::date, '2026-12-31'::date, interval '1 day') d
  ) t;

  -- 1. Unpublished month: RPC-level only (the UI shows "não publicada" via
  --    list_escala_meses_publicados) — no FERIADO is derived before publication.
  select secao into v_secao from public.get_minha_escala_mes(v_tok_a, '2026-12-01') where data = '2026-12-25';
  assert v_secao = 'a_confirmar', '1a unpublished month is not exposed: ' || v_secao;

  -- 2. Dry run: valid, nothing written, FERIADO rows not counted as records.
  v_res := public.escala_processar_importacao(v_tok_adm, '2026-12-01', 'teste.xlsx',
    array['TST_ESC_A', 'TST_ESC_B', 'TST_ESC_C'], v_payload, false);
  assert v_res->>'status' = 'pronto', '2a dry run pronto: ' || (v_res->'bloqueios')::text;
  assert jsonb_array_length(v_res->'bloqueios') = 0, '2b no bloqueios';
  assert (v_res->'contadores'->>'registros')::int = 90, '2c 93 cells - 3 FERIADO = 90 records';
  assert (v_res->'contadores'->>'funcionarios')::int = 3, '2d three employees';
  assert not exists (select 1 from public.escala_publicacoes where mes_referencia = '2026-12-01'),
    '2e dry run created no publication';
  assert not exists (select 1 from public.limpeza_atribuicoes where data between '2026-12-01' and '2026-12-31'),
    '2f dry run triggered no Limpeza sync';

  -- 3. Publish: FERIADO is never persisted; 23:59 is stored verbatim.
  v_res := public.escala_processar_importacao(v_tok_adm, '2026-12-01', 'teste.xlsx',
    array['TST_ESC_A', 'TST_ESC_B', 'TST_ESC_C'], v_payload, true);
  assert v_res->>'status' = 'publicado', '3a published';
  v_pub := (v_res->>'publicacao_id')::uuid;
  select count(*) into v_n from public.escala_entradas where id_publicacao = v_pub;
  assert v_n = 90, '3b 90 persisted rows: ' || v_n;
  assert not exists (select 1 from public.escala_entradas where id_publicacao = v_pub and data = '2026-12-25'),
    '3c no row for 25/12';
  assert (select hora_fim from public.escala_entradas
          where id_publicacao = v_pub and id_funcionario = v_b and data = '2026-12-23') = '23:59',
    '3d 18:00-23:59 persisted';
  assert (select status from public.escala_entradas
          where id_publicacao = v_pub and id_funcionario = v_a and data = '2026-12-10') = 'ferias', '3e FÉRIAS';
  assert (select status from public.escala_entradas
          where id_publicacao = v_pub and id_funcionario = v_b and data = '2026-12-08') = 'folga', '3f FOLGA';

  -- 4. Read RPCs.
  select secao, feriado_nome into v_secao, v_fer
  from public.get_minha_escala_mes(v_tok_a, '2026-12-01') where data = '2026-12-25';
  assert v_secao = 'feriado' and v_fer = 'Natal', '4a 25/12 FERIADO Natal (Mês): ' || v_secao;
  select secao into v_secao from public.get_minha_escala_mes(v_tok_d, '2026-12-01') where data = '2026-12-25';
  assert v_secao = 'feriado', '4b employee without any row also sees FERIADO on closed holiday';
  select count(*) into v_n from public.get_escala_periodo(v_tok_adm, '2026-12-25', '2026-12-25')
  where id_funcionario in (v_a, v_b, v_c, v_d) and secao = 'feriado';
  assert v_n = 4, '4c 25/12 FERIADO for everyone (Dia/Semana): ' || v_n;
  select count(*) into v_n from public.get_escala_periodo(v_tok_adm, '2026-12-25', '2026-12-25')
  where secao in ('folga', 'a_confirmar');
  assert v_n = 0, '4d nobody shows FOLGA/A CONFIRMAR on 25/12';
  -- Open holiday keeps the real per-employee schedule.
  select secao, feriado_nome into v_secao, v_fer
  from public.get_minha_escala_mes(v_tok_a, '2026-12-01') where data = '2026-12-08';
  assert v_secao = 'manha' and v_fer = 'Nossa Senhora da Conceição', '4e open holiday: real shift: ' || v_secao;
  select secao into v_secao from public.get_minha_escala_mes(v_tok_b, '2026-12-01') where data = '2026-12-08';
  assert v_secao = 'folga', '4f open holiday: FOLGA stays FOLGA';
  select secao into v_secao from public.get_minha_escala_mes(v_tok_d, '2026-12-01') where data = '2026-12-08';
  assert v_secao = 'a_confirmar', '4g open holiday is not store-wide FERIADO';
  -- 23:59 end time classifies against the 23:59 closing.
  select secao, hora_fim into v_secao, v_fim
  from public.get_minha_escala_mes(v_tok_b, '2026-12-01') where data = '2026-12-23';
  assert v_secao = 'tarde' and v_fim = '23:59', '4h 18:00-23:59 is TARDE, stored 23:59: ' || v_secao;
  select secao into v_secao from public.get_minha_escala_mes(v_tok_a, '2026-12-01') where data = '2026-12-23';
  assert v_secao = 'manha', '4i 10:00-16:00 on 23/12 is MANHÃ';

  -- 5. Re-import of the identical sheet: zero diff (FERIADO is no bogus change)
  --    and the zero-diff guard keeps the current publication.
  v_res := public.escala_processar_importacao(v_tok_adm, '2026-12-01', 'teste.xlsx',
    array['TST_ESC_A', 'TST_ESC_B', 'TST_ESC_C'], v_payload, true);
  assert (v_res->>'is_revisao')::boolean, '5a revision';
  assert jsonb_array_length(v_res->'diff') = 0, '5b zero diff: ' || (v_res->'diff')::text;
  assert v_res->>'status' = 'pronto', '5c zero-diff guard: nothing republished';
  assert (select id from public.escala_publicacoes where mes_referencia = '2026-12-01' and ativa) = v_pub,
    '5d active publication unchanged';

  -- 6. Downstream: closed 25/12 produces no ordinary work assignments.
  assert not exists (select 1 from public.limpeza_atribuicoes where data = '2026-12-25'),
    '6a no Limpeza assignment on 25/12';
  assert exists (select 1 from public.limpeza_atribuicoes where data = '2026-12-24' and funcionario_id in (v_a, v_b)),
    '6b Limpeza sync did run for working days';
  assert not exists (select 1 from public.estoque_organizacao_atribuicoes
                     where semana_inicio = '2026-12-20' and funcionario_id = v_c),
    '6c FOLGA + FERIADO week gets no Estoque assignment';
  assert exists (select 1 from public.estoque_organizacao_atribuicoes
                 where semana_inicio = '2026-12-20' and funcionario_id = v_a),
    '6d Estoque sync did run for a working employee';

  -- 7. FERIADO is rejected unless the date is BOTH a registered holiday AND closed.
  v_res := public.escala_processar_importacao(v_tok_adm, '2026-12-01', 'teste.xlsx', array['TST_ESC_A'],
    '[{"nome_planilha":"TST_ESC_A","data":"2026-12-08","valor":"FERIADO"}]'::jsonb, false);
  assert v_res->>'status' = 'bloqueado' and v_res->'bloqueios'->0->>'codigo' = 'FERIADO_INVALIDO',
    '7a FERIADO on an open holiday blocks';
  v_res := public.escala_processar_importacao(v_tok_adm, '2026-12-01', 'teste.xlsx', array['TST_ESC_A'],
    '[{"nome_planilha":"TST_ESC_A","data":"2026-12-26","valor":"FERIADO"}]'::jsonb, false);
  assert v_res->>'status' = 'bloqueado' and v_res->'bloqueios'->0->>'codigo' = 'FERIADO_INVALIDO',
    '7b FERIADO on an ordinary day blocks';
  insert into public.loja_horario_excecao (data, fechada, motivo) values ('2026-12-27', true, 'teste');
  v_res := public.escala_processar_importacao(v_tok_adm, '2026-12-01', 'teste.xlsx', array['TST_ESC_A'],
    '[{"nome_planilha":"TST_ESC_A","data":"2026-12-27","valor":"FERIADO"}]'::jsonb, false);
  assert v_res->>'status' = 'bloqueado' and v_res->'bloqueios'->0->>'codigo' = 'FERIADO_INVALIDO',
    '7c FERIADO on a closed non-holiday blocks';
  v_res := public.escala_processar_importacao(v_tok_adm, '2026-12-01', 'teste.xlsx', array['TST_ESC_A'],
    '[{"nome_planilha":"TST_ESC_A","data":"2026-12-25","valor":"FERIADO"}]'::jsonb, false);
  assert v_res->>'status' = 'bloqueado' and v_res->'bloqueios'->0->>'codigo' = 'NENHUM_DADO_VALIDO',
    '7d a sheet with only FERIADO cells has nothing to publish';

  raise exception 'ALL_TESTS_PASSED_ROLLBACK';
end;
$$;
