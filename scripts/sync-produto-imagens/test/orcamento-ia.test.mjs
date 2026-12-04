import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";

import {
  BudgetExhaustedError,
  BudgetFailureError,
  DEFAULT_LEDGER_DIR_WINDOWS,
  STATIC_PROMPT_BYTES,
  budgetDayKey,
  budgetMonthKey,
  costMicro,
  createBudget,
  estimateInputTokens,
  minimumScoringReservationMicro,
  PRICES,
  readBudgetConfig,
  replayLedger,
  reservationFor,
  zeroBillingEstablished,
} from "../src/orcamento-ia.mjs";
import { parseOrcamentoArgs } from "../src/orcamento.mjs";
import { NOON_BASE, initializedBudget, readEvents } from "./helpers/budget.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const CHILD = path.join(here, "helpers", "budget-child.mjs");
const MODEL = "claude-sonnet-5-5";
// One 768 px image, a typical prompt: reserves 50,174 micro-USD (about US$ 0.05).
const REQ = {
  model: MODEL,
  textBytes: 4500,
  images: [{ width: 768, height: 768 }],
  maxTokens: 4250,
};
const REQ_MICRO = reservationFor(REQ).micro;
const USAGE = { input_tokens: 3500, output_tokens: 1000 }; // 17,000 micro-USD

const expectFailure = (causa) => (e) => e instanceof BudgetFailureError && e.causa === causa;
const expectExhausted = (causa) => (e) => e instanceof BudgetExhaustedError && e.causa === causa;
const tmpDir = () => fs.mkdtempSync(path.join(os.tmpdir(), "orcamento-"));
const iso = (s) => Date.parse(s);

// ---------------------------------------------------------------------------
// Configuration
// ---------------------------------------------------------------------------

test("config: defaults are USD 1/day, USD 20/month, 20 attempts, ledger under C:\\PortalBenvisi\\state", () => {
  const c = readBudgetConfig({}, "win32");
  assert.equal(c.dir, DEFAULT_LEDGER_DIR_WINDOWS);
  assert.equal(c.dir, "C:\\PortalBenvisi\\state\\orcamento-ia");
  assert.equal(c.maxDayMicro, 1_000_000);
  assert.equal(c.maxMonthMicro, 20_000_000);
  assert.equal(c.maxAttemptsPerDay, 20);
});

test("config: explicit overrides, including the ledger path", () => {
  const dir = tmpDir();
  const c = readBudgetConfig(
    {
      AI_BUDGET_DIR: dir,
      AI_BUDGET_MAX_USD_PER_DAY: "2.5",
      AI_BUDGET_MAX_USD_PER_MONTH: "30",
      AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "7",
    },
    "linux",
  );
  assert.deepEqual(c, {
    dir,
    maxDayMicro: 2_500_000,
    maxMonthMicro: 30_000_000,
    maxAttemptsPerDay: 7,
  });
});

test("config: invalid values fail closed instead of falling back to a default", () => {
  const dir = tmpDir();
  const bad = [
    { AI_BUDGET_MAX_USD_PER_DAY: "abc" },
    { AI_BUDGET_MAX_USD_PER_DAY: "0" },
    { AI_BUDGET_MAX_USD_PER_DAY: "-1" },
    { AI_BUDGET_MAX_USD_PER_DAY: "1,5" },
    { AI_BUDGET_MAX_USD_PER_DAY: "1e3" },
    { AI_BUDGET_MAX_USD_PER_DAY: "100" }, // above the sanity ceiling
    { AI_BUDGET_MAX_USD_PER_MONTH: "NaN" },
    { AI_BUDGET_MAX_USD_PER_MONTH: "9999" },
    { AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "2.5" },
    { AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "0" },
    { AI_BUDGET_DIR: "relative/path" },
  ];
  for (const over of bad)
    assert.throws(
      () => readBudgetConfig({ AI_BUDGET_DIR: dir, ...over }, "win32"),
      expectFailure("configuracao"),
      JSON.stringify(over),
    );
  // Outside Windows there is no default location.
  assert.throws(() => readBudgetConfig({}, "linux"), expectFailure("configuracao"));
});

test("a configuration error stops reservation and gate with an operational failure", async () => {
  const { budget, env } = await initializedBudget();
  const broken = createBudget({
    env: { ...env, AI_BUDGET_MAX_USD_PER_DAY: "oops" },
    now: () => NOON_BASE,
  });
  await assert.rejects(broken.reserve(REQ), expectFailure("configuracao"));
  await assert.rejects(broken.gate({ minReserveMicro: 1 }), expectFailure("configuracao"));
  await assert.rejects(broken.status(), expectFailure("configuracao"));
  assert.equal((await budget.status()).reservasEmAberto, 0); // the good instance is untouched
});

test("an unpriced model fails closed", async () => {
  const { budget } = await initializedBudget();
  await assert.rejects(
    budget.reserve({ ...REQ, model: "claude-unpriced-9" }),
    expectFailure("modelo_sem_preco"),
  );
});

// ---------------------------------------------------------------------------
// Periods: noon-to-noon budget day and calendar month, America/Manaus (UTC-04:00)
// ---------------------------------------------------------------------------

