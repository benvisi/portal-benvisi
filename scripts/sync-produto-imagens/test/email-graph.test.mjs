// Microsoft Graph e-mail transport with mocked authentication and HTTP.
// Nothing here touches the network, a real credential or a real mailbox.
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

import {
  ErroEmail,
  criarTransporteGraph,
  esperaRetryAfter,
  variaveisGraphFaltando,
} from "../src/email-graph.mjs";
import { executarEmailTeste, montarEmailTeste } from "../src/email-teste.mjs";
import {
  caminhoEstado,
  criarTransporte,
  lerEstado,
  notificarResumo,
} from "../src/notificacoes-envio.mjs";

const SEGREDO = "s3gr3d0-FALSO-12345678";
const ENV = {
  AZURE_TENANT_ID: "tenant-falso",
  AZURE_CLIENT_ID: "client-falso",
  PORTAL_BENVISI_CLIENT_SECRET: SEGREDO,
  MAIL_SENDER: "portal@benvisi.com.br",
};
const EMAIL = {
  para: "josh@benvisi.com.br",
  assunto: "Assunto — acentuação ção",
  texto: "Olá, mundo ✓",
};

function resposta(status, { headers = {}, corpo = null } = {}) {
  return {
    status,
    headers: { get: (n) => headers[n.toLowerCase()] ?? null },
    json: async () => {
      if (corpo === null) throw new Error("sem corpo");
      return corpo;
    },
  };
}

/** Fake msal client + fetch; records everything. */
function montar(respostas, { tokenErro } = {}) {
  const chamadas = { cliente: [], token: [], fetch: [], espera: [] };
  const fila = [...respostas];
  const deps = {
    criarCliente: (cfg) => {
      chamadas.cliente.push(cfg);
      return {
        acquireTokenByClientCredential: async (req) => {
          chamadas.token.push(req);
          if (tokenErro) throw tokenErro;
          return { accessToken: `token-falso-${chamadas.token.length}` };
        },
      };
    },
    fetch: async (url, init) => {
      chamadas.fetch.push({ url, init });
      const r = fila.shift();
      if (r instanceof Error) throw r;
      return r;
    },
    dormir: async (ms) => void chamadas.espera.push(ms),
  };
  return { chamadas, transporte: criarTransporteGraph(ENV, deps) };
}

test("variaveisGraphFaltando lista só nomes, nunca valores", () => {
  assert.deepEqual(variaveisGraphFaltando(ENV), []);
  assert.deepEqual(
    variaveisGraphFaltando({ ...ENV, MAIL_SENDER: " ", AZURE_TENANT_ID: undefined }),
    ["AZURE_TENANT_ID", "MAIL_SENDER"],
  );
});

test("envio: autoridade do tenant, escopo .default, POST UTF-8 e saveToSentItems", async () => {
  const { chamadas, transporte } = montar([resposta(202)]);
  const r = await transporte.enviar(EMAIL);
  assert.equal(r.status, 202);
  assert.deepEqual(chamadas.cliente[0], {
    tenant: "tenant-falso",
    clientId: "client-falso",
    segredo: SEGREDO,
  });
  assert.deepEqual(chamadas.token[0].scopes, ["https://graph.microsoft.com/.default"]);
  const { url, init } = chamadas.fetch[0];
  assert.equal(url, "https://graph.microsoft.com/v1.0/users/portal%40benvisi.com.br/sendMail");
  assert.equal(init.method, "POST");
  assert.equal(init.headers.Authorization, "Bearer token-falso-1");
  assert.match(init.headers["Content-Type"], /application\/json; charset=utf-8/);
  const corpo = JSON.parse(init.body);
  assert.equal(corpo.saveToSentItems, true);
  assert.equal(corpo.message.subject, EMAIL.assunto);
  assert.equal(corpo.message.body.content, EMAIL.texto);
  assert.deepEqual(corpo.message.toRecipients, [
    { emailAddress: { address: "josh@benvisi.com.br" } },
  ]);
});

