// Production shadow report for the image-selection policy (read-only, no API calls).
//
//   npm run sombra                          all candidates scored with a stored policy
//   npm run sombra -- --version=2026-11-27  only one policy version
//   npm run sombra -- --logs=<dir>          worker log folder (default %LOCALAPPDATA%\PortalBenvisi\logs)
//
// Compares the verdict stored at scoring time (scoring_notes.policy) with what the
// human reviewer then did, using the calibration framework: exact agreement,
// acceptable variation, material quality error, critical eligibility error. Also
// reports scoring failures found in the worker logs and whether each candidate has
// since been scored. Nothing is written anywhere.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import dotenv from "dotenv";
import { fileURLToPath } from "node:url";

import { createWorkerClient } from "./supabase-client.mjs";
import {
  CLASSE,
  classificarDivergencia,
  classificarErroScore,
  itemDeSombra,
} from "./calibragem.mjs";

dotenv.config({ path: path.join(path.dirname(fileURLToPath(import.meta.url)), "..", ".env") });

export const SHADOW_TARGET = 100; // reviewed candidates before broad automatic activation

const args = Object.fromEntries(
  process.argv
    .slice(2)
    .filter((a) => a.startsWith("--"))
    .map((a) => {
      const [k, v] = a.slice(2).split("=");
      return [k, v ?? true];
    }),
);

const COLUMNS =
  "produto,cor_codigo,status,lacoste_product_name,gallery_json,scoring_notes,primary_candidate_url," +
  "secondary_candidate_url,final_primary_url,final_secondary_url";

async function carregar(supabase) {
  const rows = [];
  for (let from = 0; ; from += 500) {
    const { data, error } = await supabase
      .from("produto_imagem_candidatos")
      .select(COLUMNS)
      .not("scoring_notes", "is", null)
      .order("criado_em")
      .range(from, from + 499);
    if (error) throw new Error(`select candidatos: ${error.message}`);
    rows.push(...data);
    if (data.length < 500) return rows;
  }
}

/** Pure: aggregates shadow rows (reviewed ones are classified; pending ones only counted). */
export function resumirSombra(rows, { version } = {}) {
  const inScope = rows.filter(
    (r) =>
      r.scoring_notes?.policy?.decision && (!version || r.scoring_notes.policy.version === version),
  );
  const out = {
    scored: inScope.length,
    awaitingReview: 0,
    reviewed: 0,
    auto: 0,
    byClass: {},
    byClassAuto: {},
    byCategory: {},
    examples: [],
  };
  for (const row of inScope) {
    if (row.status === "pendente") {
      out.awaitingReview += 1;
      continue;
    }
    out.reviewed += 1;
    const item = itemDeSombra(row);
    const { cls, findings } = classificarDivergencia(row, item);
    const auto = item.storedDecision === "auto_approve";
    out.byClass[cls] = (out.byClass[cls] ?? 0) + 1;
    if (auto) {
      out.auto += 1;
      out.byClassAuto[cls] = (out.byClassAuto[cls] ?? 0) + 1;
      if (cls === CLASSE.MATERIAL || cls === CLASSE.CRITICAL)
        out.examples.push(`${item.key} ${cls} ${findings.join(" ")}`);
    }
    const c = (out.byCategory[item.category] ??= {
      n: 0,
      auto: 0,
      agree: 0,
      acceptable: 0,
      material: 0,
      critical: 0,
    });
    c.n += 1;
    if (auto) c.auto += 1;
    if (cls === CLASSE.AGREE) c.agree += 1;
    if (cls === CLASSE.ACCEPTABLE) c.acceptable += 1;
    if (cls === CLASSE.MATERIAL) c.material += 1;
    if (cls === CLASSE.CRITICAL) c.critical += 1;
  }
  return out;
}

/** Pure: scoring failures from score.mjs JSON log lines, with recovery status. */
export function resumirFalhas(logText, rows) {
  const scored = new Set(
    rows.filter((r) => r.scoring_notes).map((r) => `${r.produto}:${r.cor_codigo}`),
  );
  const byKind = {};
  const failedKeys = new Map();
  for (const line of logText.split(/\r?\n/)) {
    if (!line.startsWith("{") || !line.includes('"error"')) continue;
    let rec;
    try {
      rec = JSON.parse(line);
    } catch {
      continue;
    }
    if (!rec.produto || !rec.cor || rec.error === "no pending candidate") continue;
    const kind = classificarErroScore(rec.error);
    byKind[kind] = (byKind[kind] ?? 0) + 1;
    failedKeys.set(`${rec.produto}:${rec.cor}`, kind);
  }
  let recovered = 0;
  for (const key of failedKeys.keys()) if (scored.has(key)) recovered += 1;
  return {
    attempts: byKind,
    candidates: failedKeys.size,
    recovered,
    stillUnscored: failedKeys.size - recovered,
  };
}

function lerLogs(dir) {
  try {
    return fs
      .readdirSync(dir)
      .filter((f) => /^lote-\d{8}\.log$/.test(f))
      .map((f) => fs.readFileSync(path.join(dir, f), "utf8"))
      .join("\n");
  } catch {
    return "";
  }
}

async function main() {
  const rows = await carregar(createWorkerClient());
  const r = resumirSombra(rows, { version: args.version });
  const pct = (a, b) => (b ? `${a}/${b} (${((100 * a) / b).toFixed(0)}%)` : "n/a");
  console.log(
    `Shadow policy ${args.version ?? "(all versions)"}: ${r.scored} scored, ${r.awaitingReview} awaiting review`,
  );
  console.log(`Reviewed by a human: ${r.reviewed} of target ${SHADOW_TARGET}`);
  console.log(
    `Proposed auto-approval: ${pct(r.auto, r.reviewed)}; human review: ${pct(r.reviewed - r.auto, r.reviewed)}`,
  );
  console.log(`All reviewed by class: ${JSON.stringify(r.byClass)}`);
  console.log(`Proposed auto-approvals by class: ${JSON.stringify(r.byClassAuto)}`);
  console.log("By category (n / auto / agree / acceptable / material / critical):");
  for (const [c, v] of Object.entries(r.byCategory))
    console.log(
      `  ${c}: ${v.n} / ${v.auto} / ${v.agree} / ${v.acceptable} / ${v.material} / ${v.critical}`,
    );
  for (const e of r.examples) console.log(`  ! ${e}`);

  const logDir =
    args.logs || path.join(process.env.LOCALAPPDATA || os.tmpdir(), "PortalBenvisi", "logs");
  const f = resumirFalhas(lerLogs(logDir), rows);
  console.log(
    `Scoring failures in ${logDir}: ${JSON.stringify(f.attempts)}; ${f.candidates} candidate(s), ` +
      `${f.recovered} since scored, ${f.stillUnscored} still unscored`,
  );
}

if (process.argv[1]?.endsWith("sombra.mjs"))
  main().catch((e) => {
    console.error(`ERRO: ${e.message}`);
    process.exit(1);
  });
