// Reliability hotfix after the first overnight run: approval sweep independent of the run that
// scored the candidate, independent pipeline stages, acquisition failure classification and the
// window's drain mode. Mocked dependencies only: no network, no database, no paid calls.
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  RESULTADO,
  codigoSaida,
  executarPipeline,
  parsePipelineArgs,
} from "../src/pipeline-core.mjs";
import {
  MAX_PAGINAS_VARREDURA,
  PAGINA_VARREDURA,
  carregarRecusas,
  registrarRecusa,
  varrerAprovaveis,
} from "../src/aprovacao-varredura.mjs";
import {
  TIPO_BLOCO,
  TIPO_ITEM,
  classificarBloco,
  decidirBloqueio,
  itensIndisponiveis,
  resumirAquisicao,
  tipoDoItem,
} from "../src/aquisicao-classificacao.mjs";
import { verifyAndAcquire } from "../src/lacoste.mjs";
import { parseArgs } from "../src/args.mjs";
import { PADROES, deveDrenar, executarJanela } from "../src/noturno-core.mjs";
import { criarExecutorPipeline } from "../src/noturno.mjs";

const FAKE = path.join(
  path.dirname(fileURLToPath(import.meta.url)),
  "helpers",
  "fake-pipeline.mjs",
);
const T0 = Date.parse("2026-12-05T06:00:00Z");
const nunca = (nome) => () => {
  throw new Error(`${nome} não deveria ser chamado`);
};
const cfg = (over = {}) => ({
  habilitada: true,
  limite_diario: 500,
  usadas_hoje: 0,
  categorias_permitidas: ["a"],
  versoes_politica_aceitas: ["v1"],
  publicacoes_automaticas_pendentes: 0,
  ...over,
});
const semLote = (over = {}) => ({
  codigo: "sem_elegiveis",
  motivo: "sem mais combinações elegíveis",
  selecionadas: 0,
  adquiridos: 0,
  naoEncontrados: 0,
  prontos: 0,
  semPontuacao: 0,
  chamadas: 0,
  pontuados: [],
  ...over,
});
// A candidate as stored in the database (scored by SOME earlier execution).
const cand = (key, over = {}) => {
  const [produto, cor] = key.split(":");
  return {
    id: `id-${key}`,
    produto,
    cor_codigo: cor,
    status: "pendente",
    exige_aprovacao_humana: false,
    scoring_notes: {
      scored_at: "2026-12-04T23:40:00Z",
      confidence: "high",
      policy: { decision: "auto_approve", reasons: [] },
    },
    ...over,
  };
};
const medio = (key) =>
  cand(key, {
    scoring_notes: {
      scored_at: "2026-12-04T23:40:00Z",
      confidence: "medium",
      policy: { decision: "human_review", reasons: ["confidence-not-high"] },
    },
  });

function deps(over = {}) {
  let t = T0;
  const calls = { aprovar: [], pub: [], lote: 0, recusas: [], released: 0 };
  return {
    calls,
    now: () => (t += 1000),
    uuid: () => "exec-1",
    verificarCompatibilidade: async () => ({ ok: true, faltando: [] }),
    adquirirLocks: async () => ({ ok: true, release: () => (calls.released += 1) }),
    statusAprovacao: async () => cfg(),
    executarLote: async () => {
      calls.lote += 1;
      return semLote();
    },
    listarAprovaveis: async () => [],
    registrarRecusa: async (c, codigo) => calls.recusas.push([c.id, codigo]),
    aprovar: async (id) => {
      calls.aprovar.push(id);
      return { ok: true, publicacaoId: `pub-${id}` };
    },
    executarPublicacao: async (o) => {
      calls.pub.push(o);
      return { codigo: "ok", fila: 3, processadas: 3, ativadas: 3, falhas: 0 };
    },
    listarPublicacoesEsgotadas: async () => [],
    ...over,
  };
}
const persist = (over = {}) => ({ ...parsePipelineArgs(["--persist"]), ...over });

// ---------------------------------------------------------------------------
// A. Approval sweep
// ---------------------------------------------------------------------------