test("o cliente msal (cache de token) é reutilizado entre envios", async () => {
  const { chamadas, transporte } = montar([resposta(202), resposta(202)]);
  await transporte.enviar(EMAIL);
  await transporte.enviar(EMAIL);
  assert.equal(chamadas.cliente.length, 1);
  assert.equal(chamadas.token.length, 2);
  assert.ok(
    chamadas.token.every((t) => t.skipCache === false),
    "o cache só é ignorado após um 401",
  );
});

test("configuração ausente: erro claro, sem rede e sem vazar valores", async () => {
  const chamadas = [];
  const t = criarTransporteGraph(
    { ...ENV, PORTAL_BENVISI_CLIENT_SECRET: "" },
    { fetch: async () => chamadas.push(1), criarCliente: () => assert.fail("não deve autenticar") },
  );
  await assert.rejects(
    () => t.enviar(EMAIL),
    (e) =>
      e instanceof ErroEmail &&
      e.tipo === "configuracao" &&
      /PORTAL_BENVISI_CLIENT_SECRET/.test(e.message),
  );
  assert.equal(chamadas.length, 0);
});

test("destinatário inválido é recusado antes de qualquer chamada", async () => {
  const { chamadas, transporte } = montar([]);
  await assert.rejects(() => transporte.enviar({ ...EMAIL, para: "sem-arroba" }), {
    tipo: "configuracao",
  });
  assert.equal(chamadas.fetch.length, 0);
});

test("429 respeita Retry-After e reenvia; 503 também", async () => {
  const { chamadas, transporte } = montar([
    resposta(429, { headers: { "retry-after": "7" } }),
    resposta(503),
    resposta(202),
  ]);
  await transporte.enviar(EMAIL);
  assert.deepEqual(chamadas.espera, [7000, 4000]);
  assert.equal(chamadas.fetch.length, 3);
});

test("Retry-After acima do limite não espera nem reenvia", async () => {
  const { chamadas, transporte } = montar([resposta(429, { headers: { "retry-after": "600" } })]);
  await assert.rejects(
    () => transporte.enviar(EMAIL),
    (e) => e.tipo === "limitado" && e.status === 429,
  );
  assert.equal(chamadas.fetch.length, 1);
  assert.deepEqual(chamadas.espera, []);
});

test("limitação persistente termina após o máximo de tentativas", async () => {
  const { chamadas, transporte } = montar([resposta(429), resposta(429), resposta(429)]);
  await assert.rejects(() => transporte.enviar(EMAIL), { tipo: "limitado" });
  assert.equal(chamadas.fetch.length, 3);
});

test("401 renova o token uma vez (sem cache); segundo 401 falha", async () => {
  const a = montar([resposta(401), resposta(202)]);
  await a.transporte.enviar(EMAIL);
  assert.deepEqual(
    a.chamadas.token.map((t) => t.skipCache),
    [false, true],
  );
  assert.equal(a.chamadas.fetch[1].init.headers.Authorization, "Bearer token-falso-2");

  const b = montar([resposta(401), resposta(401)]);
  await assert.rejects(() => b.transporte.enviar(EMAIL), { tipo: "autenticacao", status: 401 });
  assert.equal(b.chamadas.fetch.length, 2);
});

test("timeout ou queda após o envio é incerto e NUNCA é reenviado", async () => {
  const timeout = Object.assign(new Error("The operation was aborted due to timeout"), {
    name: "TimeoutError",
  });
  const { chamadas, transporte } = montar([timeout, resposta(202)]);
  await assert.rejects(
    () => transporte.enviar(EMAIL),
    (e) => e.resultadoIncerto === true && e.tipo === "incerto",
  );
  assert.equal(chamadas.fetch.length, 1, "sem segundo envio");
});

test("HTTP 500/502/504 é incerto e não é reenviado", async () => {
  for (const status of [500, 502, 504]) {
    const { chamadas, transporte } = montar([resposta(status), resposta(202)]);
    await assert.rejects(
      () => transporte.enviar(EMAIL),
      (e) => e.resultadoIncerto === true,
    );
    assert.equal(chamadas.fetch.length, 1);
  }
});

test("falha de conexão antes do envio (DNS) é repetida com segurança", async () => {
  const dns = Object.assign(new TypeError("fetch failed"), { cause: { code: "ENOTFOUND" } });
  const { chamadas, transporte } = montar([dns, resposta(202)]);
  await transporte.enviar(EMAIL);
  assert.equal(chamadas.fetch.length, 2);
});

