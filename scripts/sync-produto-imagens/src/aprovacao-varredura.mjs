// Approval sweep helpers: which stored candidates are offered to the approval RPC and how
// refusals about a single candidate are remembered between runs.
//
// The RPC aprovar_candidato_imagem_automatico is the authoritative eligibility gate. The sweep only
// avoids asking the same hopeless question on every run: a candidate refused for a reason that is
// about the candidate itself (policy version, category not enabled, ineligible image, existing
// publication...) is remembered locally for a few hours and skipped, so it can neither be retried
// in a loop nor starve the candidates behind it. The memory is a machine-local file (like the
// "not found on Lacoste" skip list); losing it only costs a few extra, harmless refusals.

import fs from "node:fs";
import os from "node:os";
import path from "node:path";

import { APROVACAO_RECUSA_DEFINITIVA_HORAS, elegiveisParaAprovacao } from "./pipeline-core.mjs";

export const PAGINA_VARREDURA = 200;
export const MAX_PAGINAS_VARREDURA = 5;

export function arquivoRecusasPadrao(env = process.env) {
  return (
    env.APROVACAO_RECUSAS_FILE ||
    path.join(env.LOCALAPPDATA || os.tmpdir(), "PortalBenvisi", "aprovacao-recusadas.json")
  );
}

/** { candidateId: untilMs } of refusals that are still in force. */
export function carregarRecusas(file, now = Date.now()) {
  try {
    const data = JSON.parse(fs.readFileSync(file, "utf8"));
    return Object.fromEntries(
      Object.entries(data).filter(([, until]) => Number.isFinite(until) && until > now),
    );
  } catch {
    return {};
  }
}

export function registrarRecusa(
  file,
  id,
  { now = Date.now(), horas = APROVACAO_RECUSA_DEFINITIVA_HORAS } = {},
) {
  const recusas = carregarRecusas(file, now);
  recusas[id] = now + horas * 3_600_000;
  fs.mkdirSync(path.dirname(file), { recursive: true });
  fs.writeFileSync(file, JSON.stringify(recusas, null, 2));
}

/**
 * Oldest-first sweep of pending candidates that pass the cheap eligibility pre-filter, skipping the
 * ones refused recently. `lerPagina(offset, tamanho)` returns raw candidate rows already ordered
 * oldest first (the database filters on the stored verdict; this function re-checks them).
 * Bounded: at most `limite` candidates and MAX_PAGINAS_VARREDURA pages.
 */
export async function varrerAprovaveis({ limite, lerPagina, recusas }) {
  const out = [];
  for (let pagina = 0; pagina < MAX_PAGINAS_VARREDURA && out.length < limite; pagina += 1) {
    const rows = await lerPagina(pagina * PAGINA_VARREDURA, PAGINA_VARREDURA);
    for (const r of elegiveisParaAprovacao(rows)) {
      if (recusas[r.id] !== undefined) continue;
      out.push(r);
      if (out.length >= limite) break;
    }
    if (rows.length < PAGINA_VARREDURA) break;
  }
  return out;
}
