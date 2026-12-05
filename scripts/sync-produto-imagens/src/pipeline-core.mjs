// Product-image pipeline orchestration (pure: every effect is an injected dependency).
//
// Order: compatibility check -> locks -> acquisition + scoring (lote.mjs) ->
// automatic approval sweep (database RPC) -> publication (publish.mjs) -> summary.
// The three stages are independent: approval and publication work on what is already in the
// database, so an acquisition failure (site, credits, unexpected error) is still reported as the
// run's outcome but never strands approval or publication work.
// Business rules stay where they already live: selection/acquisition/scoring in
// lote.mjs and score.mjs, approval eligibility in aprovar_candidato_imagem_automatico,
// publication in publish.mjs. This module only sequences them, enforces the
// run limits and classifies the outcome.

export const RESUMO_VERSAO = 1;

/** Execution outcome, for logs and (later) exception e-mails. */
export const RESULTADO = Object.freeze({
  SUCESSO: "sucesso", // work done, no limit or failure reached
  SEM_TRABALHO: "sucesso_sem_trabalho", // empty eligible queue, nothing to publish
  PARCIAL: "parcial", // stopped by a run limit or the daily cap; resumes next run
  BLOQUEADO: "bloqueado", // another lote/publicar/pipeline run holds a lock; nothing done
  FALHA_CONFIGURACAO: "falha_configuracao", // required migration absent; nothing done
  FALHA_SISTEMICA: "falha_sistemica", // site, credits or publication run failure
  ERRO: "erro", // unexpected error
  PREVIA: "previa", // read-only preview
});

// lote.mjs stop codes that mean "the environment is broken", not "work ran out". They fail the
// run (monitoring, exception e-mail) but approval and publication still run first.
export const LOTE_SISTEMICO = Object.freeze([
  "falha_sistemica_aquisicao",
  "site_bloqueado",
  "creditos_anthropic",
  "erro",
]);
// Subset that is about reaching the storefront: the orchestrator may keep draining the
// approval/publication backlog (no acquisition) after one of these.
export const LOTE_AQUISICAO_SISTEMICA = Object.freeze([
  "falha_sistemica_aquisicao",
  "site_bloqueado",
]);
// Reaching the AI spending limit is normal operation, like the paid-call cap: scoring stops,
// but approval of this run's candidates and publication of approved images still run.
export const ORCAMENTO_ESGOTADO = "orcamento_ia_esgotado";
// Ledger/configuration/estimate problem: paid scoring is stopped and an operational alert is
// raised, but approval and publication (no AI spend) still run.
export const ORCAMENTO_FALHA = "orcamento_ia_falha";
const LOTE_LIMITE = ["limite_chamadas", "tempo_limite", ORCAMENTO_ESGOTADO];

// Alerts that describe normal operation (limits doing their job, failures that
// retry on their own, a deliberate stop); everything else marks the run as
// needing attention (exception e-mail, see notificacoes.mjs).
export const ALERTAS_ROTINA = Object.freeze([
  "aprovacao_desativada",
  "aprovacao_desligada_durante_execucao", // kill switch turned off on purpose
  "tempo_limite",
  "limite_chamadas",
  ORCAMENTO_ESGOTADO, // AI spending limit reached: the limit doing its job
  "limite_diario",
  "publicacao_falhas", // retried automatically with backoff (20261103_001)
  "interrompido", // operator stop; the next run resumes
]);

// Refusals from the approval RPC that end the approval step for this run.
const APROVACAO_PARAR = ["LIMITE_DIARIO_ATINGIDO", "APROVACAO_AUTOMATICA_DESATIVADA"];
// Every other refusal is about that candidate only (policy version, category, ineligible image,
// existing publication...): it is remembered so the sweep does not retry it on every run.
export const APROVACAO_RECUSA_DEFINITIVA_HORAS = 6;

const keyDe = (c) => `${c.produto}:${c.cor_codigo}`;

export const LIMITES_PADRAO = Object.freeze({
  maxCandidatos: 10,
  maxChamadas: 20,
  maxMinutos: 120,
  maxPublicacoes: 5,
  maxAprovacoes: 100,
});

