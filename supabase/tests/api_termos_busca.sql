-- Verification for 20261130_401_add_rene_termos_busca.sql (René API — Slice 2,
-- moderated search-term suggestions). Run AFTER the migration, as postgres in
-- the QA SQL Editor. One transaction, rolled back. Fictional data only
-- (reference ZZQA-T2, fictional Gerente moderator, fictional credentials).
-- Expected SQL Editor result: "Success. No rows returned".
begin;

create function pg_temp.hdr(p_token text)
returns void language sql as $f$
  select set_config('request.headers',
    case when p_token is null then '{"user-agent":"teste"}'
         else json_build_object('x-rene-api-key', p_token, 'user-agent', 'teste')::text end, true);
$f$;

create function pg_temp.chaves(p jsonb)
returns text language sql as $f$ select string_agg(k, ',' order by k) from jsonb_object_keys(p) k $f$;

do $$
declare
  c_tok constant text := 'rene_qa_0000d001.' || repeat('M', 43);
  c_tok_cat constant text := 'rene_qa_0000d002.' || repeat('N', 43);
  v_rene uuid;
  v_cred uuid;
  v_ger uuid;
  v_sess text;
  v_r jsonb;
  v_id uuid;
  v_n int;
begin
  assert (select ambiente from public.api_config where id = 1) = 'qa', '0 not the René QA environment';
  select id into v_rene from public.funcionarios where cargo = 'Assistente' and apelido = 'René';

  insert into public.estoque_atual (produto, desc_produto, tipo_produto, linha, cor_codigo, cor_descricao_linx, grade, tamanho_key, tamanho_venda, quantidade_estoque)
  values ('ZZQA-T2', 'CAMISETA FICTICIA QA', 'CAMISETA', 'MASCULINO', '0QA', 'VERDE QA LINX', 'U', 1, 'U', 1);
  insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_gerenciar_termos_busca)
  values ('QA Ficticio Moderador API', 'QA Ficticio Moderador API', '8765', 'Gerente', true) returning id into v_ger;
  select session_token into v_sess from public.verify_pin(v_ger, '8765') where success;
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por, moderado_por, moderado_em)
  values ('ZZQA-T2', 'termo aprovado qa', 'termo aprovado qa', 'aprovado', 'admin', v_ger, v_ger, now()),
         ('ZZQA-T2', 'termo desativado qa', 'termo desativado qa', 'aprovado', 'admin', v_ger, v_ger, now());
  update public.estoque_termos_busca set status = 'desativado', desativado_por = v_ger, desativado_em = now()
  where produto = 'ZZQA-T2' and termo = 'termo desativado qa';

  v_cred := public.api_provisionar_credencial('rene_qa_0000d001', public.hash_session_token(c_tok), array['termos_busca'], 'teste termos');
  perform public.api_provisionar_credencial('rene_qa_0000d002', public.hash_session_token(c_tok_cat), array['catalogo'], 'teste catalogo');
  update public.api_config set limite_sugestoes_dia = 20 where id = 1;

  -- A. Grants / scope
  assert has_function_privilege('anon', 'public.rene_termos_busca_sugerir(text,text)', 'execute')
     and not has_function_privilege('authenticated', 'public.rene_termos_busca_sugerir(text,text)', 'execute'), 'A1 grants sugerir';
  assert has_function_privilege('anon', 'public.rene_termos_busca_minhas_sugestoes(date,integer)', 'execute')
     and not has_function_privilege('service_role', 'public.rene_termos_busca_minhas_sugestoes(date,integer)', 'execute'), 'A1 grants minhas';
  perform pg_temp.hdr(null);
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'termo novo qa') ->> 'erro' = 'NAO_AUTENTICADO', 'A2 no credential';
  perform pg_temp.hdr(c_tok_cat);
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'termo novo qa') ->> 'erro' = 'ESCOPO_NEGADO', 'A3 catalog credential wrote';
  assert not exists (select 1 from public.estoque_termos_busca where produto = 'ZZQA-T2' and termo = 'termo novo qa'), 'A3 row written';
  perform pg_temp.hdr(c_tok);

  -- B. Input validation (existing helpers) and known-reference check (D2.1)
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'ab') ->> 'erro' = 'TERMO_INVALIDO', 'B1 2-char term';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', repeat('x', 31)) ->> 'erro' = 'TERMO_INVALIDO', 'B1 31-char term';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'drop; table') ->> 'erro' = 'TERMO_INVALIDO', 'B1 punctuation';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', null) ->> 'erro' = 'TERMO_INVALIDO', 'B1 null term';
  assert public.rene_termos_busca_sugerir('', 'termo novo qa') ->> 'erro' = 'PRODUTO_INVALIDO', 'B2 empty produto';
  assert public.rene_termos_busca_sugerir('ZZQA-NAOEXISTE', 'termo novo qa') ->> 'erro' = 'PRODUTO_NAO_ENCONTRADO', 'B3 unknown produto';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido') = 6, 'B4 invalid attempts audited';

  -- C. Successful suggestion enters the existing moderation queue as René
  v_r := public.rene_termos_busca_sugerir(' zzqa-t2 ', '  Termo   Novo QA ');
  assert (v_r ->> 'ok')::boolean, 'C1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'id,limite_dia,produto,status,sugestoes_hoje,termo', 'C1 keys';
  assert v_r #>> '{dados,produto}' = 'ZZQA-T2' and v_r #>> '{dados,termo}' = 'termo novo qa' and v_r #>> '{dados,status}' = 'pendente'
     and (v_r #>> '{dados,sugestoes_hoje}')::int = 1 and (v_r #>> '{dados,limite_dia}')::int = 20, 'C1 values';
  v_id := (v_r #>> '{dados,id}')::uuid;
  assert exists (select 1 from public.estoque_termos_busca where id = v_id and status = 'pendente' and origem = 'sugestao'
                 and sugerido_por = v_rene and termo_sugerido = 'termo novo qa' and moderado_por is null), 'C2 row shape';
  assert exists (select 1 from public.get_termos_busca_pendentes(v_sess) x where x::text like '%' || v_id::text || '%'), 'C3 not in moderation queue';
  -- A pending term never affects search until approved.
  assert not exists (select 1 from public.estoque_buscar_produtos_dados('termo novo qa') b where b.produto = 'ZZQA-T2'), 'C4 pending term searchable';

  -- D. Duplicate prevention (existing helper)
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'termo novo qa') ->> 'erro' = 'TERMO_JA_PENDENTE', 'D1 pending duplicate';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'Termo Aprovado QA') ->> 'erro' = 'TERMO_JA_APROVADO', 'D2 approved duplicate';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'termo desativado qa') ->> 'erro' = 'TERMO_DESATIVADO_PELA_GESTAO', 'D3 deactivated';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'conflito') = 3, 'D4 conflicts audited';

  -- E. Daily limit: successful submissions only, Manaus day, configurable
  update public.api_config set limite_sugestoes_dia = 3 where id = 1;
  assert (public.rene_termos_busca_sugerir('ZZQA-T2', 'segundo termo qa') ->> 'ok')::boolean, 'E1 second';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'segundo termo qa') ->> 'erro' = 'TERMO_JA_PENDENTE', 'E1 rejected does not count';
  v_r := public.rene_termos_busca_sugerir('ZZQA-T2', 'terceiro termo qa');
  assert (v_r ->> 'ok')::boolean and (v_r #>> '{dados,sugestoes_hoje}')::int = 3, 'E2 third (rejected attempts not counted)';
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'quarto termo qa') ->> 'erro' = 'LIMITE_SUGESTOES_EXCEDIDO', 'E3 limit';
  assert not exists (select 1 from public.estoque_termos_busca where termo = 'quarto termo qa'), 'E3 row written over limit';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and resultado = 'limite_negocio_excedido'
                 and parametros = '{"produto": "ZZQA-T2", "termo": "quarto termo qa"}'::jsonb), 'E4 limit audited';
  -- Suggestions from earlier Manaus days do not count.
  update public.estoque_termos_busca set sugerido_em = now() - interval '2 days' where sugerido_por = v_rene and produto = 'ZZQA-T2';
  assert (public.rene_termos_busca_sugerir('ZZQA-T2', 'quarto termo qa') ->> 'ok')::boolean, 'E5 previous days counted';
  update public.api_config set limite_sugestoes_dia = 0 where id = 1;
  assert public.rene_termos_busca_sugerir('ZZQA-T2', 'quinto termo qa') ->> 'erro' = 'LIMITE_SUGESTOES_EXCEDIDO', 'E6 limit 0 disables';

  -- F. Own suggestions
  update public.api_config set limite_sugestoes_dia = 20 where id = 1;
  v_r := public.rene_termos_busca_minhas_sugestoes(null, 2);
  assert (v_r ->> 'ok')::boolean, 'F1 ' || v_r::text;
  assert pg_temp.chaves(v_r -> 'dados') = 'desde,itens,limite_dia,quantidade,sugestoes_hoje', 'F1 keys';
  assert jsonb_array_length(v_r #> '{dados,itens}') = 2 and (v_r #>> '{dados,quantidade}')::int = 2, 'F2 limit';
  assert pg_temp.chaves(v_r #> '{dados,itens,0}') = 'id,moderado_em,produto,status,sugerido_em,termo,termo_sugerido', 'F3 item keys';
  assert v_r #>> '{dados,itens,0,termo}' = 'quarto termo qa', 'F4 newest first';
  assert (v_r #>> '{dados,sugestoes_hoje}')::int = 1, 'F5 today count';
  assert v_r::text not like '%' || v_ger::text || '%' and v_r::text not like '%' || v_rene::text || '%'
     and v_r::text not like '%QA Ficticio%', 'F6 identities exposed';
  assert jsonb_array_length(public.rene_termos_busca_minhas_sugestoes((now() at time zone 'America/Manaus')::date - 10, 200) #> '{dados,itens}') = 4, 'F7 window';
  assert public.rene_termos_busca_minhas_sugestoes(null, 0) ->> 'erro' = 'PARAMETRO_INVALIDO', 'F8 limite 0';
  assert public.rene_termos_busca_minhas_sugestoes(null, 201) ->> 'erro' = 'PARAMETRO_INVALIDO', 'F8 limite 201';
  assert public.rene_termos_busca_minhas_sugestoes((now() at time zone 'America/Manaus')::date + 1, 10) ->> 'erro' = 'PARAMETRO_INVALIDO', 'F8 future';
  assert public.rene_termos_busca_minhas_sugestoes((now() at time zone 'America/Manaus')::date - 367, 10) ->> 'erro' = 'PARAMETRO_INVALIDO', 'F8 too old';

  -- G. René still cannot moderate; Observador/employee path unchanged.
  begin
    update public.estoque_termos_busca set status = 'aprovado', moderado_por = v_rene, moderado_em = now() where id = v_id;
    assert false, 'G1 René moderated';
  exception when sqlstate 'P0001' then
    assert sqlerrm = 'IDENTIDADE_MAQUINA_NAO_OPERACIONAL', 'G1 ' || sqlerrm;
  end;
  assert public.sugerir_termo_busca(v_sess, 'ZZQA-T2', 'termo do gerente qa') is not null, 'G2 employee suggestion path';

  -- H. Audit allowlist
  assert not exists (select 1 from public.api_auditoria where id_credencial = v_cred
                     and exists (select 1 from jsonb_object_keys(parametros) k where k not in ('produto', 'termo', 'desde', 'limite'))), 'H1 audit keys';
  select count(*) into v_n from public.api_auditoria where id_credencial = v_cred and endpoint = 'termos_busca_sugerir' and resultado = 'ok';
  assert v_n = 4, 'H2 ok audit count ' || v_n;

  -- I. Decision D2.1: known catalog references are accepted even when out of
  --    stock; unknown references are rejected. (Placed last so the counts in
  --    B–H are unaffected.) ZZQA-T2B is known to the Linx barcode catalog but
  --    has no estoque_atual row (sold out); ZZQA-T2C only has search-term
  --    history, which is NOT a catalog source.
  insert into public.estoque_barcodes (codigo_barra, produto, cor_codigo, tamanho_key, tamanho_venda, desc_produto, cor_descricao_linx)
  values ('0QA T2B 000001', 'ZZQA-T2B', '0QA', 1, 'U', 'BERMUDA FICTICIA QA ESGOTADA', 'VERDE QA LINX');
  insert into public.estoque_termos_busca (produto, termo, termo_sugerido, status, origem, sugerido_por, moderado_por, moderado_em)
  values ('ZZQA-T2C', 'termo historico qa', 'termo historico qa', 'aprovado', 'admin', v_ger, v_ger, now());
  assert not exists (select 1 from public.estoque_atual where produto in ('ZZQA-T2B', 'ZZQA-T2C'))
     and not exists (select 1 from public.estoque_barcodes where produto = 'ZZQA-T2C'), 'I0 fixture shape';

  v_r := public.rene_termos_busca_sugerir(' zzqa-t2b ', 'bermuda esgotada qa');
  assert (v_r ->> 'ok')::boolean and v_r #>> '{dados,produto}' = 'ZZQA-T2B' and v_r #>> '{dados,status}' = 'pendente', 'I1 out-of-stock known reference rejected: ' || v_r::text;
  assert exists (select 1 from public.estoque_termos_busca where produto = 'ZZQA-T2B' and termo = 'bermuda esgotada qa'
                 and status = 'pendente' and origem = 'sugestao' and sugerido_por = v_rene), 'I1 row shape';
  assert exists (select 1 from public.get_termos_busca_pendentes(v_sess) x where x.produto = 'ZZQA-T2B'), 'I1 not in moderation queue';
  assert public.rene_termos_busca_sugerir('ZZQA-T2B', 'Bermuda Esgotada QA') ->> 'erro' = 'TERMO_JA_PENDENTE', 'I2 duplicate on out-of-stock reference';

  select count(*) into v_n from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido';
  assert public.rene_termos_busca_sugerir('ZZQA-NAOEXISTE2', 'termo novo qa') ->> 'erro' = 'PRODUTO_NAO_ENCONTRADO', 'I3 unknown reference accepted';
  assert public.rene_termos_busca_sugerir('ZZQA-T2C', 'outro termo qa') ->> 'erro' = 'PRODUTO_NAO_ENCONTRADO', 'I4 term history treated as catalog';
  assert not exists (select 1 from public.estoque_termos_busca where produto in ('ZZQA-NAOEXISTE2') or (produto = 'ZZQA-T2C' and sugerido_por = v_rene)), 'I3 row written for unknown reference';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido') = v_n + 2, 'I5 unknown references audited';
  assert exists (select 1 from public.api_auditoria where id_credencial = v_cred and resultado = 'parametro_invalido'
                 and parametros = '{"produto": "ZZQA-NAOEXISTE2", "termo": "termo novo qa"}'::jsonb), 'I5 audit parameters';
  assert (select count(*) from public.api_auditoria where id_credencial = v_cred and endpoint = 'termos_busca_sugerir' and resultado = 'ok') = 5, 'I6 ok audit count';

  -- Employee behaviour unchanged: employees still have no catalog check.
  assert public.sugerir_termo_busca(v_sess, 'ZZQA-NAOEXISTE3', 'termo livre gerente qa') is not null, 'I7 employee path gained a catalog check';
end;
$$;

rollback;
