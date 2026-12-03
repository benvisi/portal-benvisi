// Exception e-mails: classification, deduplication, flood control, delivery
// failure isolation, redaction and the mocked transport. Nothing is sent.
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

import {
  MAX_EMAILS_POR_DIA,
  classificarIncidentes,
  estadoVazio,
  montarEmail,
  ocultarSegredos,
  planejarEnvio,
  registrarEnvio,
} from "../src/notificacoes.mjs";
import { criarTransporte, lerEstado, notificarResumo } from "../src/notificacoes-envio.mjs";
import { resumoDeFalhaInicial, RESULTADO } from "../src/pipeline-core.mjs";
import { resumoSimulado } from "../src/notificacoes-teste.mjs";

const H = 3_600_000;
const T0 = Date.parse("2026-12-01T09:00:00Z");
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), "notif-test-"));

function resumo(over = {}) {
  return {
    execucaoId: "exec-1",
    modo: "persist",
    inicio: "2026-12-01T09:00:00Z",
    resultado: "sucesso",
    codigoParada: "meta_atingida",
    precisaAtencao: false,
    etapas: {
      aquisicao: { estado: "executada", adquiridos: 2 },
      pontuacao: { estado: "executada", pontuados: 2 },
      aprovacao: { estado: "desativada" },
      publicacao: { estado: "executada", esgotadas: [] },
    },
    alertas: [],
    ...over,
  };
}
const falha = (resultado, codigoParada, mensagem = codigoParada) =>
  resumo({
    resultado,
    codigoParada,
    precisaAtencao: true,
    alertas: [{ codigo: codigoParada, mensagem }],
  });
const esgotada = (id) => ({
  publicacaoId: id,
  produto: "L1212",
  corCodigo: id.slice(-3),
  tentativas: 5,
  ultimoErro: "timeout",
  falhaPermanenteEm: "2026-12-01T08:00:00Z",
});
const comEsgotadas = (...ids) => {
  const r = resumo({
    precisaAtencao: true,
    alertas: [{ codigo: "publicacao_esgotada", mensagem: "x" }],
  });
  r.etapas.publicacao.esgotadas = ids.map(esgotada);
  return r;
};
const tipos = (r) => classificarIncidentes(r).map((i) => i.tipo);

test("notifies the five exception classes", () => {
  assert.deepEqual(tipos(falha("falha_sistemica", "falha_sistemica_aquisicao")), ["aquisicao"]);
  assert.deepEqual(tipos(falha("falha_sistemica", "site_bloqueado")), ["aquisicao"]);
  assert.deepEqual(tipos(falha("falha_sistemica", "creditos_anthropic")), ["anthropic"]);
  assert.deepEqual(tipos(falha("falha_configuracao", "migracao_ausente")), ["configuracao"]);
  assert.deepEqual(tipos(falha("falha_configuracao", "configuracao_invalida")), ["configuracao"]);
  assert.deepEqual(tipos(comEsgotadas("p-001")), ["publicacao_esgotada"]);
  assert.deepEqual(tipos(falha("erro", "erro")), ["erro"]);
  assert.deepEqual(tipos(falha("falha_sistemica", "publicacao_erro")), ["erro"]);
});

test("never notifies routine outcomes", () => {
  for (const r of [
    resumo(), // success
    resumo({ resultado: "sucesso_sem_trabalho", codigoParada: "fila_vazia" }),
    resumo({ resultado: "parcial", codigoParada: "limite_chamadas" }),
    resumo({ resultado: "parcial", codigoParada: "tempo_limite" }),
    resumo({ resultado: "parcial", codigoParada: "limite_diario" }),
    resumo({ resultado: "parcial", codigoParada: "publicacao_falhas" }), // retried automatically
    resumo({ resultado: "bloqueado", codigoParada: "execucao_sobreposta" }),
    resumo({ alertas: [{ codigo: "aprovacao_desativada", mensagem: "normal" }] }),
    // A preview never e-mails, even when it finds a problem.
    { ...falha("falha_configuracao", "migracao_ausente"), modo: "previa" },
  ])
    assert.deepEqual(classificarIncidentes(r), [], `${r.resultado}/${r.codigoParada}`);
});