test("budget day runs noon to noon in Manaus; month follows the local calendar", () => {
  // Local noon is 16:00Z.
  assert.equal(budgetDayKey(iso("2026-12-04T15:59:59Z")), "2026-12-03");
  assert.equal(budgetDayKey(iso("2026-12-04T16:00:00Z")), "2026-12-04");
  // Local midnight (04:00Z) does not change the budget day...
  assert.equal(budgetDayKey(iso("2026-12-04T03:59:59Z")), "2026-12-03");
  assert.equal(budgetDayKey(iso("2026-12-04T04:00:01Z")), "2026-12-03");
  // ...but it does change the month.
  assert.equal(budgetMonthKey(iso("2026-12-31T03:59:59Z")), "2026-12");
  assert.equal(budgetMonthKey(iso("2026-12-31T23:59:59Z")), "2026-12");
  assert.equal(budgetMonthKey(iso("2027-01-01T03:59:59Z")), "2026-12");
  assert.equal(budgetMonthKey(iso("2027-01-01T04:00:00Z")), "2027-01");
  // A night run across the year end stays in one budget day.
  assert.equal(budgetDayKey(iso("2027-01-01T08:00:00Z")), "2026-12-31");
});

// ---------------------------------------------------------------------------
// Cost model
// ---------------------------------------------------------------------------

test("actual cost: input + output (thinking is inside output_tokens, never added again)", () => {
  assert.equal(
    costMicro({ input_tokens: 3569, output_tokens: 1029 }, PRICES[MODEL]),
    3569 * 2 + 1029 * 10,
  );
  // output_tokens_details is an observability breakdown: ignored, no double count.
  assert.equal(
    costMicro(
      { input_tokens: 10, output_tokens: 100, output_tokens_details: { thinking_tokens: 80 } },
      PRICES[MODEL],
    ),
    10 * 2 + 100 * 10,
  );
  assert.equal(
    costMicro({ input_tokens: 1, output_tokens: 1, cache_creation_input_tokens: 5 }, PRICES[MODEL]),
    2 + 10 + 20,
  );
  for (const bad of [
    undefined,
    {},
    { input_tokens: 1 },
    { input_tokens: -1, output_tokens: 1 },
    { input_tokens: 1.5, output_tokens: 1 },
  ])
    assert.equal(costMicro(bad, PRICES[MODEL]), null);
});

// Billed input of the 34 scoring calls recorded in Production (images of 768 px): (images, input_tokens).
const PRODUCTION_INPUT = [
  [2, 3569],
  [2, 3572],
  [2, 3587],
  [2, 3581],
  [3, 4364],
  [3, 4372],
  [3, 4367],
  [6, 6733],
  [6, 6757],
  [6, 6734],
  [7, 7537],
  [8, 8347],
  [9, 9123],
  [9, 9135],
  [10, 9918],
  [10, 9922],
];

test("input estimate stays above every billed Production input, with a bounded excess", () => {
  const textBytes = STATIC_PROMPT_BYTES() + 154;
  for (const [n, billed] of PRODUCTION_INPUT) {
    const est = estimateInputTokens({
      textBytes,
      images: Array.from({ length: n }, () => ({ width: 768, height: 768 })),
    });
    assert.ok(est >= billed, `${n} images: estimate ${est} < billed ${billed}`);
    assert.ok(est <= billed * 1.6, `${n} images: estimate ${est} is wildly above ${billed}`);
  }
});

test("estimate follows the real image size and is dearest for an unknown size", () => {
  const small = estimateInputTokens({ textBytes: 0, images: [{ width: 56, height: 56 }] }); // 4 patches
  const big = estimateInputTokens({ textBytes: 0, images: [{ width: 768, height: 768 }] }); // 784 patches
  const unknown = estimateInputTokens({ textBytes: 0, images: [{}] });
  assert.ok(small < big && big < unknown);
  assert.throws(
    () => estimateInputTokens({ textBytes: -1, images: [] }),
    expectFailure("estimativa"),
  );
});

test("worst-case reservation is bounded: ten 768 px images with the largest ceiling stay under US$ 0.12", () => {
  const r = reservationFor({
    model: MODEL,
    textBytes: STATIC_PROMPT_BYTES() + 400,
    images: Array.from({ length: 10 }, () => ({ width: 768, height: 768 })),
    maxTokens: 6500,
  });
  assert.ok(r.micro < 120_000, String(r.micro));
  assert.ok(minimumScoringReservationMicro({}) < r.micro);
});

// ---------------------------------------------------------------------------
// Initialization and opening balances
// ---------------------------------------------------------------------------

test("an uninitialized ledger fails closed and is never created implicitly", async () => {
  const dir = tmpDir();
  const budget = createBudget({ env: { AI_BUDGET_DIR: dir }, now: () => NOON_BASE });
  for (const op of [
    () => budget.status(),
    () => budget.reserve(REQ),
    () => budget.gate({ minReserveMicro: 1 }),
  ])
    await assert.rejects(
      op(),
      (e) => expectFailure("nao_inicializado")(e) && /--inicializar/.test(e.message),
    );
  assert.deepEqual(fs.readdirSync(dir), []);
  const missingDir = createBudget({
    env: { AI_BUDGET_DIR: path.join(dir, "nope") },
    now: () => NOON_BASE,
  });
  await assert.rejects(missingDir.reserve(REQ), expectFailure("nao_inicializado"));
  assert.equal(fs.existsSync(path.join(dir, "nope")), false);
});

