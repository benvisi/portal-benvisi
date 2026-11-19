// Pure helpers for the targeted rescore calibration (no I/O): stratified sample
// selection from reviewed candidates and comparison of a NEW score against the
// human decision. Used by calibrar-amostra.mjs.

import { classifyCategory, avaliarPolitica, compararComHumano } from "./politica-imagens.mjs";
import { normalizeGallery } from "./scoring.mjs";

export const MAX_SAMPLE = 20; // paid-call ceiling authorised for this calibration

const angleOfUrl = (row, url) => {
  if (!url) return "none";
  const idx = normalizeGallery(row.gallery_json).findIndex((g) => g.url === url);
  return row.scoring_notes?.images?.find((i) => i.index === idx)?.angle ?? "unknown";
};

/** Adds category, the human's secondary kind and whether the human changed the AI's secondary. */
export function enriquecer(row) {
  const cmp = compararComHumano(row);
  return {
    row,
    key: `${row.produto}:${row.cor_codigo}`,
    category: classifyCategory(row.lacoste_product_name),
    secondaryKind: angleOfUrl(row, row.final_secondary_url),
    interesting: !!cmp && (cmp.diff.secondary || cmp.humanOutcome === "rejected"),
  };
}

/**
 * Deterministic stratified sample: round-robin over categories, in each pick
 * the "interesting" cases (human added/removed/swapped the secondary, or rejected)
 * first, preferring a secondary kind not yet covered in that category.
 */
export function escolherAmostra(rows, n) {
  if (n > MAX_SAMPLE) throw new Error(`sample size is capped at ${MAX_SAMPLE}, got ${n}`);
  const byCat = new Map();
  for (const e of rows.map(enriquecer)) {
    if (!byCat.has(e.category)) byCat.set(e.category, []);
    byCat.get(e.category).push(e);
  }
  const cats = [...byCat.keys()].sort();
  for (const c of cats)
    byCat
      .get(c)
      .sort((a, b) => Number(b.interesting) - Number(a.interesting) || a.key.localeCompare(b.key));
  const covered = new Map(cats.map((c) => [c, new Set()]));
  const picked = [];
  while (picked.length < n && cats.some((c) => byCat.get(c).length > 0)) {
    for (const c of cats) {
      const pool = byCat.get(c);
      if (pool.length === 0 || picked.length >= n) continue;
      let i = pool.findIndex((e) => e.interesting && !covered.get(c).has(e.secondaryKind));
      if (i === -1) i = pool.findIndex((e) => !covered.get(c).has(e.secondaryKind));
      if (i === -1) i = 0;
      const [e] = pool.splice(i, 1);
      covered.get(c).add(e.secondaryKind);
      picked.push(e);
    }
  }
  return picked;
}

const GARMENT_CATS = ["polo", "tshirt", "shirt", "pants", "other"];
const eligibleCount = (row) =>
  (row.scoring_notes?.images ?? []).filter(
    (i) => i.has_person === false && i.product_only_still === true,
  ).length;

/** Keys of the first-sample items that disagreed with the human or were auto-approved wrongly. */
export function chavesParaRepetir(items) {
  return items
    .filter(
      (i) =>
        !i.comparison.primaryAgree ||
        ["different", "missing", "extra"].includes(i.comparison.secondary) ||
        i.comparison.wrongAuto,
    )
    .map((i) => i.key);
}

/**
 * Second sample: the previous disagreements (repeats) first, then NEW candidates
 * (not in the baseline) from targeted buckets: caps whose primary a human changed,
 * garments where the human picked a detail or the back view, sneakers where the human
 * picked the back view, and legitimate single-image galleries. Deterministic.
 */
