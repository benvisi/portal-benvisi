// Overnight orchestration: window arithmetic, preconditions, batch decisions and whole windows
// with a scripted clock, scheduled-task states and pipeline summaries (no real processes except
// the executor/leaf tests at the end; no network, no paid calls).
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

import {
  JANELAS_PADRAO,
  PADROES,
  atualizarEstimativa,
  avaliarTarefa,
  codigoSaidaNoturno,
  decidirLote,
  dimensionarLote,
  executarJanela,
  janelaVigente,
  parseHHMM,
  proximaJanela,
  ultimaOcorrencia,
} from "../src/noturno-core.mjs";
import {
  criarExecutorPipeline,
  lerStatusTarefa,
  montarEstado,
  montarPrevia,
  parseNoturnoArgs,
  scriptStatusTarefa,
  statusTarefaWindows,
} from "../src/noturno.mjs";
import { ADMISSION_DEADLINE_ENV, readAdmissionDeadline } from "../src/runtime.mjs";
import { initializedBudget } from "./helpers/budget.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const SRC = path.join(HERE, "..", "src");
const OFF = -240; // Manaus
const MIN = 60_000;
const local = (s) => Date.parse(`${s}:00-04:00`); // "2026-12-04T23:30" in Manaus

// ---------------------------------------------------------------------------
// Clock arithmetic
// ---------------------------------------------------------------------------

test("windows: across midnight, the gap before the backup, and the next window", () => {
  const w = (s) => janelaVigente(local(s), JANELAS_PADRAO, OFF);
  assert.equal(w("2026-12-04T23:29"), null);
  assert.equal(w("2026-12-04T23:30").chave, "2026-12-04-j1");
  assert.equal(w("2026-12-05T00:30").chave, "2026-12-04-j1"); // keeps the date it STARTED on
  assert.equal(w("2026-12-05T01:44").chave, "2026-12-04-j1");
  assert.equal(w("2026-12-05T01:45"), null);
  assert.equal(w("2026-12-05T02:00"), null); // the backup slot is never a window
  assert.equal(w("2026-12-05T02:04"), null);
  assert.equal(w("2026-12-05T02:05").chave, "2026-12-05-j2");
  assert.equal(w("2026-12-05T08:29").chave, "2026-12-05-j2");
  assert.equal(w("2026-12-05T08:30"), null);
  assert.equal(w("2026-12-05T12:00"), null);
  assert.equal(w("2026-12-05T00:30").fimMs, local("2026-12-05T01:45"));
  const p = (s) => proximaJanela(local(s), JANELAS_PADRAO, OFF);
  assert.equal(p("2026-12-05T12:00").chave, "2026-12-05-j1");
  assert.equal(p("2026-12-05T12:00").inicioMs, local("2026-12-05T23:30"));
  assert.equal(p("2026-12-05T01:50").chave, "2026-12-05-j2");
  assert.equal(p("2026-12-05T08:30").chave, "2026-12-05-j1");
});

test("latest daily occurrence and HH:MM validation", () => {
  const u = (s, hhmm) => ultimaOcorrencia(local(s), hhmm, OFF);
  assert.equal(u("2026-12-05T02:05", "02:00"), local("2026-12-05T02:00"));
  assert.equal(u("2026-12-05T01:50", "02:00"), local("2026-12-04T02:00"));
  assert.equal(u("2026-12-04T23:30", "22:55"), local("2026-12-04T22:55"));
  assert.equal(u("2026-12-05T02:05", "22:55"), local("2026-12-04T22:55"));
  assert.equal(parseHHMM("8:05"), 485);
  for (const bad of ["24:00", "8", "08:60", "", "ab:cd"]) assert.throws(() => parseHHMM(bad));
});

// ---------------------------------------------------------------------------
// Preconditions
// ---------------------------------------------------------------------------

test("scheduled task evaluation fails closed", () => {
  const since = local("2026-12-05T02:00");
  const t = (over) => ({
    encontrada: true,
    estado: "Ready",
    ultimoResultado: 0,
    ultimaExecucaoMs: since + 40_000,
    ...over,
  });
  const est = (info, tol) => avaliarTarefa(info, since, tol).estado;
  assert.equal(est(t()), "ok");
  assert.equal(est(t({ ultimaExecucaoMs: since - 60_000 }), 120_000), "ok"); // tolerance
  assert.equal(est(t({ estado: "Running", ultimoResultado: 267009 })), "aguardar");
  assert.equal(est(t({ estado: "Queued" })), "aguardar");
  assert.equal(est(t({ ultimaExecucaoMs: since - 24 * 3600_000 }), 120_000), "aguardar");
  assert.equal(est(t({ ultimaExecucaoMs: null })), "aguardar");
  assert.equal(est(t({ ultimoResultado: 1 })), "falha");
  assert.equal(est(t({ ultimoResultado: 267011 })), "falha");
  assert.equal(est(t({ ultimoResultado: null })), "falha");
  assert.equal(est(t({ estado: "Disabled" })), "falha");
  assert.equal(est(t({ estado: "Unknown" })), "indeterminado");
  assert.equal(est({ encontrada: false }), "indeterminado");
  assert.equal(est(null), "indeterminado");
});

