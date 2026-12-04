// Healthchecks heartbeat: URL validation, outcome classification, bounded best-effort delivery,
// secrecy of the URL, and when the orchestrator may (and may not) ping. Mocked fetch only: no
// live pings.
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  VARIAVEIS_PING,
  classificarJanela,
  criarMonitor,
  lerUrlPing,
} from "../src/monitoramento.mjs";
import { PADROES, executarJanela } from "../src/noturno-core.mjs";
import { parseNoturnoArgs } from "../src/noturno.mjs";

const SRC = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "src");
const OFF = -240;
const MIN = 60_000;
const local = (s) => Date.parse(`${s}:00-04:00`);
const URL1 = "https://hc-ping.com/11111111-2222-3333-4444-555555555555";
const URL2 = "https://hc-ping.com/66666666-7777-8888-9999-000000000000";
const ENV = { [VARIAVEIS_PING[1]]: URL1, [VARIAVEIS_PING[2]]: URL2 };
const SEGREDO_NA_URL = "11111111-2222-3333-4444-555555555555";

// ---------------------------------------------------------------------------
// URL validation
// ---------------------------------------------------------------------------

test("ping URLs: https only, no credentials or query, trailing slash removed", () => {
  assert.deepEqual(lerUrlPing(` ${URL1}/ `), { url: URL1 });
  assert.deepEqual(lerUrlPing("https://hc-ping.com/pingkey/meu-check"), {
    url: "https://hc-ping.com/pingkey/meu-check",
  });
  for (const ruim of [
    "",
    undefined,
    "hc-ping.com/x",
    "http://hc-ping.com/x",
    "https://u:p@hc-ping.com/x",
    "https://hc-ping.com/x?create=1",
    "https://hc-ping.com/x#f",
  ])
    assert.ok(lerUrlPing(ruim).problema, String(ruim));
});

// ---------------------------------------------------------------------------
// Classification from the structured summary
// ---------------------------------------------------------------------------

const janela = { chave: "2026-12-05-j2", id: 2, admissaoAte: "2026-12-05T12:25:00.000Z" };
const resumo = (over = {}) => ({
  execucaoId: "11111111-aaaa-bbbb-cccc-000000000001",
  janela,
  inicio: "2026-12-05T06:05:00.000Z",
  fim: "2026-12-05T08:00:00.000Z",
  estado: "concluida",
  resultado: "sucesso",
  motivoFim: "janela_encerrada",
  lotes: [{}, {}],
  totais: { adquiridos: 10, pontuados: 9, aprovadas: 8, publicadas: 8, falhasPublicacao: 0 },
  orcamentoIa: { estado: "ok" },
  precondicoes: { ultimo: {} },
  ...over,
});

test("normal outcomes are success; failures and attention are fail (not the exit code)", () => {
  for (const motivoFim of ["janela_encerrada", "sem_trabalho", "orcamento_esgotado"]) {
    const c = classificarJanela(resumo({ motivoFim }));
    assert.equal(c.sinal, "success", motivoFim);
    assert.match(c.corpo, /concluída/);
  }
  const budget = classificarJanela(resumo({ motivoFim: "orcamento_esgotado" }));
  assert.match(budget.corpo, /orçamento de IA esgotado/);
  for (const [resultado, motivoFim] of [
    ["falha", "precondicao_falhou"],
    ["falha", "pipeline_creditos_anthropic"],
    ["falha", "pipeline_encerrado_a_forca"],
    ["falha", "erro_inesperado"],
    ["atencao", "sem_progresso"],
  ]) {
    const c = classificarJanela(resumo({ resultado, motivoFim, precisaAtencao: true }));
    assert.equal(c.sinal, "fail", motivoFim);
    assert.match(c.corpo, /FALHA/);
  }
});

test("the body is concise pt-BR, explains failed preconditions and is sanitized", () => {
  const c = classificarJanela(
    resumo({
      resultado: "falha",
      motivoFim: "precondicao_falhou",
      erro: `token=abcdefghijklmnop e chave sk-ant-api03-SEGREDOabcdef123456 ${"x".repeat(5000)}`,
      precondicoes: {
        ultimo: {
          estoque: { estado: "ok" },
          backup: { estado: "falha", motivo: "última execução terminou com resultado 0x1" },
        },
      },
    }),
  );
  assert.match(c.corpo, /Janela 2026-12-05-j2: FALHA — pré-condição \(estoque\/backup\) falhou/);
  assert.match(
    c.corpo,
    /Pré-condição backup: falha \(última execução terminou com resultado 0x1\)/,
  );
  assert.doesNotMatch(c.corpo, /Pré-condição estoque/);
  assert.doesNotMatch(c.corpo, /SEGREDOabcdef123456/);
  assert.ok(c.corpo.length <= 1500);
});

