// Mutation check for the product-image approval migrations: each mutant
// weakens one safeguard and must make at least one behaviour test fail.
//
//   cd supabase/tests/harness; npm run mutantes
//
// A mutant is applied to EVERY listed migration that contains the snippet
// (20261201_002 redefines functions of 20261201_001, 20261201_004 those of 002, 20261203_001 those of 001/002), each in its original
// position in the migration order.

import fs from "node:fs";
import path from "node:path";
import { REPO, criarBanco, semMetaComandos } from "./db.mjs";

const MIGRACOES = [
  "20261201_001_add_produto_imagem_aprovacao_automatica.sql",
  "20261201_002_add_produto_imagem_correcao_admin.sql",
  "20261201_004_add_cancelamento_reaquisicao_imagem.sql",
  "20261203_001_harden_scoring_lease_and_reacquisition_lock.sql",
];
const TESTES = [
  "produto_imagem_aprovacao_automatica.sql",
  "produto_imagem_correcao_admin.sql",
  "produto_imagem_cancelamento_reaquisicao.sql",
  "registrar_pontuacao_candidato.sql",
];
const MARKER = "ALL_TESTS_PASSED_ROLLBACK";

const ler = (...p) => fs.readFileSync(path.join(REPO, ...p), "utf8");
const migracoes = Object.fromEntries(MIGRACOES.map((f) => [f, ler("supabase", "migrations", f)]));
const testes = TESTES.map((f) => [f, semMetaComandos(ler("supabase", "tests", f))]);