test("opening balances count toward the current budget day and month", async () => {
  const { budget } = await initializedBudget({
    opening: { dayUsd: 0.4, monthUsd: 7.5, dayAttempts: 6 },
  });
  const s = await budget.status();
  assert.equal(s.usadoDiaUsd, 0.4);
  assert.equal(s.usadoMesUsd, 7.5);
  assert.equal(s.avaliacoesDia, 6);
  assert.equal(s.restanteDiaUsd, 0.6);
  assert.equal(s.dia, "2026-12-04");
  assert.equal(s.mes, "2026-12");
});

test("opening balances can already exhaust a limit", async () => {
  const day = await initializedBudget({ opening: { dayUsd: 0.99, monthUsd: 1, dayAttempts: 0 } });
  await assert.rejects(day.budget.reserve(REQ), expectExhausted("usd_dia"));
  const attempts = await initializedBudget({
    opening: { dayUsd: 0, monthUsd: 0, dayAttempts: 20 },
  });
  await assert.rejects(attempts.budget.reserve(REQ), expectExhausted("avaliacoes_dia"));
  const month = await initializedBudget({
    opening: { dayUsd: 0, monthUsd: 19.99, dayAttempts: 0 },
  });
  await assert.rejects(month.budget.reserve(REQ), expectExhausted("usd_mes"));
});

test("opening balances of a past day or month do not count today", async () => {
  const { budget, dir } = await initializedBudget({
    opening: { dayUsd: 0.9, monthUsd: 19.9, dayAttempts: 20 },
  });
  const next = createBudget({
    env: { AI_BUDGET_DIR: dir },
    now: () => iso("2026-12-05T16:00:01Z"), // next budget day (the opening ran at 20:00Z of the 4th)
  });
  const s = await next.status();
  assert.equal(s.usadoDiaUsd, 0);
  assert.equal(s.avaliacoesDia, 0);
  assert.equal(s.usadoMesUsd, 19.9); // same month
  const nextMonth = createBudget({
    env: { AI_BUDGET_DIR: dir },
    now: () => iso("2027-01-01T20:00:00Z"),
  });
  assert.equal((await nextMonth.status()).usadoMesUsd, 0);
  assert.equal((await budget.status()).usadoDiaUsd, 0.9);
});

test("initialization cannot be repeated or overwrite an existing ledger", async () => {
  const { budget, ledgerFile, dir } = await initializedBudget({
    opening: { dayUsd: 0.1, monthUsd: 1, dayAttempts: 1 },
  });
  const before = fs.readFileSync(ledgerFile, "utf8");
  const marker = fs.readFileSync(path.join(dir, "ledger.json"), "utf8");
  await assert.rejects(
    budget.initialize({ dayUsd: 0, monthUsd: 0, dayAttempts: 0 }),
    expectFailure("ja_inicializado"),
  );
  assert.equal(fs.readFileSync(ledgerFile, "utf8"), before);
  assert.equal(fs.readFileSync(path.join(dir, "ledger.json"), "utf8"), marker);
});

test("initialization rejects invalid opening balances", async () => {
  const dir = tmpDir();
  const budget = createBudget({ env: { AI_BUDGET_DIR: dir }, now: () => NOON_BASE });
  for (const bad of [
    { dayUsd: -1, monthUsd: 0, dayAttempts: 0 },
    { dayUsd: 0, monthUsd: Number.NaN, dayAttempts: 0 },
    { dayUsd: 0, monthUsd: 0, dayAttempts: 1.5 },
    { dayUsd: 0, monthUsd: 0, dayAttempts: -1 },
    { dayUsd: 9999, monthUsd: 0, dayAttempts: 0 },
  ])
    await assert.rejects(
      budget.initialize(bad),
      expectFailure("configuracao"),
      JSON.stringify(bad),
    );
  assert.deepEqual(fs.readdirSync(dir), []);
});

test("a missing ledger of an initialized directory is never silently recreated", async () => {
  const { budget, ledgerFile, dir } = await initializedBudget();
  await budget.reserve(REQ);
  fs.rmSync(ledgerFile);
  await assert.rejects(budget.status(), expectFailure("ledger_ausente"));
  await assert.rejects(budget.reserve(REQ), expectFailure("ledger_ausente"));
  await assert.rejects(budget.gate({ minReserveMicro: 1 }), expectFailure("ledger_ausente"));
  await assert.rejects(
    budget.initialize({ dayUsd: 0, monthUsd: 0, dayAttempts: 0 }),
    expectFailure("ja_inicializado"),
  );
  assert.equal(fs.existsSync(ledgerFile), false);
  assert.ok(fs.existsSync(path.join(dir, "ledger.json")));
});

