// Targeted rescore calibration with the category-aware prompt.
//
//   node src/calibrar-amostra.mjs [--n=20]              plan only: prints the sample, no cost
//   node src/calibrar-amostra.mjs --execute [--n=20]    PAID: rescores the sample (max 20)
//   node src/calibrar-amostra.mjs --report=<file>       re-summarise a saved run, no cost
//
// Reads reviewed candidates (SELECT only) and writes results to a local JSON
// file (default %LOCALAPPDATA%\PortalBenvisi\calibration). It never writes to
// Supabase, never touches approvals or publications, and never overwrites the
// historical scores.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import dotenv from "dotenv";
import Anthropic from "@anthropic-ai/sdk";
import { fileURLToPath } from "node:url";

import { createWorkerClient } from "./supabase-client.mjs";
import { launchSession, closeSession } from "./lacoste.mjs";
import { scoreCandidate } from "./score.mjs";
import { isFatalApiError } from "./scoring.mjs";
import {
  MAX_SAMPLE,
  compararNovo,
  custoEstimado,
  chavesParaRepetir,
  escolherAmostra,
  escolherAmostra2,
  resumirAmostra,
} from "./calibragem.mjs";

dotenv.config({ path: path.join(path.dirname(fileURLToPath(import.meta.url)), "..", ".env") });

const COLUMNS =
  "produto,cor_codigo,status,lacoste_product_name,lacoste_color_label,gallery_json,scoring_notes," +
  "primary_candidate_url,secondary_candidate_url,final_primary_url,final_secondary_url";

const args = Object.fromEntries(
  process.argv
    .slice(2)
    .filter((a) => a.startsWith("--"))
    .map((a) => {
      const [k, v] = a.slice(2).split("=");
      return [k, v ?? true];
    }),
);

async function carregar(supabase) {
  const rows = [];
  for (let from = 0; ; from += 500) {
    const { data, error } = await supabase
      .from("produto_imagem_candidatos")
      .select(COLUMNS)
      .in("status", ["aprovado", "rejeitado"])
      .not("scoring_notes", "is", null)
      .order("criado_em")
      .range(from, from + 499);
    if (error) throw new Error(`select candidatos: ${error.message}`);
    rows.push(...data);
    if (data.length < 500) return rows;
  }
}

function imprimirCohortes(items, baseline) {
  for (const cohort of ["repeat", "new"]) {
    const sub = items.filter((i) => i.cohort === cohort);
    if (sub.length === 0) continue;
    const r = resumirAmostra(sub);
    console.log(
      `[${cohort}] n=${r.n} primary ok ${r.primaryAgree}/${r.n}; secondary ${JSON.stringify(r.secondary)}; ` +
        `auto ${r.auto}, wrong auto ${r.wrongAuto.length} ${JSON.stringify(r.wrongAuto)}; review rate ${r.n - r.auto}/${r.n}`,
    );
  }
  if (!baseline) return;
  const old = new Map(baseline.items.map((i) => [i.key, i]));
  console.log("Repeated candidates (first -> now): primary, secondary, policy");
  for (const it of items.filter((i) => i.cohort === "repeat")) {
    const o = old.get(it.key);
    const f = (c) =>
      `${c.primaryAgree ? "P-ok" : "P-diff"} ${c.secondary} ${c.policy.decision}${c.wrongAuto ? " WRONG-AUTO" : ""}`;
    console.log(`  ${it.key} (${it.category}): ${f(o.comparison)}  ->  ${f(it.comparison)}`);
  }
}

