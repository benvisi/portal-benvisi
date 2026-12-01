// Mutation check for the automatic-approval / scoring-retry migration: each
// mutant weakens one safeguard and must make the behaviour test fail.
//
//   cd supabase/tests/harness; npm run mutantes

import fs from "node:fs";
import path from "node:path";
import { REPO, criarBanco, semMetaComandos } from "./db.mjs";

const MIG = "20261201_001_add_produto_imagem_aprovacao_automatica.sql";
const mig = fs.readFileSync(path.join(REPO, "supabase", "migrations", MIG), "utf8");
const teste = semMetaComandos(
  fs.readFileSync(
    path.join(REPO, "supabase", "tests", "produto_imagem_aprovacao_automatica.sql"),
    "utf8",
  ),
);

const MUTANTES = {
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
};

let sobreviventes = 0;
for (const [nome, [de, para]] of Object.entries(MUTANTES)) {
  if (!mig.includes(de)) {
    console.log(`ERRO ${nome}: trecho não encontrado na migração`);
    sobreviventes += 1;
    continue;
  }
  const db = await criarBanco({ exceto: [MIG] });
  await db.exec(semMetaComandos(mig.replace(de, () => para)));
  let msg = "ALL_TESTS_PASSED_ROLLBACK";
  try {
    await db.exec(teste);
  } catch (e) {
    msg = String(e.message).split("\n")[0];
  }
  await db.close();
  const morto = msg !== "ALL_TESTS_PASSED_ROLLBACK";
  if (!morto) sobreviventes += 1;
  console.log(`${morto ? "killed  " : "SURVIVED"} ${nome}${morto ? ` (${msg})` : ""}`);
}
process.exitCode = sobreviventes ? 1 : 0;
