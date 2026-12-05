// Pipeline behaviour around the AI spending budget: reaching it is normal operation (scoring
// stops, approval and publication continue, no e-mail); a ledger/configuration failure is an
// operational alert that still lets approved images publish.
import test from "node:test";
import assert from "node:assert/strict";

import {
  ALERTAS_ROTINA,
  ORCAMENTO_ESGOTADO,
  ORCAMENTO_FALHA,
  RESULTADO,
  codigoSaida,
  executarPipeline,
  parsePipelineArgs,
} from "../src/pipeline-core.mjs";
import {
  classificarIncidentes,
  montarEmail,
  planejarEnvio,
  registrarEnvio,
} from "../src/notificacoes.mjs";

const T0 = Date.parse("2026-12-04T20:00:00Z");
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
  selecionadas: 3,
  adquiridos: 3,
  naoEncontrados: 0,
  prontos: 3,
  semPontuacao: 0,
  chamadas: 3,
  pontuados: ["P1:01", "P2:02", "P3:03"],
  ...over,
});
const cand = (key) => {
  const [produto, cor] = key.split(":");
  return {
    id: `id-${key}`,
    produto,
    cor_codigo: cor,
    status: "pendente",
    exige_aprovacao_humana: false,
    scoring_notes: {
      scored_at: "2026-12-04T20:05:00Z",
      confidence: "high",
      policy: { decision: "auto_approve", reasons: [] },
    },
  };
};
const statusOk = {
  usadoDiaUsd: 0.2,
  limiteDiaUsd: 1,
  restanteDiaUsd: 0.8,
  avaliacoesDia: 5,
  limiteAvaliacoesDia: 20,
};