test("a ledger without its marker, or with a foreign marker, is refused", async () => {
  const a = await initializedBudget();
  fs.rmSync(path.join(a.dir, "ledger.json"));
  await assert.rejects(a.budget.reserve(REQ), expectFailure("inicializacao_incompleta"));
  const b = await initializedBudget();
  fs.writeFileSync(
    path.join(b.dir, "ledger.json"),
    JSON.stringify({ v: 1, ledgerId: "another-ledger" }),
  );
  await assert.rejects(b.budget.reserve(REQ), expectFailure("ledger_corrompido"));
  const c = await initializedBudget();
  fs.writeFileSync(path.join(c.dir, "ledger.json"), "{not json");
  await assert.rejects(c.budget.status(), expectFailure("ledger_corrompido"));
});

test("operator CLI arguments: initialization needs every opening balance, explicitly", () => {
  assert.deepEqual(parseOrcamentoArgs([]), { acao: "status" });
  assert.deepEqual(parseOrcamentoArgs(["--reconhecer-excesso"]), { acao: "reconhecer" });
  assert.deepEqual(
    parseOrcamentoArgs([
      "--inicializar",
      "--gasto-dia=0.35",
      "--gasto-mes=4.2",
      "--avaliacoes-dia=9",
    ]),
    { acao: "inicializar", dayUsd: 0.35, monthUsd: 4.2, dayAttempts: 9 },
  );
  for (const bad of [
    ["--inicializar"],
    ["--inicializar", "--gasto-dia=0", "--gasto-mes=0"],
    ["--inicializar", "--gasto-dia=1,5", "--gasto-mes=0", "--avaliacoes-dia=0"],
    ["--inicializar", "--gasto-dia=0", "--gasto-mes=0", "--avaliacoes-dia=1.5"],
    ["--gasto-dia=1"],
    ["--inicializar", "--reconhecer-excesso"],
    ["--forcar"],
    ["status"],
  ])
    assert.throws(() => parseOrcamentoArgs(bad), undefined, bad.join(" "));
});

// ---------------------------------------------------------------------------
// Reservation, reconciliation and limits
// ---------------------------------------------------------------------------

test("the reservation is durable BEFORE dispatch and replaced by the actual usage afterwards", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  const r = await budget.reserve({ ...REQ, key: "P:C" });
  // What a crash right now would leave behind: a full-price reservation on disk.
  const events = readEvents(ledgerFile);
  assert.equal(events.at(-1).t, "reserve");
  assert.equal(events.at(-1).micro, REQ_MICRO);
  assert.equal(events.at(-1).key, "P:C");
  let s = await budget.status();
  assert.equal(s.reservasEmAberto, 1);
  assert.equal(s.usadoDiaUsd, REQ_MICRO / 1e6);
  const settled = await budget.settle(r, USAGE, "tool_use");
  assert.deepEqual(settled, { costMicro: 17_000, exceeded: false });
  s = await budget.status();
  assert.equal(s.reservasEmAberto, 0);
  assert.equal(s.usadoDiaUsd, 0.017);
  assert.equal(s.usadoMesUsd, 0.017);
  assert.equal(s.avaliacoesDia, 1);
  assert.equal(readEvents(ledgerFile).at(-1).stop, "tool_use");
});

test("the daily attempt cap counts every reserved request, successful or not", async () => {
  const { budget } = await initializedBudget({ env: { AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "3" } });
  const a = await budget.reserve(REQ);
  await budget.settle(a, USAGE);
  const b = await budget.reserve(REQ);
  await budget.fail(b, { status: 429 }); // money released, attempt still counted
  const c = await budget.reserve(REQ);
  await budget.fail(c, new Error("socket hang up"));
  await assert.rejects(budget.reserve(REQ), expectExhausted("avaliacoes_dia"));
  assert.equal((await budget.status()).avaliacoesDia, 3);
});

test("daily and monthly USD caps are enforced against reservations", async () => {
  const day = await initializedBudget({ env: { AI_BUDGET_MAX_USD_PER_DAY: "0.1" } });
  await day.budget.reserve(REQ); // 0.050174
  await assert.rejects(day.budget.reserve(REQ), expectExhausted("usd_dia")); // 0.100348 > 0.1
  const month = await initializedBudget({ env: { AI_BUDGET_MAX_USD_PER_MONTH: "0.1" } });
  await month.budget.reserve(REQ);
  await assert.rejects(month.budget.reserve(REQ), expectExhausted("usd_mes"));
});

test("an open reservation holds its full amount until reconciled (concurrent requests cannot overspend)", async () => {
  const { budget } = await initializedBudget({ env: { AI_BUDGET_MAX_USD_PER_DAY: "0.1" } });
  const first = await budget.reserve(REQ);
  await assert.rejects(budget.reserve(REQ), expectExhausted("usd_dia"));
  await budget.settle(first, USAGE); // actual 0.017 frees the rest
  await budget.reserve(REQ);
});

test("gate refuses before any database attempt would be consumed and writes nothing", async () => {
  const { budget, ledgerFile } = await initializedBudget({
    opening: { dayUsd: 0.99, monthUsd: 0.99, dayAttempts: 0 },
  });
  const before = fs.readFileSync(ledgerFile, "utf8");
  await assert.rejects(
    budget.gate({ minReserveMicro: minimumScoringReservationMicro({}) }),
    expectExhausted("usd_dia"),
  );
  await budget.gate({ minReserveMicro: 1 });
  assert.equal(fs.readFileSync(ledgerFile, "utf8"), before);
});

