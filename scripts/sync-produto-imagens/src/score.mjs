// Advisory Anthropic vision scorer (Trello #10, Slice 3). DRY-RUN ONLY: reads
// pending candidates (service_role SELECT) and prints structured results.
// It never writes to Supabase — service_role has no UPDATE on
// produto_imagem_candidatos (Slice 1) and persistence is a pending decision.
// Images are downloaded into memory, downscaled, sent, and discarded; no
// disk writes and no image payload logging.

import "dotenv/config";
import Anthropic from "@anthropic-ai/sdk";
import sharp from "sharp";
import {
  EM_ANDAMENTO,
  ESGOTADAS,
  createWorkerClient,
  encerrarTentativaPontuacao,
  iniciarTentativaPontuacao,
  registrarPontuacao,
  resultadoDescartado,
} from "./supabase-client.mjs";
import { parseArgs } from "./args.mjs";
import { launchSession, closeSession, fetchImageBytes } from "./lacoste.mjs";
import {
  assertLacosteImageUrl,
  buildPersistParams,
  normalizeGallery,
  buildScoreTool,
  interpretScoringResponse,
  maxOutputTokens,
  SYSTEM_PROMPT,
  buildPromptText,
  isFatalApiError,
  MAX_EDGE_PX,
  ScoringResponseError,
  scoringModel,
} from "./scoring.mjs";
import { avaliarPolitica } from "./politica-imagens.mjs";
import { readAdmissionDeadline } from "./runtime.mjs";
import {
  BudgetError,
  EXIT_BUDGET_FAILURE,
  createBudget,
  exitCodeFor,
  minimumScoringReservationMicro,
} from "./orcamento-ia.mjs";

const MODEL = scoringModel();
const JPEG_QUALITY = 70;
// Opt-in strict tool schema (see buildScoreTool); off until validated in a supervised canary.
const STRICT_TOOL = process.env.ANTHROPIC_SCORING_STRICT === "1";

async function fetchResized(session, url) {
  assertLacosteImageUrl(url);
  const buf = await fetchImageBytes(session, url);
  const { data, info } = await sharp(buf)
    .resize({ width: MAX_EDGE_PX, height: MAX_EDGE_PX, fit: "inside", withoutEnlargement: true })
    .jpeg({ quality: JPEG_QUALITY })
    .toBuffer({ resolveWithObject: true });
  return { jpg: data, width: info.width, height: info.height };
}

/**
 * The ONLY place a paid request is made. `budget` (orcamento-ia.mjs) is mandatory: the
 * worst-case cost is reserved durably BEFORE the request and reconciled with the actual
 * usage afterwards, so every entrypoint (scoring, dry-run, calibration) is metered.
 */
