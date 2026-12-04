// Machine-local AI spending ledger for the paid scoring requests (Trello #10).
//
// Every paid request must (1) reserve its worst-case cost BEFORE it is sent,
// durably, under a cross-process lock, and (2) reconcile against the actual
// usage afterwards. A request is refused when the reservation would exceed the
// daily USD cap, the monthly USD cap or the daily attempt cap.
//
// The ledger is an append-only JSONL file shared by every worker snapshot on
// this machine (default C:\PortalBenvisi\state\orcamento-ia). It is NEVER
// created implicitly: `npm run orcamento -- --inicializar ...` writes the
// opening balances once. A missing, unreadable or inconsistent ledger, an
// invalid configuration or an unpriced model stops paid scoring (fail closed).
//
// What this is NOT: an unconditional guarantee. The input-token figure used in
// the reservation is an empirical estimate with a safety margin (see
// estimateInputTokens); output is bounded by max_tokens. Other hosts, other
// operating-system users and older worker snapshots do not consult this ledger.
// Provider-side spending limits remain a useful complement.
//
// Money is kept in integer micro-USD (USD per million tokens == micro-USD per
// token), so no floating-point drift can accumulate.

import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";

import { acquireRunLock } from "./runlock.mjs";
import {
  MAX_EDGE_PX,
  MAX_IMAGES,
  MAX_OUTPUT_TOKENS,
  SYSTEM_PROMPT,
  buildScoreTool,
  maxOutputTokens,
  scoringModel,
} from "./scoring.mjs";

export const LEDGER_VERSION = 1;
export const MICRO = 1_000_000;
export const DEFAULT_LEDGER_DIR_WINDOWS = "C:\\PortalBenvisi\\state\\orcamento-ia";
export const DEFAULTS = Object.freeze({ usdPerDay: 1, usdPerMonth: 20, attemptsPerDay: 20 });
// Sanity ceilings: a typo (e.g. 100 instead of 1) must not silently become the limit.
export const LIMIT_CEILINGS = Object.freeze({
  usdPerDay: 50,
  usdPerMonth: 500,
  attemptsPerDay: 500,
});

/** Exit codes of score.mjs (and its callers) for budget stops; 2 stays credits/auth. */
export const EXIT_BUDGET_EXHAUSTED = 4; // normal: a limit was reached
export const EXIT_BUDGET_FAILURE = 5; // operational: ledger, configuration or estimate problem

// USD per million tokens (== micro-USD per token) for the scoring model, from
// https://platform.claude.com/docs/en/about-claude/pricing (checked 2026-12-03).
// Cache fields are not used by the worker; if a response ever reports them they
// are billed at the dearest applicable rate (1h cache write 4, cache read at the
// plain input price 2 instead of 0.1), never lower than the real price.
export const PRICES = Object.freeze({
  "claude-sonnet-5-5": Object.freeze({
    input: 2,
    output: 10,
    cacheWrite: 4,
    cacheRead: 2,
    checkedAt: "2026-12-03",
  }),
});

// Budget periods follow America/Manaus (UTC-04:00, no daylight saving time).
// Budget day: noon to noon, labelled with the date on which it starts, so a
// night run that crosses midnight stays in one day. Month: calendar month.
const MANAUS_OFFSET_MS = -4 * 3_600_000;
const NOON_MS = 12 * 3_600_000;
export const budgetDayKey = (ms) =>
  new Date(ms + MANAUS_OFFSET_MS - NOON_MS).toISOString().slice(0, 10);
export const budgetMonthKey = (ms) => new Date(ms + MANAUS_OFFSET_MS).toISOString().slice(0, 7);

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

/** Base class: callers treat any BudgetError as "do not send a paid request". */
export class BudgetError extends Error {
  constructor(kind, causa, message) {
    super(message);
    this.name = "BudgetError";
    this.kind = kind; // "esgotado" | "falha"
    this.causa = causa;
  }
}
/** Normal: a configured limit was reached. Not an operational problem. */
export class BudgetExhaustedError extends BudgetError {
  constructor(causa, message) {
    super("esgotado", causa, message);
    this.name = "BudgetExhaustedError";
  }
}
/** Operational: ledger, configuration, pricing or estimate problem. */
export class BudgetFailureError extends BudgetError {
  constructor(causa, message) {
    super("falha", causa, message);
    this.name = "BudgetFailureError";
  }
}
const falha = (causa, message) => new BudgetFailureError(causa, message);

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------

