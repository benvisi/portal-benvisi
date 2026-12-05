import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

import { SYSTEM_PROMPT, SYSTEM_PROMPT_ANTERIOR } from "../src/scoring.mjs";
import { parseArgs } from "../src/calibrar-confianca.mjs";
import { BudgetExhaustedError, reservationFor } from "../src/orcamento-ia.mjs";
import { initializedBudget } from "./helpers/budget.mjs";
import {
  MAX_AMOSTRA,
  MAX_CHAMADAS,
  TETO_USD,
  gastoDoExperimento,
  orcamentoDoExperimento,
  avaliacaoArmazenada,
  avaliacaoDoResultado,
  marcarRevisao,
  resumirExperimento,
  validarAmostra,
} from "../src/calibragem-confianca.mjs";

const NL = String.fromCharCode(10);
const raiz = new URL("../", import.meta.url);
const ler = (rel) => fs.readFileSync(new URL(rel, raiz), "utf8");

test("the adopted prompt changes only the two confidence/secondary instructions", () => {
  const a = SYSTEM_PROMPT_ANTERIOR.split(NL);
  const b = SYSTEM_PROMPT.split(NL);
  assert.equal(a.length, b.length);
  const diferentes = a.map((l, i) => (l === b[i] ? null : i)).filter((i) => i !== null);
  assert.equal(diferentes.length, 2);
  // Hard eligibility rules are untouched.
  for (const regra of [
    "Primary = the single best product-only still: no person/model, whole product visible, uncropped",
    "Secondary = optional, at most one, also with no person",
    "If no image qualifies as primary, set primary.index null and explain.",
  ])
    assert.ok(SYSTEM_PROMPT.includes(regra), regra);
  // The new text defines confidence and moves secondary doubt out of it.
  assert.match(SYSTEM_PROMPT, /Confidence describes ONLY/);
  assert.match(SYSTEM_PROMPT, /never changes confidence/);
  assert.match(SYSTEM_PROMPT, /rule "none"/);
  assert.match(SYSTEM_PROMPT, /another product or another colour/);
  assert.doesNotMatch(SYSTEM_PROMPT, /lower confidence when images are ambiguous/);
});

test("the worker scores with the adopted prompt; the previous text is only the control arm", () => {
  assert.match(SYSTEM_PROMPT, /Confidence describes ONLY/);
  assert.doesNotMatch(SYSTEM_PROMPT, /lower confidence when images are ambiguous/);
  assert.match(SYSTEM_PROMPT_ANTERIOR, /lower confidence when images are ambiguous/);
  const score = ler("src/score.mjs");
  assert.match(score, /systemPrompt = SYSTEM_PROMPT/);
  assert.match(score, /system: systemPrompt/);
  for (const f of ["src/pipeline.mjs", "src/lote.mjs", "src/noturno.mjs", "src/score.mjs"])
    assert.doesNotMatch(ler(f), /SYSTEM_PROMPT_ANTERIOR|calibragem-confianca/, f);
});

