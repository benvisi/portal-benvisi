import test from "node:test";
import assert from "node:assert/strict";
import {
  gtin14,
  variants,
  extractEans,
  buildEntry,
  mergeSnapshot,
  validateSnapshot,
} from "./snapshot-lib.mjs";

test("gtin14 keeps leading zeros and rejects non-GTIN", () => {
  assert.equal(gtin14("3617077353518"), "03617077353518");
  assert.equal(gtin14("0012345678905"), "00012345678905");
  assert.equal(gtin14("012345678905"), "00012345678905"); // UPC-A == EAN-13 with a zero
  assert.equal(gtin14("SEM GTIN"), null);
  assert.equal(gtin14(""), null);
  assert.equal(gtin14("1234567"), null);
});
test("variants include padded spellings, as strings", () => {
  const v = variants("0012345678905");
  assert.ok(
    v.includes("0012345678905") &&
      v.includes("12345678905".padStart(12, "0")) &&
      v.includes("12345678905".padStart(14, "0")),
  );
});
test("extractEans reads cEAN and cEANTrib, ignores SEM GTIN", () => {
  const x =
    "<prod><cEAN>3617077353518</cEAN><cEANTrib>SEM GTIN</cEANTrib></prod><cEAN>0123456789012</cEAN>";
  assert.deepEqual([...extractEans(x)].sort(), ["00123456789012", "03617077353518"]);
});
const R = (o = {}) => ({
  ean: "3617077353518",
  produto: "AE965-23",
  cor: "DB4Z",
  tamanho: 1,
  label: "32",
  inativo: false,
  ...o,
});
test("buildEntry statuses", () => {
  assert.equal(buildEntry([R()], "t").status, "ok");
  assert.equal(buildEntry([R({ inativo: true })], "t").status, "inactive");
  assert.equal(buildEntry([R(), R({ cor: "DCFH" })], "t").status, "conflict");
  assert.equal(buildEntry([R(), R()], "t").status, "ok"); // same SKU twice is not a conflict
  assert.equal(buildEntry([R({ label: "" })], "t").status, "no_label");
});
test("merge keeps unqueried entries, flips not_found, prunes, validates", () => {
  const t1 = "2026-12-01T00:00:00.000Z",
    t2 = "2026-12-02T00:00:00.000Z";
  const a = mergeSnapshot(
    null,
    new Set(["A".padStart(14, "0").replace("A", "1")]),
    new Map([["00000000000001", [R()]]]),
    t1,
    {},
  );
  assert.equal(a.meta.entries_count, 1);
  const b = mergeSnapshot(a, new Set(["00000000000002"]), new Map(), t2, {});
  assert.equal(b.meta.entries_count, 1);
  assert.equal(b.meta.not_found_count, 1);
  const c = mergeSnapshot(b, new Set(["00000000000001"]), new Map(), t2, {}); // now gone from Linx
  assert.equal(c.meta.entries_count, 0);
  assert.equal(c.meta.not_found_count, 2);
  const old = mergeSnapshot(a, new Set(), new Map(), "2027-06-01T00:00:00.000Z", {}, 120);
  assert.equal(old.meta.entries_count, 0); // pruned
  validateSnapshot(b);
  assert.throws(() => validateSnapshot({ ...b, meta: { ...b.meta, entries_count: 9 } }));
});
