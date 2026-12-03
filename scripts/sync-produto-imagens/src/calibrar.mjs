// Read-only shadow calibration (unattended-automation milestone 1).
//
//   npm run calibrar
//
// Replays the category policy on the stored AI scores of candidates a human
// already reviewed and compares with what the human did. No Anthropic calls, no
// writes: only SELECTs on produto_imagem_candidatos (service_role).
//
// Limit: scores made before the category prompt have no `features` or
// secondary `rule`, so the feature-dependent rules (back print, back-neck
// crocodile, texture, rear crocodile) cannot be replayed here; they need a
// fresh score of a sample (see the report).

import "dotenv/config";
import { createWorkerClient } from "./supabase-client.mjs";
import { compararComHumano } from "./politica-imagens.mjs";

const COLUMNS =
  "produto,cor_codigo,status,lacoste_product_name,scoring_notes,primary_candidate_url," +
  "secondary_candidate_url,final_primary_url,final_secondary_url,revisao_observacao";
const PAGE = 500;

async function carregar(supabase) {
  const rows = [];
  for (let from = 0; ; from += PAGE) {
    const { data, error } = await supabase
      .from("produto_imagem_candidatos")
      .select(COLUMNS)
      .in("status", ["aprovado", "rejeitado"])
      .not("scoring_notes", "is", null)
      .order("criado_em")
      .range(from, from + PAGE - 1);
    if (error) throw new Error(`select candidatos: ${error.message}`);
    rows.push(...data);
    if (data.length < PAGE) return rows;
  }
}

export function resumir(rows) {
  const out = {
    total: 0,
    byDecision: {},
    byCategory: {},
    reasons: {},
    observacoes: 0,
    changedPart: { primary: 0, secondary: 0 },
    secondaryChanges: {},
    semFeatures: 0,
  };
  const bucket = (o, k) => (o[k] ??= { asProposed: 0, changed: 0, rejected: 0 });
  for (const row of rows) {
    const cmp = compararComHumano(row);
    if (!cmp) continue;
    out.total += 1;
    const key = {
      "as-proposed": "asProposed",
      changed: "changed",
      rejected: "rejected",
    }[cmp.humanOutcome];
    if (!key) continue;
    bucket(out.byDecision, cmp.policy.decision)[key] += 1;
    if (key === "changed" && cmp.policy.decision === "auto_approve") {
      if (cmp.diff.primary) out.changedPart.primary += 1;
      if (cmp.diff.secondary) {
        out.changedPart.secondary += 1;
        out.secondaryChanges[cmp.secondaryChange] =
          (out.secondaryChanges[cmp.secondaryChange] ?? 0) + 1;
      }
    }
    bucket(out.byCategory, cmp.policy.category)[key] += 1;
    for (const r of cmp.policy.reasons) out.reasons[r] = (out.reasons[r] ?? 0) + 1;
    if (row.revisao_observacao) out.observacoes += 1;
    if (row.scoring_notes.features == null) out.semFeatures += 1;
  }
  return out;
}

const pct = (a, b) => (b === 0 ? "n/a" : `${((100 * a) / b).toFixed(1)}%`);

async function main() {
  const rows = await carregar(createWorkerClient());
  const r = resumir(rows);
  console.log(`Reviewed candidates with a stored score: ${r.total}`);
  console.log(`Scores without category features (legacy): ${r.semFeatures}`);
  console.log(`Human left an internal observation: ${r.observacoes}`);
  for (const [decision, c] of Object.entries(r.byDecision)) {
    const n = c.asProposed + c.changed + c.rejected;
    console.log(
      `policy=${decision}: ${n} (${pct(n, r.total)})  human approved as proposed ${c.asProposed} ` +
        `(${pct(c.asProposed, n)}), approved with changes ${c.changed}, rejected ${c.rejected}`,
    );
  }
  console.log(
    `Auto-approve cases the human changed: primary ${r.changedPart.primary}, secondary ${r.changedPart.secondary}`,
  );
  console.log("Secondary changes among them:", JSON.stringify(r.secondaryChanges));
  console.log("By category (as proposed / changed / rejected):");
  for (const [cat, c] of Object.entries(r.byCategory))
    console.log(`  ${cat}: ${c.asProposed} / ${c.changed} / ${c.rejected}`);
  console.log("Reasons sent to human review:", JSON.stringify(r.reasons));
}

if (process.argv[1]?.endsWith("calibrar.mjs"))
  main().catch((e) => {
    console.error(`ERRO: ${e.message}`);
    process.exit(1);
  });