// ---------------------------------------------------------------------------
// Delivery: bounded, best effort, URL never leaks
// ---------------------------------------------------------------------------

function cliente(respostas, over = {}) {
  const chamadas = [];
  const logs = [];
  const sleeps = [];
  let i = 0;
  const fetchFn = async (url, opts) => {
    chamadas.push({ url, ...opts });
    const r = respostas[Math.min(i, respostas.length - 1)];
    i += 1;
    if (r instanceof Error) throw r;
    if (r === "pendurar")
      return new Promise((_, rej) =>
        opts.signal.addEventListener("abort", () =>
          rej(Object.assign(new Error(`abort ${url}`), { name: "AbortError" })),
        ),
      );
    return { status: r };
  };
  const monitor = criarMonitor({
    env: ENV,
    fetchFn,
    sleep: async (ms) => sleeps.push(ms),
    log: (m) => logs.push(m),
    timeoutMs: 50,
    ...over,
  });
  return { monitor, chamadas, logs, sleeps };
}

test("start, success and fail go to the right URL of the right window, with the run id", async () => {
  const { monitor, chamadas } = cliente([200]);
  const r = resumo();
  assert.equal(await monitor.iniciar(r), true);
  assert.equal(await monitor.concluir(r), true);
  assert.equal(
    await monitor.concluir(resumo({ resultado: "falha", motivoFim: "erro_inesperado" })),
    true,
  );
  assert.equal(await monitor.interromper(r, "SIGTERM"), true);
  const rid = `?rid=${r.execucaoId}`;
  assert.deepEqual(
    chamadas.map((c) => c.url),
    [`${URL2}/start${rid}`, `${URL2}${rid}`, `${URL2}/fail${rid}`, `${URL2}/fail${rid}`],
  );
  assert.ok(
    chamadas.every((c) => c.method === "POST" && c.headers["content-type"].includes("utf-8")),
  );
  const w1 = cliente([200]);
  await w1.monitor.concluir(resumo({ janela: { ...janela, id: 1, chave: "2026-12-05-j1" } }));
  assert.ok(w1.chamadas[0].url.startsWith(URL1));
  assert.match(chamadas[3].body, /interrompida \(SIGTERM\)/);
});

test("transient failures are retried within bounds; a rejected URL is not retried", async () => {
  const flaky = cliente([new Error("ECONNRESET"), 503, 200]);
  assert.equal(await flaky.monitor.iniciar(resumo()), true);
  assert.equal(flaky.chamadas.length, 3);
  assert.equal(flaky.sleeps.length, 2);

  const down = cliente([new Error("offline")]);
  assert.equal(await down.monitor.concluir(resumo()), false);
  assert.equal(down.chamadas.length, 3); // never more
  assert.match(down.logs.at(-1), /falhou \(rede\); a janela segue normalmente/);

  const rejected = cliente([404]);
  assert.equal(await rejected.monitor.concluir(resumo()), false);
  assert.equal(rejected.chamadas.length, 1);
  assert.match(rejected.logs.at(-1), /HTTP 404/);

  const lento = cliente(["pendurar"]);
  const t0 = Date.now();
  assert.equal(await lento.monitor.concluir(resumo()), false);
  assert.equal(lento.chamadas.length, 3);
  assert.ok(Date.now() - t0 < 5000, "each attempt is cut by its timeout");
  assert.match(lento.logs.at(-1), /tempo esgotado/);
});

test("the ping URL never appears in logs, even when the network error echoes it", async () => {
  const eco = cliente([new Error(`getaddrinfo failed for ${URL2}/start?rid=x`), 404]);
  await eco.monitor.iniciar(resumo());
  const todos = eco.logs.join("\n");
  assert.doesNotMatch(todos, /hc-ping|66666666/);
  const semUrl = criarMonitor({
    env: {},
    fetchFn: async () => assert.fail("no URL: no request"),
    log: (m) => eco.logs.push(m),
  });
  assert.equal(await semUrl.concluir(resumo()), false);
  assert.match(eco.logs.at(-1), /URL ausente/);
  assert.equal(semUrl.ativoPara(2), false);
  assert.equal(criarMonitor({ env: ENV }).ativoPara(2), true);
});

test("the monitor never throws, whatever the summary or transport does", async () => {
  const m = criarMonitor({ env: ENV, fetchFn: async () => ({ status: 200 }), log() {} });
  assert.equal(await m.concluir({}), false); // malformed summary
  const m2 = criarMonitor({
    env: ENV,
    fetchFn: () => {
      throw new Error("sync throw");
    },
    sleep: async () => {},
    log() {},
  });
  assert.equal(await m2.iniciar(resumo()), false);
});

// ---------------------------------------------------------------------------
// When the orchestrator pings
// ---------------------------------------------------------------------------

