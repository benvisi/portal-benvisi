// Overnight orchestration of the product-image pipeline (pure: every effect is injected).
//
// One invocation = one processing window (see JANELAS_PADRAO). Inside it, sequential
// `pipeline --persist` batches run until the window closes, the work runs out, the AI budget
// is spent and the publication backlog is drained, or something systemic fails.
//
// Time model (all instants are epoch milliseconds):
//   D = window end. All work should be finished by D.
//   A = D - reserve. ADMISSION deadline: after A no new unit of work is admitted. Every worker
//       stage inherits it (WORKER_DEADLINE_EPOCH_MS, see runtime.mjs) and checks it before each
//       candidate / item / round, so work in flight finishes and nothing new starts.
//   H = D + hung-process grace. Last-resort watchdog: only a batch that is STILL running at H
//       (a hung process) is terminated, with its process tree. Never part of normal operation.
// A batch is only started when at least `minLoteMin` minutes remain before A.

export const NOTURNO_VERSAO = 1;

export const JANELAS_PADRAO = Object.freeze([
  Object.freeze({ id: 1, inicio: "23:30", fim: "01:45", exigeEstoque: true, exigeBackup: false }),
  Object.freeze({ id: 2, inicio: "02:05", fim: "08:30", exigeEstoque: true, exigeBackup: true }),
]);

export const PADROES = Object.freeze({
  reservaMin: 5, // A = D - reserve: room for the units of work already admitted
  minLoteMin: 6, // do not start a batch with less than this before A
  travadoMin: 10, // watchdog H = D + this (must stay below the 02:00 backup)
  pollMs: 60_000, // precondition re-check interval
  pausaMs: 5_000, // between healthy batches
  pausaSemProgressoMs: 60_000,
  bloqueioEsperaMs: 120_000, // another worker run holds a lock
  maxBloqueios: 5,
  maxSemProgresso: 2,
  loteMax: 25, // candidates per batch (one lote round)
  segPorCandidato: 120, // initial per-candidate estimate; refined from observed batches
  publicacoesPorLote: 20, // the publication cap per invocation stays; batches repeat instead
  toleranciaTarefaMs: 120_000,
  estoqueInicio: "22:55", // final scheduled start of the inventory sync
  backupInicio: "02:00",
  tarefaEstoque: "\\Portal Benvisi - Sincronização de Estoque",
  tarefaBackup: "\\Portal Benvisi - Production Backup",
});

const MIN = 60_000;
const DIA = 86_400_000;

// ---------------------------------------------------------------------------
// Clock arithmetic (fixed UTC offset in minutes, e.g. -240 for Manaus; no DST)
// ---------------------------------------------------------------------------

export function parseHHMM(texto) {
  const m = /^(\d{1,2}):(\d{2})$/.exec(String(texto));
  const h = m ? Number(m[1]) : NaN;
  const min = m ? Number(m[2]) : NaN;
  if (!m || h > 23 || min > 59) throw new Error(`horário inválido "${texto}" (use HH:MM)`);
  return h * 60 + min;
}

const inicioDoDia = (ms, off) => Math.floor((ms + off * MIN) / DIA) * DIA - off * MIN;
export const dataLocal = (ms, off) => new Date(ms + off * MIN).toISOString().slice(0, 10);

function ocorrenciasDaJanela(janela, ms, off, dias) {
  const ini = parseHHMM(janela.inicio);
  const dur = ((parseHHMM(janela.fim) - ini + 1440) % 1440 || 1440) * MIN;
  return dias.map((d) => {
    const inicioMs = inicioDoDia(ms, off) + d * DIA + ini * MIN;
    return { janela, inicioMs, fimMs: inicioMs + dur };
  });
}

const rotuloDaJanela = (o, off) => ({
  ...o,
  chave: `${dataLocal(o.inicioMs, off)}-j${o.janela.id}`,
});

