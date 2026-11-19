import test from "node:test";
import assert from "node:assert/strict";

import { MAX_SAMPLE, compararNovo, escolherAmostra, custoEstimado } from "../src/calibragem.mjs";

const g = (n) => Array.from({ length: n }, (_, i) => ({ desktopUrl: `https://x/${i}.jpg` }));
const url = (i) => `https://x/${i}.jpg`;
const ev = (index, angle) => ({
  index,
  has_person: false,
  shows_full_product: true,
  is_crop_or_detail: false,
  angle,
  product_only_still: true,
  notes: "",
});
const row = (name, id, over = {}) => ({
  produto: `P${id}`,
  cor_codigo: "01",
  status: "aprovado",
  lacoste_product_name: name,
  gallery_json: g(3),
  scoring_notes: {
    images: [ev(0, "front"), ev(1, "back"), ev(2, "side")],
    primary_index: 0,
    secondary_index: null,
    confidence: "high",
  },
  primary_candidate_url: url(0),
  secondary_candidate_url: null,
  final_primary_url: url(0),
  final_secondary_url: null,
  ...over,
});

test("sample is capped at the authorised maximum", () => {
  assert.equal(MAX_SAMPLE, 20);
  assert.throws(() => escolherAmostra([row("Polo X", 1)], 21));
});

test("sample covers categories and prefers cases the human changed; deterministic", () => {
  const rows = [
    row("Polo A", 1),
    row("Polo B", 2, { final_secondary_url: url(1) }),
    row("Tênis C", 3),
    row("Tênis D", 4, { final_secondary_url: url(2) }),
    row("Bermuda E", 5, { final_secondary_url: url(1) }),
    row("Boné F", 6),
  ];
  const a = escolherAmostra(rows, 4).map((e) => e.key);
  assert.deepEqual(
    a,
    escolherAmostra([...rows].reverse(), 4).map((e) => e.key),
  );
  const picked = escolherAmostra(rows, 4);
  assert.deepEqual([...new Set(picked.map((e) => e.category))].sort(), [
    "cap",
    "pants",
    "polo",
    "sneaker",
  ]);
  assert.ok(picked.find((e) => e.category === "polo").interesting);
  assert.ok(picked.find((e) => e.category === "sneaker").interesting);
});

test("compararNovo: missing, extra, redundant and incorrect auto-approval", () => {
  const base = row("Tênis X", 1, { final_secondary_url: url(1) });
  const result = (secondaryIndex, rule = "alternate_angle") => ({
    images: [ev(0, "front"), ev(1, "back"), ev(2, "front")],
    primary: { index: 0, url: url(0) },
    secondary: {
      index: secondaryIndex,
      url: secondaryIndex === null ? null : url(secondaryIndex),
      rule,
    },
    confidence: "high",
    diagnostics: [],
    features: {
      back_print: false,
      back_neck_crocodile: false,
      distinctive_fabric: false,
      rear_crocodile: false,
    },
  });
  const match = compararNovo(base, result(1));
  assert.equal(match.secondary, "match");
  assert.equal(match.wrongAuto, false);
  const missing = compararNovo(base, result(null, "none"));
  assert.equal(missing.secondary, "missing");
  const redundant = compararNovo(row("Tênis X", 2), result(2));
  assert.equal(redundant.secondary, "extra");
  assert.equal(redundant.redundant, true);
  const rejected = compararNovo(row("Tênis X", 3, { status: "rejeitado" }), result(null, "none"));
  assert.equal(rejected.humanRejected, true);
});

test("cost estimate uses Sonnet 5.5 list prices ($2 in / $10 out per MTok)", () => {
  assert.equal(custoEstimado({ input: 1_000_000, output: 100_000 }), 3);
});

test("second sample: repeats first, then new candidates only, capped", async () => {
  const { escolherAmostra2, chavesParaRepetir } = await import("../src/calibragem.mjs");
  const rows = [
    row("Boné A", 1),
    row("Boné B", 2, { final_primary_url: url(2) }),
    row("Boné C", 3, { final_primary_url: url(2) }),
    row("Polo D", 4, { final_secondary_url: url(1) }),
  ];
  const sample = escolherAmostra2(rows, 3, {
    repeatKeys: ["P1:01"],
    baselineKeys: new Set(["P1:01"]),
  });
  assert.equal(sample.length, 3);
  assert.equal(sample[0].key, "P1:01");
  assert.equal(sample[0].cohort, "repeat");
  assert.ok(sample.slice(1).every((e) => e.cohort === "new" && e.key !== "P1:01"));
  assert.throws(() => escolherAmostra2(rows, 21, { repeatKeys: [], baselineKeys: new Set() }));
  const items = [
    { key: "a", comparison: { primaryAgree: true, secondary: "match", wrongAuto: false } },
    { key: "b", comparison: { primaryAgree: false, secondary: "match", wrongAuto: false } },
    { key: "c", comparison: { primaryAgree: true, secondary: "missing", wrongAuto: false } },
  ];
  assert.deepEqual(chavesParaRepetir(items), ["b", "c"]);
});