const estoqueOk = {
  encontrada: true,
  estado: "Ready",
  ultimoResultado: 0,
  ultimaExecucaoMs: local("2026-12-04T22:55") + 30_000,
};
const semTrabalho = () => ({
  resultado: "sucesso_sem_trabalho",
  codigoParada: "fila_vazia",
  etapas: { aquisicao: { codigo: "sem_elegiveis" }, publicacao: {} },
});

function mundo(
  inicio,
  {
    cfg = {},
    pipelines = [{ resumo: semTrabalho() }],
    lockOk = true,
    tarefas,
    fetchResp = [200],
  } = {},
) {
  let t = local(inicio);
  const w = { eventos: [], sleeps: [], chamadasPipeline: 0 };
  const fetchFn = async (url) => {
    w.eventos.push({ tipo: "ping", url, t });
    const r =
      fetchResp[
        Math.min(w.eventos.filter((e) => e.tipo === "ping").length - 1, fetchResp.length - 1)
      ];
    if (r instanceof Error) throw r;
    return { status: r };
  };
  const monitor = criarMonitor({
    env: ENV,
    fetchFn,
    sleep: async () => {},
    log: (m) => w.eventos.push({ tipo: "log", m }),
    timeoutMs: 50,
  });
  const deps = {
    now: () => t,
    sleep: async (ms) => {
      w.sleeps.push(ms);
      t += ms;
    },
    uuid: () => "exec-1",
    log: (m) => w.eventos.push({ tipo: "log", m }),
    monitor,
    statusTarefa: async (n) => {
      const f = (tarefas ?? { [PADROES.tarefaEstoque]: estoqueOk })[n];
      if (!f) throw new Error("tarefa não encontrada");
      return f;
    },
    adquirirLock: () =>
      lockOk
        ? {
            ok: true,
            release() {
              w.eventos.push({ tipo: "lock-liberado" });
            },
          }
        : { ok: false, holder: { pid: 1 }, release() {} },
    executarPipeline: async () => {
      w.eventos.push({ tipo: "pipeline", t });
      const p = pipelines[Math.min(w.chamadasPipeline, pipelines.length - 1)];
      w.chamadasPipeline += 1;
      if (!p) throw new Error("boom");
      t += 10 * MIN;
      return { exitCode: 0, forcado: false, ...p };
    },
    gravar() {},
  };
  w.run = () =>
    executarJanela({ persist: true, offsetMin: OFF, monitorar: true, rotulo: 1, ...cfg }, deps);
  return w;
}
const pings = (w) =>
  w.eventos
    .filter((e) => e.tipo === "ping")
    .map(
      (e) =>
        e.url.replace(/^https:\/\/hc-ping\.com\/[0-9a-f-]+/, "").replace(/\?rid=.*/, "") || "ok",
    );

test("an admitted scheduled window pings start, then success for 'no work'", async () => {
  const w = mundo("2026-12-04T23:30");
  const r = await w.run();
  assert.equal(r.motivoFim, "sem_trabalho");
  assert.equal(r.monitorado, true);
  assert.deepEqual(pings(w), ["/start", "ok"]);
  const ordem = w.eventos.map((e) => e.tipo).filter((t) => t !== "log");
  assert.ok(
    ordem.indexOf("pipeline") > ordem.indexOf("ping"),
    "start is sent before the first batch",
  );
  assert.ok(
    ordem.indexOf("lock-liberado") < ordem.lastIndexOf("ping"),
    "the final ping comes after the lock is free",
  );
});

test("budget exhaustion with a drained queue is a success signal", async () => {
  const esgotado = {
    resumo: {
      resultado: "parcial",
      codigoParada: "orcamento_ia_esgotado",
      etapas: {
        aquisicao: { codigo: "orcamento_ia_esgotado" },
        publicacao: { fila: 3, processadas: 3, ativadas: 3, falhas: 0 },
      },
    },
  };
  const w = mundo("2026-12-04T23:30", { pipelines: [esgotado] });
  const r = await w.run();
  assert.equal(r.motivoFim, "orcamento_esgotado");
  assert.deepEqual(pings(w), ["/start", "ok"]);
});

test("blocked preconditions, systemic failures and unexpected errors signal /fail", async () => {
  const bloqueado = mundo("2026-12-04T23:30", {
    tarefas: {
      [PADROES.tarefaEstoque]: { ...estoqueOk, ultimaExecucaoMs: local("2026-12-03T22:55") },
    },
  });
  assert.equal((await bloqueado.run()).motivoFim, "precondicao_atrasada");
  assert.deepEqual(pings(bloqueado), ["/start", "/fail"]);

  const sistemica = mundo("2026-12-04T23:30", {
    pipelines: [
      { resumo: { resultado: "falha_sistemica", codigoParada: "creditos_anthropic", etapas: {} } },
    ],
  });
  assert.equal((await sistemica.run()).resultado, "falha");
  assert.deepEqual(pings(sistemica), ["/start", "/fail"]);

  const erro = mundo("2026-12-04T23:30", { pipelines: [] });
  assert.equal((await erro.run()).motivoFim, "erro_inesperado");
  assert.deepEqual(pings(erro), ["/start", "/fail"]);
});

