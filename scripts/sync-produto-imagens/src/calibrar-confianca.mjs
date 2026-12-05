// Confidence calibration experiment: original vs revised scoring instructions on a fixed sample.
//
//   node src/calibrar-confianca.mjs                      PLAN (free): sample, stored verdicts, cost bound
//   node src/calibrar-confianca.mjs --execute            PAID: control (original prompt) + revised prompt
//   node src/calibrar-confianca.mjs --execute --sem-controle    PAID: revised prompt only
//   node src/calibrar-confianca.mjs --report=<file>      re-print a saved run (free)
//
// NON-PERSISTING: reads candidates (SELECT only) and writes ONE local JSON file. It never calls any
// RPC, never writes to Supabase, never touches stored evaluations, approvals or publications, and
// does not change the approval policy (decisions shown are the CURRENT policy applied to the fresh
// results). Every paid call goes through the SHARED Production AI-spending ledger (it also counts
// toward the nightly daily/monthly limits) and is further capped by the experiment's own US$2 /
// 40-call ceiling, derived from that same ledger (see orcamentoDoExperimento).

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import dotenv from "dotenv";
import Anthropic from "@anthropic-ai/sdk";
import { fileURLToPath } from "node:url";

import { createWorkerClient } from "./supabase-client.mjs";
import { launchSession, closeSession } from "./lacoste.mjs";
import { scoreCandidate } from "./score.mjs";
import { BudgetError, createBudget, exitCodeFor, readBudgetConfig } from "./orcamento-ia.mjs";
import { acquireOrInheritRunLock } from "./runlock.mjs";
import { defaultLoteLockFile } from "./lote-selecao.mjs";
import { SYSTEM_PROMPT, SYSTEM_PROMPT_REVISADO, isFatalApiError } from "./scoring.mjs";
import { custoEstimado } from "./calibragem.mjs";
import {
  MAX_CHAMADAS,
  TETO_USD,
  avaliacaoArmazenada,
  avaliacaoDoResultado,
  categoriaDe,
  marcarRevisao,
  resumirExperimento,
  validarAmostra,
  gastoDoExperimento,
  orcamentoDoExperimento,
} from "./calibragem-confianca.mjs";

const AQUI = path.dirname(fileURLToPath(import.meta.url));
dotenv.config({ path: path.join(AQUI, "..", ".env") });

const COLUMNS =
  "produto,cor_codigo,status,lacoste_product_name,lacoste_color_label,gallery_json,scoring_notes,limitacoes";
const KNOWN = ["execute", "sem-controle", "amostra", "report", "out"];

export function parseArgs(argv) {
  const flags = {};
  for (const raw of argv) {
    if (!raw.startsWith("--")) throw new Error(`argumento inesperado: ${raw}`);
    const eq = raw.indexOf("=");
    const name = eq === -1 ? raw.slice(2) : raw.slice(2, eq);
    if (!KNOWN.includes(name)) throw new Error(`opção desconhecida: --${name}`);
    flags[name] = eq === -1 ? true : raw.slice(eq + 1);
  }
  for (const k of ["execute", "sem-controle"])
    if (flags[k] !== undefined && flags[k] !== true) throw new Error(`--${k} não aceita valor`);
  return {
    execute: flags.execute === true,
    comControle: flags["sem-controle"] !== true,
    amostra: typeof flags.amostra === "string" ? flags.amostra : null,
    report: typeof flags.report === "string" ? flags.report : null,
    out: typeof flags.out === "string" ? flags.out : null,
  };
}

async function carregarLinhas(supabase, amostra) {
  const produtos = [...new Set(amostra.map((a) => a.key.split(":")[0]))];
  const { data, error } = await supabase
    .from("produto_imagem_candidatos")
    .select(COLUMNS)
    .in("produto", produtos);
  if (error) throw new Error(`select candidatos: ${error.message}`);
  const porChave = new Map(data.map((r) => [`${r.produto}:${r.cor_codigo}`, r]));
  const faltando = amostra.filter((a) => !porChave.has(a.key)).map((a) => a.key);
  if (faltando.length) throw new Error(`candidatos não encontrados: ${faltando.join(", ")}`);
  return amostra.map((a) => ({ ...a, row: porChave.get(a.key) }));
}

