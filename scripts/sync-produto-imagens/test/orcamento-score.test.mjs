// AI budget wiring of the paid scoring entrypoints: every request is reserved before it is sent,
// reconciled after, and refused (nothing sent, no database attempt) when a limit would break.
// Mocked API responses and temporary ledgers only.
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { spawn } from "node:child_process";
import { fileURLToPath } from "node:url";
import sharp from "sharp";

import { resultadoDaFalha, scoreCandidate } from "../src/score.mjs";
import {
  SYSTEM_PROMPT,
  ScoringResponseError,
  buildPromptText,
  buildScoreTool,
  maxOutputTokens,
} from "../src/scoring.mjs";
import {
  BudgetExhaustedError,
  BudgetFailureError,
  EXIT_BUDGET_EXHAUSTED,
  EXIT_BUDGET_FAILURE,
  estimateInputTokens,
} from "../src/orcamento-ia.mjs";
import { initializedBudget, readEvents } from "./helpers/budget.mjs";

const here = path.dirname(fileURLToPath(import.meta.url));
const SRC = path.join(here, "..", "src");
const read = (f) => fs.readFileSync(path.join(SRC, f), "utf8");

const ev = (index) => ({
  index,
  has_person: false,
  shows_full_product: true,
  is_crop_or_detail: false,
  angle: "front",
  product_only_still: true,
  informative_detail: false,
  notes: "",
});
const valid = () => ({
  images: [ev(0), ev(1)],
  primary: { index: 0, reason: "x" },
  secondary: { index: null, reason: "y", rule: "none" },
  features: {
    back_print: false,
    back_neck_crocodile: false,
    distinctive_fabric: false,
    rear_crocodile: false,
  },
  confidence: "high",
  limitations: [],
});
const candidate = {
  lacoste_product_name: "X",
  produto: "P",
  lacoste_color_label: "Black",
  cor_codigo: "C",
  gallery_json: [0, 1].map((i) => ({
    desktopUrl: `//imagesa1.lacoste.com/${i}.jpg`,
    type: "image",
    alt: "",
  })),
};
const png = await sharp({ create: { width: 10, height: 10, channels: 3, background: "#fff" } })
  .png()
  .toBuffer();
const session = {
  page: {
    context: () => ({
      newPage: async () => ({
        goto: async () => ({ ok: () => true, status: () => 200, body: async () => png }),
        close: async () => {},
      }),
    }),
  },
};
const okResponse = (over = {}) => ({
  content: [{ type: "tool_use", input: valid() }],
  usage: { input_tokens: 2800, output_tokens: 1100 },
  stop_reason: "tool_use",
  ...over,
});
/** Mock client; `onCall` runs when the request is "sent" (to inspect the ledger at that moment). */
const client = (behaviour, onCall = () => {}) => {
  const calls = [];
  return {
    calls,
    messages: {
      create: async (req) => {
        calls.push(req);
        onCall(req);
        return typeof behaviour === "function" ? behaviour(req) : behaviour;
      },
    },
  };
};
const failingClient = (err, onCall) =>
  client(() => {
    throw err;
  }, onCall);

test("scoreCandidate refuses to run without a budget: no paid request can be unmetered", async () => {
  const a = client(okResponse());
  await assert.rejects(scoreCandidate(a, session, candidate), TypeError);
  await assert.rejects(scoreCandidate(a, session, candidate, undefined), TypeError);
  await assert.rejects(scoreCandidate(a, session, candidate, {}), TypeError);
  assert.equal(a.calls.length, 0);
});

