-- René API — fictional QA dataset: CLEANUP. QA project fupdeihsucacsprunljk
-- ONLY. This script COMMITS. Idempotent: safe to run when the dataset is
-- absent or was partly removed (for example by a QA inventory sync).
--
-- Removes exactly what dataset_apply.sql created, plus the search-term
-- suggestions René made during the end-to-end session (on or after the
-- dataset apply time). René suggestions from before the session, and every
-- other employee's suggestion outside ZZQA-DEMO references, are preserved.
-- Run it AFTER revoking René's session credential. It never touches:
--   * API audit rows, failure counters, rate-limit windows or credentials
--     (security evidence; revoke René's QA credential separately);
--   * store sales rows unless (filial, date, values) match the dataset exactly;
--   * any row not tied to the dataset employees, ZZQA-DEMO references or the
--     0QD/1QD colour codes.
-- Completeness is enforced by the database: the final DELETE of the dataset
-- employees fails (and rolls back everything) if any referencing row remains.
--
-- Expected: "Success. No rows returned".
begin;

do $$
declare
  v_ids uuid[];
  v_rene uuid;
  v_fil text;
  v_n int;
  v_desde timestamptz;
begin
  if to_regclass('public.api_config') is null or (select ambiente from public.api_config where id = 1) <> 'qa' then
    raise exception 'CLEANUP_QA_ONLY: this project is not the configured René QA environment';
  end if;
  select codigo_filial into v_fil from public.api_config where id = 1;
  select id into v_rene from public.funcionarios where cargo = 'Assistente';
  select coalesce(array_agg(id), '{}') into v_ids from public.funcionarios
  where apelido::text ilike 'QA Demo %' and nome ilike 'Nome Legal Demo %';
  if (select count(*) from public.funcionarios where apelido::text ilike 'QA Demo %') <> cardinality(v_ids) then
    raise exception 'CLEANUP_ABORTED: a ''QA Demo'' employee does not carry the dataset legal-name marker; inspect manually';
  end if;

  -- 1. Search terms: the dataset's own rows, and René's suggestions made
  --    DURING the session only (on or after the moment the dataset was
  --    applied = the dataset employees' created_at). René suggestions from
  --    before the session are preserved. The full-scope credential is only
  --    provisioned after the apply (runbook Stage B), and it is revoked
  --    BEFORE this cleanup, so no session suggestion can fall outside the
  --    window. If the dataset is already gone, no René row is deleted.
  select min(created_at) into v_desde from public.funcionarios where id = any(v_ids);
  delete from public.estoque_termos_busca
  where produto like 'ZZQA-DEMO%'
     or (sugerido_por = v_rene and v_desde is not null and sugerido_em >= v_desde)
     or sugerido_por = any(v_ids) or moderado_por = any(v_ids) or desativado_por = any(v_ids) or reativado_por = any(v_ids);

  -- 2. Store sales rows: only where the dataset's exact values sit on a date
  --    that also carries dataset seller rows. Must run before step 3.
  delete from public.vendas_diarias_loja l
  using (values (2390.00::numeric, 14, 33, 1), (1270.00::numeric, 8, 24, 0)) x(venda, tk, br, tr)
  where l.codigo_filial = v_fil
    and (l.venda_liquida, l.tickets, l.pecas_brutas, l.pecas_troca) = (x.venda, x.tk, x.br, x.tr)
    and exists (select 1 from public.vendas_diarias_vendedor v
                where v.funcionario_id = any(v_ids) and v.codigo_filial = l.codigo_filial and v.data_venda = l.data_venda);
  delete from public.vendas_diarias_vendedor where funcionario_id = any(v_ids);

  -- 3. Atendimentos and checklist records (deferrals cascade to resolutions;
  --    atendimentos cascade to customers, checklists and deferrals).
  delete from public.checklist_pendencias where id_funcionario = any(v_ids);
  delete from public.atendimentos
  where id_funcionario = any(v_ids) or id_funcionario_iniciador = any(v_ids) or id_funcionario_cancelou = any(v_ids)
     or id_funcionario_concluiu = any(v_ids) or id_funcionario_iniciou_fechamento = any(v_ids);
  delete from public.checklist_conclusoes_avulsas where id_funcionario = any(v_ids) or id_funcionario_ator = any(v_ids);

  -- 4. Escala, check-ins, Lista da Vez.
  delete from public.escala_entradas where id_funcionario = any(v_ids);
  delete from public.escala_publicacoes p
  where p.publicado_por = any(v_ids)
    and not exists (select 1 from public.escala_entradas e where e.id_publicacao = p.id);
  delete from public.turno_presenca where id_funcionario = any(v_ids);
  delete from public.lista_vez_fila where id_funcionario = any(v_ids);
  delete from public.lista_vez_eventos where id_funcionario = any(v_ids) or id_funcionario_ator = any(v_ids);

  -- 5. Limpeza and Organização.
  delete from public.limpeza_atribuicoes
  where criado_por = any(v_ids) or funcionario_id = any(v_ids) or concluido_por = any(v_ids) or atualizado_por = any(v_ids);
  delete from public.estoque_organizacao_atribuicoes
  where funcionario_id = any(v_ids) or concluido_por = any(v_ids) or criado_por = any(v_ids) or atualizado_por = any(v_ids);

  -- 6. Packaging counts (items cascade).
  delete from public.contagens where iniciado_por = any(v_ids) or submetido_por = any(v_ids) or revisada_por = any(v_ids);

  -- 7. Catalog.
  delete from public.estoque_barcodes where produto like 'ZZQA-DEMO%';
  delete from public.estoque_precos_atual where produto like 'ZZQA-DEMO%';
  delete from public.estoque_atual where produto like 'ZZQA-DEMO%';
  delete from public.estoque_cores_mapeamento where cor_codigo in ('0QD', '1QD');

  -- 8. Employees last: any reference left anywhere makes this fail.
  delete from public.funcionarios where id = any(v_ids);

  -- 9. Residual checks.
  assert not exists (select 1 from public.funcionarios where apelido::text ilike 'QA Demo %' or nome ilike 'Nome Legal Demo %'), 'C1 employees left';
  assert not exists (select 1 from public.estoque_atual where produto like 'ZZQA-DEMO%')
     and not exists (select 1 from public.estoque_barcodes where produto like 'ZZQA-DEMO%' or codigo_barra like '29900000000%')
     and not exists (select 1 from public.estoque_precos_atual where produto like 'ZZQA-DEMO%')
     and not exists (select 1 from public.estoque_cores_mapeamento where cor_codigo in ('0QD', '1QD')), 'C2 catalog rows left';
  assert not exists (select 1 from public.estoque_termos_busca
                     where produto like 'ZZQA-DEMO%' or (sugerido_por = v_rene and v_desde is not null and sugerido_em >= v_desde)), 'C3 search terms left';
  select count(*) into v_n from public.escala_publicacoes where nome_arquivo = 'qa-demo-ficticio.xlsx';
  assert v_n = 0, 'C4 Escala publications left: ' || v_n;
end;
$$;

commit;