function imprimirItem(i) {
  const f = (a) =>
    a
      ? `${a.confidence}/sec=${a.secondaryIndex ?? "null"}/${a.rule ?? "-"}/${a.decision}${a.reasons.length ? `[${a.reasons.join(",")}]` : ""}`
      : "-";
  console.log(
    `${i.key} ${i.category}${i.controleNegativo ? " (controle negativo)" : ""}\n` +
      `  armazenada: ${f(i.armazenada)}\n  controle:   ${f(i.controle)}\n  revisada:   ${f(i.revisada)}` +
      `${i.flags?.length ? `\n  MARCAS: ${i.flags.join(", ")}` : ""}`,
  );
}

export function imprimirResumo(itens) {
  const r = resumirExperimento(itens);
  console.log(`\nCandidatos pontuados com o prompt revisado: ${r.n}`);
  console.log(
    `Confiança alta: armazenada ${r.alta.armazenada}/${r.n}; controle (prompt original, novo) ${r.alta.controle}/${r.alta.controleN}; revisada ${r.alta.revisada}/${r.n}`,
  );
  console.log(
    `Aprovaria pela política ATUAL (sem alteração): controle ${r.aprovariaPelaPoliticaAtual.controle}; revisada ${r.aprovariaPelaPoliticaAtual.revisada}`,
  );
  console.log(
    `Sem secundária: armazenada ${r.semSecundariaNaArmazenada}; revisada ${r.semSecundariaNaRevisada}`,
  );
  console.log(`Motivos de revisão (revisada): ${JSON.stringify(r.motivosDaRevisada)}`);
  console.log(
    `Marcas: principal mudou ${r.marcas.primary_changed}; alta com problema de principal ${r.marcas.high_with_primary_issue}`,
  );
  console.log(
    `Controles negativos: ${r.controlesNegativos.n}, vazaram como alta: ${r.controlesNegativos.vazaram}`,
  );
  console.log(
    `Recuperados (não-alta -> alta, sem controles negativos): ${r.recuperados}/${r.positivos}`,
  );
  console.log(
    `Tokens: ${r.tokens.input} in / ${r.tokens.output} out; custo estimado US$${custoEstimado(r.tokens).toFixed(3)}`,
  );
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.report) {
    const salvo = JSON.parse(fs.readFileSync(args.report, "utf8"));
    for (const i of salvo.itens) imprimirItem(i);
    imprimirResumo(salvo.itens);
    return;
  }
  const arquivo = args.amostra ?? path.join(AQUI, "..", "calibracao-confianca-amostra.json");
  const amostra = validarAmostra(JSON.parse(fs.readFileSync(arquivo, "utf8")));
  const linhas = await carregarLinhas(createWorkerClient(), amostra);
  const itens = linhas.map((l) => ({
    key: l.key,
    category: categoriaDe(l.row),
    controleNegativo: l.controleNegativo === true,
    armazenada: avaliacaoArmazenada(l.row),
  }));
  const chamadas = linhas.length * (args.comControle ? 2 : 1);
  console.log(
    `Amostra (${linhas.length}), chamadas pagas previstas: ${chamadas} (máx. ${MAX_CHAMADAS})`,
  );
  for (const i of itens) imprimirItem(i);
  if (!args.execute) {
    console.log(
      "\nSomente plano: nenhuma chamada à API foi feita. Use --execute para a execução paga.",
    );
    return;
  }

  if (!process.env.ANTHROPIC_API_KEY) throw new Error("ANTHROPIC_API_KEY não definida");
  // Same lock as the batch/pipeline: never overlaps a scheduled window or another batch.
  const lock = acquireOrInheritRunLock(defaultLoteLockFile());
  if (!lock.acquired)
    throw new Error(
      `outra execução em andamento (pid ${lock.holder?.pid ?? "?"}); lock: ${lock.file}`,
    );
  try {
    await executarPago({ args, linhas, itens });
  } finally {
    lock.release();
  }
}

