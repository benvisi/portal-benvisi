-- Rollback for 20261203_101_reconcile_machine_identity_guard_coverage.sql.
-- Removes the marker comment (the only thing the migration leaves that can be undone exactly). The
-- trg_bloquear_identidade_maquina triggers are deliberately kept: they only add or widen a safety
-- property, in Production the migration changes none of them (every covered table already existed
-- when 20261127_101 ran), and it does not record which triggers it created. Removing guards would
-- weaken the machine-identity protection; the full René rollback (20261127_101_api_maquina_ROLLBACK.sql,
-- run last) drops every one of them together with the guard function.
-- Production ledger: delete the row named 20261203_101_reconcile_machine_identity_guard_coverage
-- (see docs/api/rene-producao-runbook.md, rollback) when rolling the release back.
begin;
comment on function public.api_bloquear_identidade_maquina() is null;
commit;