const MUTANTES = {
  // 20261201_001 (automatic approval, scoring leases, kill switch)
  "cap off by one": [
    "if v_usadas >= v_cfg.limite_diario then",
    "if v_usadas > v_cfg.limite_diario then",
  ],
  "no crop check": ["and (e ->> 'is_crop_or_detail') = 'false') then", ") then"],
  "no version check": [
    "or not ((v_pol ->> 'version') = any (v_cfg.versoes_politica_aceitas)) then",
    "and false then",
  ],
  "browser role granted": [
    "grant execute on function public.get_aprovacao_automatica_status() to service_role;",
    "grant execute on function public.get_aprovacao_automatica_status() to service_role, anon;",
  ],
  "no scoring lease": [
    "message = 'PONTUACAO_EM_ANDAMENTO';\n  end if;\n  if v_c.pontuacao_tentativas >= 3",
    "message = 'X';\n  end if;\n  if v_c.pontuacao_tentativas >= 3",
  ],
  "close without attempt id": ["     and pontuacao_tentativa_id = p_tentativa_id;", ";"],
  "kill switch does not hold queue": [
    "     and (not c.aprovacao_automatica or public.produto_imagem_aprovacao_automatica_ativa())\n",
    "",
  ],
  "activation ignores kill switch": [
    "     and not public.produto_imagem_aprovacao_automatica_ativa() then",
    "     and false then",
  ],
  // 20261201_002 (administrator audit and correction)
  "automatic approver ignores the human flag": [
    "  if v_c.exige_aprovacao_humana then",
    "  if false then",
  ],
  "later candidates not flagged": ["  new.exige_aprovacao_humana := true;\n", ""],
  "corrections open to image managers": [
    "  if not coalesce(v_pode, false) then\n    raise exception using errcode = 'P0001', message = 'SEM_PERMISSAO_CORRECAO_IMAGENS';",
    "  if false then\n    raise exception using errcode = 'P0001', message = 'SEM_PERMISSAO_CORRECAO_IMAGENS';",
  ],
  "audit list open to any employee": [
    "  perform public.produto_imagens_exigir_gestor(p_session_token);\n\n  if p_origem is not null",
    "  if p_origem is not null",
  ],
  "exception allows a person": [
    "  if public.produto_imagem_tem_pessoa(v_c.scoring_notes, p_indice_principal)",
    "  if false",
  ],
  "exception without product-only confirmation": [
    "  if p_confirmo_somente_produto is not true then",
    "  if false then",
  ],
  "exception ignores the variant": [
    "     or v_c.lacoste_color_id is distinct from v_c.cor_codigo then\n    raise exception using errcode = 'P0001', message = 'IDENTIDADE_NAO_VERIFICADA';\n  end if;\n  if v_c.produto !~ '^[A-Za-z0-9-]+$' or v_c.cor_codigo !~ '^[A-Za-z0-9-]+$' then\n    raise exception using errcode = 'P0001', message = 'IDENTIDADE_INVALIDA';\n  end if;\n\n  -- Hard: gallery",
    "     then\n    raise exception using errcode = 'P0001', message = 'IDENTIDADE_NAO_VERIFICADA';\n  end if;\n  if v_c.produto !~ '^[A-Za-z0-9-]+$' or v_c.cor_codigo !~ '^[A-Za-z0-9-]+$' then\n    raise exception using errcode = 'P0001', message = 'IDENTIDADE_INVALIDA';\n  end if;\n\n  -- Hard: gallery",
  ],
  "correction from a superseded candidate": [
    "  if not public.produto_imagem_candidato_mais_recente(v_c.id)\n     or exists",
    "  if false\n     or exists",
  ],
  "reacquisition ignores the scoring lease": [
    "  if v_c.status = 'pendente' then\n    if v_c.pontuacao_tentativa_id is not null",
    "  if v_c.status = 'pendente' then\n    if false and v_c.pontuacao_tentativa_id is not null",
  ],
  "reacquisition not offered to the worker": [
    "                 and not exists (select 1 from public.produto_imagem_candidatos c\n                                  where c.evento_origem_id = e.id)\n                 and not exists",
    "                 and false\n                 and not exists",
  ],
  // 20261201_004 (cancelling a reacquisition request, rejected candidates)
  "cancellation open to image managers": [
    "  v_admin := public.produto_imagens_exigir_corretor(p_session_token);\n  v_motivo := public.produto_imagem_motivo(p_motivo);\n\n  select * into v_e",
    "  v_admin := public.produto_imagens_exigir_gestor(p_session_token);\n  v_motivo := public.produto_imagem_motivo(p_motivo);\n\n  select * into v_e",
  ],
  "cancelled request still outstanding": [
    "     and not exists (select 1 from public.produto_imagem_eventos_admin x where x.cancela_evento_id = e.id)\n   order by e.criado_em desc",
    "     and true\n   order by e.criado_em desc",
  ],
  "cancelled request still offered to the worker": [
    "                 and not exists (select 1 from public.produto_imagem_eventos_admin x\n                                  where x.cancela_evento_id = e.id)) r",
    "                 and true) r",
  ],
  "fulfilled request can be cancelled": [
    "  if exists (select 1 from public.produto_imagem_candidatos c where c.evento_origem_id = v_e.id)\n     or exists",
    "  if false\n     or exists",
  ],
  "request can be cancelled twice": [
    "     or exists (select 1 from public.produto_imagem_eventos_admin x where x.cancela_evento_id = v_e.id) then",
    "     then",
  ],
  "rejected list includes superseded candidates": [
    "     and public.produto_imagem_candidato_mais_recente(c.id)\n     and public.produto_imagem_reaquisicao_pendente",
    "     and public.produto_imagem_reaquisicao_pendente",
  ],
  "event log editable": [
    "  before update or delete on public.produto_imagem_eventos_admin\n  for each row",
    "  before truncate on public.produto_imagem_eventos_admin\n  for each statement",
  ],
  "revocation not logged": ["  values (v_gestor, 'revogacao',", "  select v_gestor, 'revogacao',"],
  // 20261203_001 (scoring result needs the open, unexpired attempt)
  "result accepted for any attempt": [
    "     or v_tentativa is distinct from p_tentativa_id",
    "     or false",
  ],
  "expired attempt accepted": [
    "     or v_expira <= pg_catalog.clock_timestamp() then",
    "     or false then",
  ],
  "completed candidate scored again": ["  if v_notes is not null then", "  if false then"],
};
// "revocation not logged" turns the insert into a no-op insert ... select
// with a WHERE false appended below.
const AJUSTES = {
  "revocation not logged": (sql) =>
    sql.replace(
      "pg_catalog.jsonb_build_object('status_anterior', v_p.status));",
      "pg_catalog.jsonb_build_object('status_anterior', v_p.status) where false;",
    ),
};

let sobreviventes = 0;
for (const [nome, [de, para]] of Object.entries(MUTANTES)) {
  const substituir = {};
  for (const [f, sql] of Object.entries(migracoes)) {
    if (!sql.includes(de)) continue;
    let mutado = sql.split(de).join(para);
    if (AJUSTES[nome]) mutado = AJUSTES[nome](mutado);
    substituir[f] = mutado;
  }
  if (Object.keys(substituir).length === 0) {
    console.log(`ERRO     ${nome}: trecho não encontrado nas migrações`);
    sobreviventes += 1;
    continue;
  }

  let falha = null;
  for (const [arquivo, teste] of testes) {
    const db = await criarBanco({ substituir });
    try {
      await db.exec(teste);
    } catch (e) {
      const msg = String(e.message).split("\n")[0];
      if (msg !== MARKER) falha = `${arquivo}: ${msg}`;
    }
    await db.close();
    if (falha) break;
  }
  if (!falha) sobreviventes += 1;
  console.log(`${falha ? "killed  " : "SURVIVED"} ${nome}${falha ? ` (${falha})` : ""}`);
}
process.exitCode = sobreviventes ? 1 : 0;