function parseLimit(env, name, fallback, ceiling, { integer = false } = {}) {
  const raw = env[name];
  if (raw === undefined || String(raw).trim() === "") return fallback;
  const text = String(raw).trim();
  const n = /^\d+(\.\d+)?$/.test(text) ? Number(text) : NaN;
  if (!Number.isFinite(n) || n <= 0 || n > ceiling || (integer && !Number.isInteger(n)))
    throw falha(
      "configuracao",
      `${name} inválido ("${raw}"): use um número ${integer ? "inteiro " : ""}maior que 0 e até ${ceiling}, com ponto decimal`,
    );
  return n;
}

/**
 * @returns {{dir: string, maxDayMicro: number, maxMonthMicro: number, maxAttemptsPerDay: number}}
 * @throws {BudgetFailureError} on any invalid value (fail closed, never a silent default)
 */
export function readBudgetConfig(env = process.env, platform = process.platform) {
  const explicit = typeof env.AI_BUDGET_DIR === "string" ? env.AI_BUDGET_DIR.trim() : "";
  let dir = explicit;
  if (!dir) {
    if (platform !== "win32")
      throw falha("configuracao", "AI_BUDGET_DIR é obrigatório fora do Windows");
    dir = DEFAULT_LEDGER_DIR_WINDOWS;
  }
  if (!path.isAbsolute(dir))
    throw falha("configuracao", `AI_BUDGET_DIR deve ser um caminho absoluto (recebido "${dir}")`);
  return {
    dir,
    maxDayMicro: Math.round(
      parseLimit(env, "AI_BUDGET_MAX_USD_PER_DAY", DEFAULTS.usdPerDay, LIMIT_CEILINGS.usdPerDay) *
        MICRO,
    ),
    maxMonthMicro: Math.round(
      parseLimit(
        env,
        "AI_BUDGET_MAX_USD_PER_MONTH",
        DEFAULTS.usdPerMonth,
        LIMIT_CEILINGS.usdPerMonth,
      ) * MICRO,
    ),
    maxAttemptsPerDay: parseLimit(
      env,
      "AI_BUDGET_MAX_ATTEMPTS_PER_DAY",
      DEFAULTS.attemptsPerDay,
      LIMIT_CEILINGS.attemptsPerDay,
      { integer: true },
    ),
  };
}

// ---------------------------------------------------------------------------
// Cost model
// ---------------------------------------------------------------------------

const isCount = (n) => Number.isSafeInteger(n) && n >= 0;

export function priceOf(model) {
  const price = PRICES[model];
  if (!price)
    throw falha(
      "modelo_sem_preco",
      `modelo "${model}" sem preço cadastrado no controle de gasto (src/orcamento-ia.mjs)`,
    );
  return price;
}

/**
 * Actual cost of a response, in micro-USD, or null when its usage is unusable.
 * output_tokens already includes thinking tokens: output_tokens_details is NOT
 * added, which would count them twice.
 */
export function costMicro(usage, price) {
  const input = usage?.input_tokens;
  const output = usage?.output_tokens;
  const cacheWrite = usage?.cache_creation_input_tokens ?? 0;
  const cacheRead = usage?.cache_read_input_tokens ?? 0;
  if (![input, output, cacheWrite, cacheRead].every(isCount)) return null;
  return (
    input * price.input +
    output * price.output +
    cacheWrite * price.cacheWrite +
    cacheRead * price.cacheRead
  );
}

// Input-token estimate. The Messages API bills an image as ceil(w/28)*ceil(h/28)
// tokens (documented patch rule; 4784 is the documented ceiling of the high-resolution
// tier). Text is bounded by bytes/2 (the worker's prompt measures about 2.6
// bytes per token), plus the documented tool-use system prompt (286 tokens) and a
// per-image label allowance. The total gets a 15% margin. Against the 34 Production
// scoring calls recorded so far (2 to 10 images of 768 px) the estimate stays 20-30%
// above the billed input. It is an EMPIRICAL ESTIMATE, not a proven upper bound.
export const PATCH_PX = 28;
export const MAX_IMAGE_PATCHES = 4784;
export const TOOL_OVERHEAD_TOKENS = 286;
export const IMAGE_LABEL_TOKENS = 16;
export const INPUT_SAFETY_FACTOR = 1.15;

