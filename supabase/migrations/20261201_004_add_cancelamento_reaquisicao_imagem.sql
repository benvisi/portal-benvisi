-- =============================================================================
-- Trello #64 follow-up: cancel an outstanding reacquisition request and expose
-- reacquisition for previously rejected candidates.
-- Requires 20261201_002. Not applied anywhere yet.
--
-- 1. cancelar_reaquisicao_imagem: an administrator with the correction
--    capability withdraws a reacquisition request the worker has not fulfilled
--    yet. The request stays in the append-only history; the cancellation is a
--    NEW event (acao 'cancelamento_reaquisicao') pointing at it through
--    cancela_evento_id. A request is outstanding when no candidate fulfilled it
--    and no cancellation exists; a cancelled request is ignored by the worker
--    colour list and by the candidate-origin trigger, so a later acquisition is
--    an ordinary one that still requires human approval (the trigger flags every
--    later candidate of a colour). If the worker inserts the candidate at the
--    same moment, that candidate is simply linked to the request and also needs
--    a human: the outcome is safe either way.
--
-- 2. get_reaquisicoes_imagem_pendentes: outstanding requests, for the UI.
--
-- 3. get_candidatos_imagem_rejeitados: rejected candidates that are the most
--    recent of their colour and have no outstanding request. The existing
--    solicitar_reaquisicao_imagem already accepts a rejected candidate; this
--    only exposes them. A rejection by a reviewer, or by a reacquisition request
--    that was later cancelled, both qualify.
--
-- Reads need pode_gerenciar_imagens_produto; cancelling needs it AND
-- pode_corrigir_imagens_produto (same as the other corrective actions).
--
-- Rollback (only while no cancellation exists): drop the three functions;
-- re-create produto_imagem_reaquisicao_pendente and
-- listar_cores_estoque_sem_imagem from 20261201_002; drop the cancellation
-- index, constraint and column; restore the original acao check.
-- =============================================================================

begin;

alter table public.produto_imagem_eventos_admin
  add column cancela_evento_id uuid references public.produto_imagem_eventos_admin(id);

alter table public.produto_imagem_eventos_admin
  drop constraint produto_imagem_eventos_admin_acao_check;
alter table public.produto_imagem_eventos_admin
  add constraint produto_imagem_eventos_admin_acao_check
    check (acao in ('revogacao', 'correcao_selecao', 'reaquisicao', 'aprovacao_excecao',
                    'cancelamento_reaquisicao'));
alter table public.produto_imagem_eventos_admin
  add constraint produto_imagem_eventos_admin_cancelamento_check
    check ((acao = 'cancelamento_reaquisicao') = (cancela_evento_id is not null));

-- At most one cancellation per request.
create unique index produto_imagem_eventos_admin_cancelamento_uidx
  on public.produto_imagem_eventos_admin (cancela_evento_id)
  where cancela_evento_id is not null;

-- Outstanding request of a colour: not fulfilled and not cancelled.
create or replace function public.produto_imagem_reaquisicao_pendente(p_produto text, p_cor_codigo text)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select e.id
    from public.produto_imagem_eventos_admin e
   where e.acao = 'reaquisicao'
     and e.produto = p_produto and e.cor_codigo = p_cor_codigo
     and not exists (select 1 from public.produto_imagem_candidatos c where c.evento_origem_id = e.id)
     and not exists (select 1 from public.produto_imagem_eventos_admin x where x.cancela_evento_id = e.id)
   order by e.criado_em desc
   limit 1;
$$;