// ---------------------------------------------------------------------------
// Sizing and decisions
// ---------------------------------------------------------------------------

test("batch size follows the time left, within [1, loteMax]; the estimate adapts", () => {
  const n = (restanteMs, seg) => dimensionarLote({ restanteMs, segPorCandidato: seg, loteMax: 25 });
  assert.equal(n(6 * MIN, 120), 2);
  assert.equal(n(60 * MIN, 120), 24);
  assert.equal(n(6 * 3600_000, 120), 25);
  assert.equal(n(1000, 900), 1);
  assert.equal(atualizarEstimativa(120, { duracaoS: 600, chamadas: 20 }), 75);
  assert.equal(atualizarEstimativa(120, { duracaoS: 600, chamadas: 2 }), 120); // too few samples
  assert.equal(atualizarEstimativa(120, { duracaoS: 100000, chamadas: 5 }), 900);
});

const PUB_VAZIA = { fila: 0, processadas: 0, ativadas: 0, falhas: 0 };
const resumoPipeline = (over = {}) => ({
  execucaoId: "p1",
  resultado: "sucesso",
  codigoParada: "meta_atingida",
  precisaAtencao: false,
  alertas: [],
  etapas: {
    aquisicao: { codigo: "meta_atingida", adquiridos: 5 },
    pontuacao: { chamadas: 5, pontuados: 5 },
    aprovacao: { aprovadas: 4 },
    publicacao: { fila: 4, processadas: 4, ativadas: 4, falhas: 0 },
  },
  orcamentoIa: { antes: { estado: "ok" }, depois: { estado: "ok" } },
  ...over,
});
const comEtapas = (over, etapas) =>
  resumoPipeline({ ...over, etapas: { ...resumoPipeline().etapas, ...etapas } });
const semTrabalho = () =>
  resumoPipeline({ resultado: "sucesso_sem_trabalho", codigoParada: "fila_vazia" });
const esgotado = (pub) =>
  comEtapas(
    { resultado: "parcial", codigoParada: "orcamento_ia_esgotado" },
    {
      publicacao: pub,
      aquisicao: { codigo: "orcamento_ia_esgotado", adquiridos: 0 },
      pontuacao: { chamadas: 0, pontuados: 0 },
      aprovacao: { aprovadas: 0 },
    },
  );

test("decisions per pipeline outcome", () => {
  const d = (resumo, extra) =>
    decidirLote({ resumo, forcado: false, publicacoesPorLote: 20, ...extra });
  assert.equal(d(resumoPipeline()).continuar, true);
  assert.equal(d(resumoPipeline()).progresso, true);
  assert.deepEqual(d(null).fim, { resultado: "falha", motivo: "pipeline_sem_resumo" });
  assert.deepEqual(d(resumoPipeline(), { forcado: true }).fim, {
    resultado: "falha",
    motivo: "pipeline_encerrado_a_forca",
  });
  for (const resultado of ["falha_sistemica", "falha_configuracao", "erro"])
    assert.equal(
      d(resumoPipeline({ resultado, codigoParada: "creditos_anthropic" })).fim.resultado,
      "falha",
    );
  assert.equal(d(semTrabalho()).fim.motivo, "sem_trabalho");
  assert.equal(
    d(resumoPipeline({ resultado: "bloqueado", codigoParada: "execucao_sobreposta" })).bloqueado,
    true,
  );
  assert.equal(
    d(resumoPipeline({ resultado: "parcial", codigoParada: "interrompido" })).fim.motivo,
    "interrompido",
  );
  // budget exhausted: keep going only while the publication backlog is not drained
  assert.equal(d(esgotado({ fila: 20, processadas: 20, ativadas: 20, falhas: 0 })).continuar, true);
  assert.deepEqual(d(esgotado({ fila: 7, processadas: 7, ativadas: 7, falhas: 0 })).fim, {
    resultado: "sucesso",
    motivo: "orcamento_esgotado",
  });
  assert.equal(
    d(esgotado({ fila: 20, processadas: 20, ativadas: 18, falhas: 2 })).continuar,
    false, // failed publications back off; do not hammer
  );
  assert.equal(d(esgotado(PUB_VAZIA)).fim.motivo, "orcamento_esgotado");
  // nothing left to select and the queue is drained
  const vazio = (pub) =>
    comEtapas({}, { aquisicao: { codigo: "sem_elegiveis", adquiridos: 0 }, publicacao: pub });
  assert.equal(
    d(vazio({ fila: 3, processadas: 3, ativadas: 3, falhas: 0 })).fim.motivo,
    "sem_trabalho",
  );
  assert.equal(d(vazio({ fila: 20, processadas: 20, ativadas: 20, falhas: 0 })).continuar, true);
});