export function parsePipelineArgs(argv) {
  const flags = {};
  for (const raw of argv) {
    if (!raw.startsWith("--")) continue;
    const eq = raw.indexOf("=");
    if (eq === -1) flags[raw.slice(2)] = true;
    else flags[raw.slice(2, eq)] = raw.slice(eq + 1);
  }
  const conhecidos = [
    "persist",
    "max-candidatos",
    "max-chamadas",
    "max-minutos",
    "max-publicacoes",
    "max-aprovacoes",
    "sem-aquisicao",
    "resumo-json",
  ];
  for (const k of Object.keys(flags))
    if (!conhecidos.includes(k)) throw new Error(`opção desconhecida: --${k}`);
  if (flags.persist !== undefined && flags.persist !== true)
    throw new Error("--persist não aceita valor");
  if (flags["sem-aquisicao"] !== undefined && flags["sem-aquisicao"] !== true)
    throw new Error("--sem-aquisicao não aceita valor");
  const inteiro = (name, min, max, padrao) => {
    if (flags[name] === undefined) return padrao;
    const n = Number(flags[name]);
    if (!Number.isInteger(n) || n < min || n > max)
      throw new Error(
        `--${name} deve ser um inteiro entre ${min} e ${max} (recebido "${flags[name]}")`,
      );
    return n;
  };
  return {
    persist: flags.persist === true,
    maxCandidatos: inteiro("max-candidatos", 1, 500, LIMITES_PADRAO.maxCandidatos),
    maxChamadas: inteiro("max-chamadas", 0, 500, LIMITES_PADRAO.maxChamadas),
    maxMinutos: inteiro("max-minutos", 5, 600, LIMITES_PADRAO.maxMinutos),
    maxPublicacoes: inteiro("max-publicacoes", 0, 20, LIMITES_PADRAO.maxPublicacoes),
    // Approval sweep bound per run (candidates offered to the approval RPC).
    maxAprovacoes: inteiro("max-aprovacoes", 0, 500, LIMITES_PADRAO.maxAprovacoes),
    // Drain mode: no acquisition and no paid scoring; only approval and publication.
    semAquisicao: flags["sem-aquisicao"] === true,
    // Optional machine-readable copy of the final summary (used by noturno.mjs).
    resumoJson: typeof flags["resumo-json"] === "string" ? flags["resumo-json"] : null,
  };
}

/**
 * Candidates worth offering to the approval RPC: pending, with a STORED automatic verdict
 * (scored by this or any earlier run), high confidence, no policy objections, and no human-review
 * requirement. This is only a cheap pre-filter that keeps hopeless candidates out of the sweep
 * (they would be refused one by one); aprovar_candidato_imagem_automatico stays the authoritative
 * gate and re-checks everything, including the kill switch, policy version, category and daily cap.
 */
export function elegiveisParaAprovacao(rows) {
  return rows.filter((r) => {
    const n = r.scoring_notes;
    return (
      r.status === "pendente" &&
      r.exige_aprovacao_humana !== true &&
      n?.policy?.decision === "auto_approve" &&
      n?.confidence === "high" &&
      Array.isArray(n?.policy?.reasons) &&
      n.policy.reasons.length === 0
    );
  });
}

function etapasVazias() {
  return {
    aquisicao: {
      estado: "nao_executada",
      codigo: null,
      selecionadas: 0,
      adquiridos: 0,
      naoEncontrados: 0,
    },
    pontuacao: { estado: "nao_executada", chamadas: 0, pontuados: 0, semPontuacao: 0 },
    aprovacao: {
      estado: "nao_executada",
      oferecidos: 0,
      aprovadas: 0,
      recuperadas: 0, // approved from earlier executions (not scored by this run)
      recusas: {},
      revisaoHumana: 0,
      publicacoes: [],
    },
    publicacao: {
      estado: "nao_executada",
      codigo: null,
      fila: 0,
      processadas: 0,
      ativadas: 0,
      falhas: 0,
      esgotadas: [],
    },
  };
}