/** The window `ms` falls in, or null. Windows may cross midnight. */
export function janelaVigente(ms, janelas, off) {
  for (const j of janelas)
    for (const o of ocorrenciasDaJanela(j, ms, off, [-1, 0]))
      if (o.inicioMs <= ms && ms < o.fimMs) return rotuloDaJanela(o, off);
  return null;
}

/** The next window that starts after `ms`. */
export function proximaJanela(ms, janelas, off) {
  const todas = janelas.flatMap((j) => ocorrenciasDaJanela(j, ms, off, [0, 1, 2]));
  const seguinte = todas.filter((o) => o.inicioMs > ms).sort((a, b) => a.inicioMs - b.inicioMs)[0];
  return seguinte ? rotuloDaJanela(seguinte, off) : null;
}

/** The latest occurrence of a daily HH:MM that is not after `ms`. */
export function ultimaOcorrencia(ms, hhmm, off) {
  const hoje = inicioDoDia(ms, off) + parseHHMM(hhmm) * MIN;
  return hoje <= ms ? hoje : hoje - DIA;
}

// ---------------------------------------------------------------------------
// Preconditions: scheduled tasks that must have completed (fail closed)
// ---------------------------------------------------------------------------

/**
 * @param info {encontrada, estado, ultimoResultado, ultimaExecucaoMs} from the task scheduler
 * @param desdeMs the scheduled start the task must have run at or after
 * @returns {{estado: "ok"|"aguardar"|"falha"|"indeterminado", motivo?: string}}
 */
export function avaliarTarefa(info, desdeMs, toleranciaMs = 0) {
  if (!info || info.encontrada !== true)
    return { estado: "indeterminado", motivo: "tarefa agendada não encontrada ou ilegível" };
  const estado = String(info.estado);
  if (estado === "Running") return { estado: "aguardar", motivo: "tarefa em execução" };
  if (estado === "Queued") return { estado: "aguardar", motivo: "tarefa na fila" };
  if (estado === "Disabled") return { estado: "falha", motivo: "tarefa desabilitada" };
  if (estado !== "Ready")
    return { estado: "indeterminado", motivo: `estado da tarefa não reconhecido (${estado})` };
  const ultima = info.ultimaExecucaoMs;
  if (!Number.isFinite(ultima) || ultima < desdeMs - toleranciaMs)
    return {
      estado: "aguardar",
      motivo: `ainda não executou desde ${new Date(desdeMs).toISOString()}`,
    };
  if (info.ultimoResultado === 0) return { estado: "ok" };
  const codigo = Number.isFinite(info.ultimoResultado)
    ? `0x${(Number(info.ultimoResultado) >>> 0).toString(16)}`
    : "desconhecido";
  return { estado: "falha", motivo: `última execução terminou com resultado ${codigo}` };
}

// ---------------------------------------------------------------------------
// Batch sizing and classification
// ---------------------------------------------------------------------------

/** Candidates for the next batch, from the time left before the admission deadline. */
export function dimensionarLote({ restanteMs, segPorCandidato, loteMax }) {
  const n = Math.floor(((restanteMs / 1000) * 0.8) / segPorCandidato);
  return Math.max(1, Math.min(loteMax, n));
}

/** Smoothed seconds per scored candidate, from an observed batch. */
export function atualizarEstimativa(atual, { duracaoS, chamadas }) {
  if (!(chamadas >= 3) || !(duracaoS > 0)) return atual;
  return Math.min(900, Math.max(20, Math.round(0.5 * atual + 0.5 * (duracaoS / chamadas))));
}

function contadoresDoLote(resumo) {
  const e = resumo?.etapas ?? {};
  return {
    adquiridos: e.aquisicao?.adquiridos ?? 0,
    chamadas: e.pontuacao?.chamadas ?? 0,
    pontuados: e.pontuacao?.pontuados ?? 0,
    aprovadas: e.aprovacao?.aprovadas ?? 0,
    filaPublicacao: e.publicacao?.fila ?? 0,
    publicacoesProcessadas: e.publicacao?.processadas ?? 0,
    publicadas: e.publicacao?.ativadas ?? 0,
    falhasPublicacao: e.publicacao?.falhas ?? 0,
  };
}