// ---------------------------------------------------------------------------
// Whole windows
// ---------------------------------------------------------------------------

/** A scripted world: a clock that only moves when something sleeps or a batch runs. */
function mundo(
  inicio,
  { pipelines = [], tarefas = {}, lockOk = true, cfg = {}, duracaoLoteMin = 20 } = {},
) {
  let t = local(inicio);
  const w = {
    logs: [],
    gravados: [],
    chamadas: [],
    consultas: [],
    sleeps: [],
    locks: 0,
    liberados: 0,
  };
  let i = 0;
  w.agora = () => t;
  w.deps = {
    now: () => t,
    sleep: async (ms) => {
      w.sleeps.push(ms);
      t += ms;
    },
    uuid: () => "exec-1",
    log: (m) => w.logs.push(m),
    statusTarefa: async (nome) => {
      w.consultas.push({ nome, t });
      const f = tarefas[nome];
      if (!f) throw new Error("tarefa não encontrada");
      return typeof f === "function" ? f(t) : f;
    },
    adquirirLock: () => {
      w.locks += 1;
      return lockOk
        ? { ok: true, release: () => (w.liberados += 1) }
        : { ok: false, holder: { pid: 99 }, release() {} };
    },
    executarPipeline: async (req) => {
      const inicioLote = t;
      const passo = pipelines[Math.min(i, pipelines.length - 1)];
      i += 1;
      const r = typeof passo === "function" ? passo(req, t) : passo;
      t += (r?.duracaoMin ?? duracaoLoteMin) * MIN;
      w.chamadas.push({ ...req, inicio: inicioLote, fim: t });
      return {
        exitCode: 0,
        forcado: false,
        ...r,
        resumo: r && "resumo" in r ? r.resumo : resumoPipeline(),
      };
    },
    gravar: (r) => w.gravados.push(JSON.parse(JSON.stringify(r))),
  };
  w.cfg = { persist: true, offsetMin: OFF, ...cfg };
  w.run = () => executarJanela(w.cfg, w.deps);
  return w;
}

const estoqueOk = (dia) => ({
  encontrada: true,
  estado: "Ready",
  ultimoResultado: 0,
  ultimaExecucaoMs: local(`${dia}T22:55`) + 30_000,
});
const backupOk = (dia) => ({
  encontrada: true,
  estado: "Ready",
  ultimoResultado: 0,
  ultimaExecucaoMs: local(`${dia}T02:00`) + 40_000,
});
const backupRodando = {
  encontrada: true,
  estado: "Running",
  ultimoResultado: 267009,
  ultimaExecucaoMs: local("2026-12-05T02:00"),
};
const T = { estoque: PADROES.tarefaEstoque, backup: PADROES.tarefaBackup };
const W1 = { [T.estoque]: estoqueOk("2026-12-04") };
const W2 = { [T.estoque]: estoqueOk("2026-12-04"), [T.backup]: backupOk("2026-12-05") };

test("outside a window nothing runs: no lock, no checks, no pipeline (no catch-up)", async () => {
  for (const quando of ["2026-12-05T10:00", "2026-12-05T01:50", "2026-12-05T08:30"]) {
    const w = mundo(quando, { pipelines: [{}] });
    const r = await w.run();
    assert.equal(r.resultado, "fora_da_janela");
    assert.equal(r.precisaAtencao, false);
    assert.equal(codigoSaidaNoturno(r), 0);
    assert.equal(w.locks, 0);
    assert.equal(w.chamadas.length, 0);
    assert.equal(w.consultas.length, 0);
    assert.equal(w.gravados.length, 0);
  }
});

test("an overlapping trigger is ignored without touching anything", async () => {
  const w = mundo("2026-12-04T23:30", { lockOk: false, pipelines: [{}] });
  const r = await w.run();
  assert.equal(r.resultado, "execucao_sobreposta");
  assert.equal(codigoSaidaNoturno(r), 0);
  assert.equal(w.chamadas.length, 0);
  assert.equal(w.consultas.length, 0);
  assert.equal(w.gravados.length, 0);
});

