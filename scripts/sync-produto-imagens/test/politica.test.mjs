import test from "node:test";
import assert from "node:assert/strict";

import {
  DECISION,
  avaliarPolitica,
  classifyCategory,
  compararComHumano,
} from "../src/politica-imagens.mjs";
import { SCORE_TOOL, SYSTEM_PROMPT, validateScoring } from "../src/scoring.mjs";

const img = (index, angle, over = {}) => ({
  index,
  has_person: false,
  shows_full_product: true,
  is_crop_or_detail: false,
  angle,
  product_only_still: true,
  notes: "",
  ...over,
});
const noFeatures = {
  back_print: false,
  back_neck_crocodile: false,
  distinctive_fabric: false,
  rear_crocodile: false,
};
const make = ({ images, p = 0, s = null, rule = "none", features = noFeatures, ...over }) => ({
  images,
  primary: { index: p },
  secondary: { index: s, rule },
  confidence: "high",
  diagnostics: [],
  features,
  ...over,
});
const verdict = (result, name) => avaliarPolitica(result, name);

test("classifyCategory: Portuguese product names", () => {
  assert.equal(classifyCategory("Tênis Lacoste L001"), "sneaker");
  assert.equal(classifyCategory("Boné Lacoste Sport"), "cap");
  assert.equal(classifyCategory("Camiseta Regular Fit"), "tshirt");
  assert.equal(classifyCategory("Polo Lacoste L.12.12"), "polo");
  assert.equal(classifyCategory("Calça Jogger"), "pants");
  assert.equal(classifyCategory("Cinto Reversível"), "accessory");
  assert.equal(classifyCategory("Jaqueta Corta-vento"), "other");
  // Gaps found in the historical catalogue.
  assert.equal(classifyCategory("Bermuda Chino em Sarja Stretch"), "pants");
  assert.equal(classifyCategory("Shorts Masculino Sport"), "pants");
  assert.equal(classifyCategory("Calção de Banho Monocromática"), "pants");
  assert.equal(classifyCategory("Saia Esportiva com Short de Malha Integrado"), "pants");
  assert.equal(classifyCategory("Legging Esportiva Justa"), "pants");
  assert.equal(classifyCategory("Camisa de Linho de Caimento Regular"), "shirt");
  assert.equal(classifyCategory("Cuecas Trunk Stretch 3-Pack"), "accessory");
  assert.equal(classifyCategory("Perfume Lacoste Original Eau de Parfum 100ml"), "accessory");
  assert.equal(classifyCategory("Porta-Cartões em Couro Chantaco"), "accessory");
  assert.equal(classifyCategory("Camiseta Regular Fit"), "tshirt");
});

test("sneakers: informative alternative angle is auto-approved; missing one goes to review", () => {
  const images = [img(0, "front"), img(1, "side"), img(2, "front")];
  const ok = verdict(make({ images, s: 1, rule: "alternate_angle" }), "Tênis X");
  assert.equal(ok.decision, DECISION.AUTO);
  assert.equal(ok.observacao, null);
  const missing = verdict(make({ images }), "Tênis X");
  assert.equal(missing.decision, DECISION.REVIEW);
  assert.ok(missing.reasons.includes("informative-secondary-missing"));
});

test("sneakers: nothing informative available => no secondary is fine", () => {
  const images = [img(0, "front"), img(1, "front")];
  assert.equal(verdict(make({ images }), "Tênis X").decision, DECISION.AUTO);
});

test("redundant secondary (same angle as the primary) is never accepted", () => {
  const images = [img(0, "front"), img(1, "front")];
  const r = verdict(make({ images, s: 1, rule: "alternate_angle" }), "Boné X");
  assert.equal(r.decision, DECISION.REVIEW);
  assert.ok(r.reasons.includes("secondary-redundant"));
});

