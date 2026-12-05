// Stock-prioritized image batch (Trello #10 follow-up).
//
//   npm run lote                              dry-run: show the next round, touch nothing
//   npm run lote -- --persist --limit=250     acquire + score until 250 candidates are ready
//   npm run lote -- --persist --limit=10      small sample
//
// --limit is the TARGET of successfully scored, reviewable candidates for this run
// (not attempts). Work is done in rounds of --round combinations (default 25):
// each round re-reads the stock selection from the service_role RPC
// listar_cores_estoque_sem_imagem (colours with stock and no image work yet,
// highest stock first, diversified across products), then acquire.mjs and
// score.mjs run unchanged, 5 combinations at a time. Nothing is approved,
// rejected or published here.
//
// Progress is guaranteed: a combination that produced a candidate is excluded by
// the RPC from then on; one that did not is added to the 3-day local skip list
// (Lacoste miss) and to an in-memory "tried in this run" set (crashes), so it can
// never be selected twice in one run. Resumable: a re-run first scores candidates
// that were acquired but not scored, then continues the selection.
//
// Transient acquisition failures (session start, timeout) are retried with backoff
// and stop the run when exhausted; a timed-out worker is killed with its process
// tree. Scoring failures are capped per candidate across runs (database counter, score.mjs).

import { spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import { fileURLToPath } from "node:url";
import path from "node:path";
import dotenv from "dotenv";

import { createWorkerClient } from "./supabase-client.mjs";
import { acquireOrInheritRunLock } from "./runlock.mjs";
import {
  CHUNK_SIZE,
  DEFAULT_MAX_STOCK_AGE_HOURS,
  MAX_EMPTY_CHUNKS,
  MAX_SCORE_ATTEMPTS,
  addSkip,
  avaliarFrescor,
  chunk,
  defaultLoteLockFile,
  defaultSkipFile,
  escolherLote,
  keyOf,
  loadSkip,
  parseLoteArgs,
  toProdutosArg,
} from "./lote-selecao.mjs";
import { EXIT_TIMEOUT, comRetentativas, killTree } from "./processos.mjs";
import {
  COOLDOWN_PADRAO_MIN,
  TIPO_BLOCO,
  classificarBloco,
  decidirBloqueio,
  itensIndisponiveis,
} from "./aquisicao-classificacao.mjs";
import { readAdmissionDeadline } from "./runtime.mjs";
import {
  EXIT_BUDGET_EXHAUSTED,
  EXIT_BUDGET_FAILURE,
  createBudget,
  inspectScoringBudget,
} from "./orcamento-ia.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
dotenv.config({ path: path.join(here, "..", ".env") });

const stamp = (msg) => console.log(`${new Date().toISOString()} ${msg}`);
const CHUNK_TIMEOUT_MS = 25 * 60_000;

// Pause (once per run) after repeated suspected site problems, before giving up. 0 disables it.
const cooldownBloqueioMs = () => {
  const bruto = process.env.LOTE_COOLDOWN_BLOQUEIO_MIN;
  const min = bruto === undefined || bruto === "" ? COOLDOWN_PADRAO_MIN : Number(bruto);
  return (Number.isFinite(min) && min >= 0 ? min : COOLDOWN_PADRAO_MIN) * 60_000;
};
function lerResumoAquisicao(file) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return null;
  }
}
const RPC_MAX_ROWS = 200;

let currentChild = null;
let interrupted = false;

// AI spending limit (orcamento-ia.mjs). Reaching it is normal; a ledger/configuration
// problem is operational. Either way no paid scoring happens and no browser is started.
const MOTIVO_ORCAMENTO = Object.freeze({
  esgotado: "limite de gasto com IA atingido (parado; veja npm run orcamento)",
  falha: "controle de gasto com IA indisponível (parado; veja o log e npm run orcamento)",
});
const bloqueioDeOrcamento = async () => {
  const o = await inspectScoringBudget(createBudget());
  return o.estado === "ok" ? null : o;
};

