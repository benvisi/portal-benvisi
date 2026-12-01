-- =============================================================================
-- ROLLBACK reference for supabase/migrations/20261127_001_add_observador_role.sql
--
-- NOT a migration. Not picked up by Supabase migration tooling (lives outside
-- supabase/migrations/). This file is a reference/rollback snapshot only — it
-- has NOT been executed against any database.
--
-- Captured from the LIVE project (ugfogsseikupsfqqznzi, "benvisi's Project")
-- via pg_get_functiondef() / pg_get_constraintdef() immediately BEFORE
-- applying 20261127_001_add_observador_role.sql, during the pre-apply
-- drift-verification pass that confirmed these were the exact pre-migration
-- definitions with zero unexplained drift.
--
-- Scope: narrowly reverses only what 20261127_001_add_observador_role.sql
-- and its companion 20261130_101_exclude_observador_from_escala_periodo.sql
-- introduce/change (section 5 covers the latter). It does not touch any other table, function, or row.
--
-- Order of operations matters:
--   1. Delete the two Observador funcionarios rows FIRST (while the widened
--      cargo check constraint — added by the migration — is still in place,
--      so cargo = 'Observador' rows are still valid to delete).
--   2. Restore funcionarios_cargo_check to its pre-migration definition
--      (now safe: no remaining row has cargo = 'Observador').
--   3. Drop the two new functions the migration introduced
--      (assert_not_observador, list_observadores).
--   4. Restore every reused RPC — including list_active_employees — to its
--      exact pre-migration body (i.e. without the
--      `perform public.assert_not_observador(...)` guard, and with
--      list_active_employees' original WHERE clause, no cargo exclusion).
--   5. Restore get_escala_periodo to its body before
--      20261130_101_exclude_observador_from_escala_periodo.sql.
--
-- To use: review, then run manually/deliberately against the live project.
-- Not auto-applied by anything in this repo.
-- =============================================================================

begin;

-- -----------------------------------------------------------------------------
-- 1. Remove the two Observador funcionarios rows introduced by the migration.
-- Scoped tightly: matches only the exact rows the migration inserts (by
-- cargo, nome and apelido; PINs are deliberately not committed). Does not touch any other funcionarios row.
-- -----------------------------------------------------------------------------
delete from public.funcionarios
where cargo = 'Observador'
  and nome in ('Benjamin', 'Daniel')
  and apelido in ('Benjamin', 'Daniel');

-- -----------------------------------------------------------------------------
-- 2. Restore funcionarios_cargo_check to its pre-migration definition.
-- Live definition captured before the migration was:
--   CHECK ((cargo = ANY (ARRAY['Vendedor'::text, 'Caixa'::text, 'Gerente'::text, 'Administrador'::text])))
-- -----------------------------------------------------------------------------
alter table public.funcionarios
  drop constraint if exists funcionarios_cargo_check;

alter table public.funcionarios
  add constraint funcionarios_cargo_check
  check (cargo in ('Vendedor', 'Caixa', 'Gerente', 'Administrador'));

-- -----------------------------------------------------------------------------
-- 3. Drop the two new functions the migration introduced. Neither existed
-- before the migration (confirmed absent during pre-apply verification), so
-- dropping them fully reverses their introduction.
-- -----------------------------------------------------------------------------
drop function if exists public.list_observadores();
drop function if exists public.assert_not_observador(text);

-- =============================================================================
-- 4. Restore every reused RPC to its exact pre-migration body, captured live
-- via pg_get_functiondef() immediately before the migration was applied.
-- Each is reproduced verbatim minus the `perform public.assert_not_observador
-- (v_ctx.cargo);` guard the migration added (and, for list_active_employees,
-- minus the `and f.cargo <> 'Observador'` filter the migration added).
-- Signatures are unchanged from the live (pre-migration) versions, so
-- CREATE OR REPLACE is safe here too (no DROP needed, no PostgREST reload).
-- =============================================================================

-- --- Login selector ----------------------------------------------------------

create or replace function public.list_active_employees()
returns table(funcionario_id uuid, nome text)
language sql
stable
security definer
set search_path to 'public'
as $function$
    select
        f.id as funcionario_id,
        f.nome::text as nome
    from public.funcionarios f
    where f.is_active = true
    order by f.nome;
$function$;

-- --- Atendimento --------------------------------------------------------------

create or replace function public.iniciar_atendimento(
  p_session_token text,
  p_confirmar_fora_de_ordem boolean DEFAULT false,
  p_id_funcionario_alvo uuid DEFAULT NULL::uuid
)
returns table(id uuid, iniciado_em timestamp with time zone, fora_de_ordem boolean, prazo_provisorio_em timestamp with time zone)
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_dia date;
  v_id_alvo uuid;
  v_primeiro_id uuid;
  v_fora_de_ordem boolean;
  v_atendimento record;
  v_grace_seconds int;
  v_status_existente text;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_id_alvo := coalesce(p_id_funcionario_alvo, v_ctx.id_funcionario);

  if v_id_alvo <> v_ctx.id_funcionario then
    if not exists (
      select 1 from public.funcionarios fa where fa.id = v_id_alvo and fa.is_active = true
    ) then
      raise exception using errcode = 'P0001', message = 'FUNCIONARIO_ALVO_INVALIDO';
    end if;
  end if;

  -- Milestone 2D: closes the day-boundary race (section 22) — a call
  -- arriving right after midnight always sees the authoritative
  -- post-transition state below, never a stale ativo/finalizando row.
  perform public.transicionar_atendimento_pendente(v_id_alvo);

  v_dia := (now() at time zone 'America/Manaus')::date;

  if not exists (
    select 1
    from public.turno_presenca
    where id_funcionario = v_id_alvo
      and (checked_in_at at time zone 'America/Manaus')::date = v_dia
  ) then
    raise exception using errcode = 'P0001', message = 'ATIVIDADES_NAO_INICIADAS';
  end if;

  perform pg_advisory_xact_lock(hashtext('lista_vez:' || v_dia::text)::bigint);

  if not exists (
    select 1 from public.lista_vez_fila
    where id_funcionario = v_id_alvo and dia_manaus = v_dia and disponivel = true
  ) then
    raise exception using errcode = 'P0001', message = 'FUNCIONARIO_ALVO_INDISPONIVEL';
  end if;

  select id_funcionario into v_primeiro_id
  from public.lista_vez_fila
  where dia_manaus = v_dia and disponivel = true
  order by posicao asc
  limit 1;

  v_fora_de_ordem := (v_primeiro_id is distinct from v_id_alvo);

  if v_fora_de_ordem and not p_confirmar_fora_de_ordem then
    raise exception using errcode = 'P0001', message = 'CONFIRMACAO_FORA_DE_ORDEM_NECESSARIA';
  end if;

  select a.status into v_status_existente
  from public.atendimentos a
  where a.id_funcionario = v_id_alvo and a.status in ('ativo', 'finalizando', 'pendente_fechamento')
  limit 1;

  if v_status_existente = 'pendente_fechamento' then
    raise exception using errcode = 'P0001', message = 'ATENDIMENTO_PENDENTE_FECHAMENTO';
  elsif v_status_existente is not null then
    raise exception using errcode = 'P0001', message = 'ATENDIMENTO_ATIVO_EXISTENTE';
  end if;

  update public.lista_vez_fila
  set disponivel = false, atualizado_em = now()
  where id_funcionario = v_id_alvo and dia_manaus = v_dia;

  begin
    insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem)
    values (v_id_alvo, v_ctx.id_funcionario, v_fora_de_ordem)
    returning atendimentos.id, atendimentos.iniciado_em, atendimentos.fora_de_ordem
    into v_atendimento;
  exception when unique_violation then
    raise exception using errcode = 'P0001', message = 'ATENDIMENTO_ATIVO_EXISTENTE';
  end;

  v_grace_seconds := case when v_ctx.id_funcionario <> v_id_alvo then 60 else 20 end;

  return query select
    v_atendimento.id,
    v_atendimento.iniciado_em,
    v_atendimento.fora_de_ordem,
    v_atendimento.iniciado_em + make_interval(secs => v_grace_seconds);