test("t-shirt with a back print needs the back view; a front-only gallery needs none", () => {
  const images = [img(0, "front"), img(1, "back"), img(2, "side")];
  const f = { ...noFeatures, back_print: true };
  assert.equal(
    verdict(make({ images, s: 1, rule: "front_and_back", features: f }), "Camiseta X").decision,
    DECISION.AUTO,
  );
  const wrong = verdict(make({ images, s: 2, rule: "alternate_angle", features: f }), "Camiseta X");
  assert.ok(wrong.reasons.includes("secondary-violates-category-rule"));
  const none = verdict(make({ images, features: f }), "Camiseta X");
  assert.ok(none.reasons.includes("informative-secondary-missing"));
  assert.equal(verdict(make({ images: [img(0, "front")] }), "Camiseta X").decision, DECISION.AUTO);
});

test("polo with a back-neck crocodile: back or detail image is accepted", () => {
  const images = [img(0, "front"), img(1, "detail", { is_crop_or_detail: true })];
  const f = { ...noFeatures, back_neck_crocodile: true };
  assert.equal(
    verdict(make({ images, s: 1, rule: "back_neck_crocodile", features: f }), "Polo X").decision,
    DECISION.AUTO,
  );
});

test("distinctive fabric: a texture close-up is an informative secondary", () => {
  const images = [img(0, "front"), img(1, "detail", { is_crop_or_detail: true })];
  const f = { ...noFeatures, distinctive_fabric: true };
  assert.equal(
    verdict(make({ images, s: 1, rule: "fabric_texture", features: f }), "Camiseta X").decision,
    DECISION.AUTO,
  );
  assert.ok(
    verdict(make({ images, features: f }), "Camiseta X").reasons.includes(
      "informative-secondary-missing",
    ),
  );
});

test("pants with a rear crocodile need the rear view", () => {
  const images = [img(0, "front"), img(1, "back")];
  const f = { ...noFeatures, rear_crocodile: true };
  assert.equal(
    verdict(make({ images, s: 1, rule: "rear_view", features: f }), "Calça X").decision,
    DECISION.AUTO,
  );
});

test("only high confidence is auto-approved; everything uncertain goes to human review", () => {
  const images = [img(0, "front")];
  for (const confidence of ["medium", "low"]) {
    const r = verdict(make({ images, confidence }), "Polo X");
    assert.equal(r.decision, DECISION.REVIEW);
    assert.ok(r.reasons.includes("confidence-not-high"));
  }
});

test("human-review exceptions: no primary, person, crop, contradiction, missing features", () => {
  const base = [img(0, "front")];
  assert.ok(verdict(make({ images: base, p: null }), "Polo X").reasons.includes("no-primary"));
  const person = [img(0, "front", { has_person: true })];
  assert.ok(verdict(make({ images: person }), "Polo X").reasons.includes("primary-not-eligible"));
  const crop = [img(0, "front", { is_crop_or_detail: true })];
  assert.ok(verdict(make({ images: crop }), "Polo X").reasons.includes("primary-not-eligible"));
  const bad = make({ images: base, diagnostics: [{ index: 0, issue: "x" }] });
  assert.ok(verdict(bad, "Polo X").reasons.includes("inconsistent-classification"));
  const legacy = make({ images: base, features: null });
  assert.ok(verdict(legacy, "Polo X").reasons.includes("features-missing"));
  assert.equal(
    avaliarPolitica(legacy, "Polo X", { requireFeatures: false }).decision,
    DECISION.AUTO,
  );
});

test("secondary with a person is never accepted", () => {
  const images = [img(0, "front"), img(1, "back", { has_person: true })];
  const r = verdict(make({ images, s: 1, rule: "alternate_angle" }), "Tênis X");
  assert.ok(r.reasons.includes("secondary-not-eligible"));
});

test("the policy never rejects: decision is only auto_approve or human_review", () => {
  const worst = verdict(
    make({ images: [img(0, "front", { has_person: true })], confidence: "low" }),
    "X",
  );
  assert.ok([DECISION.AUTO, DECISION.REVIEW].includes(worst.decision));
  assert.equal(worst.decision, DECISION.REVIEW);
});

