// Optional Healthchecks.io heartbeat for the overnight windows (dead-man's switch).
//
// One secret ping URL per window (HEALTHCHECKS_PING_URL_JANELA_1 / _2, supplied through the
// DPAPI configuration like every other secret). The ping URL is a bearer token: it is never logged,
// never put in a summary or error text, and never sent anywhere but its own host.
//
// Signals: /start when an admitted scheduled window begins, plain ping for a normal terminal
// outcome (including "no work" and "budget exhausted"), /fail for a failure. A process killed
// without a chance to report is detected by Healthchecks itself (start without completion).
// Monitoring is best effort: bounded timeouts and retries, never throws, never delays the window
// (the start ping is fire-and-forget; the final one runs after the window has ended).

import { ocultarSegredos } from "./notificacoes.mjs";

export const VARIAVEIS_PING = Object.freeze({
  1: "HEALTHCHECKS_PING_URL_JANELA_1",
  2: "HEALTHCHECKS_PING_URL_JANELA_2",
});

const MAX_CORPO = 1500;
const TIMEOUT_MS = 10_000;
const TENTATIVAS = 3;
const ESPERA_MS = 2_000;

/** @returns {{url: string} | {problema: string}} the normalized base URL, or why it is unusable */
export function lerUrlPing(valor) {
  const texto = String(valor ?? "").trim();
  if (!texto) return { problema: "ausente" };
  let u;
  try {
    u = new URL(texto);
  } catch {
    return { problema: "não é uma URL válida" };
  }
  if (u.protocol !== "https:") return { problema: "precisa ser https" };
  if (u.username || u.password) return { problema: "não pode conter usuário ou senha" };
  if (u.search || u.hash) return { problema: "deve ser a URL de ping sem parâmetros" };
  return { url: u.href.replace(/\/+$/, "") };
}

const MOTIVOS = Object.freeze({
  janela_encerrada: "janela concluída dentro do prazo",
  sem_trabalho: "sem trabalho elegível",
  orcamento_esgotado: "orçamento de IA esgotado; fila de publicação drenada",
  precondicao_atrasada: "pré-condição (estoque/backup) não concluída a tempo",
  precondicao_falhou: "pré-condição (estoque/backup) falhou",
  precondicao_indeterminada: "não foi possível verificar estoque/backup",
  pipeline_encerrado_a_forca: "lote travado e encerrado pelo watchdog",
  pipeline_sem_resumo: "lote terminou sem resumo",
  pipeline_bloqueado: "outra execução do worker manteve o bloqueio",
  sem_progresso: "dois lotes seguidos sem progresso",
  erro_inesperado: "erro inesperado do orquestrador",
  interrompido: "execução interrompida",
});
const textoMotivo = (m) =>
  MOTIVOS[m] ??
  (String(m).startsWith("pipeline_") ? `falha do pipeline (${m.slice(9)})` : String(m));

const limitar = (texto) => ocultarSegredos(texto).slice(0, MAX_CORPO);

/** Pure: which signal a finished window sends, and its concise pt-BR body. */
export function classificarJanela(resumo) {
  const sinal = resumo.resultado === "sucesso" ? "success" : "fail";
  const t = resumo.totais ?? {};
  const linhas = [
    `Janela ${resumo.janela?.chave ?? "?"}: ${sinal === "success" ? "concluída" : "FALHA"} — ${textoMotivo(resumo.motivoFim)}`,
    `Início ${resumo.inicio} · fim ${resumo.fim ?? "?"}`,
    `Lotes ${resumo.lotes?.length ?? 0}; adquiridos ${t.adquiridos ?? 0}; pontuados ${t.pontuados ?? 0}; ` +
      `aprovadas ${t.aprovadas ?? 0}; publicadas ${t.publicadas ?? 0}; falhas de publicação ${t.falhasPublicacao ?? 0}`,
  ];
  if (resumo.orcamentoIa?.estado) linhas.push(`Orçamento de IA: ${resumo.orcamentoIa.estado}`);
  if (sinal === "fail") {
    for (const [nome, a] of Object.entries(resumo.precondicoes?.ultimo ?? {}))
      if (a.estado !== "ok") linhas.push(`Pré-condição ${nome}: ${a.estado} (${a.motivo ?? "?"})`);
    if (resumo.erro) linhas.push(`Erro: ${resumo.erro}`);
  }
  return { sinal, corpo: limitar(linhas.join("\n")) };
}

/**
 * @param opts {env, fetchFn, sleep, log, timeoutMs, tentativas, esperaMs}
 * Never throws and never logs a URL: log lines are fixed phrases plus a short cause.
 */
export function criarMonitor({
  env = process.env,
  fetchFn = globalThis.fetch,
  sleep = (ms) => new Promise((r) => setTimeout(r, ms)),
  log = () => {},
  timeoutMs = TIMEOUT_MS,
  tentativas = TENTATIVAS,
  esperaMs = ESPERA_MS,
} = {}) {
  const base = (janelaId) => {
    const nome = VARIAVEIS_PING[janelaId];
    if (!nome) return { problema: "janela desconhecida" };
    return lerUrlPing(env[nome]);
  };

  async function enviar(janelaId, sufixo, corpo, rid) {
    const b = base(janelaId);
    const rotulo = sufixo ? sufixo.slice(1) : "success";
    if (!b.url) {
      log(`monitoramento: ping ${rotulo} não enviado (URL ${b.problema})`);
      return false;
    }
    const alvo = `${b.url}${sufixo}?rid=${encodeURIComponent(rid)}`;
    let causa = "rede";
    for (let i = 1; i <= tentativas; i += 1) {
      const ac = new AbortController();
      const timer = setTimeout(() => ac.abort(), timeoutMs);
      try {
        const r = await fetchFn(alvo, {
          method: "POST",
          body: corpo,
          headers: { "content-type": "text/plain; charset=utf-8" },
          redirect: "manual",
          signal: ac.signal,
        });
        if (r.status >= 200 && r.status < 300) {
          log(`monitoramento: ping ${rotulo} enviado`);
          return true;
        }
        causa = `HTTP ${r.status}`;
        if (r.status !== 429 && r.status < 500) break; // a rejected URL will not improve by retrying
      } catch (e) {
        causa = e?.name === "AbortError" ? "tempo esgotado" : "rede"; // never the message: it may echo the URL
      } finally {
        clearTimeout(timer);
      }
      if (i < tentativas) await sleep(esperaMs);
    }
    log(`monitoramento: ping ${rotulo} falhou (${causa}); a janela segue normalmente`);
    return false;
  }

  const seguro =
    (fn) =>
    async (...a) => {
      try {
        return await fn(...a);
      } catch {
        log("monitoramento: erro interno ignorado");
        return false;
      }
    };

  return {
    ativoPara: (janelaId) => Boolean(base(janelaId).url),
    iniciar: seguro((resumo) =>
      enviar(
        resumo.janela.id,
        "/start",
        limitar(
          `Janela ${resumo.janela.chave} iniciada; admissão até ${resumo.janela.admissaoAte}`,
        ),
        resumo.execucaoId,
      ),
    ),
    concluir: seguro((resumo) => {
      const { sinal, corpo } = classificarJanela(resumo);
      return enviar(resumo.janela.id, sinal === "fail" ? "/fail" : "", corpo, resumo.execucaoId);
    }),
    interromper: seguro((resumo, motivo) =>
      enviar(
        resumo.janela.id,
        "/fail",
        limitar(`Janela ${resumo.janela.chave}: FALHA — execução interrompida (${motivo})`),
        resumo.execucaoId,
      ),
    ),
  };
}
