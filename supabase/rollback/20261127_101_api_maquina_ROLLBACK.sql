-- Rollback for 20261127_101_add_api_maquina_foundation.sql (René API, Slice 0).
--
-- Prefer the non-destructive kill switch first (see scripts/rene-api/qa_operacoes.sql):
--   update public.funcionarios set is_active = false where cargo = 'Assistente';
-- which stops every credential immediately and keeps the audit trail.
--
-- This full rollback DELETES the API audit trail and the René identity. It
-- aborts if René is referenced by any business row (e.g. a Slice 7 search-term
-- suggestion), so attributed history is never silently lost. Run as postgres.
begin;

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

notify pgrst, 'reload schema';

commit;