/**
 * @param {object} opts parsePipelineArgs() output
 * @param {object} deps {
 *   now(): number, uuid(): string, log(msg),
 *   verificarCompatibilidade(): {ok, faltando: string[]},
 *   adquirirLocks(): {ok, holder?, release()},
 *   statusAprovacao(): config row,
 *   verificarOrcamento?(): {estado: "ok"|"esgotado"|"falha", causa?, motivo?, status?} (read-only),
 *   previaLote(opts): lote summary, previaPublicacao(): {fila},
 *   executarLote({limit, maxChamadas, maxMinutos}): lote summary,
 *   listarAprovaveis({limite}): pending candidate rows with a stored verdict (any execution),
 *   registrarRecusa?(candidato, codigo): remembers a refusal about that candidate only,
 *   prazoAdmissao?: epoch ms after which no new work starts (window deadline),
 *   aprovar(id): {ok, publicacaoId?, codigo?},
 *   executarPublicacao({limit, maxMinutos}): publish summary,
 *   listarPublicacoesEsgotadas(): [{publicacaoId, produto, corCodigo, tentativas,
 *     ultimoErro, falhaPermanenteEm}] }
 */
export async function executarPipeline(opts, deps) {
  const t0 = deps.now();
  const prazo = t0 + opts.maxMinutos * 60_000;
  const minutosRestantes = () => Math.floor((prazo - deps.now()) / 60_000);
  const resumo = {
    versao: RESUMO_VERSAO,
    execucaoId: deps.uuid(),
    modo: opts.persist ? "persist" : "previa",
    inicio: new Date(t0).toISOString(),
    fim: null,
    duracaoS: null,
    resultado: null,
    codigoParada: null,
    precisaAtencao: false,
    limites: {
      maxCandidatos: opts.maxCandidatos,
      maxChamadas: opts.maxChamadas,
      maxMinutos: opts.maxMinutos,
      maxPublicacoes: opts.maxPublicacoes,
      maxAprovacoes: opts.maxAprovacoes,
      semAquisicao: opts.semAquisicao === true,
    },
    compatibilidade: null,
    aprovacaoConfig: null,
    orcamentoIa: null,
    etapas: etapasVazias(),
    alertas: [],
  };
  // Best effort and read-only: the summary reports where the AI budget stands.
  const lerOrcamento = async () => {
    if (!deps.verificarOrcamento) return null;
    try {
      return await deps.verificarOrcamento();
    } catch (e) {
      return { estado: "falha", causa: "erro", motivo: String(e?.message ?? e).slice(0, 300) };
    }
  };
  const alerta = (codigo, mensagem) => resumo.alertas.push({ codigo, mensagem });
  const finalizar = (resultado, codigoParada) => {
    resumo.resultado = resultado;
    resumo.codigoParada = codigoParada;
    const fim = deps.now();
    resumo.fim = new Date(fim).toISOString();
    resumo.duracaoS = Math.round((fim - t0) / 1000);
    resumo.precisaAtencao =
      [RESULTADO.FALHA_CONFIGURACAO, RESULTADO.FALHA_SISTEMICA, RESULTADO.ERRO].includes(
        resultado,
      ) || resumo.alertas.some((a) => !ALERTAS_ROTINA.includes(a.codigo));
    return resumo;
  };

  // 1. Migration compatibility (read-only), before anything else.
  resumo.compatibilidade = await deps.verificarCompatibilidade();
  if (!resumo.compatibilidade.ok) {
    alerta(
      "migracao_ausente",
      `migrações 20261201_001/002/003 ausentes ou desatualizadas: ${resumo.compatibilidade.faltando.join(", ")}`,
    );
    return finalizar(RESULTADO.FALHA_CONFIGURACAO, "migracao_ausente");
  }
  resumo.aprovacaoConfig = await deps.statusAprovacao();
  const orcamentoAntes = await lerOrcamento();
  resumo.orcamentoIa = orcamentoAntes ? { antes: orcamentoAntes, depois: null } : null;

  // Read-only preview: what the next run would look at. No locks, no writes.
  if (!opts.persist) {
    const lote = await deps.previaLote({ limit: opts.maxCandidatos });
    resumo.etapas.aquisicao = {
      ...resumo.etapas.aquisicao,
      estado: "previa",
      codigo: lote.codigo,
      selecionadas: lote.selecionadas ?? 0,
    };
    const pub = await deps.previaPublicacao();
    resumo.etapas.publicacao = { ...resumo.etapas.publicacao, estado: "previa", fila: pub.fila };
    resumo.etapas.aprovacao.estado = resumo.aprovacaoConfig.habilitada ? "previa" : "desativada";
    return finalizar(RESULTADO.PREVIA, "previa");
  }

  // 2. Locks: one run at a time, including standalone lote/publicar runs.
  const locks = await deps.adquirirLocks();
  if (!locks.ok) {
    alerta("execucao_sobreposta", `outra execução em andamento (pid ${locks.holder?.pid ?? "?"})`);
    const r = finalizar(RESULTADO.BLOQUEADO, "execucao_sobreposta");
    r.precisaAtencao = false; // expected when runs overlap; the next run catches up
    return r;
  }

  try {
    // 3. Acquisition + scoring. Nothing is acquired when the AI budget is already spent or
    // unusable: it could not be scored, and publication does not need it.
    const orcamentoBloqueado = orcamentoAntes && orcamentoAntes.estado !== "ok";
    const lote = opts.semAquisicao
      ? {
          // Drain mode: approval and publication only (used after an acquisition failure).
          codigo: "aquisicao_desativada",
          motivo: "somente aprovação e publicação",
          selecionadas: 0,
          adquiridos: 0,
          naoEncontrados: 0,
          prontos: 0,
          semPontuacao: 0,
          chamadas: 0,
          pontuados: [],
        }
      : orcamentoBloqueado
        ? {
            codigo: orcamentoAntes.estado === "esgotado" ? ORCAMENTO_ESGOTADO : ORCAMENTO_FALHA,
            motivo: orcamentoAntes.motivo,
            selecionadas: 0,
            adquiridos: 0,
            naoEncontrados: 0,
            prontos: 0,
            semPontuacao: 0,
            chamadas: 0,
            pontuados: [],
          }
        : await deps.executarLote({
            limit: opts.maxCandidatos,
            maxChamadas: opts.maxChamadas,
            maxMinutos: Math.max(1, minutosRestantes()),
          });
    resumo.etapas.aquisicao = {
      estado: opts.semAquisicao ? "desativada" : "executada",
      codigo: lote.codigo,
      selecionadas: lote.selecionadas ?? 0,
      adquiridos: lote.adquiridos ?? 0,
      naoEncontrados: lote.naoEncontrados ?? 0,
    };
    resumo.etapas.pontuacao = {
      estado: opts.semAquisicao ? "desativada" : "executada",
      chamadas: lote.chamadas ?? 0,
      pontuados: lote.prontos ?? 0,
      semPontuacao: lote.semPontuacao ?? 0,
    };
    if (lote.codigo === "bloqueado") {
      alerta("execucao_sobreposta", "lote.mjs recusou o lock herdado");
      return finalizar(RESULTADO.BLOQUEADO, "execucao_sobreposta");
    }
    // Acquisition/scoring failed for a systemic reason: the run still ends as a failure (alert,
    // monitoring, exit code), but only after approval and publication, which do not depend on it.
    let falhaAquisicao = null;
    if (LOTE_SISTEMICO.includes(lote.codigo)) {
      alerta(lote.codigo, lote.motivo ?? lote.codigo);
      falhaAquisicao = {
        resultado: lote.codigo === "erro" ? RESULTADO.ERRO : RESULTADO.FALHA_SISTEMICA,
        codigo: lote.codigo,
      };
    }
    if (lote.codigo === "interrompido") {
      alerta("interrompido", "execução interrompida; nada mais foi iniciado");
      return finalizar(RESULTADO.PARCIAL, "interrompido");
    }
    let codigoParada = LOTE_LIMITE.includes(lote.codigo) ? lote.codigo : null;
    if (codigoParada) alerta(codigoParada, lote.motivo ?? codigoParada);
    const falhaOrcamento = lote.codigo === ORCAMENTO_FALHA;
    if (falhaOrcamento) {
      codigoParada = ORCAMENTO_FALHA;
      alerta(ORCAMENTO_FALHA, lote.motivo ?? ORCAMENTO_FALHA);
    }

    // 4. Automatic approval sweep: every pending candidate with a stored automatic verdict, scored by
    // this run or by an earlier one (an interrupted execution, a failed acquisition stage...).
    // Disabled is normal. The RPC is idempotent and is the authoritative eligibility gate.
    const aprov = resumo.etapas.aprovacao;
    const config = await deps.statusAprovacao();
    resumo.aprovacaoConfig = config;
    const pontuadosAgora = new Set(lote.pontuados ?? []);
    let aprovadasDestaExecucao = 0;
    if (!config.habilitada) {
      aprov.estado = "desativada";
      aprov.revisaoHumana = pontuadosAgora.size;
    } else {
      aprov.estado = "executada";
      const prazoAprovacao = Math.min(prazo, deps.prazoAdmissao ?? Infinity);
      const rows =
        opts.maxAprovacoes > 0
          ? elegiveisParaAprovacao(await deps.listarAprovaveis({ limite: opts.maxAprovacoes }))
          : [];
      // One offer per candidate, even if a page boundary returned it twice.
      const oferecidos = [...new Map(rows.map((r) => [r.id, r])).values()].slice(
        0,
        opts.maxAprovacoes,
      );
      aprov.oferecidos = oferecidos.length;
      for (const c of oferecidos) {
        if (deps.now() >= prazoAprovacao) {
          codigoParada = codigoParada ?? "tempo_limite";
          alerta("tempo_limite", "tempo esgotado durante a aprovação automática");
          break;
        }
        const r = await deps.aprovar(c.id);
        if (r.ok) {
          aprov.aprovadas += 1;
          aprov.publicacoes.push(r.publicacaoId);
          if (pontuadosAgora.has(keyDe(c))) aprovadasDestaExecucao += 1;
          else aprov.recuperadas += 1;
          continue;
        }
        aprov.recusas[r.codigo] = (aprov.recusas[r.codigo] ?? 0) + 1;
        if (APROVACAO_PARAR.includes(r.codigo)) {
          if (r.codigo === "LIMITE_DIARIO_ATINGIDO") {
            codigoParada = codigoParada ?? "limite_diario";
            alerta("limite_diario", "limite diário de aprovações automáticas atingido");
          } else {
            alerta(
              "aprovacao_desligada_durante_execucao",
              "aprovação automática foi desativada durante a execução",
            );
          }
          break;
        }
        await deps.registrarRecusa?.(c, r.codigo);
      }
      aprov.revisaoHumana = pontuadosAgora.size - aprovadasDestaExecucao;
    }

    // 5. Publication (existing worker; also drains human approvals).
    const pubEtapa = resumo.etapas.publicacao;
    if (opts.maxPublicacoes === 0) {
      pubEtapa.estado = "desativada";
    } else if (minutosRestantes() < 1) {
      pubEtapa.estado = "ignorada";
      codigoParada = codigoParada ?? "tempo_limite";
      alerta("tempo_limite", "sem tempo para publicar nesta execução");
    } else {
      const pub = await deps.executarPublicacao({
        limit: opts.maxPublicacoes,
        maxMinutos: minutosRestantes(),
      });
      Object.assign(pubEtapa, {
        estado: "executada",
        codigo: pub.codigo,
        fila: pub.fila ?? 0,
        processadas: pub.processadas ?? 0,
        ativadas: pub.ativadas ?? 0,
        falhas: pub.falhas ?? 0,
      });
      if (pub.codigo === "erro") {
        alerta("publicacao_erro", pub.erro ?? "falha na execução de publicação");
        return finalizar(RESULTADO.FALHA_SISTEMICA, "publicacao_erro");
      }
      if (pub.codigo === "bloqueado") {
        alerta("execucao_sobreposta", "publish.mjs recusou o lock herdado");
        return finalizar(RESULTADO.BLOQUEADO, "execucao_sobreposta");
      }
      if (pub.codigo === "falhas")
        alerta(
          "publicacao_falhas",
          `${pub.falhas} publicação(ões) falharam (nova tentativa automática)`,
        );
      if (pub.codigo === "tempo_limite") {
        codigoParada = codigoParada ?? "tempo_limite";
        alerta("tempo_limite", "tempo esgotado durante a publicação");
      }
    }
    if (!config.habilitada)
      alerta("aprovacao_desativada", "aprovação automática desativada (normal)");

    // Publications whose 5 attempts are used up need a person (re-queue or revoke).
    pubEtapa.esgotadas = await deps.listarPublicacoesEsgotadas();
    if (pubEtapa.esgotadas.length > 0)
      alerta(
        "publicacao_esgotada",
        `${pubEtapa.esgotadas.length} publicação(ões) com tentativas esgotadas aguardando intervenção`,
      );

    // The acquisition stage failed systemically earlier: report it now that the independent
    // stages have had their turn.
    if (falhaAquisicao) return finalizar(falhaAquisicao.resultado, falhaAquisicao.codigo);

    // Paid scoring was stopped by a ledger/configuration problem: a person must look at it.
    if (falhaOrcamento) return finalizar(RESULTADO.FALHA_SISTEMICA, ORCAMENTO_FALHA);

    const nadaAFazer =
      (lote.codigo === "sem_elegiveis" || lote.codigo === "aquisicao_desativada") &&
      (lote.prontos ?? 0) === 0 &&
      (lote.adquiridos ?? 0) === 0 &&
      aprov.aprovadas === 0 &&
      (pubEtapa.processadas ?? 0) === 0;
    if (nadaAFazer) return finalizar(RESULTADO.SEM_TRABALHO, "fila_vazia");
    if (codigoParada || pubEtapa.falhas > 0)
      return finalizar(RESULTADO.PARCIAL, codigoParada ?? "publicacao_falhas");
    return finalizar(RESULTADO.SUCESSO, lote.codigo ?? "concluido");
  } catch (e) {
    alerta("erro", String(e?.message ?? e).slice(0, 500));
    return finalizar(RESULTADO.ERRO, "erro");
  } finally {
    const depois = await lerOrcamento();
    if (depois && resumo.orcamentoIa) resumo.orcamentoIa.depois = depois;
    locks.release();
  }
}