test("window 1: batches are sequential and non-overlapping, bounded by the admission deadline", async () => {
  const w = mundo("2026-12-04T23:30", { tarefas: W1, pipelines: [{}] });
  const r = await w.run();
  assert.equal(r.resultado, "sucesso");
  assert.equal(r.motivoFim, "janela_encerrada");
  assert.equal(r.janela.chave, "2026-12-04-j1");
  assert.ok(w.chamadas.length >= 3);
  const A = local("2026-12-05T01:40");
  for (const [k, c] of w.chamadas.entries()) {
    assert.equal(c.deadlineMs, A);
    assert.equal(c.watchdogMs, local("2026-12-05T01:55"));
    assert.ok(c.inicio < A - PADROES.minLoteMin * MIN, "no batch starts too close to the deadline");
    if (k > 0) assert.ok(c.inicio >= w.chamadas[k - 1].fim, "sequential");
    assert.equal(c.args.maxPublicacoes, 20);
    assert.ok(c.args.maxCandidatos >= 1 && c.args.maxCandidatos <= 25);
    assert.equal(c.args.maxChamadas, c.args.maxCandidatos);
    assert.ok(c.args.maxMinutos >= 5 && c.args.maxMinutos <= 600);
    // the batch time limit reaches the window END, never beyond it
    assert.ok(c.inicio + c.args.maxMinutos * MIN <= local("2026-12-05T01:45"));
  }
  assert.ok(!w.consultas.some((q) => q.nome === T.backup), "window 1 does not need the backup");
  assert.equal(r.lotes.length, w.chamadas.length);
  assert.equal(r.totais.publicadas, 4 * w.chamadas.length);
  assert.equal(w.liberados, 1);
  assert.equal(w.gravados.at(-1).estado, "concluida");
  assert.equal(w.gravados[0].estado, "em_execucao");
});

test("a late start in the last minutes of a window runs no batch", async () => {
  const w = mundo("2026-12-05T01:36", { tarefas: W1, pipelines: [{}] });
  const r = await w.run();
  assert.equal(r.motivoFim, "janela_encerrada");
  assert.equal(w.chamadas.length, 0);
});

test("window 1 waits for an inventory sync that is still running", async () => {
  const w = mundo("2026-12-04T23:30", {
    tarefas: {
      [T.estoque]: (t) =>
        t < local("2026-12-04T23:50")
          ? {
              encontrada: true,
              estado: "Running",
              ultimoResultado: 267009,
              ultimaExecucaoMs: local("2026-12-04T22:55"),
            }
          : estoqueOk("2026-12-04"),
    },
    pipelines: [{ resumo: semTrabalho() }],
  });
  const r = await w.run();
  assert.equal(r.motivoFim, "sem_trabalho");
  assert.ok(w.chamadas[0].inicio >= local("2026-12-04T23:50"));
  assert.ok(r.precondicoes.esperaS >= 19 * 60);
});

test("an inventory sync that never ran fails the window closed, with no batch", async () => {
  const w = mundo("2026-12-04T23:30", {
    tarefas: {
      [T.estoque]: {
        encontrada: true,
        estado: "Ready",
        ultimoResultado: 0,
        ultimaExecucaoMs: local("2026-12-03T22:55"),
      },
    },
    pipelines: [{}],
  });
  const r = await w.run();
  assert.equal(r.resultado, "falha");
  assert.equal(r.motivoFim, "precondicao_atrasada");
  assert.equal(r.precisaAtencao, true);
  assert.equal(codigoSaidaNoturno(r), 1);
  assert.equal(w.chamadas.length, 0);
  assert.ok(w.agora() <= local("2026-12-05T01:45"), "stops waiting before the window ends");
});

test("window 2: a delayed backup is waited for and then the batches run", async () => {
  const w = mundo("2026-12-05T02:05", {
    tarefas: {
      [T.estoque]: estoqueOk("2026-12-04"),
      [T.backup]: (t) => (t < local("2026-12-05T02:30") ? backupRodando : backupOk("2026-12-05")),
    },
    pipelines: [{ resumo: semTrabalho() }],
  });
  const r = await w.run();
  assert.equal(r.janela.chave, "2026-12-05-j2");
  assert.ok(w.chamadas[0].inicio >= local("2026-12-05T02:30"));
  assert.equal(r.resultado, "sucesso");
});

test("window 2: a failed first backup attempt waits for the scheduler retry", async () => {
  const w = mundo("2026-12-05T02:05", {
    tarefas: {
      [T.estoque]: estoqueOk("2026-12-04"),
      [T.backup]: (t) =>
        t < local("2026-12-05T02:31")
          ? {
              encontrada: true,
              estado: "Ready",
              ultimoResultado: 1,
              ultimaExecucaoMs: local("2026-12-05T02:00"),
            }
          : backupOk("2026-12-05"),
    },
    pipelines: [{ resumo: semTrabalho() }],
  });
  const r = await w.run();
  assert.ok(w.chamadas[0].inicio >= local("2026-12-05T02:31"));
  assert.equal(r.resultado, "sucesso");
});

test("window 2: a backup that never completes keeps every batch from starting", async () => {
  const w = mundo("2026-12-05T02:05", {
    tarefas: {
      [T.estoque]: estoqueOk("2026-12-04"),
      [T.backup]: {
        encontrada: true,
        estado: "Ready",
        ultimoResultado: 1,
        ultimaExecucaoMs: local("2026-12-05T03:30"),
      },
    },
    pipelines: [{}],
  });
  const r = await w.run();
  assert.equal(r.resultado, "falha");
  assert.equal(r.motivoFim, "precondicao_falhou");
  assert.equal(w.chamadas.length, 0);
  assert.ok(w.agora() <= local("2026-12-05T08:30"));
  assert.match(JSON.stringify(r.precondicoes.ultimo.backup), /resultado 0x1/);
});

