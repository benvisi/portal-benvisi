-- R4: revert 20261201_004 (cancellation of reacquisition requests)
--
-- NON-DESTRUCTIVE: restores the Production behaviour and removes the new entry
-- points. Tables, columns, constraints, indexes, triggers and every row (audit
-- events, candidates, approvals, publications) are kept. Atomic: one transaction.
-- Generated from supabase/migrations and pre-migration-functions.sql; validated
-- by supabase/tests/harness/validate-rollback.mjs.

-- Heads-up: restoring the 002 helper makes any request that was CANCELLED count
-- as outstanding again. Check first: select count(*) from public.produto_imagem_eventos_admin where acao = 'cancelamento_reaquisicao';
begin;

do $drop$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as f
      from pg_catalog.pg_proc p
      join pg_catalog.pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array['cancelar_reaquisicao_imagem', 'get_reaquisicoes_imagem_pendentes', 'get_candidatos_imagem_rejeitados'])
  loop
    execute 'drop function ' || r.f;
  end loop;
end
$drop$;

-- 002 versions (ACL preserved by CREATE OR REPLACE).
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
   order by e.criado_em desc
   limit 1;
$$;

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
                                  where c.evento_origem_id = e.id)) r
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

commit;