test("schema and prompt carry the category rules; validation keeps legacy scores readable", () => {
  const props = SCORE_TOOL.input_schema.properties;
  assert.ok(SCORE_TOOL.input_schema.required.includes("features"));
  assert.ok(props.secondary.properties.rule.enum.includes("front_and_back"));
  for (const k of ["Caps: prefer a three-quarter", "back print", "back of the neck", "rear view"])
    assert.match(SYSTEM_PROMPT, new RegExp(k, "i"));
  const gallery = [{ url: "u0" }, { url: "u1" }];
  const evals = [0, 1].map((i) => ({ ...img(i, "front"), index: i }));
  const legacy = validateScoring(
    {
      images: evals,
      primary: { index: 0, reason: "r" },
      secondary: { index: null, reason: "" },
      confidence: "high",
      limitations: [],
    },
    gallery,
  );
  assert.equal(legacy.features, null);
  assert.throws(() =>
    validateScoring(
      {
        images: evals,
        primary: { index: 0, reason: "r" },
        secondary: { index: null, reason: "", rule: "bogus" },
        confidence: "high",
        limitations: [],
      },
      gallery,
    ),
  );
});

test("compararComHumano: as-proposed, changed secondary, rejected", () => {
  const notes = {
    images: [img(0, "front"), img(1, "side")],
    primary_index: 0,
    secondary_index: null,
    confidence: "high",
  };
  const row = (over) => ({
    lacoste_product_name: "Polo X",
    scoring_notes: notes,
    primary_candidate_url: "p",
    secondary_candidate_url: null,
    final_primary_url: "p",
    final_secondary_url: null,
    status: "aprovado",
    ...over,
  });
  assert.equal(compararComHumano(row({})).humanOutcome, "as-proposed");
  const changed = compararComHumano(row({ final_secondary_url: "s" }));
  assert.equal(changed.humanOutcome, "changed");
  assert.equal(changed.secondaryChange, "human-added");
  assert.equal(compararComHumano(row({ status: "rejeitado" })).humanOutcome, "rejected");
  assert.equal(compararComHumano(row({ scoring_notes: null })), null);
});

// --- Regression: the three auto-approvals the first calibration got wrong ---------

const capGallery = () => [
  img(0, "three_quarter"),
  img(1, "back"),
  img(2, "front"),
  img(3, "detail", { is_crop_or_detail: true }),
  img(4, "lifestyle", { has_person: true, product_only_still: false }),
];

for (const key of ["RK0342-23:031", "RK0342-23:HDE"]) {
  test(`regression ${key}: cap with the front view as primary is sent to human review`, () => {
    const wrong = verdict(
      make({ images: capGallery(), p: 2, s: 1, rule: "alternate_angle" }),
      "Boné Lacoste Sport",
    );
    assert.equal(wrong.decision, DECISION.REVIEW);
    assert.ok(wrong.reasons.includes("preferred-primary-view-missed"));
  });
}

test("caps: three-quarter primary plus rear secondary is auto-approved; no absolute requirement", () => {
  const ok = verdict(
    make({ images: capGallery(), p: 0, s: 1, rule: "alternate_angle" }),
    "Boné Lacoste Sport",
  );
  assert.equal(ok.decision, DECISION.AUTO);
  // Without a three-quarter image the front view is fine.
  const noTq = capGallery()
    .filter((i) => i.angle !== "three_quarter")
    .map((i, n) => ({ ...i, index: n }));
  const front = verdict(
    make({ images: noTq, p: 1, s: 0, rule: "alternate_angle" }),
    "Boné Lacoste Sport",
  );
  assert.ok(!front.reasons.includes("preferred-primary-view-missed"));
  // A rear view exists but another angle was chosen: a person confirms.
  const side = [img(0, "three_quarter"), img(1, "back"), img(2, "side")];
  assert.ok(
    verdict(make({ images: side, s: 2, rule: "alternate_angle" }), "Boné X").reasons.includes(
      "secondary-not-preferred",
    ),
  );
});

