import test from "node:test";
import assert from "node:assert/strict";

import { resumirFalhas, resumirSombra } from "../src/sombra.mjs";
import { CLASSE, classificarDivergencia, classificarErroScore } from "../src/calibragem.mjs";
import { POLICY_VERSION, avaliarPolitica } from "../src/politica-imagens.mjs";

const url = (i) => `https://x/${i}.jpg`;
const ev = (index, angle, over = {}) => ({
  index,
  has_person: false,
  shows_full_product: true,
  is_crop_or_detail: false,
  angle,
  product_only_still: true,
  informative_detail: false,
  notes: "",
  ...over,
});
const shadowRow = (id, over = {}) => ({
  produto: `P${id}`,
  cor_codigo: "01",
  status: "aprovado",
  lacoste_product_name: "Polo X",
  gallery_json: [0, 1, 2].map((i) => ({ desktopUrl: url(i) })),
  scoring_notes: {
    images: [
      ev(0, "front"),
      ev(1, "back"),
      ev(2, "detail", { is_crop_or_detail: true, informative_detail: true }),
    ],
    confidence: "high",
    features: {
      back_print: false,
      back_neck_crocodile: false,
      distinctive_fabric: false,
      rear_crocodile: false,
    },
    secondary_rule: "fabric_texture",
    policy: { version: POLICY_VERSION, decision: "auto_approve", category: "polo" },
  },
  primary_candidate_url: url(0),
  secondary_candidate_url: url(2),
  final_primary_url: url(0),
  final_secondary_url: url(2),
  ...over,
});

test("policy verdicts carry the policy version", () => {
  const r = avaliarPolitica(
    {
      images: [ev(0, "front")],
      primary: { index: 0 },
      secondary: { index: null, rule: "none" },
      confidence: "high",
      diagnostics: [],
      features: {
        back_print: false,
        back_neck_crocodile: false,
        distinctive_fabric: false,
        rear_crocodile: false,
      },
    },
    "Polo X",
  );
  assert.equal(r.version, POLICY_VERSION);
});

test("back-neck crocodile rule applies to t-shirts, not only polos", () => {
  const images = [ev(0, "front"), ev(1, "back")];
  const features = (on) => ({
    back_print: false,
    back_neck_crocodile: on,
    distinctive_fabric: false,
    rear_crocodile: false,
  });
  const result = (s, on) => ({
    images,
    primary: { index: 0 },
    secondary: { index: s, rule: s === null ? "none" : "back_neck_crocodile" },
    confidence: "high",
    diagnostics: [],
    features: features(on),
  });
  assert.ok(
    avaliarPolitica(result(null, true), "Camiseta X").reasons.includes(
      "informative-secondary-missing",
    ),
  );
  assert.equal(avaliarPolitica(result(1, true), "Camiseta X").decision, "auto_approve");
  // Without the feature a plain back is not required.
  assert.equal(avaliarPolitica(result(null, false), "Camiseta X").decision, "auto_approve");
});

test("omitting a plain rear view is an acceptable variation; a rear crocodile is not", () => {
  const row = shadowRow(1, { final_secondary_url: url(1), secondary_candidate_url: null });
  const item = (features) => ({
    newPrimaryUrl: url(0),
    newSecondaryUrl: null,
    images: row.scoring_notes.images,
    features,
    comparison: { secondary: "missing" },
  });
  const none = {
    back_print: false,
    back_neck_crocodile: false,
    distinctive_fabric: false,
    rear_crocodile: false,
  };
  assert.equal(classificarDivergencia(row, item(none)).cls, CLASSE.ACCEPTABLE);
  assert.equal(
    classificarDivergencia(row, item({ ...none, back_print: true })).cls,
    CLASSE.MATERIAL,
  );
  const cap = { ...row, lacoste_product_name: "Boné X" };
  assert.equal(classificarDivergencia(cap, item(none)).cls, CLASSE.MATERIAL);
});

test("shadow summary: only stored-policy candidates; pending counted, reviewed classified", () => {
  const rows = [
    shadowRow(1),
    shadowRow(2, { status: "pendente", final_primary_url: null, final_secondary_url: null }),
    shadowRow(3, { final_secondary_url: null }), // human removed the detail -> acceptable (extra, informative)
    shadowRow(4, { scoring_notes: { images: [], confidence: "high" } }), // legacy, no policy
    shadowRow(5, { status: "rejeitado", final_primary_url: null, final_secondary_url: null }),
  ];
  const r = resumirSombra(rows, { version: POLICY_VERSION });
  assert.equal(r.scored, 4);
  assert.equal(r.awaitingReview, 1);
  assert.equal(r.reviewed, 3);
  assert.equal(r.auto, 3);
  assert.equal(r.byClassAuto[CLASSE.AGREE], 1);
  assert.equal(r.byClassAuto[CLASSE.ACCEPTABLE], 1);
  assert.equal(r.byClassAuto[CLASSE.CRITICAL], 1);
  assert.equal(r.byCategory.polo.n, 3);
  assert.equal(resumirSombra(rows, { version: "other" }).scored, 0);
});

test("scoring failures from logs are classified and checked for recovery", () => {
  assert.equal(
    classificarErroScore("limitations must be string[] (got undefined)"),
    "malformed-response",
  );
  assert.equal(classificarErroScore("page.goto: Timeout 20000ms exceeded."), "image-download");
  assert.equal(classificarErroScore("Your credit balance is too low"), "api-fatal");
  const log = [
    '{"produto":"P1","cor":"01","error":"limitations must be string[] (got undefined)"}',
    '{"produto":"P9","cor":"01","error":"page.goto: Timeout 20000ms exceeded."}',
    '{"produto":"P8","cor":"01","error":"no pending candidate"}',
    "2026-11-27T10:00:00Z progresso: 1 pontuados",
    "{not json",
  ].join("\n");
  const f = resumirFalhas(log, [shadowRow(1)]);
  assert.deepEqual(f.attempts, { "malformed-response": 1, "image-download": 1 });
  assert.equal(f.candidates, 2);
  assert.equal(f.recovered, 1);
  assert.equal(f.stillUnscored, 1);
});