/**
 * Runs a worker script and resolves its exit code. On timeout the worker's whole
 * process tree (including any Chromium it launched) is killed and EXIT_TIMEOUT is
 * returned. Exported (time limit and environment injectable) for tests and the pipeline.
 */
export function runWorker(script, args, { timeoutMs = CHUNK_TIMEOUT_MS, env = process.env } = {}) {
  return new Promise((resolve) => {
    const child = spawn(process.execPath, [path.resolve(here, script), ...args], {
      cwd: path.join(here, ".."),
      env,
      stdio: ["ignore", "inherit", "inherit"],
      // POSIX: own process group so killTree can signal the worker and its children.
      detached: process.platform !== "win32",
      windowsHide: true,
    });
    currentChild = child;
    let timedOut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      stamp(`${path.basename(script)}: tempo limite do bloco; encerrando a árvore de processos`);
      killTree(child.pid);
    }, timeoutMs);
    const done = (code) => {
      clearTimeout(timer);
      if (currentChild === child) currentChild = null;
      resolve(timedOut ? EXIT_TIMEOUT : (code ?? 1));
    };
    child.on("exit", done);
    child.on("error", () => done(1));
  });
}

async function candidatosPendentes(supabase, items) {
  const found = new Map();
  for (const { produto, cor_codigo } of items) {
    const { data, error } = await supabase
      .from("produto_imagem_candidatos")
      .select("produto,cor_codigo,scoring_notes")
      .eq("produto", produto)
      .eq("cor_codigo", cor_codigo)
      .eq("status", "pendente")
      .maybeSingle();
    if (error) throw new Error(`select candidatos: ${error.message}`);
    if (data) found.set(keyOf(produto, cor_codigo), data);
  }
  return found;
}

/**
 * Scores a block through score.mjs and returns { code, prontos, tentados, chaves }
 * (chaves: PRODUTO:COR keys scored by this call).
 * score.mjs reserves each attempt in the database first, so a candidate at the
 * retry limit is skipped there (and stays pending for human review).
 */
async function pontuar(supabase, items) {
  if (items.length === 0) return { code: 0, prontos: 0, tentados: 0, chaves: [] };
  const code = await runWorker("score.mjs", [`--produtos=${toProdutosArg(items)}`, "--persist"]);
  const found = await candidatosPendentes(supabase, items);
  const chaves = items
    .filter((i) => found.get(keyOf(i.produto, i.cor_codigo))?.scoring_notes)
    .map((i) => keyOf(i.produto, i.cor_codigo));
  return { code, prontos: chaves.length, tentados: items.length, chaves };
}

async function totalAguardandoRevisao(supabase) {
  const { count, error } = await supabase
    .from("produto_imagem_candidatos")
    .select("produto", { count: "exact", head: true })
    .eq("status", "pendente")
    .not("scoring_notes", "is", null);
  if (error) throw new Error(`count candidatos: ${error.message}`);
  return count;
}

async function selecionar(supabase, want, round, exclude) {
  const { data, error } = await supabase.rpc("listar_cores_estoque_sem_imagem", {
    p_limite: RPC_MAX_ROWS,
  });
  if (error) throw new Error(`listar_cores_estoque_sem_imagem: ${error.message}`);
  const rows = data ?? [];
  if (rows.length === 0)
    return { chosen: [], skipped: 0, eligible: 0, products: 0, syncConcluidoEm: null };

  const maxHoras = Number(process.env.LOTE_MAX_IDADE_ESTOQUE_HORAS) || DEFAULT_MAX_STOCK_AGE_HOURS;
  const syncConcluidoEm = rows[0].sync_concluido_em;
  const frescor = avaliarFrescor(syncConcluidoEm, { maxHoras });
  if (!frescor.fresh) {
    throw new Error(
      `snapshot de estoque desatualizado: concluído em ${syncConcluidoEm} ` +
        `(${frescor.ageHours.toFixed(1)} h; máximo ${maxHoras} h). Rode o sync de estoque antes.`,
    );
  }
  const { chosen, skipped, eligible } = escolherLote(rows, loadSkip(defaultSkipFile()), {
    limit: Math.min(want, round),
    exclude,
  });
  const products = new Set(chosen.map((c) => c.produto)).size;
  return { chosen, skipped, eligible, products, syncConcluidoEm };
}

