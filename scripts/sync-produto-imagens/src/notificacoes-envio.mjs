// Delivery side of the exception e-mails: state file, transports and the one
// entry point the pipeline calls. notificarResumo never throws: a delivery
// problem is logged and reported, it never replaces the pipeline's own result.
//
// Transports (NOTIFICACAO_TRANSPORTE):
//   mock (default)  writes each e-mail as JSON to NOTIFICACAO_MOCK_DIR
//                   (%LOCALAPPDATA%\PortalBenvisi\notificacoes-mock); sends nothing
//   desativado      records nothing and sends nothing (state still updated)
// No real e-mail provider is wired yet (see README: options to choose).

import fs from "node:fs";
import os from "node:os";
import path from "node:path";

import {
  DESTINATARIO_PADRAO,
  estadoVazio,
  montarEmail,
  ocultarSegredos,
  planejarEnvio,
  registrarEnvio,
} from "./notificacoes.mjs";

const pastaBase = (env) => path.join(env.LOCALAPPDATA || os.tmpdir(), "PortalBenvisi");

export function caminhoEstado(env = process.env) {
  return env.NOTIFICACAO_ESTADO_FILE || path.join(pastaBase(env), "notificacoes-estado.json");
}

export function lerEstado(file) {
  try {
    const e = JSON.parse(fs.readFileSync(file, "utf8"));
    return e && e.versao === 1 ? { ...estadoVazio(), ...e } : estadoVazio();
  } catch {
    return estadoVazio();
  }
}

/** Atomic write (temp file + rename) so an interrupted run never corrupts the state. */
export function gravarEstado(file, estado) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(tmp, JSON.stringify(estado, null, 2));
  fs.renameSync(tmp, file);
}

export function criarTransporte(env = process.env) {
  const tipo = (env.NOTIFICACAO_TRANSPORTE || "mock").trim().toLowerCase();
  if (tipo === "mock") {
    const dir = env.NOTIFICACAO_MOCK_DIR || path.join(pastaBase(env), "notificacoes-mock");
    return {
      tipo,
      destino: dir,
      enviar: async (email) => {
        fs.mkdirSync(dir, { recursive: true });
        const nome = `${new Date().toISOString().replace(/[:.]/g, "-")}-${process.pid}.json`;
        fs.writeFileSync(path.join(dir, nome), JSON.stringify(email, null, 2));
        return { id: nome };
      },
    };
  }
  if (tipo === "desativado") return { tipo, destino: null, enviar: async () => ({ id: null }) };
  return {
    tipo,
    destino: null,
    enviar: async () => {
      throw new Error(`transporte de e-mail não suportado: ${tipo} (use mock ou desativado)`);
    },
  };
}

/**
 * Plans, sends and records the exception e-mail for one pipeline summary.
 * @returns {{estado: "nada"|"suprimida"|"limite_diario"|"enviada"|"falha", ...}}
 */
export async function notificarResumo(resumo, opts = {}) {
  const env = opts.env ?? process.env;
  const log = opts.log ?? (() => {});
  const agora = opts.agora ?? Date.now();
  try {
    const file = opts.estadoFile ?? caminhoEstado(env);
    const plano = planejarEnvio(resumo, lerEstado(file), agora);

    if (plano.enviar.length === 0) {
      gravarEstado(file, plano.estado);
      const estado = plano.limiteDiario
        ? "limite_diario"
        : plano.suprimidos.length
          ? "suprimida"
          : "nada";
      if (estado !== "nada") log(`notificação ${estado}: ${plano.suprimidos.join(", ")}`);
      return { estado, suprimidos: plano.suprimidos };
    }

    const email = montarEmail(plano.enviar, resumo, {
      para: env.NOTIFICACAO_PARA || DESTINATARIO_PADRAO,
      logs: opts.logs,
      env,
    });
    const transporte = opts.transporte ?? criarTransporte(env);
    try {
      await transporte.enviar(email);
    } catch (e) {
      // Not recorded as sent: the next run tries again (within the daily cap).
      gravarEstado(file, plano.estado);
      const erro = ocultarSegredos(e?.message ?? e, env).slice(0, 300);
      log(`FALHA ao enviar notificação (${transporte.tipo}): ${erro}`);
      return { estado: "falha", erro, assunto: email.assunto };
    }
    gravarEstado(file, registrarEnvio(plano.estado, plano.enviar, agora));
    log(
      transporte.tipo === "mock"
        ? `notificação gravada (mock; nada foi enviado) em ${transporte.destino}: ${email.assunto}`
        : `notificação enviada (${transporte.tipo}): ${email.assunto}`,
    );
    return { estado: "enviada", transporte: transporte.tipo, assunto: email.assunto };
  } catch (e) {
    const erro = ocultarSegredos(e?.message ?? e, env).slice(0, 300);
    log(`FALHA no módulo de notificação: ${erro}`);
    return { estado: "falha", erro };
  }
}
