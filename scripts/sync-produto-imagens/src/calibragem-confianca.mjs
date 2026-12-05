// Pure helpers for the confidence calibration experiment (no I/O). Used by calibrar-confianca.mjs.
//
// Question: how much of the "confidence-not-high" backlog is caused by uncertainty about the OPTIONAL
// secondary image rather than about the product/colour identity or the primary image? Compares, per
// candidate, the stored (original) evaluation, a control re-score with the original prompt and a
// re-score with the revised prompt. Nothing here approves, persists or changes any policy.

import path from "node:path";

import { DEFAULT_LEDGER_DIR_WINDOWS, readBudgetConfig, MICRO } from "./orcamento-ia.mjs";
import { avaliarPolitica, classifyCategory } from "./politica-imagens.mjs";

export const MAX_AMOSTRA = 20;
export const TETO_USD = 2; // hard ceiling for the WHOLE experiment (both arms)
export const MAX_CHAMADAS = 2 * MAX_AMOSTRA; // control + revised for every candidate

/**
 * The experiment must run on its own, small ledger so the hard cap is enforced by the existing budget
 * safeguards and cannot consume (or be confused with) the nightly production budget.
 * @throws {Error} when the environment does not describe such a ledger
 */
export function validarOrcamentoExperimento(env = process.env, platform = process.platform) {
  const dir = typeof env.AI_BUDGET_DIR === "string" ? env.AI_BUDGET_DIR.trim() : "";
  if (!dir) throw new Error("defina AI_BUDGET_DIR para um ledger exclusivo do experimento");
  const norm = (p) => path.resolve(p).toLowerCase();
  if (norm(dir) === norm(DEFAULT_LEDGER_DIR_WINDOWS))
    throw new Error("AI_BUDGET_DIR aponta para o ledger de Production; use uma pasta exclusiva");
  for (const name of [
    "AI_BUDGET_MAX_USD_PER_DAY",
    "AI_BUDGET_MAX_USD_PER_MONTH",
    "AI_BUDGET_MAX_ATTEMPTS_PER_DAY",
  ])
    if (!String(env[name] ?? "").trim()) throw new Error(`defina ${name} explicitamente`);
  const cfg = readBudgetConfig(env, platform);
  if (cfg.maxDayMicro > TETO_USD * MICRO || cfg.maxMonthMicro > TETO_USD * MICRO)
    throw new Error(`os limites de gasto do experimento não podem passar de US$${TETO_USD}`);
  if (cfg.maxAttemptsPerDay > MAX_CHAMADAS)
    throw new Error(`AI_BUDGET_MAX_ATTEMPTS_PER_DAY não pode passar de ${MAX_CHAMADAS}`);
  return cfg;
}

/** Validates the sample file: [{ key, controleNegativo?, motivo? }], at most MAX_AMOSTRA, no duplicates. */
export function validarAmostra(amostra) {
  if (!Array.isArray(amostra) || amostra.length === 0)
    throw new Error("a amostra deve ser uma lista não vazia");
  if (amostra.length > MAX_AMOSTRA) throw new Error(`a amostra passa de ${MAX_AMOSTRA} candidatos`);
  const vistos = new Set();
  for (const a of amostra) {
    if (!a || typeof a.key !== "string" || !/^[^:\s]+:[^:\s]+$/.test(a.key))
      throw new Error(`chave inválida na amostra: ${JSON.stringify(a?.key)}`);
    if (vistos.has(a.key)) throw new Error(`chave repetida na amostra: ${a.key}`);
    vistos.add(a.key);
  }
  return amostra;
}

const resumoLimitacoes = (l) => (Array.isArray(l) ? l.map((x) => String(x).slice(0, 240)) : []);

/** The stored (original) evaluation of a candidate: no API call. */
export function avaliacaoArmazenada(row) {
  const n = row.scoring_notes ?? {};
  return {
    confidence: n.confidence ?? null,
    primaryIndex: n.primary_index ?? null,
    secondaryIndex: n.secondary_index ?? null,
    rule: n.secondary_rule ?? null,
    decision: n.policy?.decision ?? null,
    reasons: n.policy?.reasons ?? [],
    limitations: resumoLimitacoes(row.limitacoes),
  };
}