test("403 (RBAC) falha sem repetir, com o código mas sem segredos", async () => {
  const { chamadas, transporte } = montar([
    resposta(403, { corpo: { error: { code: "ErrorAccessDenied", message: SEGREDO } } }),
  ]);
  await assert.rejects(
    () => transporte.enviar(EMAIL),
    (e) => {
      assert.equal(e.tipo, "autenticacao");
      assert.match(e.message, /HTTP 403, ErrorAccessDenied/);
      assert.ok(!e.message.includes(SEGREDO));
      return true;
    },
  );
  assert.equal(chamadas.fetch.length, 1);
});

test("erro de autenticação do msal não vaza o segredo nem a mensagem original", async () => {
  const erro = Object.assign(
    new Error(`AADSTS7000215: Invalid client secret ${SEGREDO} Trace ID: x`),
    { errorCode: "invalid_client" },
  );
  const { chamadas, transporte } = montar([], { tokenErro: erro });
  await assert.rejects(
    () => transporte.enviar(EMAIL),
    (e) => {
      assert.equal(e.tipo, "autenticacao");
      assert.ok(!e.message.includes(SEGREDO));
      assert.match(e.message, /invalid_client/);
      return true;
    },
  );
  assert.equal(chamadas.fetch.length, 0);
});

test("esperaRetryAfter: segundos, data HTTP e valores inválidos", () => {
  assert.equal(esperaRetryAfter("5"), 5000);
  assert.equal(
    esperaRetryAfter("Wed, 01 Dec 2026 09:00:10 GMT", Date.parse("2026-12-01T09:00:00Z")),
    10_000,
  );
  assert.equal(esperaRetryAfter("amanhã"), null);
  assert.equal(esperaRetryAfter(null), null);
});

// ---------------------------------------------------------------------------
// Integration with the notification module
// ---------------------------------------------------------------------------
const tmp = () => fs.mkdtempSync(path.join(os.tmpdir(), "graph-test-"));
const incidente = {
  execucaoId: "e1",
  modo: "persist",
  inicio: "2026-12-01T09:00:00Z",
  resultado: "erro",
  codigoParada: "erro",
  precisaAtencao: true,
  alertas: [{ codigo: "erro", mensagem: "falha" }],
  etapas: {},
};
const T0 = Date.parse("2026-12-01T09:00:00Z");

test("o transporte mock não suprime uma notificação real posterior", async () => {
  const dir = tmp();
  const env = { NOTIFICACAO_ESTADO_FILE: path.join(dir, "estado.json"), NOTIFICACAO_MOCK_DIR: dir };
  const mock = await notificarResumo(incidente, {
    env: { ...env, NOTIFICACAO_TRANSPORTE: "mock" },
    agora: T0,
  });
  assert.equal(mock.estado, "enviada");
  assert.notEqual(
    caminhoEstado({ ...env, NOTIFICACAO_TRANSPORTE: "mock" }),
    caminhoEstado({ ...env, NOTIFICACAO_TRANSPORTE: "graph" }),
  );

  const { chamadas, transporte } = montar([resposta(202)]);
  const real = await notificarResumo(incidente, {
    env: { ...env, NOTIFICACAO_TRANSPORTE: "graph" },
    transporte,
    agora: T0 + 1000,
  });
  assert.equal(real.estado, "enviada");
  assert.equal(chamadas.fetch.length, 1);
  assert.equal(
    lerEstado(caminhoEstado({ ...env, NOTIFICACAO_TRANSPORTE: "graph" })).envios.length,
    1,
  );
});

test("graph sem configuração: falha reportada, sem exceção, nada marcado como enviado", async () => {
  const dir = tmp();
  const env = {
    NOTIFICACAO_TRANSPORTE: "graph",
    NOTIFICACAO_ESTADO_FILE: path.join(dir, "e.json"),
  };
  const r = await notificarResumo(incidente, { env, agora: T0 });
  assert.equal(r.estado, "falha");
  assert.match(r.erro, /faltam AZURE_TENANT_ID/);
  assert.equal(lerEstado(caminhoEstado(env)).envios.length, 0);
});

