// Scoring retry limit: inspection and controlled recovery (migration 20261201_001).
//
//   npm run tentativas                                   list candidates at the limit (read-only)
//   npm run tentativas -- --redefinir=PROD:COR[,...]     show what would be reset (dry-run)
//   npm run tentativas -- --redefinir=PROD:COR --persist reset: allows 3 new attempts
//
// Reset only after the cause was fixed (e.g. a prompt/validation change);
// otherwise the candidate will just fail (and be billed) again. Candidates at
// the limit stay pending and can always be reviewed by a human instead.

import path from "node:path";
import dotenv from "dotenv";
import { fileURLToPath } from "node:url";

import { createWorkerClient, redefinirTentativasPontuacao } from "./supabase-client.mjs";
import { MAX_SCORE_ATTEMPTS } from "./lote-selecao.mjs";

dotenv.config({ path: path.join(path.dirname(fileURLToPath(import.meta.url)), "..", ".env") });

/** Pure: "P1:01,P2:02" -> [{ produto, cor }], rejecting malformed keys. */
export function parseChaves(arg) {
  return String(arg ?? "")
    .split(",")
    .map((s) => s.trim())
    .filter(Boolean)
    .map((k) => {
      const m = /^([A-Za-z0-9-]+):([A-Za-z0-9-]+)$/.exec(k);
      if (!m) throw new Error(`chave inválida: ${k} (use PRODUTO:COR)`);
      return { produto: m[1], cor: m[2] };
    });
}

async function main() {
  const args = process.argv.slice(2);
  const persist = args.includes("--persist");
  const redefinir = args.find((a) => a.startsWith("--redefinir="))?.split("=")[1];
  const supabase = createWorkerClient();

  if (!redefinir) {
    const { data, error } = await supabase
      .from("produto_imagem_candidatos")
      .select(
        "produto,cor_codigo,pontuacao_tentativas,pontuacao_ultima_tentativa_em,pontuacao_ultimo_erro",
      )
      .eq("status", "pendente")
      .is("scoring_notes", null)
      .gte("pontuacao_tentativas", MAX_SCORE_ATTEMPTS)
      .order("pontuacao_ultima_tentativa_em");
    if (error) throw new Error(`select: ${error.message}`);
    console.log(`${data.length} candidato(s) no limite de ${MAX_SCORE_ATTEMPTS} tentativas:`);
    for (const r of data)
      console.log(
        `  ${r.produto}:${r.cor_codigo}  ${r.pontuacao_ultima_tentativa_em}  ${r.pontuacao_ultimo_erro ?? ""}`,
      );
    return;
  }

  for (const { produto, cor } of parseChaves(redefinir)) {
    const { data, error } = await supabase
      .from("produto_imagem_candidatos")
      .select("id,pontuacao_tentativas")
      .eq("produto", produto)
      .eq("cor_codigo", cor)
      .eq("status", "pendente")
      .is("scoring_notes", null)
      .maybeSingle();
    if (error) throw new Error(`select: ${error.message}`);
    if (!data) {
      console.log(`${produto}:${cor}: nenhum candidato pendente sem pontuação`);
      continue;
    }
    if (!persist) {
      console.log(
        `${produto}:${cor}: ${data.pontuacao_tentativas} tentativa(s); dry-run, nada alterado`,
      );
      continue;
    }
    await redefinirTentativasPontuacao(supabase, data.id);
    console.log(`${produto}:${cor}: tentativas redefinidas (era ${data.pontuacao_tentativas})`);
  }
}

if (process.argv[1]?.endsWith("tentativas-pontuacao.mjs"))
  main().catch((e) => {
    console.error(`ERRO: ${e.message}`);
    process.exit(1);
  });