export function estimateInputTokens({ textBytes, images }) {
  if (!isCount(textBytes)) throw falha("estimativa", "estimateInputTokens: textBytes inválido");
  let patches = 0;
  for (const im of images) {
    const ok =
      Number.isInteger(im?.width) && im.width > 0 && Number.isInteger(im?.height) && im.height > 0;
    patches += ok
      ? Math.min(
          MAX_IMAGE_PATCHES,
          Math.ceil(im.width / PATCH_PX) * Math.ceil(im.height / PATCH_PX),
        )
      : MAX_IMAGE_PATCHES; // unknown size: assume the dearest
  }
  const raw =
    Math.ceil(textBytes / 2) + TOOL_OVERHEAD_TOKENS + images.length * IMAGE_LABEL_TOKENS + patches;
  return Math.ceil(raw * INPUT_SAFETY_FACTOR);
}

/** Worst-case cost reserved before a request: estimated input + the full max_tokens (thinking included). */
export function reservationFor({ model, textBytes, images, maxTokens }) {
  const price = priceOf(model);
  if (!isCount(maxTokens) || maxTokens === 0)
    throw falha("estimativa", "reservationFor: maxTokens inválido");
  const inputTokens = estimateInputTokens({ textBytes, images });
  return {
    micro: inputTokens * price.input + maxTokens * price.output,
    inputTokens,
    maxTokens,
  };
}

const byteLength = (s) => Buffer.byteLength(String(s));

/** Static prompt bytes of the scoring request (system prompt + tool schema), for the estimate. */
export const STATIC_PROMPT_BYTES = () =>
  byteLength(SYSTEM_PROMPT) + byteLength(JSON.stringify(buildScoreTool({ strict: true })));

// Charged when an incomplete ledger line cannot be identified: a request of the
// largest shape the worker can send (MAX_IMAGES square images at the resize edge).
const FRAGMENT_CHARGE_IMAGES = Array.from({ length: MAX_IMAGES }, () => ({
  width: MAX_EDGE_PX,
  height: MAX_EDGE_PX,
}));
const fragmentChargeMicro = () => {
  const price = priceOf(scoringModel());
  const input = estimateInputTokens({
    textBytes: STATIC_PROMPT_BYTES() + 4000,
    images: FRAGMENT_CHARGE_IMAGES,
  });
  return input * price.input + MAX_OUTPUT_TOKENS * price.output;
};

// API failures after which ZERO billing is reliably established: the API answered
// with a client-error status, i.e. it rejected the request before any generation
// (no usage in the reply). The documentation does not state billing for failures,
// so this is deliberately narrow; anything else (timeouts, connection errors, 5xx,
// 529, unknown errors) keeps the full reservation. The attempt always counts.
export const STATUS_WITHOUT_BILLING = Object.freeze([400, 401, 403, 404, 413, 429]);
export const zeroBillingEstablished = (err) =>
  Number.isInteger(err?.status) && STATUS_WITHOUT_BILLING.includes(err.status);

// ---------------------------------------------------------------------------
// Ledger file: replay
// ---------------------------------------------------------------------------

const sha256 = (s) => crypto.createHash("sha256").update(s).digest("hex");
const isMicro = (n) => Number.isSafeInteger(n) && n >= 0;

function newState() {
  return {
    ledgerId: null,
    days: new Map(), // key -> {micro, attempts}
    months: new Map(), // key -> micro
    reservations: new Map(), // id -> {day, month, reserved, charged, state}
    excesses: 0,
    acknowledged: 0,
    fragments: 0,
    virtualFragment: null,
    sawOpening: false,
  };
}
const dayOf = (state, key) => {
  let d = state.days.get(key);
  if (!d) state.days.set(key, (d = { micro: 0, attempts: 0 }));
  return d;
};
const addMonth = (state, key, micro) => state.months.set(key, (state.months.get(key) ?? 0) + micro);

/**
 * Pure replay of the ledger text. Never discards anything silently:
 *  - an incomplete final line that parses is an event; one that does not is
 *    charged as a potentially billable request (virtual, until a writer persists
 *    that decision as a "fragment" event);
 *  - an unparseable line anywhere else is accepted only if a later "fragment"
 *    event names its sha256; otherwise the ledger is corrupted (fail closed).
 */