test("resultado incerto fica registrado como enviado (sem duplicar) e é reportado", async () => {
  const dir = tmp();
  const env = {
    NOTIFICACAO_TRANSPORTE: "graph",
    NOTIFICACAO_ESTADO_FILE: path.join(dir, "e.json"),
  };
  const timeout = Object.assign(new Error("timeout"), { name: "TimeoutError" });
  const a = montar([timeout]);
  const r1 = await notificarResumo(incidente, { env, transporte: a.transporte, agora: T0 });
  assert.equal(r1.estado, "incerta");
  const b = montar([resposta(202)]);
  const r2 = await notificarResumo(incidente, {
    env,
    transporte: b.transporte,
    agora: T0 + 3_600_000,
  });
  assert.equal(r2.estado, "suprimida");
  assert.equal(b.chamadas.fetch.length, 0);
});

test("falha definitiva não é registrada e a próxima execução tenta de novo", async () => {
  const dir = tmp();
  const env = {
    NOTIFICACAO_TRANSPORTE: "graph",
    NOTIFICACAO_ESTADO_FILE: path.join(dir, "e.json"),
  };
  const a = montar([resposta(403, { corpo: { error: { code: "ErrorAccessDenied" } } })]);
  const r1 = await notificarResumo(incidente, { env, transporte: a.transporte, agora: T0 });
  assert.equal(r1.estado, "falha");
  const b = montar([resposta(202)]);
  const r2 = await notificarResumo(incidente, {
    env,
    transporte: b.transporte,
    agora: T0 + 1000,
  });
  assert.equal(r2.estado, "enviada");
});

const DIA = 24 * 3_600_000;
const comEsgotadas = (...ids) => ({
  ...incidente,
  resultado: "sucesso",
  codigoParada: "meta_atingida",
  etapas: {
    publicacao: {
      estado: "executada",
      esgotadas: ids.map((id) => ({
        publicacaoId: id,
        produto: "L1212",
        corCodigo: "001",
        tentativas: 5,
        ultimoErro: "timeout",
        falhaPermanenteEm: "2026-12-01T08:00:00Z",
      })),
    },
  },
});

test("publicação esgotada com resultado incerto recebe lembrete após 24 h", async () => {
  const dir = tmp();
  const env = {
    NOTIFICACAO_TRANSPORTE: "graph",
    NOTIFICACAO_ESTADO_FILE: path.join(dir, "e.json"),
  };
  const resumo = comEsgotadas("pub-001");
  const timeout = Object.assign(new Error("timeout"), { name: "TimeoutError" });

  const a = montar([timeout]);
  assert.equal(
    (await notificarResumo(resumo, { env, transporte: a.transporte, agora: T0 })).estado,
    "incerta",
  );
  // Not duplicated right away...
  const b = montar([resposta(202)]);
  const logo = await notificarResumo(resumo, {
    env,
    transporte: b.transporte,
    agora: T0 + 3_600_000,
  });
  assert.equal(logo.estado, "suprimida");
  assert.equal(b.chamadas.fetch.length, 0);
  // ...but reminded after 24 h, flagged as a reminder.
  const c = montar([resposta(202)]);
  const lembrete = await notificarResumo(resumo, {
    env,
    transporte: c.transporte,
    agora: T0 + DIA + 1000,
  });
  assert.equal(lembrete.estado, "enviada");
  assert.match(lembrete.assunto, /continua/);
  assert.match(JSON.parse(c.chamadas.fetch[0].init.body).message.body.content, /Continua pendente/);
  // Once confirmed, it is never reminded again.
  const d = montar([resposta(202)]);
  const depois = await notificarResumo(resumo, {
    env,
    transporte: d.transporte,
    agora: T0 + 3 * DIA,
  });
  assert.equal(depois.estado, "suprimida");
  assert.equal(d.chamadas.fetch.length, 0);
});

