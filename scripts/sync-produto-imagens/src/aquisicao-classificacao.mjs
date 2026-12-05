// Classification of acquisition results (pure, no I/O).
//
// Root cause this module fixes (first overnight run, 2026-12-04): lote.mjs aborted with
// "site_bloqueado" after three consecutive blocks that produced no candidate, whatever the reason.
// A block with no candidate is the ORDINARY outcome when the colours simply are not sold on the
// storefront (the batch already skips them for three days). Only evidence that the storefront or
// the browser session itself is failing may count towards a block:
//
//   - indisponivel  the storefront answered about the product: 404, another product, another colour.
//                   Proves the session works; never counts towards a block.
//   - sinal_site    no usable answer: network/fetch error, a non-JSON (challenge/interstitial)
//                   page, a JSON body that is neither a product nor an explicit 404, or an
//                   unexpected exception while processing the item.
//   - encontrado    exact variant verified (a candidate row exists or already existed).
//
// A block is "suspeito" (suspected site problem) only when it produced no candidate AND carries no
// definitive product-level answer: every item was a sinal_site, the worker exited non-zero, or it
// left no summary at all.

export const TIPO_ITEM = Object.freeze({
  ENCONTRADO: "encontrado",
  INDISPONIVEL: "indisponivel",
  SINAL_SITE: "sinal_site",
});

export const TIPO_BLOCO = Object.freeze({
  OK: "ok", // at least one candidate exists for the block
  ORDINARIO: "ordinario", // nothing acquired, but the storefront answered (or nothing was tried)
  SUSPEITO: "suspeito", // nothing acquired and no proof the storefront answers
});

/** Type of one acquire.mjs per-item result ({outcome, sinalSite?}). */
export function tipoDoItem(r) {
  if (r.outcome === "EXACT_MATCH") return TIPO_ITEM.ENCONTRADO;
  if (r.outcome === "ITEM_ERROR" || r.sinalSite === true) return TIPO_ITEM.SINAL_SITE;
  return TIPO_ITEM.INDISPONIVEL;
}

/** Compact, machine-readable acquisition summary written by acquire.mjs (--resumo-json). */
export function resumirAquisicao(results, { fatal = false } = {}) {
  const itens = results.map((r) => ({
    produto: r.produto,
    cor: r.cor,
    tipo: tipoDoItem(r),
    outcome: r.outcome,
  }));
  const conta = (t) => itens.filter((i) => i.tipo === t).length;
  return {
    fatal,
    itens,
    encontrados: conta(TIPO_ITEM.ENCONTRADO),
    indisponiveis: conta(TIPO_ITEM.INDISPONIVEL),
    sinaisSite: conta(TIPO_ITEM.SINAL_SITE),
  };
}

/**
 * @param {{code: number, resumo: object|null, achados: number}} bloco exit code of the acquisition
 *   worker, its parsed summary (null when missing) and how many pending candidates exist now.
 */
export function classificarBloco({ code, resumo, achados }) {
  if (achados > 0) return { tipo: TIPO_BLOCO.OK };
  if (code !== 0)
    return { tipo: TIPO_BLOCO.SUSPEITO, motivo: `acquire terminou com código ${code}` };
  if (!resumo || !Array.isArray(resumo.itens))
    return { tipo: TIPO_BLOCO.SUSPEITO, motivo: "acquire terminou sem resumo" };
  if (resumo.fatal === true)
    return { tipo: TIPO_BLOCO.SUSPEITO, motivo: "acquire falhou na sessão do navegador" };
  if (resumo.itens.length === 0)
    return { tipo: TIPO_BLOCO.ORDINARIO, motivo: "nenhum item processado (prazo)" };
  if (resumo.indisponiveis > 0)
    return { tipo: TIPO_BLOCO.ORDINARIO, motivo: "produtos indisponíveis na loja" };
  return {
    tipo: TIPO_BLOCO.SUSPEITO,
    motivo: `${resumo.sinaisSite} item(ns) sem resposta utilizável da loja`,
  };
}

/** Items of a block that the storefront definitively reported as unavailable (safe to skip 3 days). */
export function itensIndisponiveis(resumo) {
  return (resumo?.itens ?? []).filter((i) => i.tipo === TIPO_ITEM.INDISPONIVEL);
}

export const COOLDOWN_PADRAO_MIN = 10;
export const MAX_COOLDOWNS = 1;
const MARGEM_APOS_COOLDOWN_MS = 6 * 60_000; // enough for one more block to start

/**
 * What to do when MAX_EMPTY_CHUNKS suspected blocks happened in a row: wait once, bounded, and try
 * again, or stop. Never waits past a deadline, never more than MAX_COOLDOWNS times per run.
 */
export function decidirBloqueio({
  cooldownsUsados,
  agora,
  prazos,
  cooldownMs,
  interrompido = false,
}) {
  if (interrompido || cooldownMs <= 0 || cooldownsUsados >= MAX_COOLDOWNS) return "parar";
  const limite = Math.min(...prazos);
  return agora + cooldownMs + MARGEM_APOS_COOLDOWN_MS < limite ? "cooldown" : "parar";
}