test("the reservation is on disk when the request is sent, and sized from the real images", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  let seen;
  const a = client(okResponse(), () => (seen = readEvents(ledgerFile).at(-1)));
  const out = await scoreCandidate(a, session, candidate, budget);
  assert.equal(a.calls.length, 1);
  assert.equal(seen.t, "reserve"); // durable BEFORE dispatch
  assert.equal(seen.key, "P:C");
  assert.equal(seen.images, 2);
  assert.equal(seen.outputTokensMax, maxOutputTokens(2));
  assert.equal(a.calls[0].max_tokens, maxOutputTokens(2));
  const tool = buildScoreTool({ strict: false });
  const textBytes =
    Buffer.byteLength(SYSTEM_PROMPT) +
    Buffer.byteLength(JSON.stringify(tool)) +
    Buffer.byteLength(buildPromptText(candidate));
  assert.equal(
    seen.inputTokensMax,
    estimateInputTokens({
      textBytes,
      images: [
        { width: 10, height: 10 },
        { width: 10, height: 10 },
      ], // the resized images actually sent (no enlargement)
    }),
  );
  // Reconciled with the actual usage afterwards.
  const settle = readEvents(ledgerFile).at(-1);
  assert.equal(settle.t, "settle");
  assert.equal(settle.micro, 2800 * 2 + 1100 * 10);
  assert.deepEqual(out.spend, { costMicro: 16_600, exceeded: false, ledgerError: null });
});

test("an invalid or truncated response is billed: its usage is reconciled before the error", async () => {
  for (const [resp, causa] of [
    [
      okResponse({
        content: [{ type: "tool_use", input: { ...valid(), confidence: "maybe" } }],
        usage: { input_tokens: 2600, output_tokens: 1500 },
      }),
      "malformada",
    ],
    [
      okResponse({
        content: [{ type: "tool_use", input: { images: [ev(0)] } }],
        usage: { input_tokens: 2600, output_tokens: maxOutputTokens(2) },
        stop_reason: "max_tokens",
      }),
      "truncada",
    ],
  ]) {
    const { budget, ledgerFile } = await initializedBudget();
    const a = client(resp);
    await assert.rejects(
      scoreCandidate(a, session, candidate, budget),
      (e) => e instanceof ScoringResponseError && e.causa === causa,
    );
    assert.equal(a.calls.length, 1); // no automatic retry
    const settle = readEvents(ledgerFile).at(-1);
    assert.equal(settle.t, "settle");
    assert.equal(settle.micro, resp.usage.input_tokens * 2 + resp.usage.output_tokens * 10);
    assert.equal((await budget.status()).reservasEmAberto, 0);
  }
});

test("API failures: the full reservation is always retained and the attempt counts", async () => {
  const cases = [
    [{ status: 429, message: "rate limited" }, "retain", "full"],
    [{ status: 400, message: "bad request" }, "retain", "full"],
    [{ status: 500, message: "boom" }, "retain", "full"],
    [{ status: 529, message: "overloaded" }, "retain", "full"],
    [
      Object.assign(new Error("Request timed out."), { name: "APIConnectionTimeoutError" }),
      "retain",
      "full",
    ],
    [new Error("read ECONNRESET"), "retain", "full"],
  ];
  for (const [err, kind, spend] of cases) {
    const { budget, ledgerFile } = await initializedBudget();
    await assert.rejects(
      scoreCandidate(failingClient(err), session, candidate, budget),
      (e) => e === err,
    );
    assert.equal(readEvents(ledgerFile).at(-1).t, kind, err.message);
    const s = await budget.status();
    assert.equal(s.avaliacoesDia, 1, "the dispatched attempt counts either way");
    if (spend === 0) assert.equal(s.usadoDiaUsd, 0);
    else assert.ok(s.usadoDiaUsd > 0.04);
  }
});

test("an exhausted budget sends nothing", async () => {
  const { budget } = await initializedBudget({ env: { AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "1" } });
  const a = client(okResponse());
  await scoreCandidate(a, session, candidate, budget);
  await assert.rejects(
    scoreCandidate(a, session, candidate, budget),
    (e) => e instanceof BudgetExhaustedError && e.causa === "avaliacoes_dia",
  );
  assert.equal(a.calls.length, 1);
  const usd = await initializedBudget({ env: { AI_BUDGET_MAX_USD_PER_DAY: "0.02" } });
  const b = client(okResponse());
  await assert.rejects(scoreCandidate(b, session, candidate, usd.budget), BudgetExhaustedError);
  assert.equal(b.calls.length, 0);
});

test("a ledger or configuration failure sends nothing", async () => {
  const { budget, ledgerFile } = await initializedBudget();
  fs.rmSync(ledgerFile);
  const a = client(okResponse());
  await assert.rejects(
    scoreCandidate(a, session, candidate, budget),
    (e) => e instanceof BudgetFailureError && e.causa === "ledger_ausente",
  );
  assert.equal(a.calls.length, 0);
});

