-- R0: switch automatic approval off (idempotent, safe at any time after 001)
--
-- NON-DESTRUCTIVE: restores the Production behaviour and removes the new entry
-- points. Tables, columns, constraints, indexes, triggers and every row (audit
-- events, candidates, approvals, publications) are kept. Atomic: one transaction.
-- Generated from supabase/migrations and pre-migration-functions.sql; validated
-- by supabase/tests/harness/validate-rollback.mjs.

begin;
update public.produto_imagem_aprovacao_automatica_config
   set habilitada = false, limite_diario = 0
 where id;
commit;
