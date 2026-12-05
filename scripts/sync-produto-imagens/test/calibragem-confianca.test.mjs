import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";

import { SYSTEM_PROMPT, SYSTEM_PROMPT_REVISADO } from "../src/scoring.mjs";
import { parseArgs } from "../src/calibrar-confianca.mjs";
import { DEFAULT_LEDGER_DIR_WINDOWS } from "../src/orcamento-ia.mjs";
import {
  MAX_AMOSTRA,
  avaliacaoArmazenada,
  avaliacaoDoResultado,
  marcarRevisao,
  resumirExperimento,
  validarAmostra,
  validarOrcamentoExperimento,
} from "../src/calibragem-confianca.mjs";

const NL = String.fromCharCode(10);
const raiz = new URL("../", import.meta.url);
const ler = (rel) => fs.readFileSync(new URL(rel, raiz), "utf8");

test("revised prompt changes only the two confidence/secondary instructions", () => {
  const a = SYSTEM_PROMPT.split(NL);
  const b = SYSTEM_PROMPT_REVISADO.split(NL);
  assert.equal(a.length, b.length);
  const diferentes = a.map((l, i) => (l === b[i] ? null : i)).filter((i) => i !== null);
  assert.equal(diferentes.length, 2);
  // Hard eligibility rules are untouched.
  for (const regra of [
    "Primary = the single best product-only still: no person/model, whole product visible, uncropped",
    "Secondary = optional, at most one, also with no person",
    "If no image qualifies as primary, set primary.index null and explain.",
  ])
    assert.ok(SYSTEM_PROMPT_REVISADO.includes(regra), regra);
  // The new text defines confidence and moves secondary doubt out of it.
  assert.match(SYSTEM_PROMPT_REVISADO, /Confidence describes ONLY/);
  assert.match(SYSTEM_PROMPT_REVISADO, /never changes confidence/);
  assert.match(SYSTEM_PROMPT_REVISADO, /rule "none"/);
  assert.match(SYSTEM_PROMPT_REVISADO, /another product or another colour/);
  assert.doesNotMatch(SYSTEM_PROMPT_REVISADO, /lower confidence when images are ambiguous/);
});

test("the production prompt and the worker's scoring path are unchanged", () => {
  assert.match(SYSTEM_PROMPT, /lower confidence when images are ambiguous/);
  assert.doesNotMatch(SYSTEM_PROMPT, /Confidence describes ONLY/);
  const score = ler("src/score.mjs");
  assert.match(score, /systemPrompt = SYSTEM_PROMPT/);
  assert.match(score, /system: systemPrompt/);
  for (const f of ["src/pipeline.mjs", "src/lote.mjs", "src/noturno.mjs"])
    assert.doesNotMatch(ler(f), /SYSTEM_PROMPT_REVISADO|calibragem-confianca/, f);
});

test("the experiment tool cannot write to the database", () => {
  const src = ler("src/calibrar-confianca.mjs") + ler("src/calibragem-confianca.mjs");
  assert.doesNotMatch(src, /\.rpc\(|\.insert\(|\.update\(|\.upsert\(|\.delete\(/);
  assert.doesNotMatch(src, /registrarPontuacao|iniciarTentativaPontuacao|aprovar_candidato/);
  assert.match(src, /\.select\(/);
});

test("the experiment requires a dedicated ledger capped at US$2", () => {
  const ok = {
    AI_BUDGET_DIR: "C:\\PortalBenvisi\\state\\orcamento-ia-calibracao",
    AI_BUDGET_MAX_USD_PER_DAY: "2",
    AI_BUDGET_MAX_USD_PER_MONTH: "2",
    AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "40",
  };
  const cfg = validarOrcamentoExperimento(ok, "win32");
  assert.equal(cfg.maxDayMicro, 2_000_000);
  const falha = (over, re) =>
    assert.throws(() => validarOrcamentoExperimento({ ...ok, ...over }, "win32"), re);
  falha({ AI_BUDGET_DIR: undefined }, /AI_BUDGET_DIR/);
  falha({ AI_BUDGET_DIR: DEFAULT_LEDGER_DIR_WINDOWS }, /Production/);
  falha({ AI_BUDGET_DIR: DEFAULT_LEDGER_DIR_WINDOWS.toLowerCase() }, /Production/);
  falha({ AI_BUDGET_MAX_USD_PER_DAY: "3" }, /US\$2/);
  falha({ AI_BUDGET_MAX_USD_PER_MONTH: "20" }, /US\$2/);
  falha({ AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "41" }, /40/);
  falha({ AI_BUDGET_MAX_USD_PER_DAY: undefined }, /AI_BUDGET_MAX_USD_PER_DAY/);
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