export async function scoreCandidate(
  anthropic,
  session,
  candidate,
  budget,
  { systemPrompt = SYSTEM_PROMPT } = {},
) {
  if (!budget || typeof budget.reserve !== "function")
    throw new TypeError("scoreCandidate: a budget is required (every paid request is metered)");
  const gallery = normalizeGallery(candidate.gallery_json);
  const promptText = buildPromptText(candidate);
  const content = [{ type: "text", text: promptText }];
  let imageBytes = 0;
  const dimensions = [];
  for (const g of gallery) {
    const { jpg, width, height } = await fetchResized(session, g.url);
    dimensions.push({ width, height });
    imageBytes += jpg.length;
    content.push({ type: "text", text: `Image ${g.index}:` });
    content.push({
      type: "image",
      source: { type: "base64", media_type: "image/jpeg", data: jpg.toString("base64") },
    });
  }
  const maxTokens = maxOutputTokens(gallery.length);
  const tool = buildScoreTool({ strict: STRICT_TOOL });
  // Durable before dispatch; throws BudgetError (nothing is sent) when a limit would be broken.
  const reservation = await budget.reserve({
    model: MODEL,
    textBytes:
      Buffer.byteLength(systemPrompt) +
      Buffer.byteLength(JSON.stringify(tool)) +
      Buffer.byteLength(promptText),
    images: dimensions,
    maxTokens,
    key: `${candidate.produto}:${candidate.cor_codigo}`,
  });
  // One paid request per attempt: no automatic retry here (the SDK client is built with maxRetries: 0).
  let resp;
  try {
    resp = await anthropic.messages.create({
      model: MODEL,
      max_tokens: maxTokens,
      system: systemPrompt,
      tools: [tool],
      tool_choice: { type: "auto" }, // forced tool_choice unsupported by this model; the prompt requires the tool call
      messages: [{ role: "user", content }],
    });
  } catch (e) {
    await budget.fail(reservation, e); // the full reservation is always retained
    throw e;
  }
  // Billed even when the response turns out invalid, so reconcile before interpreting it.
  const spend = { costMicro: null, exceeded: false, ledgerError: null };
  try {
    Object.assign(spend, await budget.settle(reservation, resp.usage, resp.stop_reason ?? null));
  } catch (e) {
    spend.ledgerError = String(e?.message ?? e); // the reservation keeps the conservative charge
  }
  return {
    result: interpretScoringResponse(resp, gallery, maxTokens),
    usage: resp.usage,
    stopReason: resp.stop_reason ?? null,
    imageBytes,
    imageCount: gallery.length,
    spend,
  };
}

/**
 * A credits/auth outage or a budget stop says nothing about the candidate: its attempt is refunded.
 */
export const resultadoDaFalha = (err) =>
  isFatalApiError(err) || err instanceof BudgetError ? "falha_sistemica" : "falha";

/** Reports a budget stop (normal exhaustion vs operational failure) and sets the exit code. */
function stopForBudget(e) {
  console.log(
    JSON.stringify({
      stop: e.kind === "esgotado" ? "orcamento_ia_esgotado" : "orcamento_ia_falha",
      causa: e.causa,
      motivo: String(e.message).slice(0, 300),
    }),
  );
  process.exitCode = exitCodeFor(e);
}