test("publicação esgotada com envio confirmado nunca é reenviada", async () => {
  const dir = tmp();
  const env = {
    NOTIFICACAO_TRANSPORTE: "graph",
    NOTIFICACAO_ESTADO_FILE: path.join(dir, "e.json"),
  };
  const resumo = comEsgotadas("pub-002");
  const a = montar([resposta(202)]);
  assert.equal(
    (await notificarResumo(resumo, { env, transporte: a.transporte, agora: T0 })).estado,
    "enviada",
  );
  const b = montar([resposta(202)]);
  const r = await notificarResumo(resumo, { env, transporte: b.transporte, agora: T0 + 5 * DIA });
  assert.equal(r.estado, "suprimida");
  assert.equal(b.chamadas.fetch.length, 0);
});

test("incidente com resultado incerto recebe lembrete após 24 h", async () => {
  const dir = tmp();
  const env = {
    NOTIFICACAO_TRANSPORTE: "graph",
    NOTIFICACAO_ESTADO_FILE: path.join(dir, "e.json"),
  };
  const a = montar([resposta(500)]);
  assert.equal(
    (await notificarResumo(incidente, { env, transporte: a.transporte, agora: T0 })).estado,
    "incerta",
  );
  const b = montar([resposta(202)]);
  const r = await notificarResumo(incidente, {
    env,
    transporte: b.transporte,
    agora: T0 + DIA + 1000,
  });
  assert.equal(r.estado, "enviada");
  assert.match(r.assunto, /continua/);
});

test("503 persistente é falha definitiva (não incerta) e a próxima execução tenta de novo", async () => {
  const dir = tmp();
  const env = {
    NOTIFICACAO_TRANSPORTE: "graph",
    NOTIFICACAO_ESTADO_FILE: path.join(dir, "e.json"),
  };
  const a = montar([resposta(503), resposta(503), resposta(503)]);
  const r1 = await notificarResumo(incidente, { env, transporte: a.transporte, agora: T0 });
  assert.equal(r1.estado, "falha");
  assert.equal(a.chamadas.fetch.length, 3);
  assert.equal(lerEstado(caminhoEstado(env)).envios.length, 0);
});

test("criarTransporte(graph) existe e o padrão continua sendo mock", () => {
  assert.equal(criarTransporte({}).tipo, "mock");
  assert.equal(criarTransporte({ NOTIFICACAO_TRANSPORTE: "graph" }).tipo, "graph");
  assert.equal(criarTransporte({ NOTIFICACAO_TRANSPORTE: "outro" }).tipo, "outro");
});

// ---------------------------------------------------------------------------
// Test-email command
// ---------------------------------------------------------------------------
test("e-mail de teste: simulação não envia; --enviar usa o transporte; sem banco", async () => {
  const linhas = [];
  const log = (m) => linhas.push(m);
  const enviados = [];
  const transporte = { tipo: "graph", enviar: async (e) => void enviados.push(e) };
  const envGraph = { ...ENV, NOTIFICACAO_TRANSPORTE: "graph" };

  const seco = await executarEmailTeste({ env: envGraph, transporte, log });
  assert.equal(seco.estado, "simulacao");
  assert.equal(enviados.length, 0);

  const real = await executarEmailTeste({ enviar: true, env: envGraph, transporte, log });
  assert.equal(real.estado, "enviado");
  assert.equal(enviados[0].para, "josh@benvisi.com.br");
  assert.match(linhas.join("\n"), /não confirma a entrega/);
  assert.ok(!linhas.join("\n").includes(SEGREDO));

  const incompleto = await executarEmailTeste({
    enviar: true,
    env: { NOTIFICACAO_TRANSPORTE: "graph" },
    transporte,
    log,
  });
  assert.equal(incompleto.estado, "configuracao_incompleta");
  assert.equal(enviados.length, 1);
  assert.equal(montarEmailTeste({}).para, "josh@benvisi.com.br");
});

test("e-mail de teste: falha do transporte é reportada sem segredos", async () => {
  const falha = {
    tipo: "graph",
    enviar: async () => {
      throw new ErroEmail(`ruim ${SEGREDO}`, { tipo: "recusado" });
    },
  };
  const linhas = [];
  const r = await executarEmailTeste({
    enviar: true,
    env: { ...ENV, NOTIFICACAO_TRANSPORTE: "graph" },
    transporte: falha,
    log: (m) => linhas.push(m),
  });
  assert.equal(r.estado, "falha");
  assert.ok(!JSON.stringify([r, linhas]).includes(SEGREDO));
});