async function executarPago({ args, linhas, itens }) {
  const compartilhado = createBudget(); // the Production ledger (AI_BUDGET_DIR / default)
  const ledgerFile = path.join(readBudgetConfig().dir, "ledger.jsonl");
  const budget = orcamentoDoExperimento(compartilhado, { ledgerFile });
  // status() first: it fails with a clear message when the ledger is not initialized.
  console.log(`Ledger compartilhado: ${JSON.stringify(await compartilhado.status())}`);
  const previo = gastoDoExperimento(fs.readFileSync(ledgerFile, "utf8"));
  console.log(
    `Experimento já gastou US$${(previo.micro / 1e6).toFixed(3)} em ${previo.chamadas} chamada(s) (teto US$${TETO_USD} / ${MAX_CHAMADAS})`,
  );
  const dir =
    args.out ||
    process.env.CALIBRACAO_DIR ||
    path.join(process.env.LOCALAPPDATA || os.tmpdir(), "PortalBenvisi", "calibration");
  fs.mkdirSync(dir, { recursive: true });
  const saida = path.join(dir, `confianca-${new Date().toISOString().replace(/[:.]/g, "-")}.json`);

  const anthropic = new Anthropic({ maxRetries: 0 });
  const session = await launchSession();
  let gastoTokens = { input: 0, output: 0 };
  let feitas = 0;
  let parar = false;
  try {
    for (const [n, l] of linhas.entries()) {
      if (parar) break;
      const item = itens[n];
      const braco = async (prompt) => {
        if (feitas >= MAX_CHAMADAS) throw new Error("teto de chamadas pagas atingido");
        if (custoEstimado(gastoTokens) >= TETO_USD) throw new Error(`teto de US$${TETO_USD}`);
        const out = await scoreCandidate(anthropic, session, l.row, budget, {
          systemPrompt: prompt,
        });
        feitas += 1;
        gastoTokens = {
          input: gastoTokens.input + (out.usage?.input_tokens ?? 0),
          output: gastoTokens.output + (out.usage?.output_tokens ?? 0),
        };
        return out;
      };
      try {
        if (args.comControle) {
          const c = await braco(SYSTEM_PROMPT);
          item.controle = avaliacaoDoResultado(c.result, l.row.lacoste_product_name);
          item.usoControle = c.usage
            ? { input_tokens: c.usage.input_tokens, output_tokens: c.usage.output_tokens }
            : null;
        }
        const r = await braco(SYSTEM_PROMPT_REVISADO);
        item.revisada = avaliacaoDoResultado(r.result, l.row.lacoste_product_name);
        item.usoRevisada = r.usage
          ? { input_tokens: r.usage.input_tokens, output_tokens: r.usage.output_tokens }
          : null;
        item.flags = marcarRevisao({
          armazenada: item.armazenada,
          revisada: item.revisada,
          controleNegativo: item.controleNegativo,
        });
        imprimirItem(item);
      } catch (err) {
        console.log(`${l.key}: ERRO ${String(err.message).slice(0, 200)}`);
        if (err instanceof BudgetError) {
          console.log(`parando: orçamento de IA (${err.causa})`);
          process.exitCode = exitCodeFor(err);
          parar = true;
        } else if (isFatalApiError(err) || /teto de/.test(String(err.message))) parar = true;
      }
      fs.writeFileSync(saida, JSON.stringify({ chamadas: feitas, itens }, null, 2));
    }
  } finally {
    await closeSession(session);
  }
  console.log(`Salvo em ${saida} (chamadas pagas: ${feitas})`);
  imprimirResumo(itens);
}

if (process.argv[1]?.endsWith("calibrar-confianca.mjs"))
  main().catch((e) => {
    console.error(`ERRO: ${e.message}`);
    process.exit(1);
  });