test("dedup: same problem once per 24 h, then a reminder; resolved problems re-arm", () => {
  const r = falha("falha_sistemica", "creditos_anthropic");
  let p = planejarEnvio(r, estadoVazio(), T0);
  assert.equal(p.enviar.length, 1);
  let estado = registrarEnvio(p.estado, p.enviar, T0);

  p = planejarEnvio(r, estado, T0 + 2 * H);
  assert.equal(p.enviar.length, 0, "recurring failure within 24 h is suppressed");
  assert.deepEqual(p.suprimidos, ["anthropic:creditos_ou_autenticacao"]);
  estado = p.estado;

  p = planejarEnvio(r, estado, T0 + 25 * H);
  assert.equal(p.enviar.length, 1);
  assert.equal(p.enviar[0].lembrete, true);
  assert.equal(p.enviar[0].ocorrencias, 3);
  estado = registrarEnvio(p.estado, p.enviar, T0 + 25 * H);
  assert.match(montarEmail(p.enviar, r).assunto, /continua$/);

  // A blocked run proves nothing: the incident stays open.
  p = planejarEnvio(resumo({ resultado: "bloqueado" }), estado, T0 + 26 * H);
  assert.ok(p.estado.incidentes["anthropic:creditos_ou_autenticacao"]);
  // A completed run without the problem closes it; a recurrence is new again.
  p = planejarEnvio(resumo(), estado, T0 + 27 * H);
  assert.deepEqual(p.estado.incidentes, {});
  p = planejarEnvio(r, p.estado, T0 + 28 * H);
  assert.equal(p.enviar.length, 1);
  assert.equal(p.enviar[0].lembrete, false);
});

test("exhausted publications: only newly exhausted ones trigger an e-mail", () => {
  let p = planejarEnvio(comEsgotadas("p-001"), estadoVazio(), T0);
  assert.equal(p.enviar[0].publicacoes.length, 1);
  let estado = registrarEnvio(p.estado, p.enviar, T0);

  p = planejarEnvio(comEsgotadas("p-001"), estado, T0 + H);
  assert.equal(p.enviar.length, 0);
  p = planejarEnvio(comEsgotadas("p-001", "p-002"), estado, T0 + 2 * H);
  assert.deepEqual(
    p.enviar[0].publicacoes.map((x) => x.publicacaoId),
    ["p-002"],
  );
  estado = registrarEnvio(p.estado, p.enviar, T0 + 2 * H);
  // Re-queued (no longer listed) -> forgotten, so a new exhaustion is reported.
  p = planejarEnvio(comEsgotadas("p-002"), estado, T0 + 3 * H);
  assert.equal(p.estado.publicacoesNotificadas["p-001"], undefined);
});

test("flood control: at most MAX_EMAILS_POR_DIA e-mails in 24 h", () => {
  let estado = estadoVazio();
  let enviados = 0;
  for (let i = 0; i < MAX_EMAILS_POR_DIA + 3; i++) {
    // A different unexpected error every time: each would be "new".
    const p = planejarEnvio(falha("erro", `erro-${i}`), estado, T0 + i * 60_000);
    estado = p.enviar.length ? registrarEnvio(p.estado, p.enviar, T0 + i * 60_000) : p.estado;
    enviados += p.enviar.length ? 1 : 0;
    if (i >= MAX_EMAILS_POR_DIA) assert.equal(p.limiteDiario, true);
  }
  assert.equal(enviados, MAX_EMAILS_POR_DIA);
  const depois = planejarEnvio(falha("erro", "erro-novo"), estado, T0 + 25 * H);
  assert.equal(depois.enviar.length, 1, "window slides after 24 h");
});

test("e-mail: concise pt-BR with problem, affected work, action and log location", () => {
  const r = falha("falha_sistemica", "creditos_anthropic", "Your credit balance is too low");
  const { enviar } = planejarEnvio(r, estadoVazio(), T0);
  const email = montarEmail(enviar, r, {
    logs: { resumo: "C:\\logs\\pipeline-x.json", pasta: "C:\\logs" },
  });
  assert.equal(email.para, "josh@benvisi.com.br");
  assert.match(email.assunto, /^\[Portal Benvisi\] Imagens de produto: créditos ou autenticação/);
  for (const parte of [
    "Problema:",
    "Trabalho afetado:",
    "Ação recomendada:",
    "C:\\logs\\pipeline-x.json",
  ])
    assert.ok(email.texto.includes(parte), parte);
  assert.ok(email.texto.length < 2000);
});