// ---------------------------------------------------------------------------
// Boundaries: a request reserved in one period and reconciled in another
// ---------------------------------------------------------------------------

test("noon boundary: the attempt cap resets at 12:00 Manaus", async () => {
  let t = iso("2026-12-04T15:59:58Z");
  const { budget } = await initializedBudget({
    now: () => t,
    env: { AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "1" },
  });
  await budget.reserve(REQ);
  t = iso("2026-12-04T15:59:59Z");
  await assert.rejects(budget.reserve(REQ), expectExhausted("avaliacoes_dia"));
  t = iso("2026-12-04T16:00:00Z"); // new budget day
  await budget.reserve(REQ);
  t = iso("2026-12-04T16:00:01Z");
  await assert.rejects(budget.reserve(REQ), expectExhausted("avaliacoes_dia"));
});

test("a request reserved before noon and settled after it is charged to the day it was reserved", async () => {
  let t = iso("2026-12-04T15:59:00Z");
  const { budget, dir, env } = await initializedBudget({ now: () => t });
  const r = await budget.reserve(REQ); // budget day 2026-12-03
  t = iso("2026-12-04T16:01:00Z"); // budget day 2026-12-04
  await budget.settle(r, USAGE);
  const after = await budget.status();
  assert.equal(after.dia, "2026-12-04");
  assert.equal(after.usadoDiaUsd, 0); // the new day starts clean
  assert.equal(after.avaliacoesDia, 0);
  assert.equal(after.usadoMesUsd, 0.017); // same calendar month: actual cost, not the reservation
  const before = await createBudget({ env, now: () => iso("2026-12-04T15:59:30Z") }).status();
  assert.equal(before.dia, "2026-12-03");
  assert.equal(before.usadoDiaUsd, 0.017);
  assert.equal(before.avaliacoesDia, 1);
  assert.equal(before.reservasEmAberto, 0);
  assert.ok(dir);
});

test("month boundary: spend stays in the month of the reservation, the budget day crosses midnight", async () => {
  let t = iso("2026-12-31T22:00:00Z"); // 18:00 local, Dec 31
  const { budget, env } = await initializedBudget({ now: () => t });
  const r = await budget.reserve(REQ);
  t = iso("2027-01-01T05:00:00Z"); // 01:00 local, Jan 1: still budget day 2026-12-31
  await budget.settle(r, USAGE);
  const jan = await budget.status();
  assert.equal(jan.mes, "2027-01");
  assert.equal(jan.usadoMesUsd, 0); // January starts clean
  assert.equal(jan.dia, "2026-12-31");
  assert.equal(jan.usadoDiaUsd, 0.017); // one budget day spans the two months
  const dec = await createBudget({ env, now: () => iso("2026-12-31T23:00:00Z") }).status();
  assert.equal(dec.usadoMesUsd, 0.017);
});

test("an abandoned reservation from yesterday keeps counting against its own day and month", async () => {
  let t = iso("2026-12-04T20:00:00Z");
  const { budget, env } = await initializedBudget({ now: () => t });
  await budget.reserve(REQ); // never settled: the process died
  t = iso("2026-12-06T20:00:00Z");
  const today = await budget.status();
  assert.equal(today.usadoDiaUsd, 0);
  assert.equal(today.usadoMesUsd, REQ_MICRO / 1e6); // still this month
  assert.equal(today.reservasEmAberto, 1);
  assert.equal(
    (await createBudget({ env, now: () => iso("2026-12-04T21:00:00Z") }).status()).usadoDiaUsd,
    REQ_MICRO / 1e6,
  );
});

// ---------------------------------------------------------------------------
// Failures: release money only when zero billing is established
// ---------------------------------------------------------------------------

test("zero billing is established only for client-error responses that the API produced", () => {
  for (const status of [400, 401, 403, 404, 413, 429])
    assert.equal(zeroBillingEstablished({ status }), true, String(status));
  for (const err of [
    { status: 408 },
    { status: 409 },
    { status: 500 },
    { status: 502 },
    { status: 503 },
    { status: 504 },
    { status: 529 },
    { status: undefined, name: "APIConnectionTimeoutError" },
    new Error("socket hang up"),
    { name: "AbortError" },
    undefined,
    null,
    { status: "429" },
  ])
    assert.equal(zeroBillingEstablished(err), false, JSON.stringify(err));
});

test("a rejected request releases the money but still counts as an attempt", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  const r = await budget.reserve(REQ);
  assert.deepEqual(await budget.fail(r, { status: 429 }), { released: true });
  const s = await budget.status();
  assert.equal(s.usadoDiaUsd, 0);
  assert.equal(s.usadoMesUsd, 0);
  assert.equal(s.avaliacoesDia, 1);
  assert.equal(readEvents(ledgerFile).at(-1).t, "void");
});