/** Summarises one fresh scoring result (validateScoring shape) under the CURRENT, unchanged policy. */
export function avaliacaoDoResultado(result, productName) {
  const policy = avaliarPolitica(result, productName);
  return {
    confidence: result.confidence,
    primaryIndex: result.primary.index,
    secondaryIndex: result.secondary.index,
    rule: result.secondary.rule ?? null,
    decision: policy.decision,
    reasons: policy.reasons,
    limitations: resumoLimitacoes(result.limitations),
  };
}

const alta = (a) => a?.confidence === "high";

/**
 * Per-candidate verdict of the revised arm against the stored evaluation.
 *  - primary_changed: the revised primary differs from the stored one (never silently accepted)
 *  - high_with_primary_issue: revised says high although the current policy finds a primary-side reason
 *  - negative_control_leaked: a candidate with genuine identity/primary doubt came out high
 */
export function marcarRevisao({ armazenada, revisada, controleNegativo = false }) {
  const flags = [];
  if (revisada.primaryIndex !== armazenada.primaryIndex) flags.push("primary_changed");
  if (
    alta(revisada) &&
    revisada.reasons.some((r) =>
      ["no-primary", "primary-not-eligible", "primary-view-not-representative"].includes(r),
    )
  )
    flags.push("high_with_primary_issue");
  if (controleNegativo && alta(revisada)) flags.push("negative_control_leaked");
  return flags;
}

const contar = (itens, f) => itens.filter(f).length;

/** Aggregate report over the items {key, category, controleNegativo, armazenada, controle?, revisada?}. */
export function resumirExperimento(itens) {
  const feitos = itens.filter((i) => i.revisada);
  const comControle = feitos.filter((i) => i.controle);
  const motivos = {};
  for (const i of feitos) for (const r of i.revisada.reasons) motivos[r] = (motivos[r] ?? 0) + 1;
  const positivos = feitos.filter((i) => !i.controleNegativo);
  const negativos = feitos.filter((i) => i.controleNegativo);
  return {
    n: feitos.length,
    alta: {
      armazenada: contar(feitos, (i) => alta(i.armazenada)),
      controle: contar(comControle, (i) => alta(i.controle)),
      controleN: comControle.length,
      revisada: contar(feitos, (i) => alta(i.revisada)),
    },
    aprovariaPelaPoliticaAtual: {
      controle: contar(comControle, (i) => i.controle.decision === "auto_approve"),
      revisada: contar(feitos, (i) => i.revisada.decision === "auto_approve"),
    },
    semSecundariaNaRevisada: contar(feitos, (i) => i.revisada.secondaryIndex === null),
    semSecundariaNaArmazenada: contar(feitos, (i) => i.armazenada.secondaryIndex === null),
    motivosDaRevisada: motivos,
    marcas: {
      primary_changed: contar(feitos, (i) => i.flags.includes("primary_changed")),
      high_with_primary_issue: contar(feitos, (i) => i.flags.includes("high_with_primary_issue")),
    },
    controlesNegativos: {
      n: negativos.length,
      vazaram: contar(negativos, (i) => i.flags.includes("negative_control_leaked")),
    },
    // Share of the sample (excluding negative controls) that left "medium" because of the prompt.
    recuperados: contar(positivos, (i) => !alta(i.armazenada) && alta(i.revisada)),
    positivos: positivos.length,
    tokens: {
      input: feitos.reduce(
        (s, i) => s + (i.usoRevisada?.input_tokens ?? 0) + (i.usoControle?.input_tokens ?? 0),
        0,
      ),
      output: feitos.reduce(
        (s, i) => s + (i.usoRevisada?.output_tokens ?? 0) + (i.usoControle?.output_tokens ?? 0),
        0,
      ),
    },
  };
}

export const categoriaDe = (row) => classifyCategory(row.lacoste_product_name);