async function main() {
  const { items, dryRun, persist, truncated, requestedCount, limit } = parseArgs();
  if (dryRun && persist) throw new Error("--dry-run and --persist are mutually exclusive");
  if (persist && truncated)
    throw new Error(
      `--persist refuses to silently truncate: ${requestedCount} items requested, limit is ${limit}`,
    );
  // Dry-run is the default; production writes need an explicit --persist.
  console.log(
    persist
      ? "MODE: PERSIST (writes via registrar_pontuacao_candidato)"
      : "MODE: dry-run (no writes)",
  );
  if (!process.env.ANTHROPIC_API_KEY) throw new Error("ANTHROPIC_API_KEY is not set in .env");
  const deadline = readAdmissionDeadline(); // window deadline: no new candidate after it
  const supabase = createWorkerClient();
  const budget = createBudget();
  let minReserveMicro;
  // Before the browser starts and before any billable request.
  try {
    minReserveMicro = minimumScoringReservationMicro(); // also fails closed for an unpriced model
    await budget.gate({ minReserveMicro });
  } catch (e) {
    if (e instanceof BudgetError) return stopForBudget(e);
    throw e;
  }
  if (Date.now() >= deadline) {
    console.log(JSON.stringify({ stop: "prazo_da_janela" }));
    return;
  }
  const anthropic = new Anthropic({ maxRetries: 0 });
  await anthropic.models.retrieve(MODEL); // free validity check before any billable request
  const session = await launchSession();
  try {
    for (const { produto, cor } of items) {
      if (Date.now() >= deadline) {
        console.log(JSON.stringify({ stop: "prazo_da_janela" }));
        break;
      }
      const { data, error } = await supabase
        .from("produto_imagem_candidatos")
        .select("*")
        .eq("produto", produto)
        .eq("cor_codigo", cor)
        .eq("status", "pendente")
        .maybeSingle();
      if (error) throw new Error(`select failed: ${error.message}`);
      if (!data) {
        console.log(JSON.stringify({ produto, cor, error: "no pending candidate" }));
        continue;
      }
      if (persist && data.scoring_notes) {
        // Avoid paying twice: an already-scored candidate is never re-scored.
        console.log(JSON.stringify({ produto, cor, skipped: "already scored" }));
        continue;
      }
      // Budget pre-check BEFORE the database attempt is consumed (dry-run is paid too).
      try {
        await budget.gate({ minReserveMicro });
      } catch (e) {
        if (e instanceof BudgetError) {
          stopForBudget(e);
          break;
        }
        throw e;
      }
      let tentativa = null;
      let tentativaId = null;
      if (persist) {
        // Durable retry limit: reserve the attempt BEFORE any paid work, so an
        // interrupted or concurrent run cannot exceed it. Any other reservation
        // error (e.g. migration not applied) stops the run: fail closed.
        try {
          ({ tentativa, tentativaId } = await iniciarTentativaPontuacao(supabase, data.id));
          console.log(JSON.stringify({ produto, cor, attempt: tentativa }));
        } catch (e) {
          if (e.code === ESGOTADAS) {
            console.log(
              JSON.stringify({ produto, cor, skipped: "score attempts exhausted (human review)" }),
            );
            continue;
          }
          if (e.code === EM_ANDAMENTO) {
            console.log(JSON.stringify({ produto, cor, skipped: "being scored by another run" }));
            continue;
          }
          throw e;
        }
      }
      try {
        const out = await scoreCandidate(anthropic, session, data, budget);
        const policy = avaliarPolitica(out.result, data.lacoste_product_name);
        console.log(JSON.stringify({ produto, cor, model: MODEL, ...out, policy }, null, 2));
        if (persist) {
          await registrarPontuacao(
            supabase,
            buildPersistParams(data.id, out, {
              model: MODEL,
              usage: out.usage,
              imageCount: out.imageCount,
              policy,
              tentativaId,
              stopReason: out.stopReason,
            }),
          );
          console.log(JSON.stringify({ produto, cor, persisted: true }));
        }
        if (out.spend.exceeded || out.spend.ledgerError) {
          // The result above is valid and persisted; no further paid request is made.
          console.log(
            JSON.stringify({
              stop: "orcamento_ia_falha",
              causa: out.spend.exceeded ? "excesso_de_estimativa" : "ledger_io",
              motivo: out.spend.exceeded
                ? "o custo real passou da reserva estimada; revisar antes de continuar"
                : String(out.spend.ledgerError).slice(0, 300),
            }),
          );
          process.exitCode = EXIT_BUDGET_FAILURE;
          break;
        }
      } catch (e) {
        // A classified response failure also reports why it stopped and what it cost (billed even when invalid).
        const diag =
          e instanceof ScoringResponseError
            ? { causa: e.causa, stop_reason: e.stopReason, usage: e.usage, max_tokens: e.maxTokens }
            : undefined;
        console.log(JSON.stringify({ produto, cor, error: String(e.message).slice(0, 300), diag }));
        if (persist && !resultadoDescartado(e)) {
          await encerrarTentativaPontuacao(
            supabase,
            data.id,
            tentativaId,
            resultadoDaFalha(e),
            e.message,
          ).catch((closeErr) =>
            console.log(JSON.stringify({ produto, cor, error: String(closeErr.message) })),
          );
        }
        if (e instanceof BudgetError) {
          stopForBudget(e);
          break;
        }
        if (isFatalApiError(e)) {
          // Credits/auth: every remaining item would fail (and the caller must know).
          console.log(JSON.stringify({ fatal: "anthropic-credits-or-auth" }));
          process.exitCode = 2;
          break;
        }
      }
    }
  } finally {
    await closeSession(session);
  }
}

if (process.argv[1]?.endsWith("score.mjs"))
  main().catch((e) => {
    console.error("Unhandled error:", e.message);
    process.exit(1);
  });
