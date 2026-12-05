// Bounded historical recovery of candidates stopped ONLY by "confidence-not-high".
//
//   node src/recuperar-confianca.mjs [--limite=N]             PREVIEW: lists the selection, no writes
//   node src/recuperar-confianca.mjs --persist [--limite=N]   reopens the scoring of up to N candidates
//
// "Reopen" = RPC reabrir_pontuacao_candidato_imagem: it archives the previous evaluation and returns the
// candidate to the unscored pending state. This command makes NO Anthropic call and approves nothing:
// the normal pipeline then scores the reopened candidates under the shared AI budget (current prompt)
// and the unchanged automatic-approval RPC decides each one. Human-review candidates, anything with a
// reason other than confidence-not-high, a low confidence, and candidates whose stored limitations
// point at an identity or primary-image concern are never reopened. Each candidate is reopened at most
// once (enforced by the RPC).

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import dotenv from "dotenv";
import { fileURLToPath } from "node:url";

import { createWorkerClient } from "./supabase-client.mjs";
import {
  CUSTO_ESTIMADO_POR_CANDIDATO_USD,
  MAX_PAGINAS,
  MOTIVO_REABERTURA,
  PAGINA,
  selecionar,
  validarLimite,
} from "./recuperacao-confianca.mjs";

dotenv.config({ path: path.join(path.dirname(fileURLToPath(import.meta.url)), "..", ".env") });

const COLUMNS =
  "id,produto,cor_codigo,status,exige_aprovacao_humana,verification_ok,lacoste_pid,lacoste_color_id," +
  "lacoste_product_name,scoring_notes,limitacoes";

export function parseArgs(argv) {
  const flags = {};
  for (const raw of argv) {
    if (!raw.startsWith("--")) throw new Error(`argumento inesperado: ${raw}`);
    const eq = raw.indexOf("=");
    const name = eq === -1 ? raw.slice(2) : raw.slice(2, eq);
    if (!["persist", "limite"].includes(name)) throw new Error(`opção desconhecida: --${name}`);
    flags[name] = eq === -1 ? true : raw.slice(eq + 1);
  }
  if (flags.persist !== undefined && flags.persist !== true)
    throw new Error("--persist não aceita valor");
  return { persist: flags.persist === true, limite: validarLimite(flags.limite) };
}

async function main() {
  const { persist, limite } = parseArgs(process.argv.slice(2));
  const supabase = createWorkerClient();
  const { escolhidos, excluidos } = await selecionar({
    limite: PAGINA * MAX_PAGINAS,
    lerPagina: async (offset, tamanho) => {
      const { data, error } = await supabase
        .from("produto_imagem_candidatos")
        .select(COLUMNS)
        .eq("status", "pendente")
        .eq("exige_aprovacao_humana", false)
        .eq("scoring_notes->policy->>decision", "human_review")
        .eq("scoring_notes->>confidence", "medium")
        .order("criado_em", { ascending: true })
        .order("id", { ascending: true })
        .range(offset, offset + tamanho - 1);
      if (error) throw new Error(`select candidatos: ${error.message}`);
      return data ?? [];
    },
  });
  const custo = Math.min(limite, escolhidos.length) * CUSTO_ESTIMADO_POR_CANDIDATO_USD;
  console.log(
    `Elegíveis: ${escolhidos.length}; excluídos: ${JSON.stringify(excluidos)}; este lote: até ${limite}`,
  );
  console.log(
    `Custo estimado do novo score deste lote: ~US$ ${custo.toFixed(2)} (pago depois, pelo pipeline, dentro do orçamento compartilhado)`,
  );
  if (!persist) {
    for (const c of escolhidos.slice(0, limite)) console.log(`  ${c.key}  ${c.category}`);
    console.log("Prévia: nada foi alterado. Use --persist para reabrir a pontuação.");
    return;
  }

  const reabertos = [];
  const recusados = {};
  for (const c of escolhidos) {
    if (reabertos.length >= limite) break;
    const { error } = await supabase.rpc("reabrir_pontuacao_candidato_imagem", {
      p_candidato_id: c.id,
      p_motivo: MOTIVO_REABERTURA,
    });
    if (!error) {
      reabertos.push(c.key);
      continue;
    }
    // Business refusals are P0001 codes (JA_REABERTO, NAO_ELEGIVEL_REAVALIACAO...); anything else is systemic.
    if (/^[A-Z_]+$/.test(error.message ?? "")) {
      recusados[error.message] = (recusados[error.message] ?? 0) + 1;
      continue;
    }
    throw new Error(`reabrir_pontuacao_candidato_imagem: ${error.message}`);
  }
  const dir =
    process.env.CALIBRACAO_DIR ||
    path.join(process.env.LOCALAPPDATA || os.tmpdir(), "PortalBenvisi", "calibration");
  fs.mkdirSync(dir, { recursive: true });
  const stamp = new Date().toISOString().replace(/[:.]/g, "-");
  const file = path.join(dir, `recuperacao-confianca-${stamp}.json`);
  fs.writeFileSync(
    file,
    JSON.stringify({ motivo: MOTIVO_REABERTURA, reabertos, recusados }, null, 2),
  );
  console.log(`Reabertos: ${reabertos.length}; recusados pelo RPC: ${JSON.stringify(recusados)}`);
  console.log(
    `Registro local: ${file}. O pipeline noturno vai pontuar e aprovar dentro do orçamento.`,
  );
}

if (process.argv[1]?.endsWith("recuperar-confianca.mjs"))
  main().catch((e) => {
    console.error(`ERRO: ${e.message}`);
    process.exit(1);
  });