test("an ambiguous failure keeps the full reservation and counts as an attempt", async () => {
  for (const err of [
    { status: 500 },
    { status: 529 },
    Object.assign(new Error("Request timed out."), { name: "APIConnectionTimeoutError" }),
    new Error("read ECONNRESET"),
    Object.assign(new Error("aborted"), { name: "AbortError" }),
  ]) {
    const { budget, ledgerFile } = await initializedBudget();
    const r = await budget.reserve(REQ);
    assert.deepEqual(await budget.fail(r, err), { released: false });
    const s = await budget.status();
    assert.equal(s.usadoDiaUsd, REQ_MICRO / 1e6, String(err.status ?? err.name));
    assert.equal(s.avaliacoesDia, 1);
    assert.equal(readEvents(ledgerFile).at(-1).t, "retain");
  }
});

test("unusable usage keeps the full reservation instead of guessing", async () => {
  for (const usage of [
    undefined,
    {},
    { input_tokens: 10 },
    { input_tokens: "10", output_tokens: 5 },
  ]) {
    const { budget } = await initializedBudget();
    const r = await budget.reserve(REQ);
    assert.deepEqual(await budget.settle(r, usage), { costMicro: REQ_MICRO, exceeded: false });
    assert.equal((await budget.status()).usadoDiaUsd, REQ_MICRO / 1e6);
  }
});

test("failing to record a failure never throws and keeps the conservative charge", async () => {
  const { budget, dir } = await initializedBudget();
  const r = await budget.reserve(REQ);
  fs.rmSync(dir, { recursive: true, force: true });
  const out = await budget.fail(r, { status: 429 });
  assert.equal(out.released, false);
  assert.ok(out.error);
});

// ---------------------------------------------------------------------------
// Actual usage above the reservation
// ---------------------------------------------------------------------------

test("actual cost above the reservation is recorded in full and stops paid scoring until acknowledged", async () => {
  const { budget } = await initializedBudget();
  const r = await budget.reserve(REQ);
  const settled = await budget.settle(r, { input_tokens: 60_000, output_tokens: 100 });
  assert.deepEqual(settled, { costMicro: 60_000 * 2 + 1000, exceeded: true });
  const s = await budget.status();
  assert.equal(s.usadoDiaUsd, 0.121); // the real cost, not the lower reservation
  assert.equal(s.excessosPendentes, 1);
  await assert.rejects(budget.reserve(REQ), expectFailure("excesso_pendente"));
  await assert.rejects(budget.gate({ minReserveMicro: 1 }), expectFailure("excesso_pendente"));
  assert.deepEqual(await budget.acknowledgeExcess(), { reconhecidos: 1 });
  assert.deepEqual(await budget.acknowledgeExcess(), { reconhecidos: 0 });
  assert.equal((await budget.status()).excessosPendentes, 0);
  await budget.reserve(REQ); // allowed again (usage so far: 0.121, cap 1)
});

// ---------------------------------------------------------------------------
// Crash safety: incomplete writes
// ---------------------------------------------------------------------------

const lastLineOf = (file) => fs.readFileSync(file, "utf8").trimEnd().split("\n").at(-1);

test("a complete final event that lost only its newline is still counted, then terminated", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  const r = await budget.reserve(REQ);
  const text = fs.readFileSync(ledgerFile, "utf8");
  fs.writeFileSync(ledgerFile, text.slice(0, -1)); // drop the final newline
  assert.equal((await budget.status()).usadoDiaUsd, REQ_MICRO / 1e6);
  await budget.settle(r, USAGE);
  const events = readEvents(ledgerFile); // every line parses: nothing was lost or invented
  assert.deepEqual(
    events.map((e) => e.t),
    ["opening", "reserve", "settle"],
  );
  assert.equal(
    events.some((e) => e.t === "fragment"),
    false,
  );
});

test("an incomplete final line is charged as a potentially billable request, read-only first", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  const text = fs.readFileSync(ledgerFile, "utf8");
  const torn = '{"t":"reserve","id":"x","ts":"2026-12-04T20:00:00.000Z","day":"2026-12-0';
  fs.writeFileSync(ledgerFile, text + torn);
  const s = await budget.status(); // reading never rewrites the file
  assert.equal(fs.readFileSync(ledgerFile, "utf8"), text + torn);
  assert.equal(s.avaliacoesDia, 1);
  assert.ok(s.usadoDiaUsd > REQ_MICRO / 1e6, "charged at least a worst-case request");
  assert.equal(s.fragmentos, 1);
  // The next writer persists that decision, so it survives and is counted exactly once.
  const r = await budget.reserve(REQ);
  const lines = fs.readFileSync(ledgerFile, "utf8").split(String.fromCharCode(10));
  const at = lines.indexOf(torn);
  assert.ok(at > 0, "the fragment text is kept in the file");
  const fragment = JSON.parse(lines[at + 1]);
  assert.equal(fragment.t, "fragment");
  assert.equal(fragment.bytes, Buffer.byteLength(torn));
  assert.equal(JSON.parse(lines[at + 2]).t, "reserve");
  const after = await createBudget({
    env: { AI_BUDGET_DIR: path.dirname(ledgerFile) },
    now: () => NOON_BASE,
  }).status();
  assert.equal(after.avaliacoesDia, 2); // the fragment + the new reservation
  assert.equal(after.fragmentos, 1);
  assert.equal(after.usadoDiaUsd, Number((s.usadoDiaUsd + r.micro / 1e6).toFixed(6)));
});