const shirtGallery = (flag) => [
  img(0, "front"),
  img(1, "detail", { is_crop_or_detail: true, informative_detail: flag }),
  img(2, "detail", { is_crop_or_detail: true, informative_detail: flag }),
];

test("regression CH1843-23:HBP: shirt with close-ups but no secondary and no explicit judgement goes to review", () => {
  const r = verdict(make({ images: shirtGallery(undefined) }), "Camisa Slim Fit em Algodão");
  assert.equal(r.decision, DECISION.REVIEW);
  assert.ok(r.reasons.includes("informative-secondary-missing"));
  const marked = verdict(make({ images: shirtGallery(true) }), "Camisa Slim Fit em Algodão");
  assert.ok(marked.reasons.includes("informative-secondary-missing"));
});

test("garments: omitting a secondary is fine when every close-up is explicitly non-informative", () => {
  const r = verdict(make({ images: shirtGallery(false) }), "Camisa Slim Fit em Algodão");
  assert.equal(r.decision, DECISION.AUTO);
});

test("garments: an informative detail close-up as secondary is auto-approved; a redundant one is not", () => {
  const good = verdict(
    make({ images: shirtGallery(true), s: 1, rule: "fabric_texture" }),
    "Camisa Slim Fit em Algodão",
  );
  assert.equal(good.decision, DECISION.AUTO);
  const redundant = verdict(
    make({ images: shirtGallery(false), s: 1, rule: "fabric_texture" }),
    "Camisa Slim Fit em Algodão",
  );
  assert.ok(redundant.reasons.includes("secondary-redundant"));
});

test("garments: a back view is not accepted when an informative detail exists; back-print rule still applies", () => {
  const images = [
    img(0, "front"),
    img(1, "back"),
    img(2, "detail", { is_crop_or_detail: true, informative_detail: true }),
  ];
  const back = verdict(make({ images, s: 1, rule: "alternate_angle" }), "Camisa X");
  assert.ok(back.reasons.includes("secondary-violates-category-rule"));
  const f = { ...noFeatures, back_print: true };
  assert.equal(
    verdict(make({ images, s: 1, rule: "front_and_back", features: f }), "Camiseta X").decision,
    DECISION.AUTO,
  );
});

test("legacy replay ignores the detail rule (older scores have no informative_detail)", () => {
  const legacy = make({ images: shirtGallery(undefined), features: null });
  assert.equal(
    avaliarPolitica(legacy, "Camisa X", { requireFeatures: false }).decision,
    DECISION.AUTO,
  );
});

test("regression 41SMA0027BR:21G: sneaker with a side primary while a three-quarter exists goes to review", () => {
  const images = [
    img(0, "side"),
    img(1, "three_quarter"),
    img(2, "back"),
    img(3, "top"),
    img(4, "front"),
    img(5, "detail", { is_crop_or_detail: true }),
  ];
  const wrong = verdict(
    make({ images, p: 0, s: 2, rule: "alternate_angle" }),
    "Tênis Lacoste L001",
  );
  assert.equal(wrong.decision, DECISION.REVIEW);
  assert.ok(wrong.reasons.includes("preferred-primary-view-missed"));
  const ok = verdict(make({ images, p: 1, s: 2, rule: "alternate_angle" }), "Tênis Lacoste L001");
  assert.equal(ok.decision, DECISION.AUTO);
  // No three-quarter view in the gallery: nothing to prefer.
  const noTq = images
    .filter((i) => i.angle !== "three_quarter")
    .map((i, n) => ({ ...i, index: n }));
  assert.ok(
    !verdict(
      make({ images: noTq, p: 0, s: 1, rule: "alternate_angle" }),
      "Tênis X",
    ).reasons.includes("preferred-primary-view-missed"),
  );
});
