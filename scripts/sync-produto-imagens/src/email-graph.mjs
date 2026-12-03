// Microsoft Graph e-mail transport (application-only, OAuth 2.0 client
// credentials). Generic and reusable: it knows nothing about the product-image
// pipeline. Input is { para, assunto, texto } (para: one address or a list).
//
// Authorization is NOT an Entra API permission: the app registration has zero
// API permissions and sending is allowed only through Exchange Online
// Application RBAC, scoped to the Portal mailbox. Do not add permissions.
//
// Environment (process environment only; never copied to source, logs or Git):
//   AZURE_TENANT_ID, AZURE_CLIENT_ID, PORTAL_BENVISI_CLIENT_SECRET, MAIL_SENDER
//
// Delivery semantics: HTTP 202 means ACCEPTED by Exchange, not delivered.
// A request that may have been processed (timeout, connection lost after the
// request was sent, 5xx other than 503) is NEVER retried: the error carries
// resultadoIncerto = true so the caller records the e-mail as sent instead of
// risking a duplicate. Retried, within a bounded deadline: 429 (throttled
// before processing), one token refresh after a 401, and connection failures
// before any byte was sent. 503 is also retried, but sendMail has no
// idempotency key, so a duplicate after a 503 is unlikely yet NOT ruled out;
// for an exception-only notice a rare duplicate is cheaper than a lost one.

import { ConfidentialClientApplication } from "@azure/msal-node";

import { ocultarSegredos } from "./notificacoes.mjs";

export const VARIAVEIS_GRAPH = [
  "AZURE_TENANT_ID",
  "AZURE_CLIENT_ID",
  "PORTAL_BENVISI_CLIENT_SECRET",
  "MAIL_SENDER",
];

const ESCOPO = "https://graph.microsoft.com/.default";
const BASE_GRAPH = "https://graph.microsoft.com/v1.0";
const TIMEOUT_TOKEN_MS = 15_000;
const TIMEOUT_ENVIO_MS = 20_000;
const PRAZO_TOTAL_MS = 90_000;
const MAX_TENTATIVAS = 3;
const ESPERA_MAXIMA_MS = 60_000;
const ESPERA_PADRAO_MS = 2_000;
// Connection failures raised before the request left the machine.
const ERROS_ANTES_DO_ENVIO = new Set(["ENOTFOUND", "ECONNREFUSED", "EAI_AGAIN"]);

export class ErroEmail extends Error {
  constructor(mensagem, { tipo, resultadoIncerto = false, status = null } = {}) {
    super(mensagem);
    this.name = "ErroEmail";
    this.tipo = tipo; // configuracao | autenticacao | recusado | limitado | rede | incerto
    this.resultadoIncerto = resultadoIncerto;
    this.status = status;
  }
}

/** Names of the required variables that are missing or blank (never their values). */
export function variaveisGraphFaltando(env = process.env) {
  return VARIAVEIS_GRAPH.filter((nome) => !String(env[nome] ?? "").trim());
}

const enderecoValido = (s) => /^[^\s@<>,;]+@[^\s@<>,;]+\.[^\s@<>,;]+$/.test(s);

function paraLista(para) {
  const lista = (Array.isArray(para) ? para : [para]).map((p) => String(p ?? "").trim());
  if (lista.length === 0 || !lista.every(enderecoValido))
    throw new ErroEmail("destinatário inválido", { tipo: "configuracao" });
  return lista;
}

/** Retry-After as milliseconds (seconds or HTTP date); null when absent or invalid. */
export function esperaRetryAfter(valor, agora = Date.now()) {
  if (valor == null || valor === "") return null;
  const s = String(valor).trim();
  if (/^\d+$/.test(s)) return Number(s) * 1000;
  const data = Date.parse(s);
  return Number.isNaN(data) ? null : Math.max(0, data - agora);
}

const comPrazo = (promessa, ms, mensagem, opts) =>
  new Promise((resolve, reject) => {
    const t = setTimeout(() => reject(new ErroEmail(mensagem, opts)), ms);
    promessa.then(
      (v) => (clearTimeout(t), resolve(v)),
      (e) => (clearTimeout(t), reject(e)),
    );
  });

const dormir = (ms) => new Promise((r) => setTimeout(r, ms));

/**
 * @param {object} [env] process environment
 * @param {object} [deps] injectable for tests: criarCliente(config), fetch, dormir, agora
 * @returns {{tipo: string, destino: string, enviar: (email) => Promise<{id: null, status: number}>}}
 */