async function contarSemPontuacao(supabase) {
  const { count, error } = await supabase
    .from("produto_imagem_candidatos")
    .select("produto", { count: "exact", head: true })
    .eq("status", "pendente")
    .is("scoring_notes", null)
    .lt("pontuacao_tentativas", MAX_SCORE_ATTEMPTS);
  if (error) throw new Error(`count sem pontuação: ${error.message}`);
  return count;
}

// Scoring-only recovery: scores pending candidates that have no scoring_notes
// (e.g. after Anthropic credits ran out). Never acquires, selects stock or publishes.
async function recuperarPontuacao(supabase, { persist, limit, deadline = Infinity }) {
  const { data, error } = await supabase
    .from("produto_imagem_candidatos")
    .select("produto,cor_codigo")
    .eq("status", "pendente")
    .is("scoring_notes", null)
    .lt("pontuacao_tentativas", MAX_SCORE_ATTEMPTS)
    .order("criado_em")
    .limit(limit);
  if (error) throw new Error(`select sem pontuação: ${error.message}`);
  const total = await contarSemPontuacao(supabase);
  stamp(`${total} candidato(s) pendente(s) sem pontuação; ${data.length} neste lote`);
  if (!persist) {
    for (const c of data) stamp(`  ${c.produto}:${c.cor_codigo}`);
    stamp("dry-run: nenhuma chamada paga ou gravação foi feita.");
    return;
  }
  const r = { tentados: 0, sucesso: 0, falhas: 0 };
  let motivo = "lote concluído";
  let semProgresso = 0;
  for (const bloco of chunk(data)) {
    if (interrupted) {
      motivo = "interrompido";
      break;
    }
    if (Date.now() >= deadline) {
      motivo = "prazo da janela de processamento atingido";
      break;
    }
    const { code, prontos, tentados } = await pontuar(supabase, bloco);
    r.tentados += tentados;
    r.sucesso += prontos;
    r.falhas += tentados - prontos;
    stamp(`progresso: ${r.sucesso} pontuados, ${r.falhas} falhas de ${r.tentados} tentados`);
    if (code === 2) {
      motivo = "créditos ou autenticação da Anthropic (parado; recarregue e rode de novo)";
      process.exitCode = 2;
      break;
    }
    if (code === EXIT_BUDGET_EXHAUSTED) {
      motivo = MOTIVO_ORCAMENTO.esgotado;
      break;
    }
    if (code === EXIT_BUDGET_FAILURE) {
      motivo = MOTIVO_ORCAMENTO.falha;
      process.exitCode = 1;
      break;
    }
    if (tentados === 0) continue;
    semProgresso = prontos === 0 ? semProgresso + 1 : 0;
    if (semProgresso >= 2) {
      motivo = "2 blocos seguidos sem nenhuma pontuação (veja o log)";
      process.exitCode = 1;
      break;
    }
  }
  stamp(
    `RESUMO: motivo="${motivo}" tentados=${r.tentados} pontuados=${r.sucesso} falhas=${r.falhas} ` +
      `restantes=${await contarSemPontuacao(supabase)}`,
  );
}