export function replayLedger(text, { markerLedgerId, nowMs }) {
  const state = newState();
  const lines = text.split("\n");
  let tail = null;
  if (text.endsWith("\n")) lines.pop();
  else tail = lines.pop();
  if (text === "") throw falha("ledger_corrompido", "ledger vazio (sem saldo de abertura)");

  const parsed = lines.map((line, i) => {
    try {
      const ev = JSON.parse(line);
      if (ev && typeof ev === "object" && typeof ev.t === "string") return { ev, i };
    } catch {
      /* handled below */
    }
    return { bad: line, i };
  });
  let tailEvent = null;
  if (tail !== null) {
    try {
      const ev = JSON.parse(tail);
      if (ev && typeof ev === "object" && typeof ev.t === "string") tailEvent = ev;
    } catch {
      /* incomplete */
    }
    if (tailEvent) parsed.push({ ev: tailEvent, i: lines.length });
  }

  const accepted = new Set(parsed.filter((p) => p.ev?.t === "fragment").map((p) => p.ev.sha256));
  for (const p of parsed)
    if (p.bad !== undefined && !accepted.has(sha256(p.bad)))
      throw falha("ledger_corrompido", `ledger corrompido: linha ${p.i + 1} ilegível`);

  for (const p of parsed) {
    if (p.bad !== undefined) continue;
    applyEvent(state, p.ev, p.i, markerLedgerId);
  }
  if (!state.sawOpening) throw falha("ledger_corrompido", "ledger sem saldo de abertura");

  if (tail !== null && tailEvent === null && tail !== "") {
    // Unidentifiable incomplete line: charge it conservatively, in the current period.
    state.virtualFragment = { sha256: sha256(tail), bytes: Buffer.byteLength(tail) };
    dayOf(state, budgetDayKey(nowMs)).micro += fragmentChargeMicro();
    dayOf(state, budgetDayKey(nowMs)).attempts += 1;
    addMonth(state, budgetMonthKey(nowMs), fragmentChargeMicro());
  }
  return state;
}

function applyEvent(state, ev, index, markerLedgerId) {
  const bad = (why) =>
    falha("ledger_corrompido", `ledger corrompido: evento ${index + 1} (${why})`);
  if (index === 0 && ev.t !== "opening") throw bad("primeiro evento deve ser a abertura");
  switch (ev.t) {
    case "opening": {
      if (state.sawOpening) throw bad("abertura repetida");
      if (ev.ledgerId !== markerLedgerId)
        throw bad("o ledger não pertence a esta inicialização (ledgerId diferente)");
      if (
        ![ev.dayMicro, ev.monthMicro].every(isMicro) ||
        !isCount(ev.dayAttempts) ||
        !ev.day ||
        !ev.month
      )
        throw bad("abertura inválida");
      state.sawOpening = true;
      state.ledgerId = ev.ledgerId;
      const d = dayOf(state, ev.day);
      d.micro += ev.dayMicro;
      d.attempts += ev.dayAttempts;
      addMonth(state, ev.month, ev.monthMicro);
      return;
    }
    case "reserve": {
      if (!state.sawOpening) throw bad("reserva antes da abertura");
      if (!ev.id || state.reservations.has(ev.id) || !isMicro(ev.micro) || !ev.day || !ev.month)
        throw bad("reserva inválida");
      state.reservations.set(ev.id, {
        day: ev.day,
        month: ev.month,
        reserved: ev.micro,
        charged: ev.micro,
        state: "open",
      });
      const d = dayOf(state, ev.day);
      d.micro += ev.micro;
      d.attempts += 1;
      addMonth(state, ev.month, ev.micro);
      return;
    }
    case "settle":
    case "void":
    case "retain": {
      const r = state.reservations.get(ev.id);
      if (!r) throw bad(`${ev.t} de reserva desconhecida`);
      if (ev.t === "retain") {
        if (r.state !== "open") throw bad("retenção de reserva já encerrada");
        r.state = "retained";
        return;
      }
      if (r.state === "settled" || r.state === "voided") throw bad("reserva encerrada duas vezes");
      let next;
      if (ev.t === "void") {
        if (r.state !== "open") throw bad("liberação de reserva retida");
        next = 0;
        r.state = "voided";
      } else {
        if (!isMicro(ev.micro)) throw bad("custo inválido");
        next = ev.micro;
        r.state = "settled";
        if (next > r.reserved) state.excesses += 1;
      }
      const delta = next - r.charged;
      dayOf(state, r.day).micro += delta;
      addMonth(state, r.month, delta);
      r.charged = next;
      return;
    }
    case "ack":
      if (!isCount(ev.excesses)) throw bad("reconhecimento inválido");
      state.acknowledged = Math.max(state.acknowledged, ev.excesses);
      return;
    case "fragment": {
      if (!isMicro(ev.micro) || !ev.day || !ev.month || !ev.sha256) throw bad("fragmento inválido");
      state.fragments += 1;
      const d = dayOf(state, ev.day);
      d.micro += ev.micro;
      d.attempts += 1;
      addMonth(state, ev.month, ev.micro);
      return;
    }
    default:
      throw bad(`tipo desconhecido "${ev.t}"`);
  }
}

