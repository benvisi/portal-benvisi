// Safe test mode for the exception e-mails: builds a synthetic pipeline
// summary, runs it through the real classification, deduplication and
// composition, and writes the e-mail with the MOCK transport. It never sends
// anything, ignores NOTIFICACAO_TRANSPORTE and uses its own state file, so the
// real deduplication state is untouched. No database or API access.
//
//   npm run notificacoes -- --simular=anthropic
//   tipos: aquisicao | anthropic | configuracao | publicacao_esgotada | erro | sucesso

import fs from "node:fs";
import os from "node:os";
import path from "node:path";

import { criarTransporte, notificarResumo } from "./notificacoes-envio.mjs";

const BASE = {
  versao: 1,
  execucaoId: "simulacao",
  modo: "persist",
  inicio: new Date().toISOString(),
  precisaAtencao: true,
  etapas: {
    aquisicao: { estado: "executada", adquiridos: 3 },
    pontuacao: { estado: "executada", pontuados: 2 },
    aprovacao: { estado: "nao_executada" },
    publicacao: { estado: "nao_executada", esgotadas: [] },
  },
};

export const SIMULACOES = {
  aquisicao: {
    resultado: "falha_sistemica",
    codigoParada: "falha_sistemica_aquisicao",
    alertas: [{ codigo: "falha_sistemica_aquisicao", mensagem: "código 124 após 3 tentativas" }],
  },
  anthropic: {
    resultado: "falha_sistemica",
    codigoParada: "creditos_anthropic",
    alertas: [{ codigo: "creditos_anthropic", mensagem: "Your credit balance is too low" }],
  },
  configuracao: {
    resultado: "falha_configuracao",
    codigoParada: "migracao_ausente",
    alertas: [{ codigo: "migracao_ausente", mensagem: "listar_publicacoes_imagem_esgotadas()" }],
  },
  erro: {
    resultado: "erro",
    codigoParada: "erro",
    alertas: [{ codigo: "erro", mensagem: "fetch failed" }],
  },
  publicacao_esgotada: {
    resultado: "sucesso",
    codigoParada: "meta_atingida",
    alertas: [{ codigo: "publicacao_esgotada", mensagem: "1 publicação" }],
    publicacoesEsgotadas: [
      {
        publicacaoId: "00000000-0000-0000-0000-000000000001",
        produto: "SIMULADO-1",
        corCodigo: "001",
        tentativas: 5,
        ultimoErro: "download da imagem: timeout",
        falhaPermanenteEm: new Date().toISOString(),
      },
    ],
  },
  sucesso: {
    resultado: "sucesso",
    codigoParada: "meta_atingida",
    alertas: [],
    precisaAtencao: false,
  },
};

export function resumoSimulado(tipo) {
  const sim = SIMULACOES[tipo];
  if (!sim) throw new Error(`tipo desconhecido: ${tipo} (${Object.keys(SIMULACOES).join(", ")})`);
  const { publicacoesEsgotadas, ...resto } = sim;
  const r = structuredClone({ ...BASE, ...resto });
  if (publicacoesEsgotadas) r.etapas.publicacao.esgotadas = publicacoesEsgotadas;
  return r;
}

async function main() {
  const arg = process.argv.slice(2).find((a) => a.startsWith("--simular="));
  const tipo = arg ? arg.slice("--simular=".length) : "anthropic";
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "portal-notificacoes-"));
  const env = { ...process.env, NOTIFICACAO_TRANSPORTE: "mock", NOTIFICACAO_MOCK_DIR: dir };
  const r = await notificarResumo(resumoSimulado(tipo), {
    env,
    transporte: criarTransporte(env), // always the mock, whatever the .env says
    estadoFile: path.join(dir, "estado.json"),
    logs: { resumo: "(simulação: sem arquivo)", pasta: dir },
    log: (m) => console.log(m),
  });
  console.log(JSON.stringify(r, null, 2));
  for (const f of fs.readdirSync(dir).filter((f) => f !== "estado.json")) {
    const email = JSON.parse(fs.readFileSync(path.join(dir, f), "utf8"));
    console.log(`\nPara: ${email.para}\nAssunto: ${email.assunto}\n\n${email.texto}`);
  }
  console.log(`\n(simulação: nada foi enviado; arquivos em ${dir})`);
}

if (process.argv[1]?.endsWith("notificacoes-teste.mjs"))
  main().catch((e) => {
    console.error(e.message);
    process.exit(1);
  });
