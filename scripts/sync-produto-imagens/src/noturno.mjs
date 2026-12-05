// Overnight orchestrator CLI (see noturno-core.mjs for the window model).
//
//   npm run noturno                     read-only preview: window, deadlines, preconditions, batch plan
//   npm run noturno -- --persist        run the window the clock is in (never outside a window)
//   options: --janela=1|2        which scheduled trigger started this (informational)
//            --agora=ISO         preview only: pretend it is this instant (e.g. 2026-12-05T02:05:00-04:00)
//            --log-dir=PATH      default %LOCALAPPDATA%\PortalBenvisi\logs
//            --lock-file=PATH    default %LOCALAPPDATA%\PortalBenvisi\state\noturno.lock
//            --reserva-min, --lote-min, --lote-max, --seg-por-candidato   tuning (defaults in PADROES)
//            --tarefa-estoque, --tarefa-backup   scheduled task paths checked as preconditions
//
// Output: UTF-8 log noturno-<window>.log, summary noturno-<window>.json (rewritten after every
// batch) and noturno-estado.json (latest state, for an external missed-run watchdog).
// Exit code 0 = nothing for a person to fix (ignored triggers included); 1 = needs attention.

import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { execFile, spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

import { acquireRunLock } from "./runlock.mjs";
import { killTree } from "./processos.mjs";
import { ADMISSION_DEADLINE_ENV } from "./runtime.mjs";
import { ocultarSegredos } from "./notificacoes.mjs";
import { criarMonitor } from "./monitoramento.mjs";
import {
  JANELAS_PADRAO,
  PADROES,
  avaliarTarefa,
  codigoSaidaNoturno,
  dimensionarLote,
  executarJanela,
  janelaVigente,
  proximaJanela,
  ultimaOcorrencia,
} from "./noturno-core.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const MIN = 60_000;

const baseDir = () => path.join(process.env.LOCALAPPDATA || os.tmpdir(), "PortalBenvisi");

export function parseNoturnoArgs(argv) {
  const flags = {};
  for (const raw of argv) {
    if (!raw.startsWith("--")) throw new Error(`argumento inesperado: ${raw}`);
    const eq = raw.indexOf("=");
    if (eq === -1) flags[raw.slice(2)] = true;
    else flags[raw.slice(2, eq)] = raw.slice(eq + 1);
  }
  const conhecidos = [
    "persist",
    "janela",
    "monitorar",
    "agora",
    "log-dir",
    "lock-file",
    "reserva-min",
    "lote-min",
    "lote-max",
    "seg-por-candidato",
    "tarefa-estoque",
    "tarefa-backup",
  ];
  for (const k of Object.keys(flags))
    if (!conhecidos.includes(k)) throw new Error(`opção desconhecida: --${k}`);
  if (flags.persist !== undefined && flags.persist !== true)
    throw new Error("--persist não aceita valor");
  const num = (nome, min, max, padrao) => {
    if (flags[nome] === undefined) return padrao;
    const n = Number(flags[nome]);
    if (!Number.isFinite(n) || n < min || n > max)
      throw new Error(`--${nome} deve estar entre ${min} e ${max} (recebido "${flags[nome]}")`);
    return n;
  };
  const texto = (nome) => {
    if (flags[nome] === undefined) return undefined;
    if (typeof flags[nome] !== "string" || flags[nome] === "")
      throw new Error(`--${nome} exige um valor`);
    return flags[nome];
  };
  let agora = null;
  if (flags.agora !== undefined) {
    if (flags.persist === true) throw new Error("--agora só vale na prévia (nunca com --persist)");
    agora = Date.parse(String(flags.agora));
    if (!Number.isFinite(agora) || !/[zZ]|[+-]\d{2}:?\d{2}$/.test(String(flags.agora)))
      throw new Error("--agora exige data ISO com fuso (ex.: 2026-12-05T02:05:00-04:00)");
  }
  if (flags.monitorar !== undefined && flags.monitorar !== true)
    throw new Error("--monitorar não aceita valor");
  if (flags.monitorar === true && (flags.persist !== true || flags.janela === undefined))
    throw new Error("--monitorar exige --persist e --janela (somente tarefas agendadas)");
  const janela = flags.janela === undefined ? null : Number(flags.janela);
  if (janela !== null && !JANELAS_PADRAO.some((j) => j.id === janela))
    throw new Error(`--janela deve ser ${JANELAS_PADRAO.map((j) => j.id).join(" ou ")}`);
  return {
    persist: flags.persist === true,
    monitorar: flags.monitorar === true,
    janela,
    agora,
    logDir: texto("log-dir") ?? path.join(baseDir(), "logs"),
    lockFile: texto("lock-file") ?? path.join(baseDir(), "state", "noturno.lock"),
    reservaMin: num("reserva-min", 1, 60, PADROES.reservaMin),
    minLoteMin: num("lote-min", 5, 60, PADROES.minLoteMin),
    loteMax: num("lote-max", 1, 100, PADROES.loteMax),
    segPorCandidato: num("seg-por-candidato", 20, 900, PADROES.segPorCandidato),
    tarefaEstoque: texto("tarefa-estoque") ?? PADROES.tarefaEstoque,
    tarefaBackup: texto("tarefa-backup") ?? PADROES.tarefaBackup,
  };
}

// ---------------------------------------------------------------------------
// Task Scheduler status (read-only), through PowerShell 5.1
// ---------------------------------------------------------------------------

const psQuote = (s) => `'${String(s).replaceAll("'", "''")}'`;

/** PowerShell source that prints one JSON line with the task's state. Exported for tests. */
export function scriptStatusTarefa(nomeCompleto) {
  const i = nomeCompleto.lastIndexOf("\\");
  const caminho = i >= 0 ? nomeCompleto.slice(0, i + 1) : "\\";
  const nome = i >= 0 ? nomeCompleto.slice(i + 1) : nomeCompleto;
  return [
    "[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)",
    "$ErrorActionPreference = 'Stop'",
    "try {",
    `$t = Get-ScheduledTask -TaskPath ${psQuote(caminho.startsWith("\\") ? caminho : `\\${caminho}`)} -TaskName ${psQuote(nome)}`,
    "$i = Get-ScheduledTaskInfo -InputObject $t",
    "$ms = $null",
    "if ($i.LastRunTime -and $i.LastRunTime.Year -gt 2000) { $ms = ([DateTimeOffset]$i.LastRunTime).ToUnixTimeMilliseconds() }",
    "[pscustomobject]@{ encontrada = $true; estado = [string]$t.State; ultimoResultado = [int64]$i.LastTaskResult; ultimaExecucaoMs = $ms } | ConvertTo-Json -Compress",
    "} catch { [pscustomobject]@{ encontrada = $false; erro = [string]$_.Exception.Message } | ConvertTo-Json -Compress }",
  ].join("\n");
}

export function lerStatusTarefa(saida) {
  let o;
  try {
    o = JSON.parse(String(saida).trim().split(/\r?\n/).filter(Boolean).at(-1));
  } catch {
    throw new Error("saída ilegível do agendador");
  }
  if (o?.encontrada === false)
    throw new Error(String(o.erro || "tarefa agendada não encontrada").slice(0, 200));
  if (o?.encontrada !== true || typeof o.estado !== "string")
    throw new Error("resposta inesperada");
  return {
    encontrada: true,
    estado: o.estado,
    ultimoResultado: Number.isFinite(o.ultimoResultado) ? o.ultimoResultado : null,
    ultimaExecucaoMs: Number.isFinite(o.ultimaExecucaoMs) ? o.ultimaExecucaoMs : null,
  };
}

export function statusTarefaWindows(nomeCompleto, { run = execFile } = {}) {
  const encoded = Buffer.from(scriptStatusTarefa(nomeCompleto), "utf16le").toString("base64");
  return new Promise((resolve, reject) => {
    run(
      "powershell.exe",
      ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-EncodedCommand", encoded],
      { windowsHide: true, timeout: 45_000, encoding: "utf8" },
      (err, stdout, stderr) => {
        if (err)
          return reject(
            new Error(
              String(stderr || err.message)
                .trim()
                .split(/\r?\n/)[0],
            ),
          );
        try {
          resolve(lerStatusTarefa(stdout));
        } catch (e) {
          reject(e);
        }
      },
    );
  });
}

// ---------------------------------------------------------------------------
// Files
// ---------------------------------------------------------------------------

function escreverAtomico(file, texto) {
  fs.mkdirSync(path.dirname(file), { recursive: true });
  const tmp = `${file}.${process.pid}.tmp`;
  fs.writeFileSync(tmp, texto, "utf8");
  fs.renameSync(tmp, file);
}

function lerJson(file) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return null;
  }
}