test("an unparseable line in the middle of the ledger is corruption, not something to skip", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  await budget.reserve(REQ);
  const lines = fs.readFileSync(ledgerFile, "utf8").split("\n");
  lines.splice(1, 0, "{garbage");
  fs.writeFileSync(ledgerFile, lines.join("\n"));
  const before = fs.readFileSync(ledgerFile, "utf8");
  await assert.rejects(budget.status(), expectFailure("ledger_corrompido"));
  await assert.rejects(budget.reserve(REQ), expectFailure("ledger_corrompido"));
  assert.equal(fs.readFileSync(ledgerFile, "utf8"), before);
});

test("structurally invalid ledgers fail closed", () => {
  const opening = (extra = {}) =>
    JSON.stringify({
      t: "opening",
      ledgerId: "L",
      day: "d",
      month: "m",
      dayMicro: 0,
      monthMicro: 0,
      dayAttempts: 0,
      ...extra,
    });
  const replay = (...lines) =>
    replayLedger(`${lines.join("\n")}\n`, { markerLedgerId: "L", nowMs: NOON_BASE });
  assert.doesNotThrow(() => replay(opening()));
  assert.throws(
    () => replayLedger("", { markerLedgerId: "L", nowMs: NOON_BASE }),
    expectFailure("ledger_corrompido"),
  );
  assert.throws(
    () => replay(JSON.stringify({ t: "reserve", id: "a", micro: 1, day: "d", month: "m" })),
    expectFailure("ledger_corrompido"),
  );
  assert.throws(() => replay(opening(), opening()), expectFailure("ledger_corrompido"));
  assert.throws(() => replay(opening({ ledgerId: "other" })), expectFailure("ledger_corrompido"));
  assert.throws(() => replay(opening({ dayMicro: -1 })), expectFailure("ledger_corrompido"));
  assert.throws(
    () => replay(opening(), JSON.stringify({ t: "settle", id: "ghost", micro: 1 })),
    expectFailure("ledger_corrompido"),
  );
  assert.throws(
    () => replay(opening(), JSON.stringify({ t: "mystery" })),
    expectFailure("ledger_corrompido"),
  );
  const reserve = JSON.stringify({ t: "reserve", id: "a", micro: 5, day: "d", month: "m" });
  assert.throws(() => replay(opening(), reserve, reserve), expectFailure("ledger_corrompido"));
  const settle = JSON.stringify({ t: "settle", id: "a", micro: 3 });
  assert.throws(
    () => replay(opening(), reserve, settle, settle),
    expectFailure("ledger_corrompido"),
  );
});

// ---------------------------------------------------------------------------
// Locking and separate processes
// ---------------------------------------------------------------------------

test("a ledger held by a live process fails closed after the wait; a dead holder is taken over", async () => {
  const { budget, dir, env } = await initializedBudget();
  const lock = path.join(dir, "ledger.lock");
  fs.writeFileSync(lock, JSON.stringify({ pid: process.pid, startedAt: Date.now() }));
  const impatient = createBudget({ env, now: () => NOON_BASE, lockWaitMs: 150 });
  await assert.rejects(impatient.status(), expectFailure("ledger_bloqueado"));
  await assert.rejects(impatient.reserve(REQ), expectFailure("ledger_bloqueado"));
  fs.writeFileSync(lock, JSON.stringify({ pid: 2 ** 22 + 12345, startedAt: Date.now() - 1000 }));
  assert.equal((await budget.status()).reservasEmAberto, 0);
});

function runChild(env) {
  return new Promise((resolve, reject) => {
    const child = spawn(process.execPath, [CHILD], {
      env: { PATH: process.env.PATH, SystemRoot: process.env.SystemRoot, ...env },
      stdio: ["ignore", "pipe", "pipe"],
      windowsHide: true,
    });
    let out = "";
    let err = "";
    child.stdout.on("data", (d) => (out += d));
    child.stderr.on("data", (d) => (err += d));
    child.on("error", reject);
    child.on("exit", (code) => {
      if (code !== 0) return reject(new Error(`child exit ${code}: ${err}`));
      resolve(out.trim() ? JSON.parse(out.trim().split("\n").at(-1)) : {});
    });
  });
}

const childEnv = (dir, extra = {}) => ({
  AI_BUDGET_DIR: dir,
  TEST_NOW: String(NOON_BASE),
  AI_BUDGET_MAX_USD_PER_DAY: "50",
  AI_BUDGET_MAX_USD_PER_MONTH: "500",
  ...extra,
});

test("separate processes cannot exceed the daily attempt cap", async () => {
  const { dir, budget } = await initializedBudget();
  const results = await Promise.all(
    Array.from({ length: 6 }, () =>
      runChild(
        childEnv(dir, {
          TEST_COUNT: "10",
          TEST_MODE: "reserve",
          AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "20",
        }),
      ),
    ),
  );
  assert.equal(
    results.reduce((n, r) => n + r.ok, 0),
    20,
  );
  assert.equal(
    results.reduce((n, r) => n + (r.refused.avaliacoes_dia ?? 0), 0),
    40,
  );
  const s = await createBudget({
    env: { AI_BUDGET_DIR: dir, AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "20" },
    now: () => NOON_BASE,
  }).status();
  assert.equal(s.avaliacoesDia, 20);
  assert.equal(s.reservasEmAberto, 20);
  assert.ok(budget);
});