function imprimir(items, planned, baseline = null) {
  const r = resumirAmostra(items);
  imprimirCohortes(items, baseline);
  const pct = (a, b) => (b ? `${a}/${b}` : "n/a");
  console.log(`Sample scored: ${r.n}/${planned}`);
  console.log(`Primary agrees with human: ${pct(r.primaryAgree, r.n)}`);
  console.log(
    `Secondary vs human: ${JSON.stringify(r.secondary)}; redundant proposals: ${r.redundant}`,
  );
  console.log(
    `Policy would auto-approve: ${r.auto}; incorrectly: ${r.wrongAuto.length} ${JSON.stringify(r.wrongAuto)}`,
  );
  console.log("By category (n / primary ok / secondary ok / auto):");
  for (const [c, v] of Object.entries(r.byCategory))
    console.log(`  ${c}: ${v.n} / ${v.primary} / ${v.secondaryOk} / ${v.auto}`);
  console.log("By feature flagged by the model (n / secondary ok):");
  for (const [f, v] of Object.entries(r.byFeature))
    console.log(`  ${f}: ${v.n} / ${v.secondaryOk}`);
  console.log(
    `Tokens: ${r.tokens.input} in / ${r.tokens.output} out; estimated cost $${custoEstimado(r.tokens).toFixed(3)}`,
  );
}

async function main() {
  if (args.report) {
    const saved = JSON.parse(fs.readFileSync(args.report, "utf8"));
    imprimir(
      saved.items,
      saved.planned,
      args.baseline ? JSON.parse(fs.readFileSync(args.baseline, "utf8")) : null,
    );
    return;
  }
  const n = Number(args.n ?? MAX_SAMPLE);
  if (!Number.isInteger(n) || n < 1 || n > MAX_SAMPLE)
    throw new Error(`--n must be an integer between 1 and ${MAX_SAMPLE}`);

  const rows = await carregar(createWorkerClient());
  let baseline = null;
  let sample;
  if (args.baseline) {
    baseline = JSON.parse(fs.readFileSync(args.baseline, "utf8"));
    sample = escolherAmostra2(rows, n, {
      repeatKeys: chavesParaRepetir(baseline.items),
      baselineKeys: new Set(baseline.items.map((i) => i.key)),
    });
  } else {
    sample = escolherAmostra(rows, n);
  }
  if (args.only) {
    const only = new Set(String(args.only).split(","));
    sample = sample.filter((e) => only.has(e.key));
  }
  console.log(`Sample plan (${sample.length}):`);
  for (const e of sample)
    console.log(
      `  ${e.key}  ${e.cohort ?? ""}  ${e.category}  human secondary=${e.secondaryKind}${e.interesting ? "  [human changed/rejected]" : ""}`,
    );
  if (args.execute !== true) {
    console.log("Plan only: no API calls were made. Use --execute for the paid run.");
    return;
  }

  if (!process.env.ANTHROPIC_API_KEY) throw new Error("ANTHROPIC_API_KEY is not set in .env");
  const outDir =
    process.env.CALIBRACAO_DIR ||
    path.join(process.env.LOCALAPPDATA || os.tmpdir(), "PortalBenvisi", "calibration");
  fs.mkdirSync(outDir, { recursive: true });
  const file = path.join(outDir, `amostra-${new Date().toISOString().replace(/[:.]/g, "-")}.json`);

  const anthropic = new Anthropic({ maxRetries: 0 });
  const session = await launchSession();
  const items = [];
  try {
    for (const e of sample) {
      try {
        const out = await scoreCandidate(anthropic, session, e.row);
        items.push({
          key: e.key,
          category: e.category,
          cohort: e.cohort ?? null,
          humanSecondaryKind: e.secondaryKind,
          humanStatus: e.row.status,
          features: out.result.features,
          confidence: out.result.confidence,
          newPrimaryUrl: out.result.primary.url,
          newSecondaryUrl: out.result.secondary.url,
          rule: out.result.secondary.rule,
          usage: { input_tokens: out.usage?.input_tokens, output_tokens: out.usage?.output_tokens },
          comparison: compararNovo(e.row, out.result),
        });
        console.log(
          `${e.key}: ${items.at(-1).comparison.secondary}, primary ${items.at(-1).comparison.primaryAgree ? "ok" : "DIFF"}`,
        );
      } catch (err) {
        console.log(`${e.key}: ERROR ${String(err.message).slice(0, 200)}`);
        if (isFatalApiError(err)) break;
      }
      fs.writeFileSync(file, JSON.stringify({ planned: sample.length, items }, null, 2));
    }
  } finally {
    await closeSession(session);
  }
  console.log(`Saved ${file}`);
  imprimir(items, sample.length, baseline);
}

main().catch((e) => {
  console.error(`ERRO: ${e.message}`);
  process.exit(1);
});