function deps(over = {}) {
  let t = T0;
  const calls = { lote: [], aprovar: [], pub: [], released: 0, orcamento: 0 };
  const d = {
    calls,
    now: () => (t += 1000),
    uuid: () => "exec-1",
    verificarCompatibilidade: async () => ({ ok: true, faltando: [] }),
    adquirirLocks: async () => ({ ok: true, release: () => (calls.released += 1) }),
    statusAprovacao: async () => cfg({ habilitada: true, limite_diario: 50 }),
    previaLote: async () => ({ codigo: "previa", selecionadas: 4 }),
    previaPublicacao: async () => ({ fila: 2 }),
    verificarOrcamento: async () => {
      calls.orcamento += 1;
      return { estado: "ok", status: statusOk };
    },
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
const persist = () => parsePipelineArgs(["--persist"]);
const alertCodes = (r) => r.alertas.map((a) => a.codigo);

test("budget exhausted before the run: nothing is acquired or scored, publication still runs", async () => {
  const d = deps({
    verificarOrcamento: async () => ({
      estado: "esgotado",
      causa: "usd_dia",
      motivo: "limite diário de gasto com IA atingido",
      status: { ...statusOk, usadoDiaUsd: 0.99, restanteDiaUsd: 0.01 },
    }),
    executarLote: nunca("executarLote"),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.resultado, RESULTADO.PARCIAL);
  assert.equal(r.codigoParada, ORCAMENTO_ESGOTADO);
  assert.equal(r.precisaAtencao, false); // normal operation
  assert.equal(codigoSaida(r), 0);
  assert.equal(d.calls.pub.length, 1, "already-approved images are still published");
  assert.equal(r.etapas.publicacao.estado, "executada");
  assert.equal(r.etapas.pontuacao.chamadas, 0);
  assert.equal(r.orcamentoIa.antes.estado, "esgotado");
  assert.equal(r.orcamentoIa.depois.estado, "esgotado");
  assert.deepEqual(classificarIncidentes(r), []); // no e-mail
  assert.equal(d.calls.released, 1);
});

test("budget reached during scoring: this run's scored candidates are still approved and published", async () => {
  const d = deps({
    executarLote: async () =>
      loteOk({
        codigo: ORCAMENTO_ESGOTADO,
        motivo: "limite de gasto com IA atingido (parado; veja npm run orcamento)",
        prontos: 2,
        pontuados: ["P1:01", "P2:02"],
      }),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.resultado, RESULTADO.PARCIAL);
  assert.equal(r.codigoParada, ORCAMENTO_ESGOTADO);
  assert.equal(r.precisaAtencao, false);
  assert.deepEqual(d.calls.aprovar, ["id-P1:01", "id-P2:02"]);
  assert.equal(d.calls.pub.length, 1);
  assert.ok(alertCodes(r).includes(ORCAMENTO_ESGOTADO));
  assert.ok(ALERTAS_ROTINA.includes(ORCAMENTO_ESGOTADO));
  assert.deepEqual(classificarIncidentes(r), []);
});

test("budget exhaustion is not mistaken for the credits/auth outage", async () => {
  const r = await executarPipeline(
    persist(),
    deps({ executarLote: async () => loteOk({ codigo: ORCAMENTO_ESGOTADO, motivo: "x" }) }),
  );
  assert.ok(!alertCodes(r).includes("creditos_anthropic"));
  const credits = await executarPipeline(
    persist(),
    deps({
      executarLote: async () => loteOk({ codigo: "creditos_anthropic", motivo: "sem crédito" }),
    }),
  );
  assert.equal(credits.resultado, RESULTADO.FALHA_SISTEMICA);
  assert.equal(credits.precisaAtencao, true);
});

test("ledger/configuration failure before the run: no acquisition, publication still runs, operational alert", async () => {
  const d = deps({
    verificarOrcamento: async () => ({
      estado: "falha",
      causa: "ledger_ausente",
      motivo: "ledger.jsonl ausente embora a pasta tenha sido inicializada",
    }),
    executarLote: nunca("executarLote"),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.resultado, RESULTADO.FALHA_SISTEMICA);
  assert.equal(r.codigoParada, ORCAMENTO_FALHA);
  assert.equal(r.precisaAtencao, true);
  assert.equal(codigoSaida(r), 1);
  assert.equal(d.calls.pub.length, 1, "publication continues");
  assert.equal(r.etapas.publicacao.estado, "executada");
  assert.ok(alertCodes(r).includes(ORCAMENTO_FALHA));
  const incidents = classificarIncidentes(r);
  assert.deepEqual(incidents, [{ tipo: "orcamento_ia", chave: "orcamento_ia:falha" }]);
  const mail = montarEmail(incidents, r, { logs: { resumo: "r.json", pasta: "logs" } });
  assert.match(mail.assunto, /controle de gasto com IA/);
  assert.match(mail.texto, /npm run orcamento/);
  assert.match(mail.texto, /ledger\.jsonl ausente/);
});

test("ledger failure reported by lote mid-run: scored candidates are approved, publication runs, one incident", async () => {
  const d = deps({
    executarLote: async () =>
      loteOk({
        codigo: ORCAMENTO_FALHA,
        motivo: "controle de gasto com IA indisponível",
        prontos: 1,
        pontuados: ["P1:01"],
      }),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.resultado, RESULTADO.FALHA_SISTEMICA);
  assert.equal(r.codigoParada, ORCAMENTO_FALHA);
  assert.deepEqual(d.calls.aprovar, ["id-P1:01"]);
  assert.equal(d.calls.pub.length, 1);
  assert.equal(classificarIncidentes(r).length, 1);
});

test("a failure of the budget check itself is an operational failure, never a silent pass", async () => {
  const d = deps({
    verificarOrcamento: async () => {
      throw new Error("EPERM: operation not permitted");
    },
    executarLote: nunca("executarLote"),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.codigoParada, ORCAMENTO_FALHA);
  assert.equal(r.orcamentoIa.antes.estado, "falha");
  assert.equal(d.calls.pub.length, 1);
});

test("an operational budget alert is reported even when publication then also fails", async () => {
  const d = deps({
    verificarOrcamento: async () => ({ estado: "falha", causa: "excesso_pendente", motivo: "x" }),
    executarLote: nunca("executarLote"),
    executarPublicacao: async () => ({ codigo: "erro", erro: "falha na publicação" }),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.codigoParada, "publicacao_erro");
  const tipos = classificarIncidentes(r).map((i) => i.tipo);
  assert.ok(tipos.includes("orcamento_ia"), "budget incident is not lost");
  assert.ok(tipos.includes("erro"));
});

test("a healthy budget changes nothing and the summary records before/after", async () => {
  let n = 0;
  const d = deps({
    verificarOrcamento: async () => ({
      estado: "ok",
      status: { ...statusOk, avaliacoesDia: 5 + 3 * n++ },
    }),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.resultado, RESULTADO.SUCESSO);
  assert.equal(d.calls.lote.length, 1);
  assert.equal(r.orcamentoIa.antes.status.avaliacoesDia, 5);
  assert.equal(r.orcamentoIa.depois.status.avaliacoesDia, 8);
});

test("preview reports the budget and stays read-only", async () => {
  const d = deps({
    adquirirLocks: nunca("adquirirLocks"),
    executarLote: nunca("executarLote"),
    verificarOrcamento: async () => ({ estado: "esgotado", causa: "usd_mes", motivo: "mês" }),
  });
  const r = await executarPipeline(parsePipelineArgs([]), d);
  assert.equal(r.resultado, RESULTADO.PREVIA);
  assert.equal(r.orcamentoIa.antes.estado, "esgotado");
  assert.deepEqual(classificarIncidentes(r), []);
});

test("pipelines without a budget check keep their previous summary shape (null)", async () => {
  const d = deps();
  delete d.verificarOrcamento;
  const r = await executarPipeline(persist(), d);
  assert.equal(r.orcamentoIa, null);
  assert.equal(r.resultado, RESULTADO.SUCESSO);
});

test("budget incident e-mails are deduplicated like other incidents; exhaustion never e-mails", async () => {
  const falha = await executarPipeline(
    persist(),
    deps({
      verificarOrcamento: async () => ({
        estado: "falha",
        causa: "ledger_corrompido",
        motivo: "linha 4 ilegível",
      }),
    }),
  );
  const first = planejarEnvio(falha, undefined, T0);
  assert.equal(first.enviar.length, 1);
  assert.equal(first.enviar[0].tipo, "orcamento_ia");
  const sent = registrarEnvio(first.estado, first.enviar, T0);
  const second = planejarEnvio(falha, sent, T0 + 3_600_000);
  assert.equal(second.enviar.length, 0);
  assert.deepEqual(second.suprimidos, ["orcamento_ia:falha"]);

  const esgotado = await executarPipeline(
    persist(),
    deps({
      verificarOrcamento: async () => ({ estado: "esgotado", causa: "usd_dia", motivo: "x" }),
    }),
  );
  assert.equal(planejarEnvio(esgotado, undefined, T0).enviar.length, 0);
});
