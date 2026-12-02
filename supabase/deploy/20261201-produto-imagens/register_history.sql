-- Migration-history registration for 20261201_001..004.
--
-- Run ONE statement right after the matching migration file succeeded (and only
-- then). They are not meant to be run together up front.
--
-- Mapping (file -> supabase_migrations.schema_migrations):
--   version = 14-digit timestamp (strictly greater than 20261201000002, the latest in
--             Production), assigned in application order. Applied on 2026-12-03:
--   name    = the migration file name without ".sql" (same as the two latest Production
--             rows, 20261201000001/2 = 20261127_001_add_observador_role and
--             20261130_101_exclude_observador_from_escala_periodo).
-- The two latest rows were registered by hand with only version + name (statements,
-- created_by, idempotency_key and rollback are NULL); this does the same.
-- If the migrations run on another day, keep the order and use versions after
-- 20261201000002 that sort in application order.
--
-- Do NOT use `supabase db push`: the CLI derives the version from the leading digits
-- of the file name (20261201 for all four) and would collide.

-- after 20261201_001_add_produto_imagem_aprovacao_automatica.sql
insert into supabase_migrations.schema_migrations (version, name)
values ('20261203000001', '20261201_001_add_produto_imagem_aprovacao_automatica');

-- after 20261201_002_add_produto_imagem_correcao_admin.sql
insert into supabase_migrations.schema_migrations (version, name)
values ('20261203000002', '20261201_002_add_produto_imagem_correcao_admin');

-- after 20261201_003_add_listar_publicacoes_imagem_esgotadas.sql
insert into supabase_migrations.schema_migrations (version, name)
values ('20261203000003', '20261201_003_add_listar_publicacoes_imagem_esgotadas');

-- after 20261201_004_add_cancelamento_reaquisicao_imagem.sql
insert into supabase_migrations.schema_migrations (version, name)
values ('20261203000004', '20261201_004_add_cancelamento_reaquisicao_imagem');
