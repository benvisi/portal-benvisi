// Explicit test e-mail. No database, no pipeline, no deduplication state.
//
//   npm run email-teste                 dry run: shows the configuration check
//                                       and the message; sends nothing
//   npm run email-teste -- --enviar     sends ONE test e-mail through the
//                                       transport selected by NOTIFICACAO_TRANSPORTE
//                                       (graph = a real e-mail; mock = a file)
//
// The recipient is NOTIFICACAO_PARA (default josh@benvisi.com.br). Secrets are
// read from the process environment and never printed.

import "dotenv/config";

import { VARIAVEIS_GRAPH, variaveisGraphFaltando } from "./email-graph.mjs";
import { criarTransporte, tipoTransporte } from "./notificacoes-envio.mjs";
import { DESTINATARIO_PADRAO, ocultarSegredos } from "./notificacoes.mjs";

export function montarEmailTeste(env = process.env, agora = new Date()) {
  return {
    para: env.NOTIFICACAO_PARA || DESTINATARIO_PADRAO,
    assunto: "[Portal Benvisi] E-mail de teste",
    texto: [
      "Este é um e-mail de teste do Portal Benvisi.",
      "Se você o recebeu, o envio de notificações está funcionando.",
      `Enviado em ${agora.toISOString()}. Nenhuma ação é necessária.`,
    ].join("\n"),
  };
}

export async function executarEmailTeste({
  enviar = false,
  env = process.env,
  transporte,
  log = console.log,
} = {}) {
  const tipo = tipoTransporte(env);
  const email = montarEmailTeste(env);
  log(`Transporte: ${tipo}`);
  log(`Destinatário: ${email.para}`);
  if (tipo === "graph") {
    const faltando = variaveisGraphFaltando(env);
    log(
      faltando.length
        ? `Configuração INCOMPLETA: faltam ${faltando.join(", ")}`
        : `Configuração completa (${VARIAVEIS_GRAPH.join(", ")} definidas)`,
    );
    if (faltando.length) return { estado: "configuracao_incompleta", faltando };
  }
  if (!enviar) {
    log(`\nAssunto: ${email.assunto}\n\n${email.texto}`);
    log("\nSimulação: nada foi enviado. Use --enviar para enviar o e-mail de teste.");
    return { estado: "simulacao" };
  }
  try {
    await (transporte ?? criarTransporte(env)).enviar(email);
  } catch (e) {
    const erro = ocultarSegredos(e?.message ?? e, env).slice(0, 300);
    log(`FALHA: ${erro}`);
    return { estado: e?.resultadoIncerto ? "incerto" : "falha", erro };
  }
  log(
    tipo === "graph"
      ? "Aceito pelo Microsoft Graph (HTTP 202). Isso não confirma a entrega: verifique a caixa de entrada."
      : `Transporte ${tipo}: o e-mail foi apenas gravado/ignorado localmente (nenhum e-mail real foi enviado).`,
  );
  return { estado: "enviado" };
}

if (process.argv[1]?.endsWith("email-teste.mjs")) {
  const r = await executarEmailTeste({ enviar: process.argv.includes("--enviar") });
  process.exit(r.estado === "simulacao" || r.estado === "enviado" ? 0 : 1);
}