test("window 2: yesterday's backup does not count, and an unreadable status never passes", async () => {
  const ontem = mundo("2026-12-05T02:05", {
    tarefas: { [T.estoque]: estoqueOk("2026-12-04"), [T.backup]: backupOk("2026-12-04") },
    pipelines: [{}],
  });
  const r1 = await ontem.run();
  assert.equal(r1.motivoFim, "precondicao_atrasada");
  assert.equal(ontem.chamadas.length, 0);

  // the backup lookup throws (task missing / scheduler unreadable)
  const ilegivel = mundo("2026-12-05T02:05", {
    tarefas: { [T.estoque]: estoqueOk("2026-12-04") },
    pipelines: [{}],
  });
  const r2 = await ilegivel.run();
  assert.equal(r2.resultado, "falha");
  assert.equal(r2.motivoFim, "precondicao_indeterminada");
  assert.equal(ilegivel.chamadas.length, 0);
});

test("the backup is re-checked before every batch (a run in progress pauses the work)", async () => {
  let consultasBackup = 0;
  const w = mundo("2026-12-05T02:05", {
    tarefas: {
      [T.estoque]: estoqueOk("2026-12-04"),
      [T.backup]: () => {
        consultasBackup += 1;
        return consultasBackup === 2 ? backupRodando : backupOk("2026-12-05");
      },
    },
    pipelines: [{}, {}, { resumo: semTrabalho() }],
  });
  const r = await w.run();
  assert.equal(r.lotes.length, 3);
  assert.ok(r.precondicoes.esperaS >= 60);
});

test("budget exhausted: scoring ends, the publication backlog drains, then the window ends normally", async () => {
  const cheia = { fila: 20, processadas: 20, ativadas: 20, falhas: 0 };
  const w = mundo("2026-12-05T02:05", {
    tarefas: W2,
    pipelines: [
      { resumo: esgotado(cheia) },
      { resumo: esgotado(cheia) },
      { resumo: esgotado({ fila: 6, processadas: 6, ativadas: 6, falhas: 0 }) },
    ],
  });
  const r = await w.run();
  assert.equal(r.lotes.length, 3);
  assert.equal(r.resultado, "sucesso");
  assert.equal(r.motivoFim, "orcamento_esgotado");
  assert.equal(r.precisaAtencao, false);
  assert.equal(r.totais.publicadas, 46);
  assert.equal(r.lotes.at(-1).decisao, "fim:orcamento_esgotado");
});

test("budget exhausted with an empty publication queue ends after one batch (no busy loop)", async () => {
  const w = mundo("2026-12-05T02:05", {
    tarefas: W2,
    pipelines: [{ resumo: esgotado(PUB_VAZIA) }],
  });
  const r = await w.run();
  assert.equal(r.lotes.length, 1);
  assert.equal(r.motivoFim, "orcamento_esgotado");
  assert.deepEqual(w.sleeps, [], "nothing slept after the end");
});

test("no eligible work ends the window at once", async () => {
  const vazio = comEtapas(
    { resultado: "sucesso_sem_trabalho", codigoParada: "fila_vazia" },
    {
      aquisicao: { codigo: "sem_elegiveis", adquiridos: 0 },
      pontuacao: { chamadas: 0, pontuados: 0 },
      aprovacao: { aprovadas: 0 },
      publicacao: PUB_VAZIA,
    },
  );
  const w = mundo("2026-12-04T23:30", { tarefas: W1, pipelines: [{ resumo: vazio }] });
  const r = await w.run();
  assert.equal(r.lotes.length, 1);
  assert.equal(r.motivoFim, "sem_trabalho");
  assert.equal(r.resultado, "sucesso");
  assert.equal(codigoSaidaNoturno(r), 0);
});

test("systemic failures stop the window and need attention", async () => {
  for (const codigoParada of [
    "creditos_anthropic",
    "site_bloqueado",
    "orcamento_ia_falha",
    "publicacao_erro",
  ]) {
    const w = mundo("2026-12-04T23:30", {
      tarefas: W1,
      pipelines: [
        {
          resumo: resumoPipeline({
            resultado: "falha_sistemica",
            codigoParada,
            precisaAtencao: true,
          }),
        },
        {},
      ],
    });
    const r = await w.run();
    assert.equal(r.lotes.length, 1, codigoParada);
    assert.equal(r.resultado, "falha");
    assert.equal(r.motivoFim, `pipeline_${codigoParada}`);
    assert.equal(codigoSaidaNoturno(r), 1);
    assert.equal(w.liberados, 1);
  }
});