export function escolherAmostra2(rows, n, { repeatKeys, baselineKeys }) {
  if (n > MAX_SAMPLE) throw new Error(`sample size is capped at ${MAX_SAMPLE}, got ${n}`);
  const all = rows.map(enriquecer);
  const picked = [];
  const used = new Set();
  const take = (e, cohort) => {
    if (picked.length >= n || used.has(e.key)) return;
    used.add(e.key);
    picked.push({ ...e, cohort });
  };
  const byKey = new Map(all.map((e) => [e.key, e]));
  for (const k of [...repeatKeys].sort()) if (byKey.has(k)) take(byKey.get(k), "repeat");

  const fresh = all
    .filter((e) => !baselineKeys.has(e.key))
    .sort((a, b) => a.key.localeCompare(b.key));
  const polish = (e) => e.row.final_primary_url !== e.row.primary_candidate_url;
  const buckets = [
    [3, (e) => e.category === "cap" && polish(e)],
    [1, (e) => e.category === "polo" && e.secondaryKind === "detail"],
    [1, (e) => e.category === "tshirt" && e.secondaryKind === "detail"],
    [1, (e) => e.category === "shirt" && e.secondaryKind === "detail"],
    [2, (e) => GARMENT_CATS.includes(e.category) && e.secondaryKind === "back"],
    [2, (e) => e.category === "sneaker" && e.secondaryKind === "back"],
    [2, (e) => e.secondaryKind === "none" && eligibleCount(e.row) <= 1],
  ];
  for (const [count, pred] of buckets) {
    let got = 0;
    for (const e of fresh) {
      if (got >= count || picked.length >= n) break;
      if (!used.has(e.key) && pred(e)) {
        take(e, "new");
        got += 1;
      }
    }
  }
  if (picked.length < n) {
    const rest = escolherAmostra(
      fresh.filter((e) => !used.has(e.key)).map((e) => e.row),
      Math.min(MAX_SAMPLE, n - picked.length),
    );
    for (const e of rest) take(e, "new");
  }
  return picked;
}

/** Compares a fresh scoring result (validateScoring shape) with the human's decision. */
export function compararNovo(row, result) {
  const human = row.final_secondary_url ?? null;
  const nw = result.secondary.url ?? null;
  const secondary =
    human === null && nw === null
      ? "both-none"
      : human === nw
        ? "match"
        : human && !nw
          ? "missing"
          : !human && nw
            ? "extra"
            : "different";
  const imgs = new Map(result.images.map((i) => [i.index, i]));
  const redundant =
    result.secondary.index !== null &&
    imgs.get(result.secondary.index)?.angle === imgs.get(result.primary.index)?.angle;
  const policy = avaliarPolitica(result, row.lacoste_product_name);
  const primaryAgree = result.primary.url === row.final_primary_url;
  const ok = primaryAgree && (secondary === "match" || secondary === "both-none");
  return {
    primaryAgree,
    secondary,
    redundant,
    policy,
    wrongAuto: policy.decision === "auto_approve" && (row.status === "rejeitado" || !ok),
    humanRejected: row.status === "rejeitado",
  };
}

export function resumirAmostra(items) {
  const out = {
    n: items.length,
    primaryAgree: 0,
    secondary: {},
    redundant: 0,
    auto: 0,
    wrongAuto: [],
    byCategory: {},
    byFeature: {},
    tokens: { input: 0, output: 0 },
  };
  for (const it of items) {
    const c = it.comparison;
    if (c.primaryAgree) out.primaryAgree += 1;
    out.secondary[c.secondary] = (out.secondary[c.secondary] ?? 0) + 1;
    if (c.redundant) out.redundant += 1;
    if (c.policy.decision === "auto_approve") out.auto += 1;
    if (c.wrongAuto) out.wrongAuto.push(it.key);
    const cat = (out.byCategory[it.category] ??= { n: 0, primary: 0, secondaryOk: 0, auto: 0 });
    cat.n += 1;
    if (c.primaryAgree) cat.primary += 1;
    if (c.secondary === "match" || c.secondary === "both-none") cat.secondaryOk += 1;
    if (c.policy.decision === "auto_approve") cat.auto += 1;
    for (const [f, on] of Object.entries(it.features ?? {})) {
      if (!on) continue;
      const b = (out.byFeature[f] ??= { n: 0, secondaryOk: 0 });
      b.n += 1;
      if (c.secondary === "match" || c.secondary === "both-none") b.secondaryOk += 1;
    }
    out.tokens.input += it.usage?.input_tokens ?? 0;
    out.tokens.output += it.usage?.output_tokens ?? 0;
  }
  return out;
}

// Anthropic list price for the scoring model (claude-sonnet-5-5), USD per million tokens.
export const PRICE_PER_MTOK = { input: 2, output: 10 };
export const custoEstimado = (t) =>
  (t.input * PRICE_PER_MTOK.input + t.output * PRICE_PER_MTOK.output) / 1_000_000;
