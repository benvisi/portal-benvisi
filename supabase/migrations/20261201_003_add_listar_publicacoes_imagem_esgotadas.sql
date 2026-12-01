-- =============================================================================
-- Product-image pipeline: read path for publications whose retries are
-- exhausted (exception e-mails). Requires 20261103_001 (falha_permanente_em).
--
-- A publication that failed 5 times stays 'pendente' with falha_permanente_em
-- set and leaves the worker queue, so the pipeline cannot see it any more.
-- produto_imagem_publicacoes has no table grant for any API role; this
-- read-only, service_role-only function is the pipeline's only way to list
-- them. It returns no image data and changes nothing.
--
-- Rollback: drop function public.listar_publicacoes_imagem_esgotadas(integer);
-- =============================================================================

begin;

create or replace function public.listar_publicacoes_imagem_esgotadas(p_limite integer default 50)
returns table (
  publicacao_id uuid,
  produto text,
  cor_codigo text,
  tentativas integer,
  ultimo_erro text,
  falha_permanente_em timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_limite is null or p_limite < 1 or p_limite > 200 then
    raise exception using errcode = 'P0001', message = 'LIMITE_INVALIDO';
  end if;

  return query
  select p.id, p.produto, p.cor_codigo, p.tentativas, p.ultimo_erro, p.falha_permanente_em
    from public.produto_imagem_publicacoes p
   where p.status = 'pendente'
     and p.falha_permanente_em is not null
   order by p.falha_permanente_em, p.produto, p.cor_codigo
   limit p_limite;
end;
$$;

revoke all on function public.listar_publicacoes_imagem_esgotadas(integer) from public, anon, authenticated;
grant execute on function public.listar_publicacoes_imagem_esgotadas(integer) to service_role;

commit;