async function main() {
  const { persist, limit, round, scoreOnly, maxPontuacoes, maxMinutos, resumoJson } = parseLoteArgs(
    process.argv.slice(2),
  );
  // Window deadline inherited from the unattended orchestrator (no new round or block after it).
  // Read before the lock is taken: an invalid value must not leave a lock behind.
  const prazoJanela = readAdmissionDeadline();
  const supabase = createWorkerClient();
  stamp(
    `Lote de imagens: modo=${persist ? "PERSIST" : "dry-run"}${scoreOnly ? " SOMENTE-PONTUAÇÃO" : ""} meta=${limit} rodada=${round}` +
      (maxPontuacoes !== null ? ` max-pontuacoes=${maxPontuacoes}` : "") +
      (maxMinutos !== null ? ` max-minutos=${maxMinutos}` : ""),
  );

  const resumo = {
    codigo: persist ? "meta_atingida" : "previa",
    motivo: persist ? "meta atingida" : "dry-run",
    prontos: 0,
    adquiridos: 0,
    naoEncontrados: 0,
    semPontuacao: 0,
    rodadas: 0,
    chamadas: 0,
    pontuados: [],
  };
  const escreverResumo = () => {
    if (!resumoJson) return;
    fs.mkdirSync(path.dirname(path.resolve(resumoJson)), { recursive: true });
    fs.writeFileSync(
      resumoJson,
      JSON.stringify({ ...resumo, exitCode: process.exitCode ?? 0 }, null, 2),
    );
  };

  const lock = persist ? acquireOrInheritRunLock(defaultLoteLockFile()) : null;
  if (lock && !lock.acquired) {
    stamp(
      `outra execução em andamento (pid ${lock.holder.pid}); nada a fazer (lock: ${lock.file})`,
    );
    Object.assign(resumo, { codigo: "bloqueado", motivo: "outra execução em andamento" });
    escreverResumo();
    return;
  }
  const onSignal = () => {
    interrupted = true;
    stamp("interrompido; finalizando o bloco atual");
    if (currentChild) killTree(currentChild.pid);
  };
  process.on("SIGINT", onSignal);
  process.on("SIGTERM", onSignal);

  const prazo = maxMinutos === null ? Infinity : Date.now() + maxMinutos * 60_000;
  const restante = () => (maxPontuacoes === null ? Infinity : maxPontuacoes - resumo.chamadas);
  let parado = false;
  const parar = (codigo, motivo, exitCode) => {
    Object.assign(resumo, { codigo, motivo });
    if (exitCode !== undefined) process.exitCode = exitCode;
    parado = true;
  };
  // Checked between blocks: signals, wall-clock limit and the paid-call budget.
  const deveParar = () => {
    if (parado) return true;
    if (interrupted) parar("interrompido", "interrompido", 130);
    else if (Date.now() >= prazo) parar("tempo_limite", `limite de ${maxMinutos} min atingido`);
    else if (Date.now() >= prazoJanela)
      parar("tempo_limite", "prazo da janela de processamento atingido");
    else if (restante() <= 0)
      parar("limite_chamadas", `limite de ${maxPontuacoes} pontuação(ões) atingido`);
    return parado;
  };
  // Checked before acquiring from Lacoste and before scoring: nothing is acquired that could not be scored.
  const orcamentoBloqueia = async () => {
    if (parado) return true;
    const o = await bloqueioDeOrcamento();
    if (!o) return false;
    stamp(`orçamento de IA: ${o.motivo}`);
    if (o.estado === "esgotado") parar("orcamento_ia_esgotado", MOTIVO_ORCAMENTO.esgotado);
    else parar("orcamento_ia_falha", MOTIVO_ORCAMENTO.falha, 1);
    return true;
  };
  // Scores at most the remaining budget; the rest stays acquired and is resumed later.
  const pontuarDentroDoLimite = async (items) => {
    const lista = items.slice(0, Math.max(0, Math.min(items.length, restante())));
    const r = await pontuar(supabase, lista);
    resumo.chamadas += r.tentados;
    resumo.prontos += r.prontos;
    resumo.semPontuacao += r.tentados - r.prontos;
    resumo.pontuados.push(...r.chaves);
    if (r.code === 2)
      parar(
        "creditos_anthropic",
        "créditos ou autenticação da Anthropic (parado; recarregue e rode de novo)",
        2,
      );
    else if (r.code === EXIT_BUDGET_EXHAUSTED)
      parar("orcamento_ia_esgotado", MOTIVO_ORCAMENTO.esgotado);
    else if (r.code === EXIT_BUDGET_FAILURE) parar("orcamento_ia_falha", MOTIVO_ORCAMENTO.falha, 1);
    return r;
  };

  const tentados = new Set();
  const tmpAquisicao = persist ? fs.mkdtempSync(path.join(os.tmpdir(), "lote-aquisicao-")) : null;
  let vazios = 0; // consecutive SUSPECTED site problems (see aquisicao-classificacao.mjs)
  let cooldownsUsados = 0;
  // Interruptible wait; the signal handler flips `interrupted`.
  const esperar = async (ms) => {
    const fim = Date.now() + ms;
    while (Date.now() < fim && !interrupted) await new Promise((r) => setTimeout(r, 1000));
  };

  try {
    if (persist && (await orcamentoBloqueia())) return;
    if (scoreOnly) {
      await recuperarPontuacao(supabase, { persist, limit, deadline: prazoJanela });
      return;
    }
    // Resume: candidates acquired earlier but never scored.
    const { data: semNota, error: semNotaErr } = await supabase
      .from("produto_imagem_candidatos")
      .select("produto,cor_codigo")
      .eq("status", "pendente")
      .is("scoring_notes", null)
      .lt("pontuacao_tentativas", MAX_SCORE_ATTEMPTS)
      .order("criado_em")
      .limit(limit);
    if (semNotaErr) throw new Error(`select sem pontuação: ${semNotaErr.message}`);
    stamp(`${semNota.length} candidato(s) adquiridos antes e ainda sem pontuação`);

    if (persist) {
      for (const bloco of chunk(semNota)) {
        if (resumo.prontos >= limit || deveParar()) break;
        stamp(`pontuando ${bloco.length} candidato(s) pendente(s) anteriores`);
        await pontuarDentroDoLimite(bloco);
      }
    }

    while (resumo.prontos < limit && !deveParar()) {
      const falta = limit - resumo.prontos;
      const sel = await selecionar(supabase, falta, round, tentados);
      resumo.rodadas += 1;
      stamp(
        `rodada ${resumo.rodadas}: estoque concluído em ${sel.syncConcluidoEm ?? "—"}; ` +
          `${sel.chosen.length} selecionada(s) de ${sel.eligible} elegíveis visíveis ` +
          `(${sel.products} produto(s)); ${sel.skipped} ignorada(s); ` +
          `prontos ${resumo.prontos}/${limit}`,
      );
      for (const c of sel.chosen) {
        stamp(`  ${c.produto}:${c.cor_codigo}  estoque=${c.estoque_total}`);
      }
      resumo.selecionadas = (resumo.selecionadas ?? 0) + sel.chosen.length;
      if (!persist) {
        stamp("dry-run: nenhuma aquisição, pontuação ou gravação foi feita.");
        resumo.elegiveis = sel.eligible;
        return;
      }
      if (sel.chosen.length === 0) {
        parar("sem_elegiveis", "sem mais combinações elegíveis");
        break;
      }

      for (const bloco of chunk(sel.chosen)) {
        if (deveParar() || (await orcamentoBloqueia())) break;
        for (const b of bloco) tentados.add(keyOf(b.produto, b.cor_codigo));
        const lista = toProdutosArg(bloco);
        stamp(`adquirindo: ${lista}`);
        // Transient failures (session start, timeout) are retried with backoff;
        // acquire.mjs skips combinations that already have a pending candidate.
        const arquivoResumo = path.join(tmpAquisicao, "aquisicao.json");
        const tentativa = await comRetentativas(
          () => {
            fs.rmSync(arquivoResumo, { force: true });
            return runWorker("acquire.mjs", [
              `--produtos=${lista}`,
              `--limit=${CHUNK_SIZE}`,
              `--resumo-json=${arquivoResumo}`,
            ]);
          },
          {
            shouldStop: () => interrupted,
            onRetry: ({ code: c, attempt, delay }) =>
              stamp(
                `aquisição falhou (código ${c}, tentativa ${attempt}); nova tentativa em ${delay / 1000}s`,
              ),
          },
        );
        const code = tentativa.code;
        if (tentativa.exhausted) {
          parar(
            "falha_sistemica_aquisicao",
            `falha sistêmica na aquisição (código ${code} após ${tentativa.attempts} tentativas; ` +
              `site ou rede indisponível?)`,
            1,
          );
          break;
        }
        const achados = await candidatosPendentes(supabase, bloco);
        const faltando = bloco.filter((b) => !achados.has(keyOf(b.produto, b.cor_codigo)));
        resumo.adquiridos += achados.size;
        const resumoBloco = lerResumoAquisicao(arquivoResumo);
        const classe = classificarBloco({ code, resumo: resumoBloco, achados: achados.size });
        if (code === 0 && faltando.length > 0) {
          resumo.naoEncontrados += faltando.length;
          // Only products the storefront reported as unavailable are skipped for 3 days; a combination
          // that merely got no usable answer (site problem) stays eligible for a later run.
          const indisponiveis = new Set(
            itensIndisponiveis(resumoBloco).map((i) => keyOf(i.produto, i.cor)),
          );
          const ignorar = faltando.filter((f) => indisponiveis.has(keyOf(f.produto, f.cor_codigo)));
          if (ignorar.length > 0) {
            addSkip(defaultSkipFile(), ignorar);
            stamp(
              `produto indisponível na loja, ignorado por 3 dias: ` +
                ignorar.map((f) => `${f.produto}:${f.cor_codigo}`).join(", "),
            );
          }
          const semResposta = faltando.length - ignorar.length;
          if (semResposta > 0)
            stamp(`${semResposta} combinação(ões) sem resposta utilizável da loja (não ignoradas)`);
        }
        if (classe.tipo === TIPO_BLOCO.SUSPEITO) {
          vazios += 1;
          resumo.blocosSuspeitos = (resumo.blocosSuspeitos ?? 0) + 1;
          stamp(
            `bloco sem candidato e sem resposta da loja (${vazios}/${MAX_EMPTY_CHUNKS}): ${classe.motivo}`,
          );
          if (vazios >= MAX_EMPTY_CHUNKS) {
            const passo = decidirBloqueio({
              cooldownsUsados,
              agora: Date.now(),
              prazos: [prazo, prazoJanela],
              cooldownMs: cooldownBloqueioMs(),
              interrompido: interrupted,
            });
            if (passo === "cooldown") {
              cooldownsUsados += 1;
              resumo.cooldowns = cooldownsUsados;
              stamp(
                `possível problema no site: pausa de ${cooldownBloqueioMs() / 60_000} min antes de tentar de novo (única)`,
              );
              await esperar(cooldownBloqueioMs());
              vazios = 0;
              continue;
            }
            parar(
              "site_bloqueado",
              `${MAX_EMPTY_CHUNKS} blocos seguidos sem resposta utilizável da loja (problema no site?)`,
              1,
            );
            break;
          }
          continue;
        }
        vazios = 0; // a definitive answer (candidate or unavailable product) proves the site responds
        if (achados.size === 0) continue;
        if (deveParar()) break;
        stamp(`pontuando ${achados.size} candidato(s)`);
        await pontuarDentroDoLimite([...achados.values()]);
        stamp(`progresso: prontos ${resumo.prontos}/${limit}`);
      }
    }

    const aguardando = persist ? await totalAguardandoRevisao(supabase) : "—";
    stamp(
      `RESUMO: motivo="${resumo.motivo}" prontos=${resumo.prontos}/${limit} adquiridos=${resumo.adquiridos} ` +
        `sem-pontuação=${resumo.semPontuacao} não-encontrados=${resumo.naoEncontrados} ` +
        `chamadas=${resumo.chamadas} rodadas=${resumo.rodadas} aguardando-revisão-total=${aguardando}`,
    );
  } catch (e) {
    Object.assign(resumo, { codigo: "erro", motivo: String(e.message).slice(0, 500) });
    process.exitCode = 1;
    throw e;
  } finally {
    process.off("SIGINT", onSignal);
    process.off("SIGTERM", onSignal);
    if (tmpAquisicao) fs.rmSync(tmpAquisicao, { recursive: true, force: true });
    escreverResumo();
    lock?.release();
  }
}

if (process.argv[1]?.endsWith("lote.mjs"))
  main().catch((e) => {
    console.error(`${new Date().toISOString()} ERRO: ${e.message}`);
    process.exit(1);
  });