test("separate processes cannot exceed the daily USD cap", async () => {
  const { dir } = await initializedBudget();
  const cap = "0.3"; // floor(0.3 / 0.050174) = 5 reservations
  const results = await Promise.all(
    Array.from({ length: 6 }, () =>
      runChild(
        childEnv(dir, {
          TEST_COUNT: "6",
          TEST_MODE: "reserve",
          AI_BUDGET_MAX_USD_PER_DAY: cap,
          AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "500",
        }),
      ),
    ),
  );
  assert.equal(
    results.reduce((n, r) => n + r.ok, 0),
    5,
  );
  const s = await createBudget({
    env: { AI_BUDGET_DIR: dir, AI_BUDGET_MAX_USD_PER_DAY: cap },
    now: () => NOON_BASE,
  }).status();
  assert.ok(s.usadoDiaUsd <= 0.3);
});

test("separate processes that reserve and settle keep the ledger consistent", async () => {
  const { dir } = await initializedBudget();
  const results = await Promise.all(
    Array.from({ length: 4 }, () =>
      runChild(
        childEnv(dir, {
          TEST_COUNT: "5",
          TEST_MODE: "settle",
          AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "500",
        }),
      ),
    ),
  );
  assert.equal(
    results.reduce((n, r) => n + r.ok, 0),
    20,
  );
  const s = await createBudget({ env: { AI_BUDGET_DIR: dir }, now: () => NOON_BASE }).status();
  assert.equal(s.avaliacoesDia, 20);
  assert.equal(s.reservasEmAberto, 0);
  assert.equal(s.usadoDiaUsd, 20 * 0.017);
});

test("a process that dies between the reservation and the response leaves a full-price reservation behind", async () => {
  const { dir, budget } = await initializedBudget();
  const out = await runChild(
    childEnv(dir, { TEST_COUNT: "1", TEST_MODE: "die", AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "500" }),
  );
  assert.deepEqual(out, {}); // exited before printing: it never saw a response
  const s = await budget.status();
  assert.equal(s.reservasEmAberto, 1);
  assert.equal(s.usadoDiaUsd, REQ_MICRO / 1e6);
  assert.equal(s.avaliacoesDia, 1);
  // The next run keeps honouring it, including after a restart (a fresh instance).
  const restarted = createBudget({ env: { AI_BUDGET_DIR: dir }, now: () => NOON_BASE });
  assert.equal((await restarted.status()).usadoDiaUsd, REQ_MICRO / 1e6);
});

// ---------------------------------------------------------------------------
// Operator CLI as a real process
// ---------------------------------------------------------------------------

function runCli(dir, args) {
  return new Promise((resolve, reject) => {
    const cwd = fs.mkdtempSync(path.join(os.tmpdir(), "cli-cwd-")); // no .env here
    const child = spawn(
      process.execPath,
      [path.join(here, "..", "src", "orcamento.mjs"), ...args],
      {
        cwd,
        env: { PATH: process.env.PATH, SystemRoot: process.env.SystemRoot, AI_BUDGET_DIR: dir },
        stdio: ["ignore", "pipe", "pipe"],
        windowsHide: true,
      },
    );
    let out = "";
    let err = "";
    child.stdout.on("data", (d) => (out += d));
    child.stderr.on("data", (d) => (err += d));
    child.on("error", reject);
    child.on("exit", (code) => resolve({ code, out, err }));
  });
}

test("CLI: status fails before initialization, initializes once, then reports and refuses a second opening", async () => {
  const dir = path.join(tmpDir(), "state");
  const before = await runCli(dir, []);
  assert.equal(before.code, 1);
  assert.match(before.err, /nao_inicializado/);
  assert.equal(fs.existsSync(dir), false, "status must not create the folder");

  const init = await runCli(dir, [
    "--inicializar",
    "--gasto-dia=0.18",
    "--gasto-mes=0.43",
    "--avaliacoes-dia=9",
  ]);
  assert.equal(init.code, 0, init.err);
  const opened = JSON.parse(init.out).inicializado;
  assert.equal(opened.usadoDiaUsd, 0.18);
  assert.equal(opened.usadoMesUsd, 0.43);
  assert.equal(opened.avaliacoesDia, 9);

  const status = await runCli(dir, []);
  assert.equal(status.code, 0, status.err);
  assert.equal(JSON.parse(status.out).limiteDiaUsd, 1);

  const again = await runCli(dir, [
    "--inicializar",
    "--gasto-dia=0",
    "--gasto-mes=0",
    "--avaliacoes-dia=0",
  ]);
  assert.equal(again.code, 1);
  assert.match(again.err, /ja_inicializado/);
  assert.equal(JSON.parse((await runCli(dir, [])).out).usadoDiaUsd, 0.18);

  assert.equal((await runCli(dir, ["--inicializar"])).code, 1); // every balance is required
});
