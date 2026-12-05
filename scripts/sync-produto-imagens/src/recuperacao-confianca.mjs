// Historical recovery of candidates that stopped ONLY because of "confidence-not-high" (pure, no I/O).
//
// The scoring prompt now defines confidence as certainty about identity and the primary image only
// (see SYSTEM_PROMPT). Candidates scored under the old prompt that were stopped solely by a medium
// confidence get their scoring REOPENED (database RPC reabrir_pontuacao_candidato_imagem, which
// archives the previous evaluation) so the normal pipeline scores them again, within the shared AI
// budget, and the unchanged automatic-approval RPC decides. This module only chooses which candidates
// to offer; the RPC re-checks every condition itself.

import { classifyCategory } from "./politica-imagens.mjs";

export const MOTIVO_REABERTURA = "recalibracao-confianca-2026-12-05";
export const LIMITE_PADRAO = 40;
export const LIMITE_MAXIMO = 120;
export const CUSTO_ESTIMADO_POR_CANDIDATO_USD = 0.03; // observed 0.025 on the calibration run
export const PAGINA = 200;
export const MAX_PAGINAS = 3;

// Stored limitations (the model's own words under the old prompt) that point at a genuine identity or
// primary-image concern. Matching is deliberately conservative: a candidate that matches stays in
// human review. Calibrated on the 109 eligible Production candidates (10 matched, including the
// three the calibration run flagged).
export const INDICIOS_DE_PREOCUPACAO = Object.freeze([
  /\b(different|another|other) (product|colou?r|shoe|sneaker|item|model|style)\b/i,
  /(doesn'?t|does not|do not|did not) match|mismatch|not the same (product|colou?r)/i,
  /wrong (product|colou?r)/i,
  /(product )?(name|title) (says|names|describes|states)/i,
  /colou?r[^.]{0,40}(looks|appears|seems)[^.]{0,40}(rather|instead|different|grey|gray|lighter|darker)/i,
  /primary[^.]{0,100}(crop|partly hidden|blurr|overexpos|not clearly|cannot|can't|unclear|uncertain|doubt)/i,
  /(crop|cropped|partly hidden)[^.]{0,80}primary/i,
]);

export const temPreocupacao = (limitacoes) => {
  const texto = Array.isArray(limitacoes) ? limitacoes.join(" || ") : "";
  return INDICIOS_DE_PREOCUPACAO.some((re) => re.test(texto));
};

/** Why a candidate is NOT offered for reopening, or null when it is. Mirrors the RPC's own gate. */
export function motivoDeExclusao(row) {
  if (row.status !== "pendente") return "nao_pendente";
  if (row.exige_aprovacao_humana === true) return "revisao_humana_exigida";
  if (
    row.verification_ok !== true ||
    row.lacoste_pid !== row.produto ||
    row.lacoste_color_id !== row.cor_codigo
  )
    return "identidade_nao_verificada";
  const n = row.scoring_notes;
  const pol = n?.policy;
  if (
    !pol ||
    pol.decision !== "human_review" ||
    !Array.isArray(pol.reasons) ||
    pol.reasons.length !== 1 ||
    pol.reasons[0] !== "confidence-not-high" ||
    n.confidence !== "medium"
  )
    return "nao_e_somente_confianca";
  if (temPreocupacao(row.limitacoes)) return "preocupacao_de_identidade_ou_principal";
  return null;
}

/**
 * Oldest-first list of candidates that pass the pre-filter, at most `limite` of them, reading at most
 * MAX_PAGINAS pages. The caller reopens from this list up to its own limit and skips the ones the RPC
 * refuses (for example JA_REABERTO), so those never use a slot.
 */
export async function selecionar({ limite, lerPagina }) {
  const escolhidos = [];
  const excluidos = {};
  for (let p = 0; p < MAX_PAGINAS && escolhidos.length < limite; p += 1) {
    const rows = await lerPagina(p * PAGINA, PAGINA);
    for (const r of rows) {
      const motivo = motivoDeExclusao(r);
      if (motivo) {
        excluidos[motivo] = (excluidos[motivo] ?? 0) + 1;
        continue;
      }
      escolhidos.push({
        id: r.id,
        key: `${r.produto}:${r.cor_codigo}`,
        category: classifyCategory(r.lacoste_product_name),
      });
      if (escolhidos.length >= limite) break;
    }
    if (rows.length < PAGINA) break;
  }
  return { escolhidos, excluidos };
}

export function validarLimite(valor) {
  const n = valor === undefined ? LIMITE_PADRAO : Number(valor);
  if (!Number.isInteger(n) || n < 1 || n > LIMITE_MAXIMO)
    throw new Error(`--limite deve ser um inteiro entre 1 e ${LIMITE_MAXIMO}`);
  return n;
}