/** noturno-estado.json: where the latest window stands, for an external watchdog. */
export function montarEstado(resumo, anterior) {
  const concluida = resumo.estado === "concluida";
  const este = {
    janela: resumo.janela?.chave ?? null,
    inicio: resumo.inicio,
    fim: resumo.fim,
    resultado: resumo.resultado,
    motivoFim: resumo.motivoFim,
    precisaAtencao: resumo.precisaAtencao,
    lotes: resumo.lotes?.length ?? 0,
    totais: resumo.totais ?? null,
  };
  return {
    versao: resumo.versao,
    atualizadoEm: new Date().toISOString(),
    estado: resumo.estado,
    janelaAtual: resumo.janela ?? null,
    execucaoId: resumo.execucaoId,
    proximaJanela: resumo.proximaJanela
      ? {
          chave: resumo.proximaJanela.chave,
          inicio: new Date(resumo.proximaJanela.inicioMs).toISOString(),
        }
      : null,
    ultimaConcluida: concluida ? este : (anterior?.ultimaConcluida ?? null),
  };
}

// ---------------------------------------------------------------------------
// Pipeline child process
// ---------------------------------------------------------------------------

export function criarExecutorPipeline({
  logFile,
  workerDir = path.join(here, ".."),
  script = path.join(here, "pipeline.mjs"),
  log,
  tmpDir,
}) {
  let n = 0;
  return ({ args, deadlineMs, watchdogMs }) =>
    new Promise((resolve) => {
      n += 1;
      const resumoFile = path.join(tmpDir, `pipeline-${n}.json`);
      const argv = [
        script,
        "--persist",
        `--max-candidatos=${args.maxCandidatos}`,
        `--max-chamadas=${args.maxChamadas}`,
        `--max-minutos=${args.maxMinutos}`,
        `--max-publicacoes=${args.maxPublicacoes}`,
        `--resumo-json=${resumoFile}`,
      ];
      if (args.semAquisicao) argv.push("--sem-aquisicao"); // drain mode after an acquisition failure
      fs.mkdirSync(path.dirname(logFile), { recursive: true });
      const out = fs.openSync(logFile, "a");
      const child = spawn(process.execPath, argv, {
        cwd: workerDir,
        // The admission deadline reaches every stage (pipeline, lote, acquire, score, publish).
        env: { ...process.env, [ADMISSION_DEADLINE_ENV]: String(deadlineMs) },
        stdio: ["ignore", out, out],
        detached: process.platform !== "win32",
        windowsHide: true,
      });
      let forcado = false;
      // Last resort for a HUNG batch only: it is still alive past the watchdog instant.
      const timer = setTimeout(
        () => {
          forcado = true;
          log("watchdog: o lote continua ativo após o limite; encerrando a árvore de processos");
          killTree(child.pid);
        },
        Math.max(1, watchdogMs - Date.now()),
      );
      const fim = (exitCode) => {
        clearTimeout(timer);
        fs.closeSync(out);
        const resumo = lerJson(resumoFile);
        fs.rmSync(resumoFile, { force: true });
        resolve({ exitCode, resumo, forcado });
      };
      child.on("exit", (code) => fim(code ?? 1));
      child.on("error", () => fim(1));
    });
}

