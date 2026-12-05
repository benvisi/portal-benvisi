-- Rollback of 20261205_001_add_reabrir_pontuacao_candidato_imagem.sql.
-- Candidates already reopened keep their NEW scores; the archive table is the only record of the
-- previous evaluations, so export it before dropping if the history matters:
--   select * from public.produto_imagem_pontuacoes_arquivadas;
begin;
drop function if exists public.reabrir_pontuacao_candidato_imagem(uuid, text);
drop table if exists public.produto_imagem_pontuacoes_arquivadas;
commit;
