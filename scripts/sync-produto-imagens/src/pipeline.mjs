// End-to-end product-image pipeline (thin orchestrator).
//
//   npm run pipeline                       read-only preview (default)
//   npm run pipeline -- --persist          acquire, score (PAID), auto-approve, publish
//   options: --max-candidatos=N (1-500, default 10)   scored candidates to aim for
//            --max-chamadas=N   (0-500, default 20)   candidates sent to scoring (paid-call cap)
//            --max-minutos=N    (5-600, default 120)  whole-run time limit
//            --max-publicacoes=N (0-20, default 5)    publications processed; 0 skips the step
//            --max-aprovacoes=N (0-500, default 100)  approval sweep bound (stored verdicts, any run)
//            --sem-aquisicao    drain mode: no acquisition or scoring, only approval + publication
//
// Reuses lote.mjs (selection, acquisition, scoring), the database RPC
// aprovar_candidato_imagem_automatico (approval rules, daily cap, kill switch)
// and publish.mjs (publication). See pipeline-core.mjs for the sequencing and
// the outcome model. Writes a JSON summary to the worker log folder.

import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import dotenv from "dotenv";
import { fileURLToPath } from "node:url";

import { createWorkerClient } from "./supabase-client.mjs";
import { LOCKS_HERDADOS_ENV, acquireRunLock, descreverLocksHerdados } from "./runlock.mjs";
import { defaultLoteLockFile } from "./lote-selecao.mjs";
import { readAdmissionDeadline, readRuntimeConfig } from "./runtime.mjs";
import {
  arquivoRecusasPadrao,
  carregarRecusas,
  registrarRecusa,
  varrerAprovaveis,
} from "./aprovacao-varredura.mjs";
import { createBudget, inspectScoringBudget } from "./orcamento-ia.mjs";
import { runWorker } from "./lote.mjs";
import {
  codigoSaida,
  executarPipeline,
  parsePipelineArgs,
  resumoDeFalhaInicial,
} from "./pipeline-core.mjs";
import { ocultarSegredos } from "./notificacoes.mjs";
import { notificarResumo } from "./notificacoes-envio.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
dotenv.config({ path: path.join(here, "..", ".env") });

const stamp = (msg) => console.log(`${new Date().toISOString()} [pipeline] ${msg}`);
const logDir = () => path.join(process.env.LOCALAPPDATA || os.tmpdir(), "PortalBenvisi", "logs");

function lerJson(file) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return null;
  }
}

/**
 * Columns and RPCs of migrations 20261201_001 (automatic approval),
 * 20261201_002 (exige_aprovacao_humana: corrections and reacquisitions are
 * never approved automatically) and 20261201_003 (exhausted publications,
 * for the exception e-mails), checked read-only.
 */
async function verificarCompatibilidade(supabase) {
  const faltando = [];
  const { data, error } = await supabase.rpc("get_aprovacao_automatica_status");
  const row = Array.isArray(data) ? data[0] : data;
  if (error || !row || !("publicacoes_automaticas_pendentes" in row))
    faltando.push("get_aprovacao_automatica_status()");
  const cols = await supabase
    .from("produto_imagem_candidatos")
    .select(
      "aprovacao_automatica,pontuacao_tentativas,pontuacao_tentativa_id,exige_aprovacao_humana",
    )
    .limit(1);
  if (cols.error)
    faltando.push(
      "produto_imagem_candidatos.{aprovacao_automatica,pontuacao_tentativa_id,exige_aprovacao_humana}",
    );
  const esg = await supabase.rpc("listar_publicacoes_imagem_esgotadas", { p_limite: 1 });
  if (esg.error) faltando.push("listar_publicacoes_imagem_esgotadas()");
  return { ok: faltando.length === 0, faltando };
}