const ERRO_CONFIGURACAO =
  /SUPABASE_URL|SERVICE_ROLE|ANTHROPIC_API_KEY|.env|opção desconhecida|deve ser um inteiro|não aceita valor/i;

/**
 * Summary for a run that failed before executarPipeline could produce one
 * (missing .env, bad arguments, client creation). Shaped like a normal summary
 * so the exception e-mail and the exit code work the same way.
 */
export function resumoDeFalhaInicial(erro, { persist, agora, execucaoId }) {
  const mensagem = String(erro?.message ?? erro).slice(0, 500);
  const config = ERRO_CONFIGURACAO.test(mensagem);
  const codigo = config ? "configuracao_invalida" : "erro";
  const quando = new Date(agora).toISOString();
  return {
    versao: RESUMO_VERSAO,
    execucaoId,
    modo: persist ? "persist" : "previa",
    inicio: quando,
    fim: quando,
    duracaoS: 0,
    resultado: config ? RESULTADO.FALHA_CONFIGURACAO : RESULTADO.ERRO,
    codigoParada: codigo,
    precisaAtencao: true,
    limites: null,
    compatibilidade: null,
    aprovacaoConfig: null,
    orcamentoIa: null,
    etapas: etapasVazias(),
    alertas: [{ codigo, mensagem }],
  };
}

/** Process exit code for a summary: 0 = nothing for a human to fix. */
export function codigoSaida(resumo) {
  if (resumo.resultado === RESULTADO.FALHA_CONFIGURACAO) return 3;
  if ([RESULTADO.FALHA_SISTEMICA, RESULTADO.ERRO].includes(resumo.resultado)) return 1;
  return 0;
}