// ---------------------------------------------------------------------------
// Preview (read-only)
// ---------------------------------------------------------------------------

export async function montarPrevia(opts, { now, statusTarefa }) {
  const off = -new Date(now).getTimezoneOffset();
  const vig = janelaVigente(now, JANELAS_PADRAO, off);
  const prox = proximaJanela(now, JANELAS_PADRAO, off);
  const previa = {
    modo: "previa",
    agora: new Date(now).toISOString(),
    fusoMin: off,
    janelaAtual: null,
    proximaJanela: prox && {
      chave: prox.chave,
      inicio: new Date(prox.inicioMs).toISOString(),
      fim: new Date(prox.fimMs).toISOString(),
    },
    precondicoes: {},
    primeiroLote: null,
    observacao:
      "Somente leitura: nenhuma avaliação, aquisição, publicação ou gravação. Use --persist para executar.",
  };
  const alvo = vig ?? prox;
  for (const [nome, tarefa, inicio, exige] of [
    ["estoque", opts.tarefaEstoque, PADROES.estoqueInicio, alvo.janela.exigeEstoque],
    ["backup", opts.tarefaBackup, PADROES.backupInicio, alvo.janela.exigeBackup],
  ]) {
    if (!exige) continue;
    try {
      const info = await statusTarefa(tarefa);
      previa.precondicoes[nome] = {
        tarefa,
        ...info,
        avaliacao: avaliarTarefa(
          info,
          ultimaOcorrencia(now, inicio, off),
          PADROES.toleranciaTarefaMs,
        ),
      };
    } catch (e) {
      previa.precondicoes[nome] = {
        tarefa,
        avaliacao: { estado: "indeterminado", motivo: String(e.message).slice(0, 200) },
      };
    }
  }
  if (vig) {
    const D = vig.fimMs;
    const A = D - opts.reservaMin * MIN;
    previa.janelaAtual = {
      chave: vig.chave,
      id: vig.janela.id,
      inicio: new Date(vig.inicioMs).toISOString(),
      fim: new Date(D).toISOString(),
      admissaoAte: new Date(A).toISOString(),
      watchdogAte: new Date(D + PADROES.travadoMin * MIN).toISOString(),
    };
    const restanteMs = A - now;
    previa.primeiroLote =
      restanteMs >= opts.minLoteMin * MIN
        ? {
            maxCandidatos: dimensionarLote({
              restanteMs,
              segPorCandidato: opts.segPorCandidato,
              loteMax: opts.loteMax,
            }),
            maxPublicacoes: PADROES.publicacoesPorLote,
          }
        : null;
  }
  return previa;
}