test("candidates scored by an earlier execution are approved even when this run scored nothing", async () => {
  const d = deps({ listarAprovaveis: async () => [cand("A:1"), cand("B:2")] });
  const r = await executarPipeline(persist(), d);
  assert.deepEqual(d.calls.aprovar, ["id-A:1", "id-B:2"]);
  assert.equal(r.etapas.aprovacao.aprovadas, 2);
  assert.equal(r.etapas.aprovacao.recuperadas, 2);
  assert.equal(r.etapas.aprovacao.revisaoHumana, 0);
  assert.equal(d.calls.pub.length, 1, "their publications are processed in the same run");
  assert.equal(r.resultado, RESULTADO.SUCESSO);
  assert.equal(r.precisaAtencao, false);
});

test("candidates scored by this run and by earlier runs are told apart", async () => {
  const d = deps({
    executarLote: async () =>
      semLote({ codigo: "meta_atingida", prontos: 2, pontuados: ["N:1", "N:2"] }),
    listarAprovaveis: async () => [cand("OLD:1"), cand("N:1"), cand("N:2")],
  });
  d.aprovar = async (id) => {
    d.calls.aprovar.push(id);
    return id === "id-N:2" ? { ok: false, codigo: "CATEGORIA_NAO_HABILITADA" } : { ok: true };
  };
  const r = await executarPipeline(persist(), d);
  assert.equal(r.etapas.aprovacao.aprovadas, 2);
  assert.equal(r.etapas.aprovacao.recuperadas, 1);
  assert.equal(r.etapas.aprovacao.revisaoHumana, 1, "of this run's 2 scored, 1 goes to a person");
});

test("recovery after an interruption: stranded candidates are approved by the next run, once", async () => {
  // Run 1 died between scoring and approval; the database still holds both verdicts as pending.
  const banco = new Map([
    ["id-A:1", cand("A:1")],
    ["id-B:2", cand("B:2")],
  ]);
  const aprovados = [];
  const arranjo = () =>
    deps({
      listarAprovaveis: async () => [...banco.values()],
      aprovar: async (id) => {
        // Same contract as the RPC: an already approved candidate is not pending anymore.
        if (!banco.has(id)) return { ok: false, codigo: "TRANSICAO_INVALIDA" };
        banco.delete(id);
        aprovados.push(id);
        return { ok: true, publicacaoId: `pub-${id}` };
      },
    });
  const r1 = await executarPipeline(persist(), arranjo());
  const r2 = await executarPipeline(persist(), arranjo());
  assert.deepEqual(aprovados, ["id-A:1", "id-B:2"], "each candidate approved exactly once");
  assert.equal(r1.etapas.aprovacao.aprovadas, 2);
  assert.equal(r2.etapas.aprovacao.oferecidos, 0);
});

test("one offer per candidate even when a page boundary returns it twice", async () => {
  const d = deps({ listarAprovaveis: async () => [cand("A:1"), cand("A:1"), cand("B:2")] });
  await executarPipeline(persist(), d);
  assert.deepEqual(d.calls.aprovar, ["id-A:1", "id-B:2"]);
});

test("human review, medium confidence and policy objections are never offered to the RPC", async () => {
  const d = deps({
    listarAprovaveis: async () => [
      medio("M:1"),
      cand("H:1", { exige_aprovacao_humana: true }),
      cand("R:1", {
        scoring_notes: {
          confidence: "high",
          policy: { decision: "auto_approve", reasons: ["secondary-has-person"] },
        },
      }),
      cand("S:1", { status: "aprovado" }),
      cand("OK:1"),
    ],
  });
  const r = await executarPipeline(persist(), d);
  assert.deepEqual(d.calls.aprovar, ["id-OK:1"]);
  assert.equal(r.etapas.aprovacao.oferecidos, 1);
});