test("a response that costs more than its reservation is flagged and blocks the next request", async () => {
  const { budget } = await initializedBudget();
  const a = client(okResponse({ usage: { input_tokens: 90_000, output_tokens: 1000 } }));
  const out = await scoreCandidate(a, session, candidate, budget);
  assert.equal(out.result.confidence, "high"); // the valid, already paid result is still returned
  assert.equal(out.spend.exceeded, true);
  assert.equal(out.spend.costMicro, 90_000 * 2 + 10_000);
  await assert.rejects(
    scoreCandidate(a, session, candidate, budget),
    (e) => e instanceof BudgetFailureError && e.causa === "excesso_pendente",
  );
  assert.equal(a.calls.length, 1);
});

test("a ledger error while reconciling does not lose the paid result", async () => {
  const { budget } = await initializedBudget();
  const broken = {
    reserve: (r) => budget.reserve(r),
    fail: (r, e) => budget.fail(r, e),
    settle: async () => {
      throw new BudgetFailureError("ledger_io", "disk full");
    },
  };
  const out = await scoreCandidate(client(okResponse()), session, candidate, broken);
  assert.equal(out.result.confidence, "high");
  assert.match(out.spend.ledgerError, /disk full/);
  assert.equal((await budget.status()).usadoDiaUsd > 0.04, true); // the reservation keeps the charge
});

test("budget stops refund the candidate's database attempt instead of consuming it", () => {
  assert.equal(resultadoDaFalha(new BudgetExhaustedError("usd_dia", "x")), "falha_sistemica");
  assert.equal(resultadoDaFalha(new BudgetFailureError("ledger_ausente", "x")), "falha_sistemica");
  assert.equal(resultadoDaFalha(new Error("boom")), "falha");
  assert.equal(EXIT_BUDGET_EXHAUSTED, 4);
  assert.equal(EXIT_BUDGET_FAILURE, 5);
});

// ---------------------------------------------------------------------------
// Static guarantees about the entrypoints
// ---------------------------------------------------------------------------

test("score.mjs is the only paid call site, and every client is built with maxRetries: 0", () => {
  const sources = fs.readdirSync(SRC).filter((f) => f.endsWith(".mjs"));
  const paid = sources.filter((f) =>
    /\.messages\.(create|stream)\(|\.beta\.messages\./.test(read(f)),
  );
  assert.deepEqual(paid, ["score.mjs"]);
  for (const f of sources) {
    const text = read(f);
    for (const m of text.matchAll(/new Anthropic\(([^)]*)\)/g)) {
      if (f === "check-dependencies.mjs") continue; // placeholder client, never sends a request
      assert.match(m[1], /maxRetries:\s*0/, `${f}: ${m[0]}`);
    }
  }
});