end;
$function$;

create or replace function public.iniciar_fechamento_atendimento(p_session_token text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_atendimento record;
  v_politica text;
  v_obrigatorio boolean;
  v_motivo text;
  v_ultimas boolean[];
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  perform public.transicionar_atendimento_pendente(v_ctx.id_funcionario);

  select * into v_atendimento
  from public.atendimentos
  where id_funcionario = v_ctx.id_funcionario and status = 'ativo'
  for update;

  if v_atendimento.id is null then
    raise exception using errcode = 'P0001', message = 'NENHUM_ATENDIMENTO_ATIVO';
  end if;

  if v_atendimento.checklist_obrigatorio is null then
    select cc.policy into v_politica from public.checklist_config cc where cc.id = 1 for share;

    if v_politica = 'periodic_verification' then
      select array_agg(h.checklist_obrigatorio order by h.checklist_decisao_em desc)
      into v_ultimas
      from (
        select a2.checklist_obrigatorio, a2.checklist_decisao_em
        from public.atendimentos a2
        where a2.id_funcionario = v_ctx.id_funcionario
          and a2.checklist_politica_no_momento = 'periodic_verification'
          and a2.checklist_obrigatorio is not null
        order by a2.checklist_decisao_em desc
        limit 3
      ) h;

      if v_ultimas is not null and v_ultimas[1] then
        v_obrigatorio := false;
        v_motivo := 'pos_obrigatorio';
      elsif array_length(v_ultimas, 1) = 3
        and not v_ultimas[1] and not v_ultimas[2] and not v_ultimas[3] then
        v_obrigatorio := true;
        v_motivo := 'gap_maximo';
      else
        v_obrigatorio := (random() < 0.20);
        v_motivo := case when v_obrigatorio then 'sorteio' else 'nao_selecionado' end;
      end if;

      update public.atendimentos
      set checklist_obrigatorio = v_obrigatorio,
          checklist_decisao_motivo = v_motivo,
          checklist_decisao_em = now(),
          checklist_politica_no_momento = v_politica
      where id = v_atendimento.id;
    end if;
  end if;

  update public.atendimentos
  set status = 'finalizando',
      finalizando_em = now(),
      id_funcionario_iniciou_fechamento = v_ctx.id_funcionario
  where id = v_atendimento.id;

  return true;
end;
$function$;

create or replace function public.voltar_ao_atendimento(p_session_token text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  perform public.transicionar_atendimento_pendente(v_ctx.id_funcionario);

  update public.atendimentos
  set status = 'ativo',
      tempo_finalizando_abandonado = tempo_finalizando_abandonado + (now() - finalizando_em),
      finalizando_em = null,
      id_funcionario_iniciou_fechamento = null
  where id_funcionario = v_ctx.id_funcionario and status = 'finalizando';

  if not found then
    raise exception using errcode = 'P0001', message = 'ATENDIMENTO_NAO_ESTA_FINALIZANDO';
  end if;

  return true;
end;
$function$;

create or replace function public.cancelar_atendimento_provisorio(p_session_token text, p_id_atendimento uuid)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_atendimento record;
  v_dia date;
  v_grace_seconds int;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  select * into v_atendimento
  from public.atendimentos
  where id = p_id_atendimento and status = 'ativo'
  for update;

  if v_atendimento.id is null then
    raise exception using errcode = 'P0001', message = 'NENHUM_ATENDIMENTO_ATIVO';
  end if;

  if v_atendimento.id_funcionario <> v_ctx.id_funcionario
     and v_atendimento.id_funcionario_iniciador <> v_ctx.id_funcionario then
    raise exception using errcode = 'P0001', message = 'SEM_PERMISSAO_CANCELAR';
  end if;

  v_grace_seconds := case
    when v_atendimento.id_funcionario_iniciador <> v_atendimento.id_funcionario then 60
    else 20
  end;

  if now() > v_atendimento.iniciado_em + make_interval(secs => v_grace_seconds) then
    raise exception using errcode = 'P0001', message = 'PRAZO_PROVISORIO_EXPIRADO';
  end if;

  v_dia := (v_atendimento.iniciado_em at time zone 'America/Manaus')::date;

  perform pg_advisory_xact_lock(hashtext('lista_vez:' || v_dia::text)::bigint);

  update public.atendimentos
  set status = 'cancelado', cancelado_em = now(), id_funcionario_cancelou = v_ctx.id_funcionario
  where id = v_atendimento.id;

  update public.lista_vez_fila
  set disponivel = true, atualizado_em = now()
  where id_funcionario = v_atendimento.id_funcionario and dia_manaus = v_dia;

  return true;
end;
$function$;

create or replace function public.concluir_atendimento(
  p_session_token text,
  p_clientes jsonb,
  p_checklist jsonb,
  p_adiar_checklist boolean DEFAULT false
)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_atendimento record;
  v_dia date;
  v_cliente jsonb;
  v_id_motivo uuid;
  v_detalhe text;
  v_motivo record;
  v_versao_ativa int;
  v_codigos_confirmados text[];
  v_respostas jsonb;
  v_politica text;
  v_checklist_id uuid;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  perform public.transicionar_atendimento_pendente(v_ctx.id_funcionario);

  select * into v_atendimento
  from public.atendimentos
  where id_funcionario = v_ctx.id_funcionario and status = 'finalizando'
  for update;

  if v_atendimento.id is null then
    raise exception using errcode = 'P0001', message = 'ATENDIMENTO_NAO_ESTA_FINALIZANDO';
  end if;

  if p_clientes is null
     or jsonb_typeof(p_clientes) <> 'array'
     or jsonb_array_length(p_clientes) = 0 then
    raise exception using errcode = 'P0001', message = 'NENHUM_CLIENTE_INFORMADO';
  end if;

  for v_cliente in select * from jsonb_array_elements(p_clientes)
  loop
    if v_cliente ->> 'id_motivo' is null then
      raise exception using errcode = 'P0001', message = 'MOTIVO_OBRIGATORIO';
    end if;

    begin
      v_id_motivo := (v_cliente ->> 'id_motivo')::uuid;
    exception when invalid_text_representation then
      raise exception using errcode = 'P0001', message = 'MOTIVO_INVALIDO';
    end;

    select * into v_motivo
    from public.atendimento_motivos
    where id = v_id_motivo and ativo = true;

    if v_motivo.id is null then
      raise exception using errcode = 'P0001', message = 'MOTIVO_INVALIDO';
    end if;

    v_detalhe := nullif(trim(both from (v_cliente ->> 'detalhe')), '');

    if v_motivo.detalhe_obrigatorio and v_detalhe is null then
      raise exception using errcode = 'P0001', message = 'DETALHE_OBRIGATORIO';
    end if;

    insert into public.atendimento_clientes (
      id_atendimento, id_motivo, categoria, motivo_rotulo, detalhe
    ) values (
      v_atendimento.id, v_motivo.id, v_motivo.categoria, v_motivo.rotulo, v_detalhe
    );
  end loop;

  select max(ci.versao) into v_versao_ativa
  from public.atendimento_checklist_itens ci
  where ci.ativo = true;

  if v_versao_ativa is null then
    raise exception using errcode = 'P0001', message = 'CHECKLIST_INDISPONIVEL';
  end if;

  if p_adiar_checklist then
    if v_atendimento.checklist_obrigatorio is not null then
      if v_atendimento.checklist_obrigatorio then
        raise exception using errcode = 'P0001', message = 'ADIAMENTO_NAO_PERMITIDO';
      end if;
    else
      select cc.policy into v_politica from public.checklist_config cc where cc.id = 1 for share;

      if v_politica is distinct from 'defer_allowed' then
        raise exception using errcode = 'P0001', message = 'ADIAMENTO_NAO_PERMITIDO';
      end if;
    end if;

    perform pg_advisory_xact_lock(
      hashtext('checklist_pendencias:' || v_ctx.id_funcionario::text)::bigint
    );

    insert into public.checklist_pendencias (
      id_atendimento, id_funcionario, checklist_versao, politica_no_momento, status
    ) values (
      v_atendimento.id,
      v_ctx.id_funcionario,
      v_versao_ativa,
      coalesce(v_atendimento.checklist_politica_no_momento, v_politica),
      'pending'
    );
  else
    if p_checklist is null or jsonb_typeof(p_checklist) <> 'array' then
      raise exception using errcode = 'P0001', message = 'CHECKLIST_INCOMPLETO';
    end if;

    select array_agg(elem ->> 'codigo')
    into v_codigos_confirmados
    from jsonb_array_elements(p_checklist) as elem
    where jsonb_typeof(elem) = 'object'
      and jsonb_typeof(elem -> 'concluido') = 'boolean'
      and (elem ->> 'concluido')::boolean is true
      and elem ->> 'codigo' is not null;

    if exists (
      select 1
      from public.atendimento_checklist_itens ci
      where ci.versao = v_versao_ativa
        and ci.ativo = true
        and ci.obrigatorio = true
        and not (ci.codigo = any(coalesce(v_codigos_confirmados, array[]::text[])))
    ) then
      raise exception using errcode = 'P0001', message = 'CHECKLIST_INCOMPLETO';
    end if;

    select jsonb_agg(
      jsonb_build_object(
        'codigo', ci.codigo,
        'concluido', (ci.codigo = any(coalesce(v_codigos_confirmados, array[]::text[])))
      )
      order by ci.ordem_exibicao
    )
    into v_respostas
    from public.atendimento_checklist_itens ci
    where ci.versao = v_versao_ativa and ci.ativo = true;

    insert into public.atendimento_checklists (
      id_atendimento, id_funcionario, versao, respostas, id_funcionario_ator, checklist_validado
    )
    values (v_atendimento.id, v_ctx.id_funcionario, v_versao_ativa, v_respostas, v_ctx.id_funcionario, true)
    returning id into v_checklist_id;

    perform public.resolver_checklist_pendencias(
      v_ctx.id_funcionario, 'fechamento_atendimento', v_checklist_id, null, v_versao_ativa
    );
  end if;

  v_dia := (now() at time zone 'America/Manaus')::date;

  perform pg_advisory_xact_lock(hashtext('lista_vez:' || v_dia::text)::bigint);

  update public.atendimentos
  set status = 'concluido',
      concluido_em = now(),
      id_funcionario_concluiu = v_ctx.id_funcionario
  where id = v_atendimento.id;

  insert into public.lista_vez_fila (id_funcionario, dia_manaus, na_fila, disponivel, posicao)
  values (v_ctx.id_funcionario, v_dia, true, true, nextval('public.lista_vez_posicao_seq'))
  on conflict (id_funcionario, dia_manaus)
  do update set
    na_fila = true,
    disponivel = true,
    posicao = excluded.posicao,
    atualizado_em = now();

  return true;
end;
$function$;

create or replace function public.concluir_atendimento_pendente(p_session_token text, p_clientes jsonb, p_checklist jsonb)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_atendimento record;
  v_cliente jsonb;
  v_id_motivo uuid;
  v_detalhe text;
  v_motivo record;
  v_versao_ativa int;
  v_codigos_confirmados text[];
  v_respostas jsonb;
  v_checklist_id uuid;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  select * into v_atendimento
  from public.atendimentos
  where id_funcionario = v_ctx.id_funcionario and status = 'pendente_fechamento'
  for update;

  if v_atendimento.id is null then
    raise exception using errcode = 'P0001', message = 'NENHUM_ATENDIMENTO_PENDENTE';
  end if;

  if p_clientes is null
     or jsonb_typeof(p_clientes) <> 'array'
     or jsonb_array_length(p_clientes) = 0 then
    raise exception using errcode = 'P0001', message = 'NENHUM_CLIENTE_INFORMADO';
  end if;

  for v_cliente in select * from jsonb_array_elements(p_clientes)
  loop
    if v_cliente ->> 'id_motivo' is null then
      raise exception using errcode = 'P0001', message = 'MOTIVO_OBRIGATORIO';
    end if;

    begin
      v_id_motivo := (v_cliente ->> 'id_motivo')::uuid;
    exception when invalid_text_representation then
      raise exception using errcode = 'P0001', message = 'MOTIVO_INVALIDO';
    end;

    select * into v_motivo
    from public.atendimento_motivos
    where id = v_id_motivo and ativo = true;

    if v_motivo.id is null then
      raise exception using errcode = 'P0001', message = 'MOTIVO_INVALIDO';
    end if;

    v_detalhe := nullif(trim(both from (v_cliente ->> 'detalhe')), '');

    if v_motivo.detalhe_obrigatorio and v_detalhe is null then
      raise exception using errcode = 'P0001', message = 'DETALHE_OBRIGATORIO';
    end if;

    insert into public.atendimento_clientes (
      id_atendimento, id_motivo, categoria, motivo_rotulo, detalhe
    ) values (
      v_atendimento.id, v_motivo.id, v_motivo.categoria, v_motivo.rotulo, v_detalhe
    );
  end loop;

  select max(ci.versao) into v_versao_ativa
  from public.atendimento_checklist_itens ci
  where ci.ativo = true;

  if v_versao_ativa is null then
    raise exception using errcode = 'P0001', message = 'CHECKLIST_INDISPONIVEL';
  end if;

  if p_checklist is null or jsonb_typeof(p_checklist) <> 'array' then
    raise exception using errcode = 'P0001', message = 'CHECKLIST_INCOMPLETO';
  end if;

  select array_agg(elem ->> 'codigo')
  into v_codigos_confirmados
  from jsonb_array_elements(p_checklist) as elem
  where jsonb_typeof(elem) = 'object'
    and jsonb_typeof(elem -> 'concluido') = 'boolean'
    and (elem ->> 'concluido')::boolean is true
    and elem ->> 'codigo' is not null;

  if exists (
    select 1
    from public.atendimento_checklist_itens ci
    where ci.versao = v_versao_ativa
      and ci.ativo = true
      and ci.obrigatorio = true
      and not (ci.codigo = any(coalesce(v_codigos_confirmados, array[]::text[])))
  ) then
    raise exception using errcode = 'P0001', message = 'CHECKLIST_INCOMPLETO';
  end if;

  select jsonb_agg(
    jsonb_build_object(
      'codigo', ci.codigo,
      'concluido', (ci.codigo = any(coalesce(v_codigos_confirmados, array[]::text[])))
    )
    order by ci.ordem_exibicao
  )
  into v_respostas
  from public.atendimento_checklist_itens ci
  where ci.versao = v_versao_ativa and ci.ativo = true;

  insert into public.atendimento_checklists (
    id_atendimento, id_funcionario, versao, respostas, id_funcionario_ator, checklist_validado
  )
  values (v_atendimento.id, v_ctx.id_funcionario, v_versao_ativa, v_respostas, v_ctx.id_funcionario, true)
  returning id into v_checklist_id;

  perform public.resolver_checklist_pendencias(
    v_ctx.id_funcionario, 'fechamento_atendimento', v_checklist_id, null, v_versao_ativa
  );

  update public.atendimentos
  set status = 'concluido',
      concluido_em = now(),
      id_funcionario_concluiu = v_ctx.id_funcionario
  where id = v_atendimento.id;

  return true;
end;
$function$;

create or replace function public.concluir_checklist_avulso(p_session_token text, p_checklist jsonb)
returns integer
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_versao_ativa int;
  v_codigos_confirmados text[];
  v_respostas jsonb;
  v_conclusao_id uuid;
  v_resolved_count int;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  perform public.transicionar_atendimento_pendente(v_ctx.id_funcionario);

  if exists (
    select 1 from public.atendimentos
    where id_funcionario = v_ctx.id_funcionario
      and status in ('ativo', 'finalizando', 'pendente_fechamento')
  ) then
    raise exception using errcode = 'P0001', message = 'ATENDIMENTO_ATIVO_IMPEDE_CHECKLIST_AVULSO';
  end if;

  if not exists (
    select 1 from public.checklist_pendencias
    where id_funcionario = v_ctx.id_funcionario and status = 'pending'
  ) then
    raise exception using errcode = 'P0001', message = 'SEM_CHECKLIST_PENDENTE';
  end if;

  select max(ci.versao) into v_versao_ativa
  from public.atendimento_checklist_itens ci
  where ci.ativo = true;

  if v_versao_ativa is null then
    raise exception using errcode = 'P0001', message = 'CHECKLIST_INDISPONIVEL';
  end if;

  if p_checklist is null or jsonb_typeof(p_checklist) <> 'array' then
    raise exception using errcode = 'P0001', message = 'CHECKLIST_INCOMPLETO';
  end if;

  select array_agg(elem ->> 'codigo')
  into v_codigos_confirmados
  from jsonb_array_elements(p_checklist) as elem
  where jsonb_typeof(elem) = 'object'
    and jsonb_typeof(elem -> 'concluido') = 'boolean'
    and (elem ->> 'concluido')::boolean is true
    and elem ->> 'codigo' is not null;

  if exists (
    select 1
    from public.atendimento_checklist_itens ci
    where ci.versao = v_versao_ativa
      and ci.ativo = true
      and ci.obrigatorio = true
      and not (ci.codigo = any(coalesce(v_codigos_confirmados, array[]::text[])))
  ) then
    raise exception using errcode = 'P0001', message = 'CHECKLIST_INCOMPLETO';
  end if;

  select jsonb_agg(
    jsonb_build_object(
      'codigo', ci.codigo,
      'concluido', (ci.codigo = any(coalesce(v_codigos_confirmados, array[]::text[])))
    )
    order by ci.ordem_exibicao
  )
  into v_respostas
  from public.atendimento_checklist_itens ci
  where ci.versao = v_versao_ativa and ci.ativo = true;

  insert into public.checklist_conclusoes_avulsas (
    id_funcionario, id_funcionario_ator, versao, respostas
  ) values (
    v_ctx.id_funcionario, v_ctx.id_funcionario, v_versao_ativa, v_respostas
  )
  returning id into v_conclusao_id;

  v_resolved_count := public.resolver_checklist_pendencias(
    v_ctx.id_funcionario, 'checklist_avulso', null, v_conclusao_id, v_versao_ativa
  );

  return v_resolved_count;
end;
$function$;

-- --- Lista da Vez --------------------------------------------------------------

create or replace function public.entrar_lista_da_vez(p_session_token text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_dia date;
  v_fila record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  -- Stabilization: Administrador never personally participates in Lista da
  -- Vez, manual join included. Gerente is deliberately allowed past this
  -- check — manual participation is exactly what remains approved.
  if v_ctx.cargo = 'Administrador' then
    raise exception using errcode = 'P0001', message = 'SEM_PARTICIPACAO_ADMINISTRADOR';
  end if;

  v_dia := (now() at time zone 'America/Manaus')::date;

  if not exists (
    select 1 from public.turno_presenca
    where id_funcionario = v_ctx.id_funcionario
      and (checked_in_at at time zone 'America/Manaus')::date = v_dia
  ) then
    raise exception using errcode = 'P0001', message = 'ATIVIDADES_NAO_INICIADAS';
  end if;

  perform pg_advisory_xact_lock(hashtext('lista_vez:' || v_dia::text)::bigint);

  select * into v_fila
  from public.lista_vez_fila
  where id_funcionario = v_ctx.id_funcionario and dia_manaus = v_dia
  for update;

  if v_fila.id is not null and v_fila.na_fila then
    raise exception using errcode = 'P0001', message = 'JA_NA_LISTA';
  end if;

  insert into public.lista_vez_fila (id_funcionario, dia_manaus, na_fila, disponivel, posicao)
  values (v_ctx.id_funcionario, v_dia, true, true, nextval('public.lista_vez_posicao_seq'))
  on conflict (id_funcionario, dia_manaus)
  do update set
    na_fila = true,
    disponivel = true,
    posicao = excluded.posicao,
    atualizado_em = now();

  insert into public.lista_vez_eventos (id_funcionario, dia_manaus, tipo, id_funcionario_ator)
  values (v_ctx.id_funcionario, v_dia, 'reingresso', v_ctx.id_funcionario);

  return true;
end;
$function$;

create or replace function public.sair_lista_da_vez(p_session_token text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_dia date;
  v_fila record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  v_dia := (now() at time zone 'America/Manaus')::date;

  perform pg_advisory_xact_lock(hashtext('lista_vez:' || v_dia::text)::bigint);

  select * into v_fila
  from public.lista_vez_fila
  where id_funcionario = v_ctx.id_funcionario and dia_manaus = v_dia
  for update;

  if v_fila.id is null then
    raise exception using errcode = 'P0001', message = 'ATIVIDADES_NAO_INICIADAS';
  end if;

  if not v_fila.na_fila then
    raise exception using errcode = 'P0001', message = 'JA_FORA_DA_LISTA';
  end if;

  if not v_fila.disponivel then
    raise exception using errcode = 'P0001', message = 'EM_ATENDIMENTO_NAO_PODE_SAIR';
  end if;

  update public.lista_vez_fila
  set na_fila = false, disponivel = false, atualizado_em = now()
  where id = v_fila.id;

  insert into public.lista_vez_eventos (id_funcionario, dia_manaus, tipo, id_funcionario_ator)
  values (v_ctx.id_funcionario, v_dia, 'saida_voluntaria', v_ctx.id_funcionario);

  return true;
end;
$function$;

-- --- Turno / shift start -------------------------------------------------------

create or replace function public.registrar_turno_presenca(p_session_token text)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_dia date;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  insert into public.turno_presenca (id_funcionario)
  values (v_ctx.id_funcionario)
  on conflict (id_funcionario, ((checked_in_at at time zone 'America/Manaus')::date))
  do nothing;

  v_dia := (now() at time zone 'America/Manaus')::date;

  -- Correction: inclusion check, not exclusion — only Vendedor auto-joins.
  -- Gerente participates manually only (entrar_lista_da_vez); Administrador
  -- does not participate at all; any other/future cargo does not auto-join
  -- either, preserving its pre-existing (non-participating-by-default)
  -- semantics rather than newly becoming eligible by omission.
  if v_ctx.cargo = 'Vendedor' then
    insert into public.lista_vez_fila (id_funcionario, dia_manaus)
    values (v_ctx.id_funcionario, v_dia)
    on conflict (id_funcionario, dia_manaus) do nothing;
  end if;

  return true;
end;
$function$;

-- --- Contagem (estoque de embalagens) -------------------------------------------

create or replace function public.cancelar_contagem_ativa(p_session_token text, p_id_contagem uuid)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  delete from public.contagens
  where id = p_id_contagem and status = 'em_andamento';

  if not found then
    raise exception using errcode = 'P0001', message = 'CONTAGEM_NAO_ATIVA';
  end if;

  return true;
end;
$function$;

create or replace function public.salvar_progresso_contagem(p_session_token text, p_id_contagem uuid, p_itens jsonb)
returns boolean
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_item jsonb;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if not exists (
    select 1 from public.contagens c
    where c.id = p_id_contagem and c.status = 'em_andamento'
  ) then
    raise exception using errcode = 'P0001', message = 'CONTAGEM_NAO_ATIVA';
  end if;

  if p_itens is null or jsonb_typeof(p_itens) <> 'array' then
    raise exception using errcode = 'P0001', message = 'ITENS_INVALIDOS';
  end if;

  for v_item in select * from jsonb_array_elements(p_itens)
  loop
    if v_item ->> 'id_item' is null or v_item ->> 'pacotes_fechados' is null then
      raise exception using errcode = 'P0001', message = 'ITEM_INCOMPLETO';
    end if;

    begin
      perform (v_item ->> 'id_item')::uuid;
      if (v_item ->> 'pacotes_fechados')::int < 0
         or coalesce((v_item ->> 'unidades_avulsas')::int, 0) < 0 then
        raise exception using errcode = 'P0001', message = 'QUANTIDADE_INVALIDA';
      end if;
    exception when invalid_text_representation then
      raise exception using errcode = 'P0001', message = 'QUANTIDADE_INVALIDA';
    end;
  end loop;

  insert into public.contagem_itens (id_contagem, id_item, pacotes_fechados, unidades_avulsas)
  select
    p_id_contagem,
    (r.id_item)::uuid,
    r.pacotes_fechados,
    coalesce(r.unidades_avulsas, 0)
  from jsonb_to_recordset(p_itens)
    as r(id_item text, pacotes_fechados int, unidades_avulsas int)
  on conflict (id_contagem, id_item) do update
    set pacotes_fechados = excluded.pacotes_fechados,
        unidades_avulsas = excluded.unidades_avulsas;

  return true;
end;
$function$;

create or replace function public.finalizar_contagem(p_session_token text, p_id_contagem uuid, p_itens jsonb, p_observacao text)
returns uuid
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_observacao text;
  v_item jsonb;
  v_ativos int;
  v_entradas int;
  v_validas int;
  v_distintas int;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_itens is null
     or jsonb_typeof(p_itens) <> 'array'
     or jsonb_array_length(p_itens) = 0 then
    raise exception using errcode = 'P0001', message = 'NENHUM_ITEM_INFORMADO';
  end if;

  v_observacao := nullif(btrim(p_observacao), '');

  for v_item in select * from jsonb_array_elements(p_itens)
  loop
    if v_item ->> 'id_item' is null or v_item ->> 'pacotes_fechados' is null then
      raise exception using errcode = 'P0001', message = 'ITEM_INCOMPLETO';
    end if;

    begin
      perform (v_item ->> 'id_item')::uuid;
      if (v_item ->> 'pacotes_fechados')::int < 0
         or coalesce((v_item ->> 'unidades_avulsas')::int, 0) < 0 then
        raise exception using errcode = 'P0001', message = 'QUANTIDADE_INVALIDA';
      end if;
    exception when invalid_text_representation then
      raise exception using errcode = 'P0001', message = 'QUANTIDADE_INVALIDA';
    end;
  end loop;

  select count(*) into v_ativos
  from public.contagem_embalagem_itens
  where ativo_para_contagem = true;

  select
    count(*),
    count(*) filter (where c.id is not null),
    count(distinct (r.id_item)::uuid)
  into v_entradas, v_validas, v_distintas
  from jsonb_to_recordset(p_itens) as r(id_item text)
  left join public.contagem_embalagem_itens c
    on c.id = (r.id_item)::uuid and c.ativo_para_contagem = true;

  if v_entradas <> v_distintas then
    raise exception using errcode = 'P0001', message = 'ITEM_DUPLICADO';
  end if;
  if v_validas <> v_entradas then
    raise exception using errcode = 'P0001', message = 'ITEM_INVALIDO';
  end if;
  if v_entradas <> v_ativos then
    raise exception using errcode = 'P0001', message = 'CONTAGEM_INCOMPLETA';
  end if;

  perform 1 from public.contagens where id = p_id_contagem for update;

  update public.contagens
  set submetido_por = v_ctx.id_funcionario,
      submetido_em = now(),
      status = 'pendente_revisao',
      observacao = v_observacao
  where id = p_id_contagem and status = 'em_andamento';

  if not found then
    raise exception using errcode = 'P0001', message = 'CONTAGEM_JA_FINALIZADA';
  end if;

  insert into public.contagem_itens (id_contagem, id_item, pacotes_fechados, unidades_avulsas)
  select
    p_id_contagem,
    (r.id_item)::uuid,
    r.pacotes_fechados,
    coalesce(r.unidades_avulsas, 0)
  from jsonb_to_recordset(p_itens)
    as r(id_item text, pacotes_fechados int, unidades_avulsas int)
  on conflict (id_contagem, id_item) do update
    set pacotes_fechados = excluded.pacotes_fechados,
        unidades_avulsas = excluded.unidades_avulsas;

  return p_id_contagem;
end;
$function$;

create or replace function public.get_or_start_contagem_ativa(p_session_token text)
returns table(id_contagem uuid, iniciado_por_nome text, iniciado_em timestamp with time zone, id_item uuid, pacotes_fechados integer, unidades_avulsas integer)
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_id_contagem uuid;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  perform pg_advisory_xact_lock(hashtext('contagem_ativa')::bigint);

  select c.id into v_id_contagem
  from public.contagens c
  where c.status = 'em_andamento';

  if v_id_contagem is null then
    insert into public.contagens (iniciado_por, status)
    values (v_ctx.id_funcionario, 'em_andamento')
    returning contagens.id into v_id_contagem;
  end if;

  return query
    select
      h.id,
      coalesce(nullif(btrim(f.apelido::text), ''), f.nome::text),
      h.iniciado_em,
      ci.id_item,
      ci.pacotes_fechados,
      ci.unidades_avulsas
    from public.contagens h
    join public.funcionarios f on f.id = h.iniciado_por
    left join public.contagem_itens ci on ci.id_contagem = h.id
    where h.id = v_id_contagem;
end;
$function$;

-- --- Limpeza --------------------------------------------------------------------

create or replace function public.limpeza_concluir_atribuicao(p_session_token text, p_atribuicao_id uuid)
returns table(id uuid, status text, concluido_por_apelido text, concluido_em timestamp with time zone)
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_row record;
  v_is_manager boolean;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  select * into v_row
  from public.limpeza_atribuicoes
  where public.limpeza_atribuicoes.id = p_atribuicao_id
  for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'ATRIBUICAO_NAO_ENCONTRADA';
  end if;

  v_is_manager := v_ctx.cargo in ('Gerente', 'Administrador');
  if v_row.funcionario_id is distinct from v_ctx.id_funcionario and not v_is_manager then
    raise exception using errcode = 'P0001', message = 'SEM_PERMISSAO_CONCLUIR_LIMPEZA';
  end if;

  if v_row.funcionario_id is null then
    raise exception using errcode = 'P0001', message = 'ATRIBUICAO_SEM_FUNCIONARIO';
  end if;

  if v_row.status = 'conflito' then
    raise exception using errcode = 'P0001', message = 'ATRIBUICAO_EM_CONFLITO';
  end if;

  if v_row.status = 'pendente' then
    update public.limpeza_atribuicoes
      set status = 'concluida', concluido_por = v_ctx.id_funcionario, concluido_em = now(),
          atualizado_em = now()
      where public.limpeza_atribuicoes.id = v_row.id;

    select * into v_row from public.limpeza_atribuicoes where public.limpeza_atribuicoes.id = v_row.id;
  end if;

  return query
  select v_row.id, v_row.status, f.apelido::text, v_row.concluido_em
  from public.funcionarios f
  where f.id = v_row.concluido_por;
end;
$function$;

-- --- Estoque — Organização Semanal -----------------------------------------------

create or replace function public.estoque_organizacao_atualizar_progresso(p_session_token text, p_atribuicao_id uuid, p_prateleiras_concluidas smallint)
returns table(id uuid, prateleiras_concluidas smallint, concluido_por_apelido text, concluido_em timestamp with time zone, atualizado_em timestamp with time zone)
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_row record;
  v_semana_atual date;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  if p_prateleiras_concluidas is null
     or p_prateleiras_concluidas < 0
     or p_prateleiras_concluidas > 5 then
    raise exception using errcode = 'P0001', message = 'PROGRESSO_INVALIDO';
  end if;

  select * into v_row
  from public.estoque_organizacao_atribuicoes
  where public.estoque_organizacao_atribuicoes.id = p_atribuicao_id
  for update;

  if not found then
    raise exception using errcode = 'P0001', message = 'ATRIBUICAO_NAO_ENCONTRADA';
  end if;

  if v_row.funcionario_id <> v_ctx.id_funcionario then
    raise exception using errcode = 'P0001', message = 'SEM_PERMISSAO_ESTOQUE_ORGANIZACAO';
  end if;

  v_semana_atual := public.estoque_organizacao_semana_inicio((now() at time zone 'America/Manaus')::date);
  if v_row.semana_inicio <> v_semana_atual then
    raise exception using errcode = 'P0001', message = 'SEMANA_ENCERRADA';
  end if;

  update public.estoque_organizacao_atribuicoes
  set prateleiras_concluidas = p_prateleiras_concluidas,
      concluido_por = case
        when p_prateleiras_concluidas = 5 then coalesce(v_row.concluido_por, v_ctx.id_funcionario)
        else null
      end,
      concluido_em = case
        when p_prateleiras_concluidas = 5 then coalesce(v_row.concluido_em, now())
        else null
      end,
      atualizado_por = v_ctx.id_funcionario,
      atualizado_em = now()
  where public.estoque_organizacao_atribuicoes.id = p_atribuicao_id;

  return query
  select a.id, a.prateleiras_concluidas, fc.apelido::text, a.concluido_em, a.atualizado_em
  from public.estoque_organizacao_atribuicoes a
  left join public.funcionarios fc on fc.id = a.concluido_por
  where a.id = p_atribuicao_id;
end;
$function$;

-- --- Treinamento -----------------------------------------------------------------

create or replace function public.abrir_treinamento(p_session_token text, p_id_modulo uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_modulo record;
  v_pub record;
  v_prog record;
  v_versao record;
  v_modo text;
  v_primeiro uuid;
  v_blocos jsonb;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  select * into v_modulo
  from public.treinamento_modulos m
  where m.id = p_id_modulo and m.arquivado_em is null;
  if not found then
    raise exception using errcode = 'P0001', message = 'MODULO_NAO_ENCONTRADO';
  end if;

  perform pg_advisory_xact_lock(
    hashtext('treinamento:' || v_ctx.id_funcionario::text || ':' || p_id_modulo::text)::bigint);

  select * into v_pub
  from public.treinamento_versoes v
  where v.id_modulo = p_id_modulo and v.status = 'publicada';

  select * into v_prog
  from public.treinamento_progresso p
  where p.id_funcionario = v_ctx.id_funcionario
    and p.id_modulo = p_id_modulo
    and p.status = 'em_andamento';

  if found then
    v_modo := 'andamento';
  else
    if v_pub.id is null then
      raise exception using errcode = 'P0001', message = 'MODULO_SEM_PUBLICACAO';
    end if;

    select * into v_prog
    from public.treinamento_progresso p
    where p.id_funcionario = v_ctx.id_funcionario
      and p.id_versao = v_pub.id
      and p.status = 'concluido'
    order by p.tentativa desc
    limit 1;

    if found then
      v_modo := 'revisao';
    else
      select b.id into v_primeiro
      from public.treinamento_blocos b
      where b.id_versao = v_pub.id
      order by b.ordem
      limit 1;

      insert into public.treinamento_progresso
        (id_funcionario, id_modulo, id_versao, tentativa, status, id_bloco_atual)
      values (
        v_ctx.id_funcionario,
        p_id_modulo,
        v_pub.id,
        coalesce((
          select max(p.tentativa) from public.treinamento_progresso p
          where p.id_funcionario = v_ctx.id_funcionario and p.id_versao = v_pub.id), 0) + 1,
        'em_andamento',
        v_primeiro)
      returning * into v_prog;

      v_modo := 'andamento';
    end if;
  end if;

  select * into v_versao
  from public.treinamento_versoes v
  where v.id = v_prog.id_versao;

  select coalesce(jsonb_agg(jsonb_build_object(
      'id', b.id,
      'ordem', b.ordem,
      'tipo', b.tipo,
      'principios', to_jsonb(b.principios),
      'conteudo', case
        when b.tipo = 'cenario' and r.id is null
          then public.treinamento_bloco_publico(b.tipo, b.conteudo)
        else b.conteudo end,
      'resposta', case
        when r.id is null then null
        else jsonb_build_object(
          'id_opcao', r.id_opcao,
          'classificacao', r.classificacao,
          'respondido_em', r.respondido_em) end
    ) order by b.ordem), '[]'::jsonb)
  into v_blocos
  from public.treinamento_blocos b
  left join public.treinamento_respostas r
    on r.id_bloco = b.id and r.id_progresso = v_prog.id
  where b.id_versao = v_prog.id_versao;

  return jsonb_build_object(
    'modulo', jsonb_build_object(
      'id', v_modulo.id,
      'slug', v_modulo.slug,
      'titulo', v_versao.titulo,
      'resumo', v_versao.resumo,
      'duracao_estimada_min', v_versao.duracao_estimada_min),
    'versao', jsonb_build_object(
      'id', v_versao.id,
      'numero', v_versao.versao,
      'status', v_versao.status),
    'progresso', jsonb_build_object(
      'id', v_prog.id,
      'tentativa', v_prog.tentativa,
      'status', v_prog.status,
      'id_bloco_atual', v_prog.id_bloco_atual,
      'iniciado_em', v_prog.iniciado_em,
      'concluido_em', v_prog.concluido_em),
    'modo', v_modo,
    'blocos', v_blocos);
end;
$function$;

create or replace function public.avancar_treinamento(p_session_token text, p_id_progresso uuid, p_id_bloco_destino uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_prog record;
  v_ordem_destino int;
  v_ordem_atual int;
  v_avancou boolean := false;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  select * into v_prog
  from public.treinamento_progresso p
  where p.id = p_id_progresso and p.id_funcionario = v_ctx.id_funcionario
  for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'PROGRESSO_NAO_ENCONTRADO';
  end if;
  if v_prog.status <> 'em_andamento' then
    raise exception using errcode = 'P0001', message = 'PROGRESSO_ENCERRADO';
  end if;

  select b.ordem into v_ordem_destino
  from public.treinamento_blocos b
  where b.id = p_id_bloco_destino and b.id_versao = v_prog.id_versao;
  if v_ordem_destino is null then
    raise exception using errcode = 'P0001', message = 'BLOCO_NAO_ENCONTRADO';
  end if;

  select coalesce((
    select b.ordem from public.treinamento_blocos b where b.id = v_prog.id_bloco_atual
  ), 0) into v_ordem_atual;

  if v_ordem_destino > v_ordem_atual then
    update public.treinamento_progresso
    set id_bloco_atual = p_id_bloco_destino,
        atualizado_em = now()
    where id = v_prog.id;
    v_avancou := true;
    v_ordem_atual := v_ordem_destino;
    v_prog.id_bloco_atual := p_id_bloco_destino;
  end if;

  return jsonb_build_object(
    'id_bloco_atual', v_prog.id_bloco_atual,
    'ordem', v_ordem_atual,
    'avancou', v_avancou);
end;
$function$;

create or replace function public.responder_cenario_treinamento(p_session_token text, p_id_progresso uuid, p_id_bloco uuid, p_id_opcao uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_prog record;
  v_bloco record;
  v_opcao jsonb;
  v_melhor jsonb;
  v_resp record;
  v_ja boolean := false;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  select * into v_prog
  from public.treinamento_progresso p
  where p.id = p_id_progresso and p.id_funcionario = v_ctx.id_funcionario
  for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'PROGRESSO_NAO_ENCONTRADO';
  end if;
  if v_prog.status <> 'em_andamento' then
    raise exception using errcode = 'P0001', message = 'PROGRESSO_ENCERRADO';
  end if;

  select b.tipo, b.conteudo into v_bloco
  from public.treinamento_blocos b
  where b.id = p_id_bloco and b.id_versao = v_prog.id_versao;
  if not found then
    raise exception using errcode = 'P0001', message = 'BLOCO_NAO_ENCONTRADO';
  end if;
  if v_bloco.tipo <> 'cenario' then
    raise exception using errcode = 'P0001', message = 'BLOCO_NAO_E_CENARIO';
  end if;

  select o into v_opcao
  from jsonb_array_elements(v_bloco.conteudo -> 'opcoes') as t(o)
  where lower(o ->> 'id') = p_id_opcao::text
  limit 1;
  if v_opcao is null then
    raise exception using errcode = 'P0001', message = 'OPCAO_INVALIDA';
  end if;

  select o into v_melhor
  from jsonb_array_elements(v_bloco.conteudo -> 'opcoes') as t(o)
  where o ->> 'classificacao' = 'best'
  limit 1;

  select * into v_resp
  from public.treinamento_respostas r
  where r.id_progresso = v_prog.id and r.id_bloco = p_id_bloco;

  if found then
    if v_resp.id_opcao <> p_id_opcao then
      raise exception using errcode = 'P0001', message = 'RESPOSTA_JA_REGISTRADA';
    end if;
    v_ja := true;
  else
    begin
      insert into public.treinamento_respostas
        (id_progresso, id_versao, id_bloco, id_opcao, classificacao)
      values (v_prog.id, v_prog.id_versao, p_id_bloco, p_id_opcao,
              v_opcao ->> 'classificacao')
      returning * into v_resp;
    exception when unique_violation then
      select * into v_resp
      from public.treinamento_respostas r
      where r.id_progresso = v_prog.id and r.id_bloco = p_id_bloco;
      if v_resp.id_opcao <> p_id_opcao then
        raise exception using errcode = 'P0001', message = 'RESPOSTA_JA_REGISTRADA';
      end if;
      v_ja := true;
    end;

    update public.treinamento_progresso
    set atualizado_em = now()
    where id = v_prog.id;
  end if;

  return jsonb_build_object(
    'id_bloco', p_id_bloco,
    'id_opcao', p_id_opcao,
    'classificacao', v_resp.classificacao,
    'feedback', v_opcao ->> 'feedback',
    'melhor', jsonb_build_object(
      'id', v_melhor ->> 'id',
      'texto', v_melhor ->> 'texto',
      'feedback', v_melhor ->> 'feedback'),
    'fechamento', v_bloco.conteudo ->> 'fechamento',
    'ja_respondida', v_ja);
end;
$function$;

create or replace function public.concluir_treinamento(p_session_token text, p_id_progresso uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'public'
as $function$
declare
  v_ctx record;
  v_prog record;
  v_total_cenarios int;
  v_respondidos int;
  v_ja boolean := false;
  v_resumo jsonb;
begin
  select * into v_ctx from public.get_valid_employee_session_context(p_session_token);
  if v_ctx.id_funcionario is null then
    raise exception using errcode = 'P0001', message = 'INVALID_SESSION';
  end if;

  select * into v_prog
  from public.treinamento_progresso p
  where p.id = p_id_progresso and p.id_funcionario = v_ctx.id_funcionario
  for update;
  if not found then
    raise exception using errcode = 'P0001', message = 'PROGRESSO_NAO_ENCONTRADO';
  end if;

  select count(*)::int into v_total_cenarios
  from public.treinamento_blocos b
  where b.id_versao = v_prog.id_versao and b.tipo = 'cenario';

  select count(*)::int into v_respondidos
  from public.treinamento_respostas r
  where r.id_progresso = v_prog.id;

  if v_prog.status = 'concluido' then
    v_ja := true;
  else
    if v_respondidos < v_total_cenarios then
      raise exception using errcode = 'P0001', message = 'TREINAMENTO_INCOMPLETO';
    end if;

    update public.treinamento_progresso
    set status = 'concluido',
        concluido_em = now(),
        atualizado_em = now()
    where id = v_prog.id
    returning * into v_prog;
  end if;

  select jsonb_build_object(
    'best', count(*) filter (where r.classificacao = 'best'),
    'acceptable', count(*) filter (where r.classificacao = 'acceptable'),
    'needs_improvement', count(*) filter (where r.classificacao = 'needs_improvement'))
  into v_resumo
  from public.treinamento_respostas r
  where r.id_progresso = v_prog.id;

  return jsonb_build_object(
    'id_progresso', v_prog.id,
    'concluido_em', v_prog.concluido_em,
    'total_cenarios', v_total_cenarios,
    'resumo', v_resumo,
    'ja_concluido', v_ja);
end;
$function$;

-- -----------------------------------------------------------------------------
-- 5. Revert 20261130_101_exclude_observador_from_escala_periodo.sql:
-- restore get_escala_periodo to its body before that migration (the live
-- production definition after 20261130_001, captured 2026-11-30), i.e.
-- the same body without the `and f.cargo <> 'Observador'` predicate.
-- Harmless in either order relative to section 1: with no Observador rows
-- left, both bodies return the same rows.
-- -----------------------------------------------------------------------------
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
    and (v_pode_ver_gestao or f.escala_grupo_gestao = false)
  order by d.dia, f.nome;
end;
$function$;

revoke all on function public.get_escala_periodo(text, date, date) from public;
grant execute on function public.get_escala_periodo(text, date, date) to anon;

commit;
