-- FULL SCHEMA REVERSAL of 20261201_001..004 (DESTRUCTIVE; needs separate written
-- authorization). Not part of the normal rollback: R0/R4/R3/R2/R1 already restore
-- Production behaviour without deleting anything.
--
-- Run ONLY after R4, R3, R2 and R1, and only if the schema itself must go back
-- (for example before re-applying a corrected 001..004). It DROPS: the admin
-- event log table, the candidate columns/constraints/indexes added by the
-- migrations, the automatic-approval config table, funcionarios.pode_corrigir_imagens_produto
-- and the helper functions. That deletes audit events, correction/reacquisition
-- links, scoring-attempt counters and capability flags.
--
-- The guards below abort the whole transaction (nothing changes) when any of that
-- data exists. If a guard fires, take a fresh backup, export the rows, get
-- authorization, and only then adapt the guard consciously.

begin;

do $guard$
declare
  v bigint;
begin
  select count(*) into v from public.produto_imagem_eventos_admin;
  if v > 0 then raise exception 'ABORT: % audit event(s) in produto_imagem_eventos_admin would be lost', v; end if;

  select count(*) into v from public.produto_imagem_candidatos
   where origem <> 'aquisicao' or evento_origem_id is not null or candidato_anterior_id is not null
      or exige_aprovacao_humana or aprovacao_excecao or aprovacao_automatica;
  if v > 0 then raise exception 'ABORT: % candidate(s) carry origin/automatic/exception decisions that would be lost', v; end if;

  select count(*) into v from public.produto_imagem_candidatos
   where pontuacao_tentativas <> 0 or pontuacao_ultimo_erro is not null
      or pontuacao_tentativa_id is not null or aprovacao_politica_versao is not null or aprovacao_motivo is not null;
  if v > 0 then raise exception 'ABORT: % candidate(s) carry scoring-attempt data that would be lost', v; end if;

  select count(*) into v from public.funcionarios where pode_corrigir_imagens_produto;
  if v > 0 then raise exception 'ABORT: % employee(s) hold pode_corrigir_imagens_produto', v; end if;

  select count(*) into v from public.produto_imagem_aprovacao_automatica_config
   where habilitada or limite_diario <> 0 or categorias_permitidas <> '{}' or versoes_politica_aceitas <> '{}';
  if v > 0 then raise exception 'ABORT: automatic approval configuration is not at its defaults'; end if;
end
$guard$;

-- 004 ---------------------------------------------------------------------
drop index if exists public.produto_imagem_eventos_admin_cancelamento_uidx;

-- 002 ---------------------------------------------------------------------
drop trigger if exists produto_imagem_candidato_origem on public.produto_imagem_candidatos;
drop index if exists public.produto_imagem_candidatos_evento_origem_uidx;
alter table public.produto_imagem_candidatos
  drop constraint produto_imagem_candidatos_origem_check,
  drop constraint produto_imagem_candidatos_correcao_pontuacao_check,
  drop constraint produto_imagem_candidatos_aprovacao_humana_check,
  drop constraint produto_imagem_candidatos_excecao_check,
  drop column origem,
  drop column candidato_anterior_id,
  drop column evento_origem_id,
  drop column exige_aprovacao_humana,
  drop column aprovacao_excecao;
drop table public.produto_imagem_eventos_admin;  -- takes cancela_evento_id, its constraints and triggers with it
alter table public.funcionarios drop column pode_corrigir_imagens_produto;

drop function if exists public.produto_imagem_candidato_origem();
drop function if exists public.produto_imagem_eventos_somente_insercao();
drop function if exists public.produto_imagem_candidato_mais_recente(uuid);
drop function if exists public.produto_imagem_reaquisicao_pendente(text, text);
drop function if exists public.produto_imagem_tem_elegivel(jsonb, jsonb);
drop function if exists public.produto_imagem_tem_pessoa(jsonb, integer);
drop function if exists public.produto_imagem_motivo(text);
drop function if exists public.produto_imagens_exigir_corretor(text);

-- 001 ---------------------------------------------------------------------
drop index if exists public.produto_imagem_candidatos_aprov_auto_idx;
alter table public.produto_imagem_candidatos
  drop constraint produto_imagem_candidatos_revisor_check,
  drop constraint produto_imagem_candidatos_aprovacao_automatica_check,
  drop constraint produto_imagem_candidatos_pontuacao_tentativas_check,
  drop constraint produto_imagem_candidatos_pontuacao_lease_check,
  drop column aprovacao_automatica,
  drop column aprovacao_politica_versao,
  drop column aprovacao_motivo,
  drop column pontuacao_tentativas,
  drop column pontuacao_ultima_tentativa_em,
  drop column pontuacao_ultimo_erro,
  drop column pontuacao_tentativa_id,
  drop column pontuacao_tentativa_expira_em;
-- The original (unnamed) rule from 20261007_001.
alter table public.produto_imagem_candidatos
  add check ((status = 'pendente') = (revisado_por is null));

drop table public.produto_imagem_aprovacao_automatica_config;
drop function if exists public.produto_imagem_aprovacao_config_touch();
drop function if exists public.produto_imagem_inicio_dia_operacional();

commit;