test("a terminated hung batch, or a batch without a summary, ends the window as a failure", async () => {
  for (const [passo, motivo] of [
    [{ forcado: true, exitCode: 1, resumo: null }, "pipeline_encerrado_a_forca"],
    [{ exitCode: 1, resumo: null }, "pipeline_sem_resumo"],
  ]) {
    const w = mundo("2026-12-04T23:30", { tarefas: W1, pipelines: [passo, {}] });
    const r = await w.run();
    assert.equal(r.motivoFim, motivo);
    assert.equal(r.lotes.length, 1);
    assert.equal(r.precisaAtencao, true);
  }
});

test("another worker run holding a lock is waited out a few times, then reported", async () => {
  const bloqueado = {
    resumo: resumoPipeline({ resultado: "bloqueado", codigoParada: "execucao_sobreposta" }),
    duracaoMin: 1,
  };
  const w = mundo("2026-12-04T23:30", {
    tarefas: W1,
    pipelines: [bloqueado, bloqueado, { resumo: semTrabalho() }],
  });
  const ok = await w.run();
  assert.equal(ok.motivoFim, "sem_trabalho");
  assert.equal(w.sleeps.filter((s) => s === PADROES.bloqueioEsperaMs).length, 2);

  const sempre = mundo("2026-12-04T23:30", { tarefas: W1, pipelines: [bloqueado] });
  const r = await sempre.run();
  assert.equal(r.motivoFim, "pipeline_bloqueado");
  assert.equal(r.lotes.length, PADROES.maxBloqueios);
});

test("two batches without any progress stop the window instead of looping", async () => {
  const parado = {
    resumo: comEtapas(
      { resultado: "parcial", codigoParada: "limite_chamadas" },
      {
        aquisicao: { codigo: "limite_chamadas", adquiridos: 0 },
        pontuacao: { chamadas: 5, pontuados: 0 },
        aprovacao: { aprovadas: 0 },
        publicacao: PUB_VAZIA,
      },
    ),
    duracaoMin: 3,
  };
  const w = mundo("2026-12-04T23:30", { tarefas: W1, pipelines: [parado] });
  const r = await w.run();
  assert.equal(r.lotes.length, PADROES.maxSemProgresso);
  assert.equal(r.motivoFim, "sem_progresso");
  assert.equal(r.resultado, "atencao");
  assert.ok(w.sleeps.includes(PADROES.pausaSemProgressoMs));
});

test("an unexpected error is reported as a failure and always releases the lock", async () => {
  const w = mundo("2026-12-04T23:30", {
    tarefas: W1,
    pipelines: [
      () => {
        throw new Error("boom");
      },
    ],
  });
  const r = await w.run();
  assert.equal(r.motivoFim, "erro_inesperado");
  assert.equal(r.erro, "boom");
  assert.equal(w.liberados, 1);
});

test("the batch estimate adapts to observed duration", async () => {
  const w = mundo("2026-12-04T23:30", {
    tarefas: W1,
    duracaoLoteMin: 60,
    pipelines: [{ resumo: comEtapas({}, { pontuacao: { chamadas: 24, pontuados: 20 } }) }],
  });
  const r = await w.run();
  assert.ok(r.estimativaSegPorCandidato > PADROES.segPorCandidato);
  assert.ok(r.lotes.length >= 2);
  assert.ok(r.lotes[1].args.maxCandidatos <= r.lotes[0].args.maxCandidatos);
});

// ---------------------------------------------------------------------------
// State file, preview, arguments, Task Scheduler query
// ---------------------------------------------------------------------------

test("state file keeps the last completed window while a new one runs", () => {
  const base = {
    versao: 1,
    execucaoId: "e",
    janela: { chave: "k" },
    inicio: "i",
    fim: null,
    lotes: [],
    totais: {},
    proximaJanela: { chave: "n", inicioMs: 0 },
  };
  const run = montarEstado({ ...base, estado: "em_execucao", resultado: null }, null);
  assert.equal(run.ultimaConcluida, null);
  const done = montarEstado(
    {
      ...base,
      estado: "concluida",
      resultado: "sucesso",
      motivoFim: "sem_trabalho",
      precisaAtencao: false,
    },
    run,
  );
  assert.equal(done.ultimaConcluida.motivoFim, "sem_trabalho");
  assert.equal(montarEstado({ ...base, estado: "em_execucao" }, done).ultimaConcluida.janela, "k");
});

test("preview is read-only and reports window, deadlines, preconditions and the first batch", async () => {
  const consultas = [];
  const p = await montarPrevia(parseNoturnoArgs([]), {
    now: local("2026-12-05T02:05"),
    statusTarefa: async (n) => {
      consultas.push(n);
      return n === T.backup ? backupOk("2026-12-05") : estoqueOk("2026-12-04");
    },
  });
  assert.equal(p.modo, "previa");
  assert.equal(p.janelaAtual.id, 2);
  assert.equal(p.janelaAtual.admissaoAte, new Date(local("2026-12-05T08:25")).toISOString());
  assert.ok(p.primeiroLote.maxCandidatos >= 1);
  assert.deepEqual(consultas.sort(), [T.backup, T.estoque].sort());
  const fora = await montarPrevia(parseNoturnoArgs([]), {
    now: local("2026-12-05T12:00"),
    statusTarefa: async () => {
      throw new Error("sem agendador");
    },
  });
  assert.equal(fora.janelaAtual, null);
  assert.equal(fora.proximaJanela.chave, "2026-12-05-j1");
  assert.equal(fora.precondicoes.estoque.avaliacao.estado, "indeterminado");
});