export function criarTransporteGraph(env = process.env, deps = {}) {
  const fetchFn = deps.fetch ?? globalThis.fetch;
  const esperar = deps.dormir ?? dormir;
  const agora = deps.agora ?? Date.now;
  const criarCliente =
    deps.criarCliente ??
    (({ tenant, clientId, segredo }) =>
      new ConfidentialClientApplication({
        auth: {
          clientId,
          authority: `https://login.microsoftonline.com/${tenant}`,
          clientSecret: segredo,
        },
      }));

  // One client per transport: msal caches the token in memory and reuses it
  // until shortly before it expires.
  let cliente = null;

  const limpar = (texto) => ocultarSegredos(texto, env).slice(0, 300);

  async function token({ renovar }) {
    const faltando = variaveisGraphFaltando(env);
    if (faltando.length)
      throw new ErroEmail(`configuração de e-mail incompleta: faltam ${faltando.join(", ")}`, {
        tipo: "configuracao",
      });
    cliente ??= criarCliente({
      tenant: env.AZURE_TENANT_ID.trim(),
      clientId: env.AZURE_CLIENT_ID.trim(),
      segredo: env.PORTAL_BENVISI_CLIENT_SECRET,
    });
    try {
      const r = await comPrazo(
        cliente.acquireTokenByClientCredential({ scopes: [ESCOPO], skipCache: renovar }),
        TIMEOUT_TOKEN_MS,
        "tempo esgotado ao obter o token Microsoft",
        { tipo: "rede" },
      );
      if (!r?.accessToken) throw new ErroEmail("token Microsoft ausente", { tipo: "autenticacao" });
      return r.accessToken;
    } catch (e) {
      if (e instanceof ErroEmail) throw e;
      // Only the error code is exposed: msal messages may echo request details.
      const codigo = String(e?.errorCode ?? e?.message ?? "").match(/AADSTS\d+|[a-z_]{4,40}/i)?.[0];
      throw new ErroEmail(`autenticação Microsoft falhou${codigo ? ` (${codigo})` : ""}`, {
        tipo: "autenticacao",
      });
    }
  }

  async function erroDaResposta(resp) {
    let codigo = "";
    try {
      codigo = String((await resp.json())?.error?.code ?? "").slice(0, 80);
    } catch {
      /* body is optional */
    }
    return `Microsoft Graph recusou o envio (HTTP ${resp.status}${codigo ? `, ${codigo}` : ""})`;
  }

  async function enviar(email) {
    const para = paraLista(email?.para);
    const remetente = String(env.MAIL_SENDER ?? "").trim();
    if (remetente && !enderecoValido(remetente))
      throw new ErroEmail("MAIL_SENDER inválido", { tipo: "configuracao" });
    const corpo = JSON.stringify({
      message: {
        subject: String(email.assunto ?? ""),
        body: { contentType: "Text", content: String(email.texto ?? "") },
        toRecipients: para.map((address) => ({ emailAddress: { address } })),
      },
      saveToSentItems: true,
    });
    const inicio = agora();
    let renovouToken = false;

    for (let tentativa = 1; ; tentativa++) {
      const bearer = await token({ renovar: renovouToken });
      const url = `${BASE_GRAPH}/users/${encodeURIComponent(remetente)}/sendMail`;
      let resp;
      try {
        resp = await fetchFn(url, {
          method: "POST",
          headers: {
            Authorization: `Bearer ${bearer}`,
            "Content-Type": "application/json; charset=utf-8",
          },
          body: corpo,
          signal: AbortSignal.timeout(TIMEOUT_ENVIO_MS),
        });
      } catch (e) {
        const causa = e?.cause?.code ?? e?.code;
        if (ERROS_ANTES_DO_ENVIO.has(causa) && tentativa < MAX_TENTATIVAS) {
          await esperar(ESPERA_PADRAO_MS);
          continue;
        }
        // The request may have reached Exchange: do not retry.
        throw new ErroEmail(
          ERROS_ANTES_DO_ENVIO.has(causa)
            ? "sem conexão com a Microsoft"
            : "resultado do envio incerto (sem resposta); o e-mail pode ter sido enviado",
          {
            tipo: ERROS_ANTES_DO_ENVIO.has(causa) ? "rede" : "incerto",
            resultadoIncerto: !ERROS_ANTES_DO_ENVIO.has(causa),
          },
        );
      }

      if (resp.status === 202) return { id: null, status: 202 };

      if (resp.status === 401 && !renovouToken) {
        renovouToken = true;
        continue; // nothing was processed; one retry with a fresh token
      }

      if (resp.status === 429 || resp.status === 503) {
        const pedida = esperaRetryAfter(resp.headers?.get?.("retry-after"), agora());
        const espera = pedida ?? ESPERA_PADRAO_MS * tentativa;
        if (
          tentativa < MAX_TENTATIVAS &&
          espera <= ESPERA_MAXIMA_MS &&
          agora() - inicio + espera < PRAZO_TOTAL_MS
        ) {
          await esperar(espera);
          continue;
        }
        throw new ErroEmail(
          `Microsoft Graph limitou o envio (HTTP ${resp.status}); sem nova tentativa (limite de tentativas ou de espera)`,
          { tipo: "limitado", status: resp.status },
        );
      }

      if (resp.status >= 500 && resp.status !== 503)
        throw new ErroEmail(
          `Microsoft Graph respondeu HTTP ${resp.status}; o e-mail pode ter sido enviado`,
          { tipo: "incerto", resultadoIncerto: true, status: resp.status },
        );

      throw new ErroEmail(await erroDaResposta(resp), {
        tipo: resp.status === 401 || resp.status === 403 ? "autenticacao" : "recusado",
        status: resp.status,
      });
    }
  }

  return {
    tipo: "graph",
    destino: "Microsoft Graph",
    enviar: async (email) => {
      try {
        return await enviar(email);
      } catch (e) {
        // Last line of defence: nothing sensitive leaves this module.
        if (e instanceof ErroEmail) {
          e.message = limpar(e.message);
          throw e;
        }
        throw new ErroEmail(limpar(e?.message ?? e), { tipo: "rede" });
      }
    },
  };
}
