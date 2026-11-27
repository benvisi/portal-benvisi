-- René API — QA operational runbook (Portal Benvisi API, Slice 0).
--
-- Run individual statements as postgres in the QA SQL editor ONLY. Never paste
-- a plaintext credential here: provisioning takes the hash printed by
-- scripts/rene-api/gerar_credencial.py. See docs/api/rene-api.md.

-- 1. One-time QA environment setup. Credentials authenticate only when their
--    ambiente matches api_config.ambiente; production stays 'nao_configurado'
--    until the production prerequisites are met.
update public.api_config set ambiente = 'qa' where id = 1 and ambiente = 'nao_configurado';

-- 2. Provision: paste the statement printed by gerar_credencial.py, e.g.
--    select public.api_provisionar_credencial('rene_qa_xxxxxxxx', '<sha256>', array['status'], 'René QA', 30);

-- 3. Inspect credentials (no secrets are stored).
select identificador, ambiente, rotulo, criado_em, expira_em, revogado_em, revogado_motivo,
       ultimo_uso_em, limite_por_minuto, limite_por_dia,
       (select array_agg(escopo order by escopo) from public.api_credencial_escopos s where s.id_credencial = c.id) as escopos
from public.api_credenciais c
order by criado_em desc;

-- 4. Rotate: provision the new credential (step 2), switch René to it, then revoke the old one.
-- 5. Revoke (immediate; idempotent).
--    select public.api_revogar_credencial('rene_qa_xxxxxxxx', 'motivo');

-- 6. Adjust rate limits (defaults 60/min, 3000/Manaus day).
--    select public.api_definir_limites('rene_qa_xxxxxxxx', 60, 3000);

-- 7. Kill switch: deactivate / reactivate the identity (all credentials stop / resume).
--    update public.funcionarios set is_active = false where cargo = 'Assistente' and apelido = 'René';
--    update public.funcionarios set is_active = true  where cargo = 'Assistente' and apelido = 'René';

-- 8. Audit review.
select a.ocorrido_em, c.identificador, a.endpoint, a.resultado, a.linhas, a.parametros
from public.api_auditoria a
join public.api_credenciais c on c.id = a.id_credencial
order by a.ocorrido_em desc
limit 100;

select f.janela_inicio, f.motivo, c.identificador, f.endpoint, f.contagem
from public.api_falhas_autenticacao f
left join public.api_credenciais c on c.id = f.id_credencial
order by f.janela_inicio desc
limit 100;