function criarDeps(supabase) {
  const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "pipeline-"));
  const lockFiles = [defaultLoteLockFile(), readRuntimeConfig().lockFile];
  let envFilhos = process.env;
  const arquivoRecusas = arquivoRecusasPadrao();

  return {
    now: () => Date.now(),
    uuid: () => crypto.randomUUID(),
    // Window deadline from the unattended orchestrator (Infinity when run by hand).
    prazoAdmissao: readAdmissionDeadline(),
    verificarCompatibilidade: () => verificarCompatibilidade(supabase),
    // Read-only: where the AI spending budget stands (ledger, limits).
    verificarOrcamento: () => inspectScoringBudget(createBudget()),

    // Pipeline holds both worker locks; its children inherit them (see runlock.mjs).
    // Non-blocking: a held lock is a refusal, never a wait, so nothing can deadlock.
    adquirirLocks: async () => {
      const held = [];
      for (const file of lockFiles) {
        const lock = acquireRunLock(file);
        if (!lock.acquired) {
          for (const h of held) h.release();
          return { ok: false, holder: lock.holder, release: () => {} };
        }
        held.push(lock);
      }
      envFilhos = { ...process.env, [LOCKS_HERDADOS_ENV]: descreverLocksHerdados(lockFiles) };
      return {
        ok: true,
        release: () => {
          for (const h of held.reverse()) h.release();
          envFilhos = process.env;
        },
      };
    },

    statusAprovacao: async () => {
      const { data, error } = await supabase.rpc("get_aprovacao_automatica_status");
      if (error) throw new Error(`get_aprovacao_automatica_status: ${error.message}`);
      return Array.isArray(data) ? data[0] : data;
    },

    previaLote: async ({ limit }) => {
      const file = path.join(tmp, "lote-previa.json");
      await runWorker("lote.mjs", [`--limit=${limit}`, `--resumo-json=${file}`]);
      return lerJson(file) ?? { codigo: "erro", motivo: "prévia do lote sem resumo" };
    },

    previaPublicacao: async () => {
      const { data, error } = await supabase.rpc("listar_publicacoes_imagem_pendentes", {
        p_limite: 20,
      });
      if (error) throw new Error(`listar_publicacoes_imagem_pendentes: ${error.message}`);
      return { fila: data.length };
    },

    executarLote: async ({ limit, maxChamadas, maxMinutos }) => {
      const file = path.join(tmp, "lote.json");
      const code = await runWorker(
        "lote.mjs",
        [
          "--persist",
          `--limit=${limit}`,
          `--max-pontuacoes=${maxChamadas}`,
          `--max-minutos=${maxMinutos}`,
          `--resumo-json=${file}`,
        ],
        // lote checks its own limit between blocks; one block may still need ~25 min.
        { timeoutMs: (maxMinutos + 30) * 60_000, env: envFilhos },
      );
      return (
        lerJson(file) ?? { codigo: "erro", motivo: `lote.mjs terminou (código ${code}) sem resumo` }
      );
    },

    // Sweep: pending candidates with a stored automatic verdict, whenever they were scored.
    // Read-only; the approval RPC still decides each one.
    listarAprovaveis: ({ limite }) =>
      varrerAprovaveis({
        limite,
        recusas: carregarRecusas(arquivoRecusas),
        lerPagina: async (offset, tamanho) => {
          const { data, error } = await supabase
            .from("produto_imagem_candidatos")
            .select("id,produto,cor_codigo,status,exige_aprovacao_humana,scoring_notes")
            .eq("status", "pendente")
            .eq("exige_aprovacao_humana", false)
            .eq("scoring_notes->policy->>decision", "auto_approve")
            .eq("scoring_notes->>confidence", "high")
            .order("criado_em", { ascending: true })
            .order("id", { ascending: true })
            .range(offset, offset + tamanho - 1);
          if (error) throw new Error(`select candidatos aprováveis: ${error.message}`);
          return data ?? [];
        },
      }),

    registrarRecusa: (candidato) => registrarRecusa(arquivoRecusas, candidato.id),

    // Business refusals (P0001 codes) are results; anything else is systemic.
    aprovar: async (id) => {
      const { data, error } = await supabase.rpc("aprovar_candidato_imagem_automatico", {
        p_candidato_id: id,
      });
      if (!error) return { ok: true, publicacaoId: data };
      if (/^[A-Z_]+$/.test(error.message ?? "")) return { ok: false, codigo: error.message };
      throw new Error(`aprovar_candidato_imagem_automatico: ${error.message}`);
    },

    executarPublicacao: async ({ limit, maxMinutos }) => {
      const file = path.join(tmp, "publicar.json");
      const code = await runWorker(
        "publish.mjs",
        ["--persist", `--limit=${limit}`, `--resumo-json=${file}`],
        {
          timeoutMs: (maxMinutos + 5) * 60_000,
          env: { ...envFilhos, PUBLICAR_MAX_RUNTIME_MIN: String(maxMinutos) },
        },
      );
      return (
        lerJson(file) ?? {
          codigo: "erro",
          erro: `publish.mjs terminou (código ${code}) sem resumo`,
        }
      );
    },

    listarPublicacoesEsgotadas: async () => {
      const { data, error } = await supabase.rpc("listar_publicacoes_imagem_esgotadas", {
        p_limite: 50,
      });
      if (error) throw new Error(`listar_publicacoes_imagem_esgotadas: ${error.message}`);
      return (data ?? []).map((p) => ({
        publicacaoId: p.publicacao_id,
        produto: p.produto,
        corCodigo: p.cor_codigo,
        tentativas: p.tentativas,
        ultimoErro: p.ultimo_erro ? String(p.ultimo_erro).slice(0, 200) : null,
        falhaPermanenteEm: p.falha_permanente_em,
      }));
    },
  };
}

