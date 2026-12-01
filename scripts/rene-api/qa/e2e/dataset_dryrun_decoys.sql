-- René end-to-end QA dataset — DECOY rows for the dry run only.
-- build_dataset_dryrun.py inserts this body BEFORE the table fingerprints, so
-- the dry run's exact-restoration check proves dataset_cleanup.sql preserves
-- unrelated records. Each decoy sits just outside one cleanup predicate.
-- Standalone it is harmless (rolled back). QA project only.
begin;

do $$
declare
  v_d0 date := (now() at time zone 'America/Manaus')::date;
  v_fil text;
  v_rene uuid;
  v_vend uuid;
  v_ger uuid;
  v_pub_mes date;
  v_x uuid;
begin
  if (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception 'DECOYS_QA_ONLY';
  end if;
  select codigo_filial into v_fil from public.api_config where id = 1;
  select id into v_rene from public.funcionarios where cargo = 'Assistente';
  select id into v_vend from public.funcionarios
  where cargo = 'Vendedor' and is_active and apelido::text not ilike 'QA Demo %' order by created_at limit 1;
  select id into v_ger from public.funcionarios
  where cargo in ('Gerente', 'Administrador') and is_active and apelido::text not ilike 'QA Demo %' order by created_at limit 1;
  if v_vend is null or v_ger is null then
    raise exception 'DECOYS_PREREQ: QA needs one active Vendedor and one active Gerente/Administrador';
  end if;

  -- René suggestion from BEFORE the session (sugerido_em 2 days ago): must survive.
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por, sugerido_em)
  values ('ZZQA-PRESERVA-R', 'termo anterior rene', 'termo anterior rene', 'pendente', 'sugestao', v_rene, now() - interval '2 days');
  -- An employee's suggestion on another reference: must survive.
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por)
  values ('ZZQA-PRESERVA-E', 'termo de funcionario', 'termo de funcionario', 'pendente', 'sugestao', v_vend);
  -- Store sales row with the dataset's EXACT D-2 values but on D-3 (no dataset seller rows that day): must survive.
  insert into public.vendas_diarias_loja (codigo_filial, data_venda, venda_liquida, tickets, pecas_brutas, pecas_troca)
  values (v_fil, v_d0 - 3, 2390.00, 14, 33, 1);
  -- Real employee's operational rows outside the dataset's dates: must survive.
  insert into public.limpeza_atribuicoes (data, turno, tarefa, funcionario_id, origem, status)
  values (v_d0 - 5, 'manha', 'varrer', v_vend, 'automatica', 'pendente');
  insert into public.atendimentos (id_funcionario, id_funcionario_iniciador, fora_de_ordem, status, iniciado_em, concluido_em)
  values (v_vend, v_vend, false, 'concluido', ((v_d0 - 3) + time '15:00') at time zone 'America/Manaus', ((v_d0 - 3) + time '15:20') at time zone 'America/Manaus')
  returning id into v_x;
  insert into public.atendimento_clientes (id_atendimento, id_motivo, categoria, motivo_rotulo)
  select v_x, m.id, m.categoria, m.rotulo from public.atendimento_motivos m where m.codigo = 'compra_pessoal';
  insert into public.lista_vez_eventos (id_funcionario, dia_manaus, tipo, id_funcionario_ator, criado_em)
  values (v_vend, v_d0 - 3, 'saida_voluntaria', v_vend, ((v_d0 - 3) + time '16:00') at time zone 'America/Manaus');
  insert into public.turno_presenca (id_funcionario, checked_in_at)
  values (v_vend, ((v_d0 - 3) + time '09:00') at time zone 'America/Manaus');
  insert into public.contagens (iniciado_por, iniciado_em, submetido_por, submetido_em, status, revisada_por, revisada_em)
  values (v_vend, now() - interval '10 days', v_vend, now() - interval '10 days', 'revisada', v_ger, now() - interval '10 days');
  -- Escala publication by a real manager for another month (2 months ahead): must survive.
  v_pub_mes := (date_trunc('month', v_d0) + interval '2 months')::date;
  insert into public.escala_publicacoes (mes_referencia, publicado_por, ativa, nome_arquivo)
  values (v_pub_mes, v_ger, true, 'decoy-preservar.xlsx');
end;
$$;

rollback;