const SISTEMICOS = ["falha_configuracao", "falha_sistemica", "erro"];
// Pipeline stop codes about reaching the storefront: the window may keep draining approvals and
// publications (no acquisition) before it ends as a failure.
const AQUISICAO_SISTEMICA = ["falha_sistemica_aquisicao", "site_bloqueado"];

/**
 * Approved images may still be waiting for publication: another batch has work to do.
 * `fila` is capped by the batch limit, so a full queue (or a batch cut short before processing the
 * whole queue) means more may remain; a smaller queue was fully listed and processed already.
 * Individual failures do not abandon the rest of the queue as long as the batch published something
 * (each publication keeps its own bounded retry counter); a batch that only failed stops the drain.
 */
const haFilaDePublicacao = (c, publicacoesPorLote) =>
  c.publicacoesProcessadas > 0 &&
  (c.publicadas > 0 || c.falhasPublicacao === 0) &&
  (c.filaPublicacao >= publicacoesPorLote || c.publicacoesProcessadas < c.filaPublicacao);

/**
 * After a batch that failed ONLY because the storefront could not be reached, the approval and
 * publication backlog is still processable without touching the site. Pure.
 */
export function deveDrenar({ resumo, publicacoesPorLote }) {
  if (resumo?.resultado !== "falha_sistemica") return false;
  if (!AQUISICAO_SISTEMICA.includes(resumo.codigoParada)) return false;
  return haFilaDePublicacao(contadoresDoLote(resumo), publicacoesPorLote);
}

/**
 * What to do after a batch. Pure.
 * @returns {{continuar: boolean, fim?: {resultado, motivo}, progresso: boolean, bloqueado?: boolean}}
 */
export function decidirLote({ resumo, forcado, publicacoesPorLote }) {
  if (forcado)
    return {
      continuar: false,
      progresso: false,
      fim: { resultado: "falha", motivo: "pipeline_encerrado_a_forca" },
    };
  if (!resumo)
    return {
      continuar: false,
      progresso: false,
      fim: { resultado: "falha", motivo: "pipeline_sem_resumo" },
    };
  const c = contadoresDoLote(resumo);
  const progresso = c.adquiridos + c.pontuados + c.aprovadas + c.publicadas > 0;
  const codigo = resumo.codigoParada ?? null;
  if (SISTEMICOS.includes(resumo.resultado))
    return {
      continuar: false,
      progresso,
      fim: { resultado: "falha", motivo: `pipeline_${codigo ?? resumo.resultado}` },
    };
  if (resumo.resultado === "bloqueado")
    return { continuar: true, progresso: false, bloqueado: true };
  if (resumo.resultado === "previa")
    return {
      continuar: false,
      progresso,
      fim: { resultado: "falha", motivo: "pipeline_previa_inesperada" },
    };
  if (resumo.resultado === "sucesso_sem_trabalho")
    return { continuar: false, progresso, fim: { resultado: "sucesso", motivo: "sem_trabalho" } };
  if (codigo === "interrompido")
    return { continuar: false, progresso, fim: { resultado: "atencao", motivo: "interrompido" } };

  const maisPublicacoes =
    c.filaPublicacao >= publicacoesPorLote &&
    c.publicacoesProcessadas > 0 &&
    c.falhasPublicacao === 0;
  if (codigo === "orcamento_ia_esgotado") {
    // Scoring is over for this budget day; only the eligible publication backlog is drained.
    if (!maisPublicacoes)
      return {
        continuar: false,
        progresso,
        fim: { resultado: "sucesso", motivo: "orcamento_esgotado" },
      };
    return { continuar: true, progresso };
  }
  if (resumo.etapas?.aquisicao?.codigo === "sem_elegiveis" && !maisPublicacoes)
    return { continuar: false, progresso, fim: { resultado: "sucesso", motivo: "sem_trabalho" } };
  return { continuar: true, progresso };
}

// ---------------------------------------------------------------------------
// The window
// ---------------------------------------------------------------------------

const iso = (ms) => new Date(ms).toISOString();