// ---------------------------------------------------------------------------
// Ledger file: IO
// ---------------------------------------------------------------------------

const files = (dir) => ({
  ledger: path.join(dir, "ledger.jsonl"),
  marker: path.join(dir, "ledger.json"),
  lock: path.join(dir, "ledger.lock"),
});

function appendDurably(file, text, flag = "a") {
  const fd = fs.openSync(file, flag);
  try {
    fs.writeSync(fd, text);
    fs.fsyncSync(fd);
  } finally {
    fs.closeSync(fd);
  }
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function withLock(dir, lockWaitMs, fn) {
  const { lock } = files(dir);
  const deadline = Date.now() + lockWaitMs;
  let held;
  for (;;) {
    try {
      held = acquireRunLock(lock);
    } catch (e) {
      if (e.code === "ENOENT")
        throw falha(
          "nao_inicializado",
          `pasta do controle de gasto inexistente (${dir}): rode "npm run orcamento -- --inicializar --gasto-dia=USD --gasto-mes=USD --avaliacoes-dia=N"`,
        );
      throw falha("ledger_io", `não foi possível usar a pasta do ledger (${e.code ?? e.message})`);
    }
    if (held.acquired) break;
    if (Date.now() >= deadline)
      throw falha(
        "ledger_bloqueado",
        `ledger bloqueado por outro processo (pid ${held.holder?.pid ?? "?"}); lock: ${lock}`,
      );
    await sleep(20 + Math.random() * 40);
  }
  try {
    return await fn();
  } finally {
    held.release();
  }
}

function readMarker(dir) {
  const f = files(dir);
  let raw;
  try {
    raw = fs.readFileSync(f.marker, "utf8");
  } catch (e) {
    if (e.code !== "ENOENT")
      throw falha("ledger_io", `não foi possível ler o marcador (${e.code})`);
    if (fs.existsSync(f.ledger))
      throw falha(
        "inicializacao_incompleta",
        "há ledger.jsonl sem ledger.json: inicialização incompleta; não será recriado automaticamente",
      );
    throw falha(
      "nao_inicializado",
      `controle de gasto não inicializado em ${dir}: rode "npm run orcamento -- --inicializar --gasto-dia=USD --gasto-mes=USD --avaliacoes-dia=N"`,
    );
  }
  try {
    const m = JSON.parse(raw);
    if (m?.v === LEDGER_VERSION && typeof m.ledgerId === "string" && m.ledgerId) return m;
  } catch {
    /* fall through */
  }
  throw falha("ledger_corrompido", "marcador ledger.json inválido");
}

/** Reads and replays the ledger. Must run under the ledger lock. */
function readState(cfg, nowMs) {
  const marker = readMarker(cfg.dir);
  let text;
  try {
    text = fs.readFileSync(files(cfg.dir).ledger, "utf8");
  } catch (e) {
    if (e.code === "ENOENT")
      throw falha(
        "ledger_ausente",
        "ledger.jsonl ausente embora a pasta tenha sido inicializada; NÃO será recriado automaticamente (restaure o backup ou investigue)",
      );
    throw falha("ledger_io", `não foi possível ler o ledger (${e.code})`);
  }
  return replayLedger(text, { markerLedgerId: marker.ledgerId, nowMs });
}

/**
 * Makes the file safe to append to. An incomplete final line is terminated; if it
 * is not a parseable event, a "fragment" event records its hash and a conservative
 * charge, so the potentially billable request is never forgotten.
 */
function repairTail(cfg, nowMs) {
  const file = files(cfg.dir).ledger;
  let text;
  try {
    text = fs.readFileSync(file, "utf8");
  } catch {
    return; // readState reports the problem
  }
  if (text === "" || text.endsWith("\n")) return;
  const tail = text.slice(text.lastIndexOf("\n") + 1);
  let complete = false;
  try {
    const ev = JSON.parse(tail);
    complete = Boolean(ev && typeof ev === "object" && typeof ev.t === "string");
  } catch {
    /* incomplete */
  }
  if (complete) return appendDurably(file, "\n");
  const event = {
    t: "fragment",
    id: crypto.randomUUID(),
    ts: new Date(nowMs).toISOString(),
    day: budgetDayKey(nowMs),
    month: budgetMonthKey(nowMs),
    micro: fragmentChargeMicro(),
    sha256: sha256(tail),
    bytes: Buffer.byteLength(tail),
    sample: tail.slice(0, 200),
  };
  appendDurably(file, `\n${JSON.stringify(event)}\n`);
}

// ---------------------------------------------------------------------------
// Decisions and summaries
// ---------------------------------------------------------------------------

const usd = (micro) => Number((micro / MICRO).toFixed(6));
const money = (micro) => `US$ ${usd(micro).toFixed(4)}`;

function totalsFor(state, nowMs) {
  const dayKey = budgetDayKey(nowMs);
  const monthKey = budgetMonthKey(nowMs);
  const d = state.days.get(dayKey) ?? { micro: 0, attempts: 0 };
  return {
    dayKey,
    monthKey,
    dayMicro: d.micro,
    attempts: d.attempts,
    monthMicro: state.months.get(monthKey) ?? 0,
  };
}

function assertNoPendingExcess(state) {
  if (state.excesses > state.acknowledged)
    throw falha(
      "excesso_pendente",
      `o custo real de ${state.excesses - state.acknowledged} chamada(s) passou da reserva estimada (a estimativa de tokens de entrada precisa de revisão); a avaliação por IA está parada até revisar e rodar "npm run orcamento -- --reconhecer-excesso"`,
    );
}

/** Throws BudgetExhaustedError when a request reserving `reserveMicro` would break a limit. */
function assertWithinLimits(state, cfg, nowMs, reserveMicro) {
  const t = totalsFor(state, nowMs);
  if (t.attempts + 1 > cfg.maxAttemptsPerDay)
    throw new BudgetExhaustedError(
      "avaliacoes_dia",
      `limite de ${cfg.maxAttemptsPerDay} avaliações por dia de orçamento atingido (${t.attempts} feitas)`,
    );
  if (t.dayMicro + reserveMicro > cfg.maxDayMicro)
    throw new BudgetExhaustedError(
      "usd_dia",
      `limite diário de gasto com IA atingido (usado ${money(t.dayMicro)} de ${money(cfg.maxDayMicro)}; esta chamada reservaria ${money(reserveMicro)})`,
    );
  if (t.monthMicro + reserveMicro > cfg.maxMonthMicro)
    throw new BudgetExhaustedError(
      "usd_mes",
      `limite mensal de gasto com IA atingido (usado ${money(t.monthMicro)} de ${money(cfg.maxMonthMicro)}; esta chamada reservaria ${money(reserveMicro)})`,
    );
}

function summarize(state, cfg, nowMs) {
  const t = totalsFor(state, nowMs);
  return {
    dia: t.dayKey,
    mes: t.monthKey,
    usadoDiaUsd: usd(t.dayMicro),
    limiteDiaUsd: usd(cfg.maxDayMicro),
    restanteDiaUsd: usd(Math.max(0, cfg.maxDayMicro - t.dayMicro)),
    usadoMesUsd: usd(t.monthMicro),
    limiteMesUsd: usd(cfg.maxMonthMicro),
    restanteMesUsd: usd(Math.max(0, cfg.maxMonthMicro - t.monthMicro)),
    avaliacoesDia: t.attempts,
    limiteAvaliacoesDia: cfg.maxAttemptsPerDay,
    reservasEmAberto: [...state.reservations.values()].filter((r) => r.state === "open").length,
    excessosPendentes: Math.max(0, state.excesses - state.acknowledged),
    fragmentos: state.fragments + (state.virtualFragment ? 1 : 0),
  };
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

/**
 * @param {object} [o]
 * @param {object} [o.env] environment for the configuration
 * @param {() => number} [o.now] clock (ms); injectable for tests
 * @param {number} [o.lockWaitMs] how long to wait for the ledger lock before failing closed
 */
export function createBudget({ env = process.env, now = Date.now, lockWaitMs = 10_000 } = {}) {
  const config = () => readBudgetConfig(env);
  const nowMs = () => {
    const n = now();
    if (!Number.isFinite(n)) throw falha("relogio", "relógio inválido");
    return n;
  };
  const guarded = async (fn) => {
    try {
      return await fn();
    } catch (e) {
      if (e instanceof BudgetError) throw e;
      throw falha("ledger_io", `erro no ledger: ${e?.code ?? e?.message ?? e}`);
    }
  };

  return {
    /** Read-only snapshot for operators and summaries. Throws BudgetFailureError when unusable. */
    status: () =>
      guarded(async () => {
        const cfg = config();
        const at = nowMs();
        return withLock(cfg.dir, lockWaitMs, () => summarize(readState(cfg, at), cfg, at));
      }),

    /**
     * Cheap pre-check before a candidate's database attempt is consumed: refuses
     * when even the smallest request could not be reserved.
     */
    gate: ({ minReserveMicro }) =>
      guarded(async () => {
        const cfg = config();
        const at = nowMs();
        await withLock(cfg.dir, lockWaitMs, () => {
          const state = readState(cfg, at);
          assertNoPendingExcess(state);
          assertWithinLimits(state, cfg, at, minReserveMicro);
        });
      }),

    /** Durably reserves the worst-case cost BEFORE the request is sent. */
    reserve: ({ model, textBytes, images, maxTokens, key = null }) =>
      guarded(async () => {
        const cfg = config();
        const at = nowMs();
        const r = reservationFor({ model, textBytes, images, maxTokens });
        return withLock(cfg.dir, lockWaitMs, () => {
          repairTail(cfg, at);
          const state = readState(cfg, at);
          assertNoPendingExcess(state);
          assertWithinLimits(state, cfg, at, r.micro);
          const reservation = {
            id: crypto.randomUUID(),
            micro: r.micro,
            day: budgetDayKey(at),
            month: budgetMonthKey(at),
            model,
          };
          appendDurably(
            files(cfg.dir).ledger,
            `${JSON.stringify({
              t: "reserve",
              id: reservation.id,
              ts: new Date(at).toISOString(),
              day: reservation.day,
              month: reservation.month,
              micro: r.micro,
              model,
              images: images.length,
              inputTokensMax: r.inputTokens,
              outputTokensMax: r.maxTokens,
              pid: process.pid,
              key,
            })}\n`,
          );
          return reservation;
        });
      }),

    /**
     * Reconciles a reservation with the actual usage (also for invalid or truncated
     * responses, which are billed). Unusable usage keeps the full reservation.
     * @returns {Promise<{costMicro: number, exceeded: boolean}>}
     */
    settle: (reservation, usage, stopReason = null) =>
      guarded(async () => {
        const cfg = config();
        const at = nowMs();
        const cost = costMicro(usage, priceOf(reservation.model));
        return withLock(cfg.dir, lockWaitMs, () => {
          repairTail(cfg, at);
          const file = files(cfg.dir).ledger;
          if (cost === null) {
            appendDurably(
              file,
              `${JSON.stringify({ t: "retain", id: reservation.id, ts: new Date(at).toISOString(), reason: "usage_unusable" })}\n`,
            );
            return { costMicro: reservation.micro, exceeded: false };
          }
          const exceeded = cost > reservation.micro;
          appendDurably(
            file,
            `${JSON.stringify({
              t: "settle",
              id: reservation.id,
              ts: new Date(at).toISOString(),
              micro: cost,
              exceeded,
              stop: stopReason,
              usage: {
                input_tokens: usage.input_tokens,
                output_tokens: usage.output_tokens,
                cache_creation_input_tokens: usage.cache_creation_input_tokens ?? 0,
                cache_read_input_tokens: usage.cache_read_input_tokens ?? 0,
              },
            })}\n`,
          );
          return { costMicro: cost, exceeded };
        });
      }),

    /**
     * Records a failed request. The money is released only when zero billing is
     * established (see zeroBillingEstablished); otherwise the reservation stays at its
     * full amount. The attempt counts either way. Never throws: the reservation
     * already holds the conservative charge if this write fails.
     * @returns {Promise<{released: boolean, error?: string}>}
     */
    fail: async (reservation, err) => {
      const release = zeroBillingEstablished(err);
      try {
        const cfg = config();
        const at = nowMs();
        await withLock(cfg.dir, lockWaitMs, () => {
          repairTail(cfg, at);
          appendDurably(
            files(cfg.dir).ledger,
            `${JSON.stringify({
              t: release ? "void" : "retain",
              id: reservation.id,
              ts: new Date(at).toISOString(),
              reason: release ? "rejected_before_generation" : "ambiguous_failure",
              status: Number.isInteger(err?.status) ? err.status : null,
              errorName: String(err?.name ?? "Error").slice(0, 60),
            })}\n`,
          );
        });
        return { released: release };
      } catch (e) {
        return { released: false, error: String(e?.message ?? e) };
      }
    },

    /** One-time opening balances for the CURRENT budget day and month. Never overwrites. */
    initialize: ({ dayUsd, monthUsd, dayAttempts }) =>
      guarded(async () => {
        const cfg = config();
        const at = nowMs();
        const okUsd = (v, max) => Number.isFinite(v) && v >= 0 && v <= max;
        if (
          !okUsd(dayUsd, LIMIT_CEILINGS.usdPerDay * 10) ||
          !okUsd(monthUsd, LIMIT_CEILINGS.usdPerMonth * 10) ||
          !isCount(dayAttempts)
        )
          throw falha(
            "configuracao",
            "saldos de abertura inválidos (gasto do dia e do mês em USD ≥ 0 e avaliações do dia inteiro ≥ 0)",
          );
        fs.mkdirSync(cfg.dir, { recursive: true });
        const f = files(cfg.dir);
        return withLock(cfg.dir, lockWaitMs, () => {
          if (fs.existsSync(f.marker) || fs.existsSync(f.ledger))
            throw falha(
              "ja_inicializado",
              `já existe um ledger em ${cfg.dir}; a abertura não pode ser refeita (para recomeçar, mova a pasta de propósito)`,
            );
          const ledgerId = crypto.randomUUID();
          const opening = {
            t: "opening",
            v: LEDGER_VERSION,
            ledgerId,
            ts: new Date(at).toISOString(),
            day: budgetDayKey(at),
            month: budgetMonthKey(at),
            dayMicro: Math.round(dayUsd * MICRO),
            monthMicro: Math.round(monthUsd * MICRO),
            dayAttempts,
          };
          appendDurably(f.ledger, `${JSON.stringify(opening)}\n`, "wx");
          appendDurably(
            f.marker,
            JSON.stringify({ v: LEDGER_VERSION, ledgerId, createdAt: opening.ts }),
            "wx",
          );
          return summarize(readState(cfg, at), cfg, at);
        });
      }),

    /** Operator acknowledgement after reviewing an estimate overrun. */
    acknowledgeExcess: () =>
      guarded(async () => {
        const cfg = config();
        const at = nowMs();
        return withLock(cfg.dir, lockWaitMs, () => {
          repairTail(cfg, at);
          const state = readState(cfg, at);
          const pending = state.excesses - state.acknowledged;
          if (pending > 0)
            appendDurably(
              files(cfg.dir).ledger,
              `${JSON.stringify({ t: "ack", ts: new Date(at).toISOString(), excesses: state.excesses })}\n`,
            );
          return { reconhecidos: Math.max(0, pending) };
        });
      }),
  };
}

// ---------------------------------------------------------------------------
// Helpers shared by the callers (score.mjs, lote.mjs, pipeline.mjs)
// ---------------------------------------------------------------------------

/** Smallest reservation a scoring request can have: one image, the smallest ceiling. */
export function minimumScoringReservationMicro(env = process.env) {
  return reservationFor({
    model: scoringModel(env),
    textBytes: STATIC_PROMPT_BYTES() + 400,
    images: [{ width: MAX_EDGE_PX, height: MAX_EDGE_PX }],
    maxTokens: maxOutputTokens(1),
  }).micro;
}

/**
 * Where the budget stands, as a value (never throws): used before acquiring
 * from Lacoste and for the pipeline summary.
 * @returns {Promise<{estado: "ok"|"esgotado"|"falha", causa?: string, motivo?: string, status?: object}>}
 */
export async function inspectScoringBudget(budget, env = process.env) {
  let status;
  try {
    status = await budget.status();
    await budget.gate({ minReserveMicro: minimumScoringReservationMicro(env) });
    return { estado: "ok", status };
  } catch (e) {
    if (e instanceof BudgetExhaustedError)
      return { estado: "esgotado", causa: e.causa, motivo: e.message, status };
    if (e instanceof BudgetError)
      return { estado: "falha", causa: e.causa, motivo: e.message, status };
    return { estado: "falha", causa: "erro", motivo: String(e?.message ?? e), status };
  }
}

/** Exit code a score run uses for a budget stop. */
export const exitCodeFor = (err) =>
  err instanceof BudgetExhaustedError ? EXIT_BUDGET_EXHAUSTED : EXIT_BUDGET_FAILURE;