// ---------------------------------------------------------------------------
// main
// ---------------------------------------------------------------------------

async function main() {
  const opts = parseNoturnoArgs(process.argv.slice(2));
  if (!opts.persist) {
    const previa = await montarPrevia(opts, {
      now: opts.agora ?? Date.now(),
      statusTarefa: statusTarefaWindows,
    });
    console.log(JSON.stringify(previa, null, 2));
    return;
  }

  const off = -new Date().getTimezoneOffset();
  let logFile = null;
  const log = (msg) => {
    const linha = ocultarSegredos(`${new Date().toISOString()} [noturno] ${msg}`);
    console.log(linha);
    if (logFile) {
      try {
        fs.appendFileSync(logFile, `${linha}\n`, "utf8");
      } catch {
        /* the console line above still exists */
      }
    }
  };
  const vig = janelaVigente(Date.now(), JANELAS_PADRAO, off);
  if (vig) logFile = path.join(opts.logDir, `noturno-${vig.chave}.log`);
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "noturno-"));
  const estadoFile = path.join(opts.logDir, "noturno-estado.json");

  const monitor = opts.monitorar ? criarMonitor({ log }) : null;
  if (monitor && opts.janela && !monitor.ativoPara(opts.janela))
    log("monitoramento: URL de ping desta janela ausente ou inválida; nenhum ping será enviado");
  let ultimo = null;
  const aoInterromper = (sinal) => async () => {
    // Detectable termination (Ctrl+C, service stop): report it, then leave. A hard kill cannot
    // report; Healthchecks notices the missing completion by itself.
    if (monitor && ultimo?.monitorado && ultimo.estado === "em_execucao")
      await monitor.interromper(ultimo, sinal);
    process.exit(130);
  };
  for (const s of ["SIGINT", "SIGTERM", "SIGBREAK"]) process.on(s, aoInterromper(s));

  const resumo = await executarJanela(
    {
      persist: true,
      rotulo: opts.janela,
      monitorar: opts.monitorar,
      offsetMin: off,
      reservaMin: opts.reservaMin,
      minLoteMin: opts.minLoteMin,
      loteMax: opts.loteMax,
      segPorCandidato: opts.segPorCandidato,
      tarefaEstoque: opts.tarefaEstoque,
      tarefaBackup: opts.tarefaBackup,
    },
    {
      now: () => Date.now(),
      sleep: (ms) => new Promise((r) => setTimeout(r, ms)),
      uuid: () => crypto.randomUUID(),
      log,
      monitor,
      statusTarefa: statusTarefaWindows,
      adquirirLock: () => {
        fs.mkdirSync(path.dirname(opts.lockFile), { recursive: true });
        const lock = acquireRunLock(opts.lockFile);
        return lock.acquired
          ? { ok: true, release: lock.release }
          : { ok: false, holder: lock.holder, release: () => {} };
      },
      executarPipeline: criarExecutorPipeline({
        logFile: logFile ?? path.join(opts.logDir, "noturno.log"),
        log,
        tmpDir,
      }),
      gravar: (r) => {
        ultimo = r;
        escreverAtomico(
          path.join(opts.logDir, `noturno-${r.janela.chave}.json`),
          ocultarSegredos(JSON.stringify(r, null, 2)),
        );
        escreverAtomico(estadoFile, JSON.stringify(montarEstado(r, lerJson(estadoFile)), null, 2));
      },
    },
  );
  fs.rmSync(tmpDir, { recursive: true, force: true });
  process.exitCode = codigoSaidaNoturno(resumo);
}

if (process.argv[1]?.endsWith("noturno.mjs"))
  main().catch((e) => {
    console.error(
      `${new Date().toISOString()} [noturno] ERRO: ${ocultarSegredos(e?.message ?? e)}`,
    );
    process.exit(/opção|argumento|--/.test(String(e?.message)) ? 3 : 1);
  });