test("every caller of scoreCandidate passes the budget (scoring, dry-run and calibration)", () => {
  assert.match(read("score.mjs"), /scoreCandidate\(anthropic, session, data, budget\)/);
  assert.match(
    read("calibrar-amostra.mjs"),
    /scoreCandidate\(anthropic, session, e\.row, budget\)/,
  );
  assert.match(
    read("calibrar-confianca.mjs"),
    /scoreCandidate\(anthropic, session, l\.row, budget, \{/,
  );
  // The definition and its callers: no other file may reach the paid call.
  const sites = fs
    .readdirSync(SRC)
    .filter((f) => f.endsWith(".mjs"))
    .flatMap((f) => [...read(f).matchAll(/\bscoreCandidate\(/g)].map(() => f))
    .sort();
  assert.deepEqual(sites, [
    "calibrar-amostra.mjs",
    "calibrar-confianca.mjs",
    "score.mjs",
    "score.mjs",
  ]);
});

test("score.mjs checks the budget before the browser, and before consuming a database attempt", () => {
  const score = read("score.mjs");
  const firstGate = score.indexOf("await budget.gate(");
  const browser = score.indexOf("await launchSession()");
  const secondGate = score.indexOf("await budget.gate(", firstGate + 1);
  const attempt = score.indexOf("await iniciarTentativaPontuacao(");
  const paid = score.indexOf("await scoreCandidate(anthropic");
  assert.ok(firstGate > 0 && firstGate < browser, "gate before the browser starts");
  assert.ok(secondGate > browser && secondGate < attempt, "gate before the database attempt");
  assert.ok(attempt < paid);
  // Dry-run is paid too: the gate is not inside the persist-only branch.
  assert.doesNotMatch(score.slice(secondGate - 200, secondGate), /if \(persist\)/);
  assert.match(score, /if \(e instanceof BudgetError\) \{\s*stopForBudget\(e\);\s*break;/);
});

test("lote.mjs never acquires or scores once the budget is spent, and maps the exit codes", () => {
  const lote = read("lote.mjs");
  const check = lote.indexOf(
    "orcamentoBloqueia()",
    lote.indexOf("for (const bloco of chunk(sel.chosen))"),
  );
  const acquire = lote.indexOf('runWorker("acquire.mjs"');
  assert.ok(check > 0 && check < acquire, "budget checked before every acquisition block");
  assert.match(lote, /EXIT_BUDGET_EXHAUSTED/);
  assert.match(lote, /parar\("orcamento_ia_esgotado"/);
  assert.match(lote, /parar\("orcamento_ia_falha"[^)]*, 1\)/);
});

// ---------------------------------------------------------------------------
// score.mjs as a real process (no network: it stops at the gate)
// ---------------------------------------------------------------------------

function runScore(env, args = ["--produtos=P:C", "--persist"]) {
  return new Promise((resolve, reject) => {
    const cwd = fs.mkdtempSync(path.join(path.dirname(env.AI_BUDGET_DIR), "cwd-")); // no .env here
    const child = spawn(process.execPath, [path.join(SRC, "score.mjs"), ...args], {
      cwd,
      env: {
        PATH: process.env.PATH,
        SystemRoot: process.env.SystemRoot,
        ANTHROPIC_API_KEY: "sk-ant-test-not-real",
        SUPABASE_URL: "http://127.0.0.1:9", // never contacted: the gate runs first
        SUPABASE_SERVICE_ROLE_KEY: "test-not-real",
        ...env,
      },
      stdio: ["ignore", "pipe", "pipe"],
      windowsHide: true,
    });
    let out = "";
    child.stdout.on("data", (d) => (out += d));
    child.stderr.on("data", (d) => (out += d));
    child.on("error", reject);
    child.on("exit", (code) => resolve({ code, out }));
  });
}

test("score.mjs exits 4 (normal) when the budget is exhausted, before any browser or database work", async () => {
  const { dir } = await initializedBudget({
    now: () => Date.now(),
    opening: { dayUsd: 0, monthUsd: 0, dayAttempts: 20 },
  });
  const { code, out } = await runScore({ AI_BUDGET_DIR: dir });
  assert.equal(code, EXIT_BUDGET_EXHAUSTED);
  assert.match(out, /"stop":"orcamento_ia_esgotado"/);
  assert.match(out, /"causa":"avaliacoes_dia"/);
});

test("score.mjs exits 5 (operational) for an uninitialized ledger or invalid configuration, also in dry-run", async () => {
  const { dir } = await initializedBudget();
  const empty = fs.mkdtempSync(path.join(path.dirname(dir), "orcamento-"));
  for (const [env, args, causa] of [
    [{ AI_BUDGET_DIR: empty }, undefined, "nao_inicializado"],
    [{ AI_BUDGET_DIR: empty }, ["--produtos=P:C"], "nao_inicializado"], // dry-run is paid too
    [{ AI_BUDGET_DIR: dir, AI_BUDGET_MAX_USD_PER_DAY: "oops" }, undefined, "configuracao"],
  ]) {
    const { code, out } = await runScore(env, args);
    assert.equal(code, EXIT_BUDGET_FAILURE, out);
    assert.match(out, /"stop":"orcamento_ia_falha"/);
    assert.match(out, new RegExp(`"causa":"${causa}"`));
  }
  assert.deepEqual(fs.readdirSync(empty), []); // nothing was created
});