async function executar(argv) {
  const opts = parsePipelineArgs(argv);
  stamp(
    `modo=${opts.persist ? "PERSIST" : "prévia (somente leitura)"} max-candidatos=${opts.maxCandidatos} ` +
      `max-chamadas=${opts.maxChamadas} max-minutos=${opts.maxMinutos} max-publicacoes=${opts.maxPublicacoes} ` +
      `max-aprovacoes=${opts.maxAprovacoes}${opts.semAquisicao ? " SEM-AQUISIÇÃO" : ""}`,
  );
  return executarPipeline(opts, criarDeps(createWorkerClient()));
}

async function main() {
  const argv = process.argv.slice(2);
  // Read separately so the summary is also saved when the arguments themselves are invalid.
  const resumoJson = argv.find((a) => a.startsWith("--resumo-json="))?.slice(14) || null;
  let resumo;
  try {
    resumo = await executar(argv);
  } catch (e) {
    // Failed before a summary existed (missing .env, bad arguments, client).
    console.error(
      `${new Date().toISOString()} [pipeline] ERRO: ${ocultarSegredos(e?.message ?? e)}`,
    );
    resumo = resumoDeFalhaInicial(e, {
      persist: argv.includes("--persist"),
      agora: Date.now(),
      execucaoId: crypto.randomUUID(),
    });
  }

  const dir = logDir();
  const nome = `pipeline-${resumo.inicio.replace(/[-:]/g, "").replace(/\..*$/, "")}.json`;
  // Exception e-mail first, so its outcome is part of the saved summary. It
  // never throws and never changes the run's result or exit code.
  resumo.notificacao = await notificarResumo(resumo, {
    logs: { resumo: path.join(dir, nome), pasta: dir },
    log: stamp,
  });

  const json = ocultarSegredos(JSON.stringify(resumo, null, 2));
  console.log(json);
  if (resumoJson) {
    fs.mkdirSync(path.dirname(path.resolve(resumoJson)), { recursive: true });
    fs.writeFileSync(resumoJson, json);
  }
  if (resumo.modo === "persist") {
    fs.mkdirSync(dir, { recursive: true });
    fs.writeFileSync(path.join(dir, nome), json);
    stamp(`resumo gravado em ${path.join(dir, nome)}`);
  }
  stamp(
    `RESULTADO: ${resumo.resultado} (${resumo.codigoParada})${resumo.precisaAtencao ? " — PRECISA DE ATENÇÃO" : ""}`,
  );
  process.exitCode = codigoSaida(resumo);
}

if (process.argv[1]?.endsWith("pipeline.mjs"))
  main().catch((e) => {
    // Last resort (e.g. the log folder is not writable): still exit non-zero.
    console.error(
      `${new Date().toISOString()} [pipeline] ERRO: ${ocultarSegredos(e?.message ?? e)}`,
    );
    process.exit(1);
  });