-- Same as 20261201_002 plus: a cancelled reacquisition request is no longer listed.
create or replace function public.listar_cores_estoque_sem_imagem(p_limite integer default 25)
returns table (
  produto text,
  cor_codigo text,
  estoque_total bigint,
  sync_concluido_em timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_sync timestamptz;
begin
  if p_limite is null or p_limite < 1 or p_limite > 200 then
    raise exception using errcode = 'P0001', message = 'LIMITE_INVALIDO';
  end if;

  select f.concluido_em into v_sync from public.estoque_freshness_atual() f;
  if v_sync is null then
    raise exception using errcode = 'P0001', message = 'SEM_SYNC_ESTOQUE';
  end if;

  return query
  select x.produto, x.cor_codigo, x.estoque_total, v_sync
    from (
      select r.produto, r.cor_codigo,
             coalesce((select pg_catalog.sum(s.quantidade_estoque) from public.estoque_atual s
                        where s.produto = r.produto and s.cor_codigo = r.cor_codigo), 0)::bigint
               as estoque_total,
             0 as prioridade
        from (select distinct e.produto, e.cor_codigo
                from public.produto_imagem_eventos_admin e
               where e.acao = 'reaquisicao'
                 and not exists (select 1 from public.produto_imagem_candidatos c
                                  where c.evento_origem_id = e.id)
                 and not exists (select 1 from public.produto_imagem_eventos_admin x
                                  where x.cancela_evento_id = e.id)) r
       where not exists (select 1 from public.produto_imagem_candidatos c
                          where c.produto = r.produto and c.cor_codigo = r.cor_codigo
                            and c.status = 'pendente')
      union all
      select e.produto, e.cor_codigo, pg_catalog.sum(e.quantidade_estoque)::bigint, 1
        from public.estoque_atual e
       where not exists (select 1 from public.produto_imagem_candidatos c
                          where c.produto = e.produto and c.cor_codigo = e.cor_codigo)
         and not exists (select 1 from public.produto_imagem_publicacoes p
                          where p.produto = e.produto and p.cor_codigo = e.cor_codigo
                            and p.status in ('pendente', 'ativa'))
       group by e.produto, e.cor_codigo
      having pg_catalog.sum(e.quantidade_estoque) > 0
    ) x
   order by x.prioridade, x.estoque_total desc, x.produto, x.cor_codigo
   limit p_limite;
end;
$$;

create or replace function public.cancelar_reaquisicao_imagem(
  p_session_token text,
  p_evento_id uuid,
  p_motivo text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_admin uuid;
  v_motivo text;
  v_e public.produto_imagem_eventos_admin%rowtype;
  v_evento uuid;
begin
  v_admin := public.produto_imagens_exigir_corretor(p_session_token);
  v_motivo := public.produto_imagem_motivo(p_motivo);

  select * into v_e from public.produto_imagem_eventos_admin e
   where e.id = p_evento_id and e.acao = 'reaquisicao';
  if not found then
    raise exception using errcode = 'P0001', message = 'REAQUISICAO_NAO_ENCONTRADA';
  end if;

  perform public.produto_imagem_lock(v_e.produto, v_e.cor_codigo);

  -- Re-checked under the colour lock: a fulfilled or already cancelled request
  -- cannot be cancelled.
  if exists (select 1 from public.produto_imagem_candidatos c where c.evento_origem_id = v_e.id)
     or exists (select 1 from public.produto_imagem_eventos_admin x where x.cancela_evento_id = v_e.id) then
    raise exception using errcode = 'P0001', message = 'REAQUISICAO_NAO_PENDENTE';
  end if;

  insert into public.produto_imagem_eventos_admin
    (funcionario_id, acao, produto, cor_codigo, candidato_id, motivo, detalhes, cancela_evento_id)
  values (v_admin, 'cancelamento_reaquisicao', v_e.produto, v_e.cor_codigo, v_e.candidato_id, v_motivo,
          pg_catalog.jsonb_build_object('solicitada_em', v_e.criado_em,
                                        'motivo_solicitacao', v_e.motivo),
          v_e.id)
  returning id into v_evento;

  return v_evento;
end;
$$;

create or replace function public.get_reaquisicoes_imagem_pendentes(p_session_token text)
returns table (
  evento_id uuid,
  produto text,
  cor_codigo text,
  lacoste_product_name text,
  lacoste_color_label text,
  solicitado_em timestamptz,
  solicitado_por text,
  motivo text,
  candidato_id uuid
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.produto_imagens_exigir_gestor(p_session_token);

  return query
  select e.id, e.produto, e.cor_codigo, c.lacoste_product_name, c.lacoste_color_label,
         e.criado_em,
         (select f.apelido::text from public.funcionarios f where f.id = e.funcionario_id),
         e.motivo, e.candidato_id
    from public.produto_imagem_eventos_admin e
    left join public.produto_imagem_candidatos c on c.id = e.candidato_id
   where e.acao = 'reaquisicao'
     and not exists (select 1 from public.produto_imagem_candidatos d where d.evento_origem_id = e.id)
     and not exists (select 1 from public.produto_imagem_eventos_admin x where x.cancela_evento_id = e.id)
   order by e.criado_em, e.produto, e.cor_codigo;
end;
$$;

create or replace function public.get_candidatos_imagem_rejeitados(
  p_session_token text,
  p_limite integer default 100
)
returns table (
  candidato_id uuid,
  produto text,
  cor_codigo text,
  lacoste_product_name text,
  lacoste_color_label text,
  rejeitado_em timestamptz,
  rejeitado_por text,
  motivo text,
  candidato_origem text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  perform public.produto_imagens_exigir_gestor(p_session_token);

  if p_limite is null or p_limite < 1 or p_limite > 500 then
    raise exception using errcode = 'P0001', message = 'FILTRO_INVALIDO';
  end if;

  return query
  select c.id, c.produto, c.cor_codigo, c.lacoste_product_name, c.lacoste_color_label,
         c.revisado_em,
         (select f.apelido::text from public.funcionarios f where f.id = c.revisado_por),
         c.revisao_observacao, c.origem
    from public.produto_imagem_candidatos c
   where c.status = 'rejeitado'
     and public.produto_imagem_candidato_mais_recente(c.id)
     and public.produto_imagem_reaquisicao_pendente(c.produto, c.cor_codigo) is null
   order by c.revisado_em desc, c.produto, c.cor_codigo
   limit p_limite;
end;
$$;

revoke all on function public.cancelar_reaquisicao_imagem(text, uuid, text) from public, authenticated, service_role;
revoke all on function public.get_reaquisicoes_imagem_pendentes(text) from public, authenticated, service_role;
revoke all on function public.get_candidatos_imagem_rejeitados(text, integer) from public, authenticated, service_role;
grant execute on function public.cancelar_reaquisicao_imagem(text, uuid, text) to anon;
grant execute on function public.get_reaquisicoes_imagem_pendentes(text) to anon;
grant execute on function public.get_candidatos_imagem_rejeitados(text, integer) to anon;

-- Worker list: privileges unchanged (service_role only).
revoke all on function public.listar_cores_estoque_sem_imagem(integer) from public, anon, authenticated;
grant execute on function public.listar_cores_estoque_sem_imagem(integer) to service_role;

commit;
