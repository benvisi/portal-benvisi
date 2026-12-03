import test from "node:test";
import assert from "node:assert/strict";
import { findInconsistencies, normalizeGallery, validateScoring } from "../src/scoring.mjs";

const gal = normalizeGallery([
  { desktopUrl: "//imagesa1.lacoste.com/a.jpg", alt: "a", type: "image" },
  { desktopUrl: "//imagesa1.lacoste.com/b.jpg", alt: "b", type: "image" },
  { desktopUrl: "//imagesa1.lacoste.com/c.jpg", alt: "c", type: "image" },
]);
const ev = (index, over = {}) => ({
  index,
  has_person: false,
  shows_full_product: true,
  is_crop_or_detail: false,
  angle: "front",
  product_only_still: true,
  notes: "",
  ...over,
});
const ok = () => ({
  images: [ev(0), ev(1, { angle: "back" }), ev(2, { has_person: true, product_only_still: false })],
  primary: { index: 0, reason: "r" },
  secondary: { index: 1, reason: "r" },
  confidence: "high",
  limitations: [],
});

test("normalizes protocol-relative urls", () =>
  assert.equal(gal[0].url, "https://imagesa1.lacoste.com/a.jpg"));
test("valid output resolves URLs from gallery", () => {
  const r = validateScoring(ok(), gal);
  assert.equal(r.primary.url, gal[0].url);
  assert.equal(r.secondary.url, gal[1].url);
});
test("null primary and secondary allowed", () => {
  const o = ok();
  o.secondary.index = null;
  o.primary.index = null;
  assert.equal(validateScoring(o, gal).primary.url, null);
});
test("out-of-range index rejected", () => {
  const o = ok();
  o.primary.index = 7;
  assert.throws(() => validateScoring(o, gal));
});
test("secondary equal to primary rejected", () => {
  const o = ok();
  o.secondary.index = 0;
  assert.throws(() => validateScoring(o, gal));
});
test("selecting an image flagged has_person rejected", () => {
  const o = ok();
  o.primary.index = 2;
  assert.throws(() => validateScoring(o, gal));
});
test("missing or duplicate evaluations rejected", () => {
  const o = ok();
  o.images.pop();
  assert.throws(() => validateScoring(o, gal));
  const d = ok();
  d.images[1].index = 0;
  assert.throws(() => validateScoring(d, gal));
});
test("bad enum and non-object rejected", () => {
  const o = ok();
  o.confidence = "sure";
  assert.throws(() => validateScoring(o, gal));
  assert.throws(() => validateScoring(null, gal));
});
test("contradictory has_person + product_only_still image is never selectable and is reported", () => {
  const o = ok();
  o.images[2] = ev(2, { has_person: true, product_only_still: true });
  assert.deepEqual(findInconsistencies(o.images), [
    { index: 2, issue: "has_person=true contradicts product_only_still=true" },
  ]);
  o.primary.index = 2;
  assert.throws(() => validateScoring(o, gal), /contradictory/);
  const s = ok();
  s.images[2] = ev(2, { has_person: true, product_only_still: true });
  s.secondary.index = 2;
  assert.throws(() => validateScoring(s, gal), /contradictory/);
});
test("inconsistent image elsewhere stays visible in diagnostics without altering model output", () => {
  const o = ok();
  o.images[2] = ev(2, { has_person: true, product_only_still: true });
  const r = validateScoring(o, gal);
  assert.equal(r.diagnostics.length, 1);
  assert.equal(r.images[2].product_only_still, true);
});
test("consistent output has empty diagnostics", () =>
  assert.deepEqual(validateScoring(ok(), gal).diagnostics, []));
test("non-array gallery rejected", () => assert.throws(() => normalizeGallery(null)));

test("isFatalApiError: stops on credit/auth errors only", async () => {
  const { isFatalApiError } = await import("../src/scoring.mjs");
  assert.equal(isFatalApiError({ status: 401, message: "x" }), true);
  assert.equal(
    isFatalApiError({ status: 400, message: "Your credit balance is too low to access the API" }),
    true,
  );
  assert.equal(isFatalApiError({ status: 500, message: "overloaded" }), false);
  assert.equal(isFatalApiError(new Error("model returned no tool_use block")), false);
});

test("limitations: a lone string is wrapped; other malformed values fail closed", () => {
  const gallery = [{ url: "u0" }];
  const ev = {
    index: 0,
    has_person: false,
    shows_full_product: true,
    is_crop_or_detail: false,
    angle: "front",
    product_only_still: true,
    notes: "",
  };
  const base = {
    images: [ev],
    primary: { index: 0, reason: "r" },
    secondary: { index: null, reason: "" },
    confidence: "high",
  };
  assert.deepEqual(validateScoring({ ...base, limitations: "no back view" }, gallery).limitations, [
    "no back view",
  ]);
  for (const bad of [undefined, null, 3, "", [1], [{ text: "x" }]])
    assert.throws(
      () => validateScoring({ ...base, limitations: bad }, gallery),
      /limitations must be string\[\]/,
    );
});