test("the experiment tool cannot write to the database", () => {
  const src = ler("src/calibrar-confianca.mjs") + ler("src/calibragem-confianca.mjs");
  assert.doesNotMatch(src, /\.rpc\(|\.insert\(|\.update\(|\.upsert\(|\.delete\(/);
  assert.doesNotMatch(src, /registrarPontuacao|iniciarTentativaPontuacao|aprovar_candidato/);
  assert.match(src, /\.select\(/);
});

const REQ = {
  model: "claude-sonnet-5-5",
  textBytes: 4500,
  images: [{ width: 768, height: 768 }],
  maxTokens: 4250,
};
const PIOR = reservationFor(REQ).micro;
const USO = { input_tokens: 3500, output_tokens: 1000 }; // 17,000 micro-USD

test("experiment spend is read from the shared ledger by key prefix, at settled cost", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  const exp = orcamentoDoExperimento(budget, { ledgerFile });
  const r1 = await exp.reserve({ ...REQ, key: "A:1" });
  const r2 = await exp.reserve({ ...REQ, key: "B:1" });
  await budget.reserve({ ...REQ, key: "nightly-A:1" }); // production call: not the experiment's
  let g = gastoDoExperimento(fs.readFileSync(ledgerFile, "utf8"));
  assert.equal(g.chamadas, 2);
  assert.equal(g.micro, 2 * PIOR); // open reservations count in full
  await budget.settle(r1, USO);
  await budget.fail(r2, new Error("boom")); // failure: the full reservation is retained
  g = gastoDoExperimento(fs.readFileSync(ledgerFile, "utf8"));
  assert.equal(g.micro, 17_000 + PIOR);
});

test("experiment calls go through the shared ledger: they count toward the Production limits", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  const exp = orcamentoDoExperimento(budget, { ledgerFile });
  const antes = await budget.status();
  await exp.reserve({ ...REQ, key: "A:1" });
  const depois = await budget.status();
  assert.equal(depois.avaliacoesDia, antes.avaliacoesDia + 1);
  assert.ok(depois.usadoDiaUsd > antes.usadoDiaUsd);
  assert.match(fs.readFileSync(ledgerFile, "utf8"), /"key":"calibracao-confianca\|A:1"/);
});

test("the shared Production limits still apply on top of the experiment's own", async () => {
  const { budget, ledgerFile } = await initializedBudget({
    env: { AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "1" },
  });
  const exp = orcamentoDoExperimento(budget, { ledgerFile });
  await exp.reserve({ ...REQ, key: "A:1" });
  await assert.rejects(
    exp.reserve({ ...REQ, key: "B:1" }),
    (e) => e instanceof BudgetExhaustedError && e.causa === "avaliacoes_dia",
  );
});

test("the experiment's own USD ceiling refuses a call that could exceed it, across runs", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  const teto = Math.floor(PIOR * 2.5);
  const run1 = orcamentoDoExperimento(budget, { ledgerFile, tetoMicro: teto });
  await run1.reserve({ ...REQ, key: "A:1" });
  await run1.reserve({ ...REQ, key: "B:1" });
  // A later run (new wrapper, same ledger) sees the spend and stops.
  const run2 = orcamentoDoExperimento(budget, { ledgerFile, tetoMicro: teto });
  await assert.rejects(
    run2.reserve({ ...REQ, key: "C:1" }),
    (e) => e instanceof BudgetExhaustedError && e.causa === "usd_experimento",
  );
  // Nothing was reserved for the refused call.
  assert.equal(gastoDoExperimento(fs.readFileSync(ledgerFile, "utf8")).chamadas, 2);
});

test("the experiment's own call ceiling refuses the next call", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  const exp = orcamentoDoExperimento(budget, { ledgerFile, maxChamadas: 2 });
  for (const k of ["A:1", "B:1"]) await exp.reserve({ ...REQ, key: k });
  await assert.rejects(
    exp.reserve({ ...REQ, key: "C:1" }),
    (e) => e instanceof BudgetExhaustedError && e.causa === "chamadas_experimento",
  );
  assert.equal(MAX_CHAMADAS, 40);
  assert.equal(TETO_USD, 2);
});

test("default ceilings admit the planned 40 calls at their expected cost", async () => {
  const { budget, ledgerFile } = await initializedBudget({
    env: { AI_BUDGET_MAX_USD_PER_DAY: "50", AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "500" },
  });
  const exp = orcamentoDoExperimento(budget, { ledgerFile });
  for (let i = 0; i < 40; i += 1) {
    const r = await exp.reserve({ ...REQ, key: `K${i}:1` });
    await budget.settle(r, USO);
  }
  assert.equal(gastoDoExperimento(fs.readFileSync(ledgerFile, "utf8")).micro, 40 * 17_000);
  await assert.rejects(exp.reserve({ ...REQ, key: "extra:1" }), /40 chamadas/);
});

test("the experiment never edits the ledger itself", () => {
  const src = ler("src/calibragem-confianca.mjs");
  assert.doesNotMatch(src, /writeFile|appendFile|appendDurably|rmSync|unlink|rename/);
});

test("sample file: 20 unique candidates, with the negative controls marked", () => {
  const amostra = validarAmostra(JSON.parse(ler("calibracao-confianca-amostra.json")));
  assert.equal(amostra.length, MAX_AMOSTRA);
  assert.deepEqual(
    amostra.filter((a) => a.controleNegativo).map((a) => a.key),
    ["NF1887PM:000", "CF0054-23:166", "49SMA0095BR:042"],
  );
  assert.throws(() => validarAmostra([]), /não vazia/);
  assert.throws(() => validarAmostra([{ key: "A:1" }, { key: "A:1" }]), /repetida/);
  assert.throws(() => validarAmostra([{ key: "sem-dois-pontos" }]), /inválida/);
  const muitos = Array.from({ length: MAX_AMOSTRA + 1 }, (_, i) => ({ key: `P${i}:1` }));
  assert.throws(() => validarAmostra(muitos), /passa de/);
});

test("arguments: plan by default, paid run only with --execute", () => {
  assert.equal(parseArgs([]).execute, false);
  assert.equal(parseArgs(["--execute"]).execute, true);
  assert.equal(parseArgs(["--execute"]).comControle, true);
  assert.equal(parseArgs(["--execute", "--sem-controle"]).comControle, false);
  assert.throws(() => parseArgs(["--execute=1"]), /não aceita valor/);
  assert.throws(() => parseArgs(["--persist"]), /desconhecida/);
});

const resultado = (over = {}) => ({
  images: [
    {
      index: 0,
      has_person: false,
      product_only_still: true,
      shows_full_product: true,
      is_crop_or_detail: false,
      angle: "front",
      informative_detail: false,
    },
    {
      index: 1,
      has_person: false,
      product_only_still: true,
      shows_full_product: true,
      is_crop_or_detail: true,
      angle: "detail",
      informative_detail: true,
    },
  ],
  primary: { index: 0 },
  secondary: { index: 1, rule: "fabric_texture" },
  features: {
    back_print: false,
    back_neck_crocodile: false,
    distinctive_fabric: true,
    rear_crocodile: false,
  },
  confidence: "high",
  limitations: ["a"],
  diagnostics: [],
  ...over,
});

test("stored evaluation comes from persisted notes and the limitacoes column", () => {
  const a = avaliacaoArmazenada({
    scoring_notes: {
      confidence: "medium",
      primary_index: 0,
      secondary_index: 3,
      secondary_rule: "fabric_texture",
      policy: { decision: "review", reasons: ["confidence-not-high"] },
    },
    limitacoes: ["choice is a judgement call"],
  });
  assert.deepEqual(a.reasons, ["confidence-not-high"]);
  assert.equal(a.limitations.length, 1);
});

test("fresh results are judged by the CURRENT policy, unchanged", () => {
  const alta = avaliacaoDoResultado(resultado(), "Polo");
  assert.equal(alta.confidence, "high");
  const media = avaliacaoDoResultado(resultado({ confidence: "medium" }), "Polo");
  assert.deepEqual(media.reasons, ["confidence-not-high"]);
  assert.equal(media.decision, "human_review");
});

test("revision flags: primary change, high with a primary issue, leaked negative control", () => {
  const base = { primaryIndex: 0, confidence: "medium", reasons: [], secondaryIndex: 1 };
  const rev = { ...base, confidence: "high" };
  assert.deepEqual(marcarRevisao({ armazenada: base, revisada: rev }), []);
  assert.deepEqual(marcarRevisao({ armazenada: base, revisada: { ...rev, primaryIndex: 2 } }), [
    "primary_changed",
  ]);
  assert.deepEqual(
    marcarRevisao({ armazenada: base, revisada: { ...rev, reasons: ["primary-not-eligible"] } }),
    ["high_with_primary_issue"],
  );
  assert.deepEqual(marcarRevisao({ armazenada: base, revisada: rev, controleNegativo: true }), [
    "negative_control_leaked",
  ]);
  assert.deepEqual(
    marcarRevisao({ armazenada: base, revisada: { ...base }, controleNegativo: true }),
    [],
  );
});

test("experiment summary counts recovered candidates apart from negative controls", () => {
  const med = {
    confidence: "medium",
    secondaryIndex: 1,
    decision: "review",
    reasons: ["confidence-not-high"],
  };
  const alt = { confidence: "high", secondaryIndex: null, decision: "auto_approve", reasons: [] };
  const itens = [
    { key: "A:1", armazenada: med, controle: med, revisada: alt, flags: [] },
    { key: "B:1", armazenada: med, controle: med, revisada: med, flags: [] },
    {
      key: "C:1",
      controleNegativo: true,
      armazenada: med,
      controle: med,
      revisada: alt,
      flags: ["negative_control_leaked"],
    },
    { key: "D:1", armazenada: med }, // not scored: ignored
  ];
  const r = resumirExperimento(itens);
  assert.equal(r.n, 3);
  assert.equal(r.alta.armazenada, 0);
  assert.equal(r.alta.revisada, 2);
  assert.equal(r.recuperados, 1);
  assert.equal(r.positivos, 2);
  assert.equal(r.controlesNegativos.vazaram, 1);
  assert.equal(r.semSecundariaNaRevisada, 2);
  assert.equal(r.aprovariaPelaPoliticaAtual.revisada, 2);
});