test("the RPC stays the gate: its refusals are counted, remembered, and never retried in the run", async () => {
  const d = deps({ listarAprovaveis: async () => [cand("A:1"), cand("B:2"), cand("C:3")] });
  d.aprovar = async (id) => {
    d.calls.aprovar.push(id);
    return id === "id-B:2"
      ? { ok: false, codigo: "VERSAO_POLITICA_NAO_ACEITA" }
      : { ok: true, publicacaoId: "p" };
  };
  const r = await executarPipeline(persist(), d);
  assert.deepEqual(r.etapas.aprovacao.recusas, { VERSAO_POLITICA_NAO_ACEITA: 1 });
  assert.deepEqual(d.calls.recusas, [["id-B:2", "VERSAO_POLITICA_NAO_ACEITA"]]);
  assert.equal(d.calls.aprovar.filter((x) => x === "id-B:2").length, 1);
});

test("disabled approval (kill switch): no sweep and no approval call", async () => {
  const d = deps({
    statusAprovacao: async () => cfg({ habilitada: false }),
    listarAprovaveis: nunca("listarAprovaveis"),
    aprovar: nunca("aprovar"),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.etapas.aprovacao.estado, "desativada");
  assert.equal(r.precisaAtencao, false);
});

test("kill switch flipped mid-sweep and the daily cap stop the sweep without remembering a refusal", async () => {
  for (const [codigo, parada] of [
    ["APROVACAO_AUTOMATICA_DESATIVADA", null],
    ["LIMITE_DIARIO_ATINGIDO", "limite_diario"],
  ]) {
    const d = deps({ listarAprovaveis: async () => [cand("A:1"), cand("B:2"), cand("C:3")] });
    d.aprovar = async (id) => {
      d.calls.aprovar.push(id);
      return id === "id-A:1" ? { ok: true, publicacaoId: "p" } : { ok: false, codigo };
    };
    const r = await executarPipeline(persist(), d);
    assert.deepEqual(d.calls.aprovar, ["id-A:1", "id-B:2"], codigo);
    assert.deepEqual(d.calls.recusas, [], "a run-level refusal says nothing about the candidate");
    assert.equal(r.etapas.aprovacao.aprovadas, 1);
    if (parada) assert.equal(r.codigoParada, parada);
    assert.equal(r.precisaAtencao, false);
    assert.equal(d.calls.pub.length, 1, "publication still runs");
  }
});

test("the sweep is bounded by --max-aprovacoes and can be switched off", async () => {
  const muitos = Array.from({ length: 300 }, (_, i) => cand(`P${i}:1`));
  const d = deps({ listarAprovaveis: async () => muitos });
  const r = await executarPipeline(persist({ maxAprovacoes: 40 }), d);
  assert.equal(d.calls.aprovar.length, 40);
  assert.equal(r.etapas.aprovacao.oferecidos, 40);
  const off = deps({ listarAprovaveis: nunca("listarAprovaveis"), aprovar: nunca("aprovar") });
  await executarPipeline(persist({ maxAprovacoes: 0 }), off);
  assert.equal(parsePipelineArgs(["--max-aprovacoes=0"]).maxAprovacoes, 0);
  assert.throws(() => parsePipelineArgs(["--max-aprovacoes=501"]));
});

test("window deadline and run time limit stop the sweep before the next approval", async () => {
  let t = T0;
  const d = deps({
    now: () => t,
    prazoAdmissao: T0 + 60_000,
    listarAprovaveis: async () => [cand("A:1"), cand("B:2"), cand("C:3")],
  });
  d.aprovar = async (id) => {
    d.calls.aprovar.push(id);
    t += 45_000; // each approval takes 45 s; the window admits work for 60 s
    return { ok: true, publicacaoId: "p" };
  };
  const r = await executarPipeline(persist(), d);
  assert.equal(d.calls.aprovar.length, 2);
  assert.ok(r.alertas.some((a) => a.codigo === "tempo_limite"));
  assert.equal(r.precisaAtencao, false, "a deadline is routine, not an incident");
});

test("an exhausted AI budget still lets the sweep and publication drain stored verdicts", async () => {
  const d = deps({
    verificarOrcamento: async () => ({ estado: "esgotado", causa: "usd_dia", motivo: "limite" }),
    executarLote: nunca("executarLote"),
    listarAprovaveis: async () => [cand("A:1")],
  });
  const r = await executarPipeline(persist(), d);
  assert.deepEqual(d.calls.aprovar, ["id-A:1"]);
  assert.equal(r.etapas.pontuacao.chamadas, 0, "no scoring, no paid call");
  assert.equal(r.codigoParada, "orcamento_ia_esgotado");
});

// ---------------------------------------------------------------------------
// Sweep helper: bounded, resumable, no starvation
// ---------------------------------------------------------------------------

test("remembered refusals are skipped and cannot starve newer eligible candidates", async () => {
  const todas = Array.from({ length: 450 }, (_, i) => cand(`P${i}:1`));
  const recusas = Object.fromEntries(todas.slice(0, 430).map((c) => [c.id, Date.now() + 1e6]));
  const paginas = [];
  const lerPagina = async (offset, tamanho) => {
    paginas.push(offset);
    return todas.slice(offset, offset + tamanho);
  };
  const ofertas = await varrerAprovaveis({ limite: 100, lerPagina, recusas });
  assert.equal(ofertas.length, 20, "only the 20 not-refused candidates are offered");
  assert.equal(ofertas[0].id, "id-P430:1", "oldest eligible first, beyond the refused ones");
  assert.ok(paginas.length <= MAX_PAGINAS_VARREDURA);
  assert.ok(PAGINA_VARREDURA > 0);
});

test("the sweep stops reading pages once it has enough", async () => {
  const lerPagina = async (offset) => {
    assert.ok(offset < PAGINA_VARREDURA, "a second page was not needed");
    return Array.from({ length: PAGINA_VARREDURA }, (_, i) => cand(`Q${i}:1`));
  };
  assert.equal((await varrerAprovaveis({ limite: 10, lerPagina, recusas: {} })).length, 10);
});

test("refusal memory expires, survives a corrupt file and is machine-local", () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "recusas-"));
  const file = path.join(dir, "sub", "r.json");
  try {
    assert.deepEqual(carregarRecusas(file), {});
    registrarRecusa(file, "id-1", { now: 1_000, horas: 1 });
    assert.deepEqual(carregarRecusas(file, 2_000), { "id-1": 1_000 + 3_600_000 });
    assert.deepEqual(carregarRecusas(file, 1_000 + 3_600_001), {}, "expired");
    fs.writeFileSync(file, "{not json");
    assert.deepEqual(carregarRecusas(file), {});
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

// ---------------------------------------------------------------------------
// B. Independent stages
// ---------------------------------------------------------------------------

test("an acquisition failure does not strand approval or publication, and stays a failure", async () => {
  for (const [codigo, resultado] of [
    ["site_bloqueado", RESULTADO.FALHA_SISTEMICA],
    ["falha_sistemica_aquisicao", RESULTADO.FALHA_SISTEMICA],
    ["creditos_anthropic", RESULTADO.FALHA_SISTEMICA],
    ["erro", RESULTADO.ERRO],
  ]) {
    const d = deps({
      executarLote: async () => semLote({ codigo, motivo: `motivo ${codigo}` }),
      listarAprovaveis: async () => [cand("A:1"), cand("B:2")],
    });
    const r = await executarPipeline(persist(), d);
    assert.deepEqual(d.calls.aprovar, ["id-A:1", "id-B:2"], codigo);
    assert.equal(d.calls.pub.length, 1, codigo);
    assert.equal(r.etapas.aprovacao.recuperadas, 2, codigo);
    assert.equal(r.resultado, resultado, "reported as a failure, never as a success");
    assert.equal(r.codigoParada, codigo);
    assert.equal(r.precisaAtencao, true, "alert / exception e-mail / Healthchecks /fail stay on");
    assert.ok(r.alertas.some((a) => a.codigo === codigo));
    assert.equal(codigoSaida(r), 1);
    assert.equal(d.calls.released, 1);
  }
});

test("overlap and operator interruption still stop everything (nothing is drained)", async () => {
  for (const codigo of ["bloqueado", "interrompido"]) {
    const d = deps({
      executarLote: async () => semLote({ codigo }),
      aprovar: nunca("aprovar"),
      executarPublicacao: nunca("executarPublicacao"),
      listarAprovaveis: nunca("listarAprovaveis"),
    });
    const r = await executarPipeline(persist(), d);
    assert.notEqual(r.resultado, RESULTADO.ERRO, "nothing was called, so nothing threw");
    assert.equal(r.etapas.aprovacao.estado, "nao_executada", codigo);
    assert.equal(r.etapas.publicacao.estado, "nao_executada", codigo);
  }
});

test("a publication error after an acquisition failure reports the publication failure", async () => {
  const d = deps({
    executarLote: async () => semLote({ codigo: "site_bloqueado" }),
    executarPublicacao: async () => ({ codigo: "erro", erro: "bucket" }),
  });
  const r = await executarPipeline(persist(), d);
  assert.equal(r.codigoParada, "publicacao_erro");
  assert.ok(
    r.alertas.some((a) => a.codigo === "site_bloqueado"),
    "the first failure stays visible",
  );
});

test("drain mode (--sem-aquisicao): no acquisition, no scoring; approval and publication run", async () => {
  const args = parsePipelineArgs(["--persist", "--sem-aquisicao"]);
  assert.equal(args.semAquisicao, true);
  assert.throws(() => parsePipelineArgs(["--sem-aquisicao=1"]));
  const d = deps({
    executarLote: nunca("executarLote"),
    listarAprovaveis: async () => [cand("A:1")],
  });
  const r = await executarPipeline(args, d);
  assert.equal(r.etapas.aquisicao.estado, "desativada");
  assert.equal(r.etapas.pontuacao.estado, "desativada");
  assert.equal(r.etapas.aprovacao.aprovadas, 1);
  assert.equal(d.calls.pub.length, 1);
  const vazio = await executarPipeline(
    args,
    deps({
      executarLote: nunca("executarLote"),
      executarPublicacao: async () => ({ codigo: "fila_vazia", fila: 0, processadas: 0 }),
    }),
  );
  assert.equal(vazio.resultado, RESULTADO.SEM_TRABALHO);
});

// ---------------------------------------------------------------------------
// C. Acquisition failure classification
// ---------------------------------------------------------------------------

const sessao = (resposta) => ({
  origin: "https://www.lacoste.com.br",
  page: { evaluate: async () => resposta },
});
const produto = (over = {}) => ({
  masterProductId: "P1",
  color: { id: "01", label: "Branco", url: "https://x" },
  name: "Polo",
  gallery: { images: [{ type: "image", url: "https://i/1" }] },
  ...over,
});

test("storefront answers are told apart from missing answers", async () => {
  const caso = async (resposta) => (await verifyAndAcquire(sessao(resposta), "P1", "01")).sinalSite;
  // Product-level answers: the session works, the product is just not available.
  assert.equal(await caso({ httpStatus: 200, json: { status: 404 } }), false);
  assert.equal(
    await caso({ httpStatus: 200, json: { product: produto({ masterProductId: "OUTRO" }) } }),
    false,
  );
  assert.equal(
    await caso({ httpStatus: 200, json: { product: produto({ color: { id: "99" } }) } }),
    false,
  );
  // No usable answer: challenge page, network error, unrecognizable JSON.
  assert.equal(await caso({ httpStatus: 403, json: null, bodyLength: 900 }), true);
  assert.equal(await caso({ fetchError: "Failed to fetch" }), true);
  assert.equal(await caso({ httpStatus: 200, json: {} }), true);
  const ok = await verifyAndAcquire(
    sessao({ httpStatus: 200, json: { product: produto() } }),
    "P1",
    "01",
  );
  assert.equal(ok.outcome, "EXACT_MATCH");
});

test("item types and the compact acquisition summary", () => {
  const results = [
    { produto: "A", cor: "1", outcome: "EXACT_MATCH" },
    { produto: "B", cor: "2", outcome: "NOT_FOUND", sinalSite: false },
    { produto: "C", cor: "3", outcome: "NOT_FOUND", sinalSite: true },
    { produto: "D", cor: "4", outcome: "PRODUCT_FOUND_COLOR_NOT_FOUND" },
    { produto: "E", cor: "5", outcome: "ITEM_ERROR" },
  ];
  assert.deepEqual(results.map(tipoDoItem), [
    TIPO_ITEM.ENCONTRADO,
    TIPO_ITEM.INDISPONIVEL,
    TIPO_ITEM.SINAL_SITE,
    TIPO_ITEM.INDISPONIVEL,
    TIPO_ITEM.SINAL_SITE,
  ]);
  const r = resumirAquisicao(results);
  assert.deepEqual([r.encontrados, r.indisponiveis, r.sinaisSite], [1, 2, 2]);
  assert.deepEqual(
    itensIndisponiveis(r).map((i) => i.produto),
    ["B", "D"],
  );
});

const bloco = (itens, over = {}) => ({
  code: 0,
  achados: 0,
  resumo: resumirAquisicao(itens.map((outcome, i) => outcomeItem(outcome, i))),
  ...over,
});
const outcomeItem = (kind, i) => ({
  produto: `P${i}`,
  cor: "1",
  ...(kind === "indisponivel"
    ? { outcome: "NOT_FOUND", sinalSite: false }
    : kind === "sinal"
      ? { outcome: "NOT_FOUND", sinalSite: true }
      : { outcome: "EXACT_MATCH" }),
});

test("ordinary unavailable products never count as a site problem", () => {
  const c = classificarBloco(
    bloco(["indisponivel", "indisponivel", "indisponivel", "indisponivel", "indisponivel"]),
  );
  assert.equal(c.tipo, TIPO_BLOCO.ORDINARIO);
  // Three such blocks in a row is the first overnight run's situation: nothing suspicious.
  for (let i = 0; i < 3; i += 1)
    assert.equal(
      classificarBloco(bloco(["indisponivel", "indisponivel"])).tipo,
      TIPO_BLOCO.ORDINARIO,
    );
});

test("a block with at least one definitive answer is ordinary; one candidate is simply ok", () => {
  assert.equal(
    classificarBloco(bloco(["sinal", "sinal", "indisponivel"])).tipo,
    TIPO_BLOCO.ORDINARIO,
  );
  assert.equal(classificarBloco(bloco(["sinal"], { achados: 1 })).tipo, TIPO_BLOCO.OK);
  assert.equal(
    classificarBloco({ code: 0, achados: 0, resumo: resumirAquisicao([]) }).tipo,
    TIPO_BLOCO.ORDINARIO,
  );
});

test("genuine site/browser failures are suspected", () => {
  assert.equal(classificarBloco(bloco(["sinal", "sinal", "sinal"])).tipo, TIPO_BLOCO.SUSPEITO);
  assert.equal(classificarBloco(bloco(["indisponivel"], { code: 1 })).tipo, TIPO_BLOCO.SUSPEITO);
  assert.equal(classificarBloco({ code: 0, achados: 0, resumo: null }).tipo, TIPO_BLOCO.SUSPEITO);
  assert.equal(
    classificarBloco({ code: 0, achados: 0, resumo: { ...resumirAquisicao([]), fatal: true } })
      .tipo,
    TIPO_BLOCO.SUSPEITO,
  );
});

test("cooldown: once, bounded by every deadline, never after an interruption", () => {
  const base = {
    cooldownsUsados: 0,
    agora: T0,
    cooldownMs: 10 * 60_000,
    prazos: [Infinity, T0 + 3_600_000],
  };
  assert.equal(decidirBloqueio(base), "cooldown");
  assert.equal(decidirBloqueio({ ...base, cooldownsUsados: 1 }), "parar", "only one pause per run");
  assert.equal(decidirBloqueio({ ...base, prazos: [T0 + 12 * 60_000] }), "parar", "no room left");
  assert.equal(decidirBloqueio({ ...base, interrompido: true }), "parar");
  assert.equal(decidirBloqueio({ ...base, cooldownMs: 0 }), "parar", "can be disabled");
});

test("acquire.mjs accepts --resumo-json and keeps the previous arguments working", () => {
  const a = parseArgs(["--produtos=A:1", "--resumo-json=x.json"]);
  assert.equal(a.resumoJson, "x.json");
  assert.equal(parseArgs(["--produtos=A:1"]).resumoJson, null);
});

// ---------------------------------------------------------------------------
// Overnight window: drain after an acquisition failure
// ---------------------------------------------------------------------------

const MIN = 60_000;
const local = (s) => Date.parse(`${s}:00-04:00`);
const estoqueOk = {
  encontrada: true,
  estado: "Ready",
  ultimoResultado: 0,
  ultimaExecucaoMs: local("2026-12-04T22:55") + 30_000,
};
const pub = (fila, processadas = fila, falhas = 0) => ({
  fila,
  processadas,
  ativadas: processadas,
  falhas,
});
const resumoPipe = (over = {}, etapas = {}) => ({
  execucaoId: "p",
  resultado: "sucesso",
  codigoParada: "meta_atingida",
  precisaAtencao: false,
  alertas: [],
  etapas: {
    aquisicao: { codigo: "meta_atingida", adquiridos: 5 },
    pontuacao: { chamadas: 5, pontuados: 5 },
    aprovacao: { aprovadas: 4 },
    publicacao: pub(20),
    ...etapas,
  },
  ...over,
});
const siteBloqueado = (etapas) =>
  resumoPipe(
    { resultado: "falha_sistemica", codigoParada: "site_bloqueado", precisaAtencao: true },
    { aquisicao: { codigo: "site_bloqueado", adquiridos: 0 }, ...etapas },
  );
const drenado = (etapas) =>
  resumoPipe(
    {},
    {
      aquisicao: { codigo: "aquisicao_desativada", adquiridos: 0 },
      pontuacao: { chamadas: 0, pontuados: 0 },
      ...etapas,
    },
  );

function janela(passos) {
  let t = local("2026-12-04T23:30");
  const w = { chamadas: [], logs: [], gravados: [] };
  let i = 0;
  w.run = () =>
    executarJanela(
      { persist: true, offsetMin: -240 },
      {
        now: () => t,
        sleep: async (ms) => (t += ms),
        uuid: () => "j1",
        log: (m) => w.logs.push(m),
        statusTarefa: async () => estoqueOk,
        adquirirLock: () => ({ ok: true, release() {} }),
        executarPipeline: async (req) => {
          w.chamadas.push(req.args);
          const resumo = passos[Math.min(i, passos.length - 1)];
          i += 1;
          t += 10 * MIN;
          return { exitCode: 0, forcado: false, resumo };
        },
        gravar: (r) => w.gravados.push(structuredClone(r)),
      },
    );
  return w;
}

test("deveDrenar: only an acquisition failure with approved images waiting", () => {
  const n = PADROES.publicacoesPorLote;
  assert.equal(
    deveDrenar({ resumo: siteBloqueado({ publicacao: pub(n) }), publicacoesPorLote: n }),
    true,
  );
  assert.equal(
    deveDrenar({ resumo: siteBloqueado({ publicacao: pub(3) }), publicacoesPorLote: n }),
    false,
  );
  // A queue smaller than the batch limit was listed whole and processed by the failed batch itself.
  assert.equal(
    deveDrenar({ resumo: siteBloqueado({ publicacao: pub(19) }), publicacoesPorLote: n }),
    false,
  );
  // ...unless that batch was cut short before reaching the end of the queue.
  assert.equal(
    deveDrenar({ resumo: siteBloqueado({ publicacao: pub(15, 8) }), publicacoesPorLote: n }),
    true,
  );
  // A few failed publications do not abandon the rest of the backlog while others are published...
  assert.equal(
    deveDrenar({ resumo: siteBloqueado({ publicacao: pub(n, n, 2) }), publicacoesPorLote: n }),
    true,
  );
  // ...but a batch that published nothing stops the drain (bounded retries).
  assert.equal(
    deveDrenar({
      resumo: siteBloqueado({ publicacao: { ...pub(n, n, n), ativadas: 0 } }),
      publicacoesPorLote: n,
    }),
    false,
  );
  const credito = resumoPipe({ resultado: "falha_sistemica", codigoParada: "creditos_anthropic" });
  assert.equal(deveDrenar({ resumo: credito, publicacoesPorLote: n }), false);
  assert.equal(deveDrenar({ resumo: null, publicacoesPorLote: n }), false);
});

test("site blocked with a publication backlog: the window drains it, then ends as the failure it is", async () => {
  const w = janela([
    siteBloqueado(),
    drenado({ publicacao: pub(20) }),
    drenado({ publicacao: pub(7) }),
  ]);
  const r = await w.run();
  assert.equal(w.chamadas.length, 3);
  assert.equal(w.chamadas[0].semAquisicao, undefined);
  assert.equal(w.chamadas[1].semAquisicao, true);
  assert.equal(w.chamadas[2].semAquisicao, true);
  assert.equal(r.resultado, "falha", "monitoring still gets /fail");
  assert.equal(r.motivoFim, "pipeline_site_bloqueado");
  assert.equal(r.precisaAtencao, true);
  assert.equal(r.drenagem.lotes, 2);
});

test("drain continues past isolated publication failures while others are published", async () => {
  const w = janela([
    siteBloqueado({ publicacao: pub(20, 20, 1) }),
    drenado({ publicacao: pub(20, 20, 2) }),
    drenado({ publicacao: pub(5) }),
  ]);
  const r = await w.run();
  assert.equal(w.chamadas.length, 3);
  assert.equal(r.drenagem.lotes, 2);
  assert.equal(r.motivoFim, "pipeline_site_bloqueado");
});

test("site blocked with nothing to drain ends the window at once, as before", async () => {
  const w = janela([siteBloqueado({ publicacao: pub(2) }), drenado()]);
  const r = await w.run();
  assert.equal(w.chamadas.length, 1);
  assert.equal(r.motivoFim, "pipeline_site_bloqueado");
  assert.equal(r.drenagem, undefined);
});

test("drain stops when it makes no progress, and a new failure replaces the reason", async () => {
  const semProgresso = janela([
    siteBloqueado(),
    drenado({ aprovacao: { aprovadas: 0 }, publicacao: { ...pub(20), ativadas: 0 } }),
    drenado(),
  ]);
  const r1 = await semProgresso.run();
  assert.equal(semProgresso.chamadas.length, 2);
  assert.equal(r1.motivoFim, "pipeline_site_bloqueado");

  const novaFalha = janela([
    siteBloqueado(),
    resumoPipe({
      resultado: "falha_sistemica",
      codigoParada: "publicacao_erro",
      precisaAtencao: true,
    }),
  ]);
  const r2 = await novaFalha.run();
  assert.equal(r2.motivoFim, "pipeline_publicacao_erro");
  assert.equal(r2.resultado, "falha");
});

test("a healthy window never enters drain mode", async () => {
  const w = janela([resumoPipe({ resultado: "sucesso_sem_trabalho", codigoParada: "fila_vazia" })]);
  const r = await w.run();
  assert.equal(r.motivoFim, "sem_trabalho");
  assert.equal(r.drenagem, undefined);
});

test("the child pipeline receives --sem-aquisicao only in drain mode", async () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "drain-"));
  try {
    const ecos = [];
    const exec = criarExecutorPipeline({
      logFile: path.join(dir, "n.log"),
      tmpDir: dir,
      workerDir: dir,
      script: FAKE,
      log() {},
    });
    for (const semAquisicao of [false, true]) {
      const r = await exec({
        args: {
          maxCandidatos: 5,
          maxChamadas: 5,
          maxMinutos: 30,
          maxPublicacoes: 20,
          ...(semAquisicao ? { semAquisicao } : {}),
        },
        deadlineMs: Date.now() + 60_000,
        watchdogMs: Date.now() + 120_000,
      });
      ecos.push(r.resumo.eco.argv);
    }
    assert.ok(!ecos[0].includes("--sem-aquisicao"));
    assert.ok(ecos[1].includes("--sem-aquisicao"));
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
});
