import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

import {
  RESULTADO,
  codigoSaida,
  elegiveisParaAprovacao,
  executarPipeline,
  parsePipelineArgs,
} from "../src/pipeline-core.mjs";
import {
  LOCKS_HERDADOS_ENV,
  acquireOrInheritRunLock,
  acquireRunLock,
  descreverLocksHerdados,
} from "../src/runlock.mjs";

const T0 = Date.parse("2026-12-01T10:00:00Z");
const nunca = (nome) => () => {
  throw new Error(`${nome} não deveria ser chamado`);
};
const cfg = (over = {}) => ({
  habilitada: false,
  limite_diario: 0,
  usadas_hoje: 0,
  categorias_permitidas: [],
  versoes_politica_aceitas: [],
  publicacoes_automaticas_pendentes: 0,
  ...over,
});
const loteOk = (over = {}) => ({
  codigo: "meta_atingida",
  motivo: "meta atingida",
  selecionadas: 5,
  adquiridos: 3,
  naoEncontrados: 2,
  prontos: 3,
  semPontuacao: 0,
  chamadas: 3,
  pontuados: ["P1:01", "P2:02", "P3:03"],
  ...over,
});
const cand = (key, decision = "auto_approve", scoredAt = "2026-12-01T10:05:00Z", over = {}) => {
  const [produto, cor] = key.split(":");
  return {
    id: `id-${key}`,
    produto,
    cor_codigo: cor,
    status: "pendente",
    exige_aprovacao_humana: false,
    scoring_notes: {
      scored_at: scoredAt,
      confidence: "high",
      policy: { decision, reasons: [] },
    },
    ...over,
  };
};

function deps(over = {}) {
  let t = T0;
  const calls = { locks: 0, released: 0, lote: [], aprovar: [], pub: [] };
  const d = {
    calls,
    now: () => (t += 1000),
    uuid: () => "exec-1",
    verificarCompatibilidade: async () => ({ ok: true, faltando: [] }),
    adquirirLocks: async () => {
      calls.locks += 1;
      return { ok: true, release: () => (calls.released += 1) };
    },
    statusAprovacao: async () => cfg(),
    previaLote: nunca("previaLote"),
    previaPublicacao: nunca("previaPublicacao"),
    executarLote: async (o) => {
      calls.lote.push(o);
      return loteOk();
    },
    aprovar: async (id) => {
      calls.aprovar.push(id);
      return { ok: true, publicacaoId: `pub-${id}` };
    },
    executarPublicacao: async (o) => {
      calls.pub.push(o);
      return { codigo: "ok", fila: 2, processadas: 2, ativadas: 2, falhas: 0 };
    },
    listarPublicacoesEsgotadas: async () => [],
    ...over,
  };
  // The sweep reads the database: whatever the (possibly overridden) lote step scored is visible there.
  let banco = [];
  const executarLoteBase = d.executarLote;
  d.executarLote = async (o) => {
    const r = await executarLoteBase(o);
    banco = (r.pontuados ?? []).map((k) => cand(k));
    return r;
  };
  d.listarAprovaveis ??= async () => banco;
  return d;
}
const persist = (over = {}) => ({ ...parsePipelineArgs(["--persist"]), ...over });

test("args: preview by default, bounded limits, unknown options refused", () => {
  assert.deepEqual(parsePipelineArgs([]), {
    persist: false,
    maxCandidatos: 10,
    maxChamadas: 20,
    maxMinutos: 120,
    maxPublicacoes: 5,
    maxAprovacoes: 100,
    semAquisicao: false,
    resumoJson: null,
  });
  const p = parsePipelineArgs([
    "--persist",
    "--max-candidatos=120",
    "--max-chamadas=0",
    "--max-minutos=30",
    "--max-publicacoes=0",
  ]);
  assert.equal(p.persist, true);
  assert.equal(p.maxChamadas, 0);
  assert.equal(p.maxPublicacoes, 0);
  assert.throws(() => parsePipelineArgs(["--max-publicacoes=21"]));
  assert.throws(() => parsePipelineArgs(["--max-minutos=1"]));
  assert.throws(() => parsePipelineArgs(["--max-candidatos=2.5"]));
  assert.throws(() => parsePipelineArgs(["--persistir"]), /desconhecida/);
  assert.throws(() => parsePipelineArgs(["--persist=false"]));
});

