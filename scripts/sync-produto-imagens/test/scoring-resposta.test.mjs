// Scoring response reliability: the failures seen in the first Production run
// (missing confidence, limitations undefined) and truncated responses.
import test from "node:test";
import assert from "node:assert/strict";
import sharp from "sharp";
import { scoreCandidate as scoreMetered } from "../src/score.mjs";
import { initializedBudget } from "./helpers/budget.mjs";

const { budget } = await initializedBudget({ env: { AI_BUDGET_MAX_ATTEMPTS_PER_DAY: "500" } });
const scoreCandidate = (anthropic, session, cand) => scoreMetered(anthropic, session, cand, budget);
import {
  ScoringResponseError,
  buildPersistParams,
  buildScoreTool,
  interpretScoringResponse,
  maxOutputTokens,
  MAX_OUTPUT_TOKENS,
  MIN_OUTPUT_TOKENS,
  SCORE_TOOL,
} from "../src/scoring.mjs";

const gallery = [0, 1].map((i) => ({ index: i, url: `https://imagesa1.lacoste.com/${i}.jpg` }));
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
const full = () => ({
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
const resp = (input, extra = {}) => ({
  content: [{ type: "tool_use", input }],
  usage: { input_tokens: 2500, output_tokens: 900 },
  stop_reason: "tool_use",
  ...extra,
});
const interpret = (r, max = 2000) => interpretScoringResponse(r, gallery, max);

test("complete tool input is accepted", () => {
  assert.equal(interpret(resp(full())).confidence, "high");
});

test("observed failure: input cut before confidence is a truncation, not 'invalid confidence'", () => {
  const { confidence, limitations, ...partial } = full();
  const r = resp(partial, {
    stop_reason: "max_tokens",
    usage: { input_tokens: 5000, output_tokens: 2000 },
  });
  assert.throws(
    () => interpret(r),
    (e) =>
      e instanceof ScoringResponseError &&
      e.causa === "truncada" &&
      e.stopReason === "max_tokens" &&
      e.usage.output_tokens === 2000 &&
      /output_tokens=2000\/2000/.test(e.message),
  );
});

test("observed failure: input cut before limitations is a truncation, not 'limitations undefined'", () => {
  const { limitations, ...partial } = full();
  const r = resp(partial, {
    stop_reason: "max_tokens",
    usage: { input_tokens: 5000, output_tokens: 2000 },
  });
  assert.throws(
    () => interpret(r),
    (e) => e.causa === "truncada" && !/limitations/.test(e.message),
  );
});

test("a truncated input that would pass validation is still refused", () => {
  const r = resp(full(), { stop_reason: "max_tokens" });
  assert.throws(
    () => interpret(r),
    (e) => e.causa === "truncada",
  );
});

test("without max_tokens, a missing confidence is malformed and never promoted to high", () => {
  const { confidence, ...bad } = full();
  assert.throws(
    () => interpret(resp(bad)),
    (e) =>
      e.causa === "malformada" &&
      /invalid confidence/.test(e.message) &&
      e.stopReason === "tool_use",
  );
  for (const c of [undefined, null, "", "very high", "HIGH", 1])
    assert.throws(() => interpret(resp({ ...full(), confidence: c })), /invalid confidence/);
});

test("without max_tokens, missing limitations is malformed (usage still recorded)", () => {
  const { limitations, ...bad } = full();
  assert.throws(
    () => interpret(resp(bad)),
    (e) =>
      e.causa === "malformada" &&
      /limitations must be string\[\]/.test(e.message) &&
      e.usage.output_tokens === 900 &&
      e.usage.input_tokens === 2500,
  );
});

test("refusal and missing tool call are classified", () => {
  assert.throws(
    () => interpret({ content: [], usage: {}, stop_reason: "refusal" }),
    (e) => e.causa === "recusada",
  );
  assert.throws(
    () =>
      interpret({ content: [{ type: "text", text: "hi" }], usage: {}, stop_reason: "end_turn" }),
    (e) => e.causa === "sem_ferramenta" && /no tool_use/.test(e.message),
  );
});

test("output ceiling is bounded and grows with the gallery", () => {
  assert.ok(maxOutputTokens(1) >= MIN_OUTPUT_TOKENS);
  assert.ok(maxOutputTokens(10) > maxOutputTokens(2));
  assert.ok(maxOutputTokens(10) <= MAX_OUTPUT_TOKENS);
  assert.equal(maxOutputTokens(1000), MAX_OUTPUT_TOKENS);
  assert.equal(maxOutputTokens(10), MIN_OUTPUT_TOKENS + 250 * 10);
  assert.ok(maxOutputTokens(10) > 2000);
});

test("strict tool schema: opt-in, nullable indexes via anyOf, same required fields", () => {
  assert.equal(buildScoreTool(), SCORE_TOOL);
  assert.equal(SCORE_TOOL.strict, undefined);
  const t = buildScoreTool({ strict: true });
  assert.equal(t.strict, true);
  assert.deepEqual(t.input_schema.required, SCORE_TOOL.input_schema.required);
  for (const slot of ["primary", "secondary"]) {
    const idx = t.input_schema.properties[slot].properties.index;
    assert.deepEqual(idx.anyOf, [{ type: "integer" }, { type: "null" }]);
    assert.equal(idx.type, undefined);
    assert.equal(t.input_schema.properties[slot].additionalProperties, false);
  }
  assert.ok(!JSON.stringify(t).includes('["integer","null"]'));
  // The default tool is untouched.
  assert.deepEqual(SCORE_TOOL.input_schema.properties.primary.properties.index.type, [
    "integer",
    "null",
  ]);
});

// ---- end to end through scoreCandidate with a mocked client ----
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
const recorder = (r) => {
  const calls = [];
  return { calls, messages: { create: async (req) => (calls.push(req), r) } };
};

test("scoreCandidate sends the bounded ceiling, makes exactly one request, and does not retry a truncation", async () => {
  const { confidence, ...partial } = full();
  const a = recorder(
    resp(partial, {
      stop_reason: "max_tokens",
      usage: { input_tokens: 2500, output_tokens: 4500 },
    }),
  );
  await assert.rejects(
    scoreCandidate(a, session, candidate),
    (e) => e.causa === "truncada" && e.maxTokens === 4500,
  );
  assert.equal(a.calls.length, 1);
  assert.equal(a.calls[0].max_tokens, maxOutputTokens(2));
  assert.deepEqual(a.calls[0].tool_choice, { type: "auto" });
  assert.equal(a.calls[0].tools[0].strict, undefined);
});

test("scoreCandidate returns stop_reason with a valid result and it is persisted", async () => {
  const a = recorder(resp(full()));
  const out = await scoreCandidate(a, session, candidate);
  assert.equal(out.stopReason, "tool_use");
  const p = buildPersistParams("cand", out, {
    model: "m",
    usage: out.usage,
    imageCount: 2,
    policy: null,
    tentativaId: "t",
    stopReason: out.stopReason,
  });
  assert.equal(p.p_scoring_notes.stop_reason, "tool_use");
  assert.deepEqual(p.p_scoring_notes.usage, { input_tokens: 2500, output_tokens: 900 });
  assert.equal(p.p_scoring_notes.confidence, "high");
});