test("redaction: no credential reaches an e-mail", () => {
  const env = {
    ANTHROPIC_API_KEY: "sk-ant-api03-SEGREDOabcdef123456",
    SUPABASE_SERVICE_ROLE_KEY: "service-role-secret-value",
  };
  const sujo =
    "401 invalid x-api-key sk-ant-api03-SEGREDOabcdef123456; jwt eyJhbGciOiJIUzI1NiJ9.eyJyb2xlIjoic2VydmljZV9yb2xlIn0.c2lnbmF0dXJlc2lnbg " +
    "url?apikey=abc123def456 Authorization: Bearer abcdefghijklmnop service-role-secret-value";
  const limpo = ocultarSegredos(sujo, env);
  for (const segredo of [
    "SEGREDO",
    "eyJhbGci",
    "abc123def456",
    "abcdefghijklmnop",
    "service-role-secret-value",
  ])
    assert.ok(!limpo.includes(segredo), segredo);
  assert.match(limpo, /apikey=\[oculto\]/);

  const r = falha("falha_sistemica", "creditos_anthropic", sujo);
  const { enviar } = planejarEnvio(r, estadoVazio(), T0);
  const email = montarEmail(enviar, r, { env });
  assert.ok(!email.texto.includes("SEGREDO") && !email.texto.includes("service-role-secret-value"));
});

test("delivery failure is reported, never thrown, and retried on the next run", async () => {
  const dir = tmp();
  const estadoFile = path.join(dir, "estado.json");
  const r = falha("falha_sistemica", "site_bloqueado");
  const quebrado = {
    tipo: "teste",
    enviar: async () => {
      throw new Error("SMTP down token=abc12345678");
    },
  };
  const res = await notificarResumo(r, { estadoFile, transporte: quebrado, agora: T0, env: {} });
  assert.equal(res.estado, "falha");
  assert.ok(!res.erro.includes("abc12345678"), "error text redacted");
  assert.equal(r.resultado, "falha_sistemica", "original result untouched");

  const enviados = [];
  const ok = { tipo: "teste", enviar: async (e) => enviados.push(e) };
  const res2 = await notificarResumo(r, {
    estadoFile,
    transporte: ok,
    agora: T0 + 60_000,
    env: {},
  });
  assert.equal(res2.estado, "enviada");
  assert.equal(enviados.length, 1);
  const res3 = await notificarResumo(r, { estadoFile, transporte: ok, agora: T0 + 2 * H, env: {} });
  assert.equal(res3.estado, "suprimida");
  assert.equal(enviados.length, 1);
});

test("a broken state location does not throw either", async () => {
  const dir = tmp();
  const res = await notificarResumo(falha("erro", "erro"), {
    estadoFile: dir, // a directory: cannot be written as a file
    transporte: { tipo: "teste", enviar: async () => {} },
    env: {},
  });
  assert.equal(res.estado, "falha");
});

test("state persists across executions in the state file", async () => {
  const dir = tmp();
  const estadoFile = path.join(dir, "estado.json");
  const transporte = { tipo: "teste", enviar: async () => {} };
  await notificarResumo(falha("erro", "erro"), { estadoFile, transporte, agora: T0, env: {} });
  const estado = lerEstado(estadoFile);
  assert.ok(estado.incidentes["erro:erro"].ultimoEnvioEm);
  assert.equal(estado.envios.length, 1);
  fs.writeFileSync(estadoFile, "{corrompido");
  assert.deepEqual(lerEstado(estadoFile), estadoVazio());
});

test("transports: mock by default writes a file and sends nothing; unknown is refused", async () => {
  const dir = tmp();
  const mock = criarTransporte({ NOTIFICACAO_MOCK_DIR: dir });
  assert.equal(mock.tipo, "mock");
  await mock.enviar({ para: "x", assunto: "a", texto: "b" });
  assert.equal(fs.readdirSync(dir).length, 1);
  assert.equal(criarTransporte({ NOTIFICACAO_TRANSPORTE: "desativado" }).tipo, "desativado");
  await assert.rejects(
    criarTransporte({ NOTIFICACAO_TRANSPORTE: "smtp" }).enviar({}),
    /não suportado/,
  );
});

test("failures before a summary existed still produce a notifiable summary", () => {
  const cfg = resumoDeFalhaInicial(
    new Error("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY must be set"),
    {
      persist: true,
      agora: T0,
      execucaoId: "x",
    },
  );
  assert.equal(cfg.resultado, RESULTADO.FALHA_CONFIGURACAO);
  assert.deepEqual(tipos(cfg), ["configuracao"]);
  const inesperado = resumoDeFalhaInicial(new Error("ENOSPC"), {
    persist: true,
    agora: T0,
    execucaoId: "y",
  });
  assert.equal(inesperado.resultado, RESULTADO.ERRO);
  assert.deepEqual(tipos(inesperado), ["erro"]);
});

test("simulation mode covers every class and the success case sends nothing", () => {
  for (const t of ["aquisicao", "anthropic", "configuracao", "publicacao_esgotada", "erro"])
    assert.deepEqual(tipos(resumoSimulado(t)), [t]);
  assert.deepEqual(tipos(resumoSimulado("sucesso")), []);
});