test("preview is read-only: no locks, no acquisition, scoring, approval or publication", async () => {
  const d = deps({
    adquirirLocks: nunca("adquirirLocks"),
    executarLote: nunca("executarLote"),
    aprovar: nunca("aprovar"),
    executarPublicacao: nunca("executarPublicacao"),
    previaLote: async () => ({ codigo: "previa", selecionadas: 7 }),
    previaPublicacao: async () => ({ fila: 3 }),
  });
  const r = await executarPipeline(parsePipelineArgs([]), d);
  assert.equal(r.resultado, RESULTADO.PREVIA);
  assert.equal(r.etapas.aquisicao.selecionadas, 7);
  assert.equal(r.etapas.publicacao.fila, 3);
  assert.equal(r.etapas.aprovacao.estado, "desativada");
  assert.equal(codigoSaida(r), 0);
});

test("missing migration fails clearly before any lock or write", async () => {
  const d = deps({
    verificarCompatibilidade: async () => ({
      ok: false,
      faltando: ["get_aprovacao_automatica_status()"],
    }),
    adquirirLocks: nunca("adquirirLocks"),
    executarLote: nunca("executarLote"),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.resultado, RESULTADO.FALHA_CONFIGURACAO);
  assert.equal(r.precisaAtencao, true);
  assert.match(r.alertas[0].mensagem, /20261201_001\/002/);
  assert.equal(codigoSaida(r), 3);
});

test("overlapping run (lote/publicar/pipeline lock held): nothing runs, not an error", async () => {
  const d = deps({
    adquirirLocks: async () => ({ ok: false, holder: { pid: 4242 }, release: () => {} }),
    executarLote: nunca("executarLote"),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.resultado, RESULTADO.BLOQUEADO);
  assert.equal(r.precisaAtencao, false);
  assert.equal(codigoSaida(r), 0);
});

test("empty eligible queue and empty publication queue is a successful run", async () => {
  const d = deps({
    executarLote: async () =>
      loteOk({
        codigo: "sem_elegiveis",
        selecionadas: 0,
        adquiridos: 0,
        prontos: 0,
        chamadas: 0,
        pontuados: [],
      }),
    executarPublicacao: async () => ({
      codigo: "fila_vazia",
      fila: 0,
      processadas: 0,
      ativadas: 0,
      falhas: 0,
    }),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.resultado, RESULTADO.SEM_TRABALHO);
  assert.equal(r.precisaAtencao, false);
  assert.equal(d.calls.released, 1);
  assert.equal(codigoSaida(r), 0);
});

test("limits reach lote and publish; publication can be switched off", async () => {
  const d = deps({ executarPublicacao: nunca("executarPublicacao") });
  const r = await executarPipeline(
    persist({ maxCandidatos: 40, maxChamadas: 12, maxMinutos: 60, maxPublicacoes: 0 }),
    d,
  );
  assert.equal(d.calls.lote[0].limit, 40);
  assert.equal(d.calls.lote[0].maxChamadas, 12);
  assert.ok(d.calls.lote[0].maxMinutos <= 60 && d.calls.lote[0].maxMinutos >= 59);
  assert.equal(r.etapas.publicacao.estado, "desativada");
  assert.equal(r.etapas.pontuacao.chamadas, 3);
});

test("disabled automatic approval is normal: no approval calls, candidates left for humans", async () => {
  const d = deps({ aprovar: nunca("aprovar"), listarAprovaveis: nunca("listarAprovaveis") });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.etapas.aprovacao.estado, "desativada");
  assert.equal(r.etapas.aprovacao.revisaoHumana, 3);
  assert.equal(r.resultado, RESULTADO.SUCESSO);
  assert.equal(r.precisaAtencao, false);
  assert.equal(r.etapas.publicacao.ativadas, 2); // human approvals still publish
});

test("the sweep offers stored automatic verdicts whenever they were scored, never the rest", () => {
  const rows = [
    cand("A:1"),
    cand("B:2", "human_review"),
    cand("C:3", "auto_approve", "2026-11-27T16:00:00Z"), // scored by an earlier execution
    { ...cand("D:4"), status: "aprovado" },
    { ...cand("E:5"), scoring_notes: null },
    cand("F:6", "auto_approve", undefined, { exige_aprovacao_humana: true }),
  ];
  assert.deepEqual(
    elegiveisParaAprovacao(rows).map((r) => r.id),
    ["id-A:1", "id-C:3"],
  );
});

test("enabled approval: refusals go to humans; the daily cap stops the step and the run is partial", async () => {
  const respostas = {
    "id-P1:01": { ok: true, publicacaoId: "pub-1" },
    "id-P2:02": { ok: false, codigo: "CATEGORIA_NAO_HABILITADA" },
    "id-P3:03": { ok: false, codigo: "LIMITE_DIARIO_ATINGIDO" },
    "id-P4:04": { ok: true, publicacaoId: "nunca" },
  };
  const d = deps({
    statusAprovacao: async () => cfg({ habilitada: true, limite_diario: 1 }),
    executarLote: async () => loteOk({ pontuados: ["P1:01", "P2:02", "P3:03", "P4:04", "P5:05"] }),
    listarAprovaveis: async () =>
      ["P1:01", "P2:02", "P3:03", "P4:04", "P5:05"].map((k) =>
        k === "P5:05" ? cand(k, "human_review") : cand(k),
      ),
  });
  d.aprovar = async (id) => {
    d.calls.aprovar.push(id);
    return respostas[id];
  };
  const r = await executarPipeline(persist(), d);
  const a = r.etapas.aprovacao;
  assert.deepEqual(d.calls.aprovar, ["id-P1:01", "id-P2:02", "id-P3:03"]); // stopped at the cap
  assert.equal(a.oferecidos, 4);
  assert.equal(a.aprovadas, 1);
  assert.deepEqual(a.recusas, { CATEGORIA_NAO_HABILITADA: 1, LIMITE_DIARIO_ATINGIDO: 1 });
  assert.equal(a.revisaoHumana, 4); // P5 (human_review) + P2 + P3 + P4 not attempted
  assert.equal(r.resultado, RESULTADO.PARCIAL);
  assert.equal(r.codigoParada, "limite_diario");
  assert.equal(r.precisaAtencao, false);
});

test("kill switch flipped during the run stops the approval step", async () => {
  const d = deps({ statusAprovacao: async () => cfg({ habilitada: true, limite_diario: 9 }) });
  d.aprovar = async (id) => {
    d.calls.aprovar.push(id);
    return { ok: false, codigo: "APROVACAO_AUTOMATICA_DESATIVADA" };
  };
  const r = await executarPipeline(persist(), d);
  assert.equal(d.calls.aprovar.length, 1);
  assert.ok(r.alertas.some((x) => x.codigo === "aprovacao_desligada_durante_execucao"));
  // Turning automatic approval off is deliberate: no exception e-mail.
  assert.equal(r.precisaAtencao, false);
});

test("systemic acquisition/scoring failure is still the run's outcome (alert, exit code, locks)", async () => {
  for (const codigo of ["site_bloqueado", "falha_sistemica_aquisicao", "creditos_anthropic"]) {
    const d = deps({
      statusAprovacao: async () => cfg({ habilitada: true, limite_diario: 9 }),
      executarLote: async () => loteOk({ codigo, motivo: codigo }),
    });
    const r = await executarPipeline(persist(), d);
    assert.equal(r.resultado, RESULTADO.FALHA_SISTEMICA, codigo);
    assert.equal(r.codigoParada, codigo);
    assert.equal(r.precisaAtencao, true);
    assert.ok(r.alertas.some((a) => a.codigo === codigo));
    assert.equal(d.calls.released, 1, "locks released");
    assert.equal(codigoSaida(r), 1);
  }
});

test("run limits are partial, not failures", async () => {
  const d = deps({ executarLote: async () => loteOk({ codigo: "limite_chamadas", motivo: "x" }) });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.resultado, RESULTADO.PARCIAL);
  assert.equal(r.codigoParada, "limite_chamadas");
  assert.equal(r.precisaAtencao, false);
});

test("unexpected errors are reported and locks are always released", async () => {
  const d = deps({
    statusAprovacao: async () => cfg({ habilitada: true, limite_diario: 9 }),
    aprovar: async () => {
      throw new Error("fetch failed");
    },
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.resultado, RESULTADO.ERRO);
  assert.equal(d.calls.released, 1);
  assert.equal(codigoSaida(r), 1);
});

test("publication outcomes: run error is systemic; retryable item failures are routine", async () => {
  const erro = await executarPipeline(
    persist(),
    deps({ executarPublicacao: async () => ({ codigo: "erro", erro: "bucket indisponível" }) }),
  );
  assert.equal(erro.resultado, RESULTADO.FALHA_SISTEMICA);
  const falhas = await executarPipeline(
    persist(),
    deps({
      executarPublicacao: async () => ({
        codigo: "falhas",
        fila: 3,
        processadas: 3,
        ativadas: 2,
        falhas: 1,
      }),
    }),
  );
  assert.equal(falhas.resultado, RESULTADO.PARCIAL);
  // Retried automatically with backoff; only exhausted retries need a person.
  assert.equal(falhas.precisaAtencao, false);
});

test("exhausted publication retries need attention even on an otherwise good run", async () => {
  const esgotada = {
    publicacaoId: "pub-x",
    produto: "L1212",
    corCodigo: "001",
    tentativas: 5,
    ultimoErro: "timeout",
    falhaPermanenteEm: "2026-12-01T10:00:00Z",
  };
  const r = await executarPipeline(
    persist(),
    deps({ listarPublicacoesEsgotadas: async () => [esgotada] }),
  );
  assert.equal(r.resultado, RESULTADO.SUCESSO);
  assert.deepEqual(r.etapas.publicacao.esgotadas, [esgotada]);
  assert.ok(r.alertas.some((a) => a.codigo === "publicacao_esgotada"));
  assert.equal(r.precisaAtencao, true);
});

test("summary carries the fields a future exception e-mail needs", async () => {
  const r = await executarPipeline(persist(), deps());
  for (const k of [
    "versao",
    "execucaoId",
    "modo",
    "inicio",
    "fim",
    "duracaoS",
    "resultado",
    "codigoParada",
    "precisaAtencao",
    "limites",
    "compatibilidade",
    "aprovacaoConfig",
    "etapas",
    "alertas",
  ])
    assert.ok(k in r, k);
  assert.deepEqual(Object.keys(r.etapas), ["aquisicao", "pontuacao", "aprovacao", "publicacao"]);
});

// --- Lock inheritance ------------------------------------------------------------

const tmpLock = () => path.join(fs.mkdtempSync(path.join(os.tmpdir(), "lock-")), "x.lock");

test("children of the pipeline inherit its locks; standalone runs are refused", () => {
  const file = tmpLock();
  const pai = acquireRunLock(file, { pid: 5000, isAlive: () => true });
  assert.ok(pai.acquired);
  const env = { [LOCKS_HERDADOS_ENV]: descreverLocksHerdados([file]) };

  const filho = acquireOrInheritRunLock(file, { env, ppid: 5000 });
  assert.equal(filho.acquired, true);
  assert.equal(filho.inherited, true);
  filho.release(); // a child never releases the parent's lock
  assert.ok(fs.existsSync(file));

  // Standalone worker (no inheritance) while the pipeline holds the lock.
  assert.equal(acquireOrInheritRunLock(file, { env: {}, isAlive: () => true }).acquired, false);
  // Claimed inheritance from a process that is not the holder is refused.
  assert.equal(acquireOrInheritRunLock(file, { env, ppid: 6000 }).acquired, false);
});

test("stale inheritance claims are refused, never turned into a fresh lock", () => {
  const file = tmpLock();
  acquireRunLock(file, { pid: 5000, now: () => 1, isAlive: () => true });
  const env = { [LOCKS_HERDADOS_ENV]: JSON.stringify([{ file, pid: 5000, startedAt: 999 }]) };
  assert.equal(acquireOrInheritRunLock(file, { env, ppid: 5000 }).acquired, false);
  fs.rmSync(file);
  // Parent's lock is gone: the child must not silently take it over.
  assert.equal(acquireOrInheritRunLock(file, { env, ppid: 5000 }).acquired, false);
  assert.equal(fs.existsSync(file), false);
});

test("lote and publish take locks through the inheritance-aware helper", () => {
  const src = (f) => fs.readFileSync(new URL(`../src/${f}`, import.meta.url), "utf8");
  for (const f of ["lote.mjs", "publish.mjs"]) {
    assert.match(src(f), /acquireOrInheritRunLock\(/, f);
    assert.doesNotMatch(src(f), /[^r]acquireRunLock\(/, f);
  }
  // The pipeline only ever tries locks (non-blocking), so it cannot deadlock.
  assert.doesNotMatch(src("pipeline.mjs"), /while \(.*acquire/);
});