test("no pings for ignored, duplicate, wrong-window, unlabeled or non-monitored executions", async () => {
  const casos = {
    "outside any window": mundo("2026-12-05T10:00"),
    "overlapping trigger": mundo("2026-12-04T23:30", { lockOk: false }),
    "window 1 trigger firing inside window 2": mundo("2026-12-05T02:10", {
      cfg: { rotulo: 1 },
      tarefas: {
        [PADROES.tarefaEstoque]: estoqueOk,
        [PADROES.tarefaBackup]: {
          encontrada: true,
          estado: "Ready",
          ultimoResultado: 0,
          ultimaExecucaoMs: local("2026-12-05T02:00") + 40_000,
        },
      },
    }),
    "manual run without a label": mundo("2026-12-04T23:30", { cfg: { rotulo: null } }),
    "run without --monitorar": mundo("2026-12-04T23:30", { cfg: { monitorar: false } }),
  };
  for (const [nome, w] of Object.entries(casos)) {
    await w.run();
    assert.deepEqual(pings(w), [], nome);
  }
  assert.ok(
    casos["window 1 trigger firing inside window 2"].eventos.some((e) =>
      e.m?.includes("monitoramento desativado"),
    ),
  );
  assert.ok(
    casos["window 1 trigger firing inside window 2"].chamadasPipeline >= 1,
    "the work itself still runs",
  );
});

test("monitoring failures change neither the outcome nor the timeline", async () => {
  const bom = mundo("2026-12-04T23:30");
  const ruim = mundo("2026-12-04T23:30", { fetchResp: [new Error("offline")] });
  const a = await bom.run();
  const b = await ruim.run();
  assert.equal(b.motivoFim, a.motivoFim);
  assert.equal(b.resultado, a.resultado);
  assert.equal(b.fim, a.fim);
  assert.deepEqual(ruim.sleeps, bom.sleeps, "no extra waiting inside the window");
  const logs = ruim.eventos
    .filter((e) => e.tipo === "log")
    .map((e) => e.m)
    .join("\n");
  assert.doesNotMatch(logs, new RegExp(SEGREDO_NA_URL));
  assert.match(logs, /ping start falhou \(rede\)/);
});

// ---------------------------------------------------------------------------
// CLI wiring
// ---------------------------------------------------------------------------

test("--monitorar is for scheduled tasks only: it needs --persist and --janela", () => {
  assert.equal(parseNoturnoArgs(["--persist", "--janela=1", "--monitorar"]).monitorar, true);
  assert.equal(parseNoturnoArgs(["--persist", "--janela=1"]).monitorar, false);
  assert.throws(() => parseNoturnoArgs(["--monitorar"]), /exige --persist e --janela/);
  assert.throws(() => parseNoturnoArgs(["--persist", "--monitorar"]), /exige --persist e --janela/);
  assert.throws(
    () => parseNoturnoArgs(["--janela=1", "--monitorar"]),
    /exige --persist e --janela/,
  );
  assert.throws(() => parseNoturnoArgs(["--persist", "--janela=1", "--monitorar=1"]));
});

test("the preview path never builds a monitor and the launcher/registration wire -Monitor and the limits", () => {
  const noturno = fs.readFileSync(path.join(SRC, "noturno.mjs"), "utf8");
  const previa = noturno.indexOf("if (!opts.persist) {");
  assert.ok(
    previa > 0 && previa < noturno.indexOf("criarMonitor({"),
    "preview returns before a monitor exists",
  );
  const raiz = path.join(SRC, "..");
  const registro = fs.readFileSync(path.join(raiz, "Register-NoturnoTasks.ps1"), "utf8");
  assert.match(registro, /-Persist -Janela \{1\} -Monitor /);
  assert.match(registro, /Janela = 1; LimitMinutes = 148/);
  assert.match(registro, /Janela = 2; LimitMinutes = 400/);
  const lancador = fs.readFileSync(path.join(raiz, "run-noturno.ps1"), "utf8");
  assert.match(lancador, /--monitorar/);
  assert.match(lancador, /-Monitor requires -Persist and -Janela/);
  const readme = fs.readFileSync(path.join(raiz, "README.md"), "utf8");
  assert.match(readme, /148 min for window 1, 400 min for window 2/);
  assert.match(readme, /grace period\s+\*\*155 minutes\*\*/);
  assert.match(readme, /\*\*405 minutes\*\*/);
  assert.doesNotMatch(readme, /window \+ 30 min/);
});