/**
 * @param cfg {persist, janelas, offsetMin, ...PADROES overrides}
 * @param deps {
 *   now(), sleep(ms), uuid(), log(msg),
 *   statusTarefa(nomeCompleto): Promise<{encontrada, estado, ultimoResultado, ultimaExecucaoMs}>,
 *   adquirirLock(): {ok, holder?, release()},
 *   executarPipeline({args, deadlineMs, watchdogMs}): Promise<{exitCode, resumo|null, forcado}>,
 *   gravar(resumo): void }
 * @returns the window summary (written through deps.gravar as it progresses)
 */
export async function executarJanela(cfgEntrada, deps) {
  const cfg = { ...PADROES, janelas: JANELAS_PADRAO, offsetMin: 0, ...cfgEntrada };
  const t0 = deps.now();
  const vig = janelaVigente(t0, cfg.janelas, cfg.offsetMin);
  const base = {
    versao: NOTURNO_VERSAO,
    execucaoId: deps.uuid(),
    modo: "persist",
    inicio: iso(t0),
    rotuloPedido: cfg.rotulo ?? null,
  };
  if (!vig) {
    deps.log("fora das janelas de processamento; nada a fazer");
    return {
      ...base,
      resultado: "fora_da_janela",
      motivoFim: "fora_da_janela",
      precisaAtencao: false,
      proximaJanela: proximaJanela(t0, cfg.janelas, cfg.offsetMin),
    };
  }
  const lock = deps.adquirirLock();
  if (!lock.ok) {
    deps.log(`outra execução noturna em andamento (pid ${lock.holder?.pid ?? "?"}); ignorada`);
    return {
      ...base,
      resultado: "execucao_sobreposta",
      motivoFim: "execucao_sobreposta",
      precisaAtencao: false,
    };
  }

  // Heartbeat pings only for an admitted run started by its own scheduled task: the trigger label
  // must match the window the clock is actually in (a late or duplicated trigger never pings).
  const monitorar = Boolean(cfg.monitorar === true && deps.monitor && cfg.rotulo === vig.janela.id);
  if (cfg.monitorar === true && !monitorar)
    deps.log(
      `monitoramento desativado: gatilho da janela ${cfg.rotulo ?? "?"} fora da janela ${vig.janela.id}`,
    );
  let iniciando = null;

  const D = vig.fimMs;
  const A = D - cfg.reservaMin * MIN;
  const H = D + cfg.travadoMin * MIN;
  const ultimoLoteAdmitidoMs = A - cfg.minLoteMin * MIN;
  const resumo = {
    ...base,
    janela: {
      chave: vig.chave,
      id: vig.janela.id,
      inicio: iso(vig.inicioMs),
      fim: iso(D),
      admissaoAte: iso(A),
      watchdogAte: iso(H),
    },
    fim: null,
    duracaoS: null,
    estado: "em_execucao",
    resultado: null,
    motivoFim: null,
    precisaAtencao: false,
    monitorado: monitorar,
    precondicoes: { esperaS: 0, ultimo: {} },
    estimativaSegPorCandidato: cfg.segPorCandidato,
    lotes: [],
    totais: { adquiridos: 0, pontuados: 0, aprovadas: 0, publicadas: 0, falhasPublicacao: 0 },
    orcamentoIa: null,
    proximaJanela: proximaJanela(t0, cfg.janelas, cfg.offsetMin),
  };
  const gravar = () => {
    try {
      deps.gravar(resumo);
    } catch (e) {
      deps.log(`falha ao gravar o resumo: ${e?.message ?? e}`);
    }
  };
  const encerrar = (resultado, motivo) => {
    const agora = deps.now();
    Object.assign(resumo, {
      fim: iso(agora),
      duracaoS: Math.round((agora - t0) / 1000),
      estado: "concluida",
      resultado,
      motivoFim: motivo,
      precisaAtencao: resultado === "falha" || resultado === "atencao",
    });
    gravar();
    deps.log(`janela ${vig.chave} encerrada: ${resultado} (${motivo})`);
    return resumo;
  };

  const exigidas = [];
  if (vig.janela.exigeEstoque)
    exigidas.push({
      nome: "estoque",
      tarefa: cfg.tarefaEstoque,
      inicio: cfg.estoqueInicio,
    });
  if (vig.janela.exigeBackup)
    exigidas.push({ nome: "backup", tarefa: cfg.tarefaBackup, inicio: cfg.backupInicio });

  async function verificar() {
    const agora = deps.now();
    const itens = {};
    let ok = true;
    for (const x of exigidas) {
      let aval;
      try {
        const info = await deps.statusTarefa(x.tarefa);
        aval = avaliarTarefa(
          info,
          ultimaOcorrencia(agora, x.inicio, cfg.offsetMin),
          cfg.toleranciaTarefaMs,
        );
      } catch (e) {
        aval = {
          estado: "indeterminado",
          motivo: `consulta falhou: ${String(e?.message ?? e).slice(0, 200)}`,
        };
      }
      itens[x.nome] = aval;
      if (aval.estado !== "ok") ok = false;
    }
    resumo.precondicoes.ultimo = itens;
    return { ok, itens };
  }

  // Waits (re-checking) until every required task is verified, or no batch could start anymore.
  async function garantirPrecondicoes() {
    const inicioEspera = deps.now();
    let anterior = "";
    for (;;) {
      const v = await verificar();
      const contarEspera = () => {
        resumo.precondicoes.esperaS += Math.round((deps.now() - inicioEspera) / 1000);
      };
      if (v.ok) {
        contarEspera();
        return { ok: true };
      }
      const texto = Object.entries(v.itens)
        .filter(([, a]) => a.estado !== "ok")
        .map(([n, a]) => `${n}: ${a.estado} (${a.motivo})`)
        .join("; ");
      if (texto !== anterior) deps.log(`aguardando pré-condições — ${texto}`);
      anterior = texto;
      if (deps.now() + cfg.pollMs > ultimoLoteAdmitidoMs) {
        const estados = Object.values(v.itens).map((a) => a.estado);
        const motivo = estados.includes("indeterminado")
          ? "precondicao_indeterminada"
          : estados.includes("falha")
            ? "precondicao_falhou"
            : "precondicao_atrasada";
        contarEspera();
        return { ok: false, motivo };
      }
      gravar();
      await deps.sleep(cfg.pollMs);
    }
  }

  let estimativa = cfg.segPorCandidato;
  let drenagem = null; // {motivo}: acquisition failed; only approval + publication continue
  let bloqueios = 0;
  let semProgresso = 0;
  try {
    deps.log(
      `janela ${vig.chave}: ${iso(vig.inicioMs)} → ${iso(D)}; admissão até ${iso(A)}; watchdog ${iso(H)}`,
    );
    gravar();
    if (monitorar) iniciando = deps.monitor.iniciar(resumo); // fire-and-forget; never throws
    for (;;) {
      if (deps.now() >= ultimoLoteAdmitidoMs) return encerrar("sucesso", "janela_encerrada");
      const pre = await garantirPrecondicoes();
      if (!pre.ok) return encerrar("falha", pre.motivo);
      const agora = deps.now();
      if (agora >= ultimoLoteAdmitidoMs) return encerrar("sucesso", "janela_encerrada");

      const n = dimensionarLote({
        restanteMs: A - agora,
        segPorCandidato: estimativa,
        loteMax: cfg.loteMax,
      });
      const maxMinutos = Math.min(600, Math.max(5, Math.floor((D - agora) / MIN)));
      const args = {
        maxCandidatos: n,
        maxChamadas: n,
        maxMinutos,
        maxPublicacoes: cfg.publicacoesPorLote,
        ...(drenagem ? { semAquisicao: true } : {}),
      };
      deps.log(`lote ${resumo.lotes.length + 1}: ${JSON.stringify(args)}`);
      const r = await deps.executarPipeline({ args, deadlineMs: A, watchdogMs: H });
      const fimLote = deps.now();
      const s = r.resumo ?? null;
      const contadores = contadoresDoLote(s);
      const decisao = decidirLote({
        resumo: s,
        forcado: r.forcado === true,
        publicacoesPorLote: cfg.publicacoesPorLote,
      });
      resumo.lotes.push({
        n: resumo.lotes.length + 1,
        inicio: iso(agora),
        fim: iso(fimLote),
        duracaoS: Math.round((fimLote - agora) / 1000),
        args,
        exitCode: r.exitCode ?? null,
        forcado: r.forcado === true,
        pipelineExecucaoId: s?.execucaoId ?? null,
        resultado: s?.resultado ?? null,
        codigoParada: s?.codigoParada ?? null,
        precisaAtencao: s?.precisaAtencao ?? null,
        alertas: (s?.alertas ?? []).map((a) => a.codigo),
        contadores,
        decisao: decisao.fim
          ? `fim:${decisao.fim.motivo}`
          : decisao.bloqueado
            ? "bloqueado"
            : "continuar",
      });
      for (const k of ["adquiridos", "pontuados", "aprovadas", "publicadas", "falhasPublicacao"])
        resumo.totais[k] += contadores[k] ?? 0;
      if (s?.orcamentoIa) resumo.orcamentoIa = s.orcamentoIa.depois ?? s.orcamentoIa.antes ?? null;
      estimativa = atualizarEstimativa(estimativa, {
        duracaoS: (fimLote - agora) / 1000,
        chamadas: contadores.chamadas,
      });
      resumo.estimativaSegPorCandidato = estimativa;
      gravar();

      if (!drenagem && deveDrenar({ resumo: s, publicacoesPorLote: cfg.publicacoesPorLote })) {
        // The storefront is unreachable but approved images are waiting: keep publishing them, then
        // end the window as the failure it is (monitoring still alerts).
        drenagem = { motivo: decisao.fim.motivo };
        resumo.drenagem = { motivo: drenagem.motivo, lotes: 0 };
        deps.log(
          `aquisição falhou (${drenagem.motivo}); drenando aprovação e publicação sem adquirir`,
        );
        bloqueios = 0;
        await deps.sleep(cfg.pausaMs);
        continue;
      }
      if (drenagem) {
        resumo.drenagem.lotes += 1;
        // A new failure ends the window with its own reason; otherwise keep draining while it progresses.
        if (decisao.fim?.resultado === "falha") return encerrar("falha", decisao.fim.motivo);
        const maisFila = haFilaDePublicacao(contadores, cfg.publicacoesPorLote);
        if (decisao.fim || decisao.bloqueado || !decisao.progresso || !maisFila)
          return encerrar("falha", drenagem.motivo);
        await deps.sleep(cfg.pausaMs);
        continue;
      }
      if (decisao.fim) return encerrar(decisao.fim.resultado, decisao.fim.motivo);
      if (decisao.bloqueado) {
        bloqueios += 1;
        if (bloqueios >= cfg.maxBloqueios) return encerrar("falha", "pipeline_bloqueado");
        await deps.sleep(cfg.bloqueioEsperaMs);
        continue;
      }
      bloqueios = 0;
      semProgresso = decisao.progresso ? 0 : semProgresso + 1;
      if (semProgresso >= cfg.maxSemProgresso) return encerrar("atencao", "sem_progresso");
      await deps.sleep(decisao.progresso ? cfg.pausaMs : cfg.pausaSemProgressoMs);
    }
  } catch (e) {
    resumo.erro = String(e?.message ?? e).slice(0, 500);
    return encerrar("falha", "erro_inesperado");
  } finally {
    lock.release();
    if (monitorar) {
      // After the window has ended and the lock is free: bounded, and never changes the outcome.
      try {
        await iniciando;
        await deps.monitor.concluir(resumo);
      } catch {
        deps.log("monitoramento: erro ignorado");
      }
    }
  }
}

/** Process exit code: 0 = nothing for a person to fix (ignored triggers included). */
export const codigoSaidaNoturno = (resumo) => (resumo.precisaAtencao ? 1 : 0);