test("arguments are validated; the clock override never combines with --persist", () => {
  assert.equal(parseNoturnoArgs([]).persist, false);
  assert.equal(parseNoturnoArgs(["--persist", "--janela=2"]).janela, 2);
  assert.throws(
    () => parseNoturnoArgs(["--persist", "--agora=2026-12-05T02:05:00-04:00"]),
    /nunca com --persist/,
  );
  assert.throws(() => parseNoturnoArgs(["--agora=2026-12-05T02:05:00"]), /fuso/);
  assert.equal(
    parseNoturnoArgs(["--agora=2026-12-05T02:05:00-04:00"]).agora,
    local("2026-12-05T02:05"),
  );
  for (const bad of [
    "--janela=3",
    "--persist=1",
    "--reserva-min=0",
    "--lote-max=abc",
    "--nada",
    "x",
    "--log-dir",
  ])
    assert.throws(() => parseNoturnoArgs([bad]), undefined, bad);
});

test("Task Scheduler query: names are quoted, accents survive, output is parsed strictly", async () => {
  const src = scriptStatusTarefa("\\Portal Benvisi - Sincronização de Estoque");
  assert.match(src, /-TaskPath '\\' -TaskName 'Portal Benvisi - Sincronização de Estoque'/);
  assert.match(
    scriptStatusTarefa("\\Pasta\\O'Brien"),
    /-TaskPath '\\Pasta\\' -TaskName 'O''Brien'/,
  );
  assert.deepEqual(
    lerStatusTarefa(
      '{"encontrada":true,"estado":"Ready","ultimoResultado":0,"ultimaExecucaoMs":1}\r\n',
    ),
    { encontrada: true, estado: "Ready", ultimoResultado: 0, ultimaExecucaoMs: 1 },
  );
  assert.equal(
    lerStatusTarefa(
      '{"encontrada":true,"estado":"Ready","ultimoResultado":0,"ultimaExecucaoMs":null}',
    ).ultimaExecucaoMs,
    null,
  );
  assert.throws(() => lerStatusTarefa("lixo"));
  assert.throws(
    () => lerStatusTarefa('{"encontrada":false,"erro":"sem tarefa X"}'),
    /sem tarefa X/,
  );
  assert.throws(() => lerStatusTarefa('{"encontrada":false}'), /não encontrada/);
  let recebido;
  const ok = await statusTarefaWindows("\\X", {
    run: (exe, args, opts, cb) => {
      recebido = { exe, args };
      cb(
        null,
        '{"encontrada":true,"estado":"Running","ultimoResultado":267009,"ultimaExecucaoMs":5}',
        "",
      );
    },
  });
  assert.equal(ok.estado, "Running");
  assert.equal(recebido.exe, "powershell.exe");
  assert.match(
    Buffer.from(recebido.args.at(-1), "base64").toString("utf16le"),
    /Get-ScheduledTask/,
  );
  await assert.rejects(
    statusTarefaWindows("\\X", {
      run: (e, a, o, cb) => cb(new Error("x"), "", "Get-ScheduledTask : sem permissão\nmais"),
    }),
    /sem permissão/,
  );
  await assert.rejects(
    statusTarefaWindows("\\X", { run: (e, a, o, cb) => cb(null, "nada", "") }),
    /ilegível/,
  );
});

// ---------------------------------------------------------------------------
// Real processes: executor, watchdog, and the worker stages' deadline
// ---------------------------------------------------------------------------

const FAKE = path.join(HERE, "helpers", "fake-pipeline.mjs");
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), "noturno-test-"));

test("executor: passes the deadline and limits to the pipeline, keeps UTF-8 output, reads the summary", async () => {
  const dir = tmp();
  const logFile = path.join(dir, "janela.log");
  const exec = criarExecutorPipeline({
    logFile,
    script: FAKE,
    log() {},
    tmpDir: dir,
    workerDir: dir,
  });
  const deadline = Date.now() + 3_600_000;
  const r = await exec({
    args: { maxCandidatos: 7, maxChamadas: 7, maxMinutos: 50, maxPublicacoes: 20 },
    deadlineMs: deadline,
    watchdogMs: deadline + 600_000,
  });
  assert.equal(r.exitCode, 0);
  assert.equal(r.forcado, false);
  assert.equal(r.resumo.eco.deadline, String(deadline));
  assert.ok(r.resumo.eco.argv.includes("--persist"));
  for (const a of [
    "--max-candidatos=7",
    "--max-chamadas=7",
    "--max-minutos=50",
    "--max-publicacoes=20",
  ])
    assert.ok(r.resumo.eco.argv.includes(a), a);
  assert.ok(r.resumo.eco.argv.some((a) => a.startsWith("--resumo-json=")));
  assert.match(fs.readFileSync(logFile, "utf8"), /acentuação: avaliação/);
});

