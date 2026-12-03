-- R3: revert 20261201_003 (exhausted publications listing)
--
-- NON-DESTRUCTIVE: restores the Production behaviour and removes the new entry
-- points. Tables, columns, constraints, indexes, triggers and every row (audit
-- events, candidates, approvals, publications) are kept. Atomic: one transaction.
-- Generated from supabase/migrations and pre-migration-functions.sql; validated
-- by supabase/tests/harness/validate-rollback.mjs.

begin;
drop function if exists public.listar_publicacoes_imagem_esgotadas(integer);
commit;