test("executor: only a batch still alive past the watchdog is terminated (process tree)", async () => {
  const dir = tmp();
  const exec = criarExecutorPipeline({
    logFile: path.join(dir, "l.log"),
    script: FAKE,
    log() {},
    tmpDir: dir,
    workerDir: dir,
  });
  const antes = Date.now();
  process.env.FAKE_MODE = "hang";
  try {
    const r = await exec({
      args: { maxCandidatos: 1, maxChamadas: 1, maxMinutos: 5, maxPublicacoes: 20 },
      deadlineMs: antes + 60_000,
      watchdogMs: antes + 1500,
    });
    assert.equal(r.forcado, true);
    assert.equal(r.resumo, null);
    assert.ok(Date.now() - antes < 20_000);
  } finally {
    delete process.env.FAKE_MODE;
  }
});

test("admission deadline: strict parsing, fail closed on garbage", () => {
  assert.equal(readAdmissionDeadline({}), Infinity);
  assert.equal(readAdmissionDeadline({ [ADMISSION_DEADLINE_ENV]: "" }), Infinity);
  assert.equal(readAdmissionDeadline({ [ADMISSION_DEADLINE_ENV]: "1790000000000" }), 1790000000000);
  for (const bad of ["abc", "-5", "0", "1.5", "2026-12-05"])
    assert.throws(() => readAdmissionDeadline({ [ADMISSION_DEADLINE_ENV]: bad }), /epoch/);
});

function runLeaf(script, args, env, cwd) {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [path.join(SRC, script), ...args], {
      cwd,
      env: {
        PATH: process.env.PATH,
        SystemRoot: process.env.SystemRoot,
        ANTHROPIC_API_KEY: "sk-ant-test-not-real",
        SUPABASE_URL: "http://127.0.0.1:9", // never contacted: the deadline check comes first
        SUPABASE_SERVICE_ROLE_KEY: "test-not-real",
        ...env,
      },
      stdio: ["ignore", "pipe", "pipe"],
      windowsHide: true,
    });
    let out = "";
    child.stdout.on("data", (d) => (out += d));
    child.stderr.on("data", (d) => (out += d));
    child.on("error", reject);
    child.on("exit", (code) => resolve({ code, out }));
  });
}

test("acquire.mjs and score.mjs start nothing after the window deadline (real processes, no network)", async () => {
  const past = String(Date.now() - 1000);
  const cwd = tmp(); // no .env here
  const acq = await runLeaf(
    "acquire.mjs",
    ["--produtos=P:C"],
    { [ADMISSION_DEADLINE_ENV]: past },
    cwd,
  );
  assert.equal(acq.code, 0, acq.out);
  assert.match(acq.out, /Window deadline reached: nothing started/);

  const { dir } = await initializedBudget({ now: () => Date.now() });
  const sc = await runLeaf(
    "score.mjs",
    ["--produtos=P:C", "--persist"],
    { [ADMISSION_DEADLINE_ENV]: past, AI_BUDGET_DIR: dir },
    cwd,
  );
  assert.equal(sc.code, 0, sc.out);
  assert.match(sc.out, /"stop":"prazo_da_janela"/);

  const bad = await runLeaf(
    "acquire.mjs",
    ["--produtos=P:C"],
    { [ADMISSION_DEADLINE_ENV]: "garbage" },
    cwd,
  );
  assert.notEqual(bad.code, 0, "an invalid deadline fails closed");
});

test("every worker stage checks the admission deadline before starting new work (static guard)", () => {
  const read = (f) => fs.readFileSync(path.join(SRC, f), "utf8");
  const score = read("score.mjs");
  assert.ok(
    score.indexOf("prazo_da_janela") < score.indexOf("launchSession()"),
    "score: before the browser",
  );
  assert.ok(
    score.indexOf(
      "Date.now() >= deadline",
      score.indexOf("for (const { produto, cor } of items)"),
    ) > 0,
    "score: per candidate",
  );
  const acquire = read("acquire.mjs");
  assert.ok(
    acquire.indexOf("Date.now() >= deadline") < acquire.indexOf("createExecucao(supabase)"),
    "acquire: before the audit row",
  );
  assert.match(acquire, /for \(const item of items\) \{\s*if \(Date\.now\(\) >= deadline\)/);
  const publish = read("publish.mjs");
  assert.ok(
    publish.indexOf("Date.now() >= deadline") < publish.indexOf("launchSession()"),
    "publish: before the browser",
  );
  assert.match(publish, /for \(const pub of fila\) \{\s*if \(Date\.now\(\) >= deadline\)/);
  assert.match(read("lote.mjs"), /Date\.now\(\) >= prazoJanela\)\s*parar\("tempo_limite"/);
});
