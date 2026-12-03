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
/** How the AI's secondary compares with the human's final secondary. */
export function compararSecundaria(humanUrl, aiUrl) {
  const human = humanUrl ?? null;
  const nw = aiUrl ?? null;
  if (human === null && nw === null) return "both-none";
  if (human === nw) return "match";
  if (human && !nw) return "missing";
  if (!human && nw) return "extra";
  return "different";
}

export function compararNovo(row, result) {
  const secondary = compararSecundaria(row.final_secondary_url, result.secondary.url);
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

// --- Disagreement framework (owner decision) -----------------------------------
// critical: eligibility violated (person, not product-only, cropped primary, or a
//           candidate the human rejected); material: missing/redundant secondary or a
//           clearly inferior primary view; acceptable: a different but equally useful
//           eligible view or detail. Exact agreement is reported separately.

export const CLASSE = Object.freeze({
  AGREE: "agree",
  ACCEPTABLE: "acceptable-variation",
  MATERIAL: "material-quality-error",
  CRITICAL: "critical-eligibility-error",
});
const RANK = [CLASSE.AGREE, CLASSE.ACCEPTABLE, CLASSE.MATERIAL, CLASSE.CRITICAL];
const REPRESENTATIVE = ["three_quarter", "side", "front"];

/**
 * Classifies one rescored item against the human decision. `item.images` (the
 * new run's per-image labels) is used when saved; otherwise the historical labels
 * stored with the candidate are the evidence (model labels, not human-verified).
 */
export function classificarDivergencia(row, item) {
  const gallery = normalizeGallery(row.gallery_json);
  const ix = (u) => (u ? gallery.findIndex((g) => g.url === u) : null);
  const evals = item.images ?? row.scoring_notes?.images ?? [];
  const ev = (i) => evals.find((e) => e.index === i);
  const findings = [];
  const add = (cls, why) => findings.push({ cls, why });

  const np = ix(item.newPrimaryUrl);
  const ns = ix(item.newSecondaryUrl);
  const hp = ix(row.final_primary_url);
  const pe = np === null || np < 0 ? null : ev(np);
  const se = ns === null || ns < 0 ? null : ev(ns);

  if (row.status === "rejeitado") add(CLASSE.CRITICAL, "human-rejected-candidate");
  if (!pe) add(CLASSE.MATERIAL, "no-primary");
  else if (pe.has_person !== false || pe.product_only_still !== true)
    add(CLASSE.CRITICAL, "primary-person-or-not-product-only");
  else if (pe.shows_full_product === false || pe.is_crop_or_detail === true)
    add(CLASSE.CRITICAL, "primary-cropped");
  if (se && (se.has_person !== false || se.product_only_still !== true))
    add(CLASSE.CRITICAL, "secondary-person-or-not-product-only");

  if (pe && hp !== null && hp >= 0 && np !== hp) {
    if (REPRESENTATIVE.includes(pe.angle))
      add(CLASSE.ACCEPTABLE, "different-representative-primary");
    else add(CLASSE.MATERIAL, `inferior-primary-view(${pe.angle})`);
  }

  const sec = item.comparison?.secondary;
  const hs = ix(row.final_secondary_url);
  const he = hs === null || hs < 0 ? null : ev(hs);
  const f = item.features ?? {};
  // Owner decision: omitting a plain or redundant rear view is acceptable for garments
  // (not when it carries a back print, back-neck or rear crocodile).
  const plainRear =
    he?.angle === "back" &&
    !["cap", "sneaker"].includes(classifyCategory(row.lacoste_product_name)) &&
    !f.back_print &&
    !f.back_neck_crocodile &&
    !f.rear_crocodile;
  if (sec === "missing" && plainRear) add(CLASSE.ACCEPTABLE, "omitted-plain-rear");
  else if (sec === "missing") add(CLASSE.MATERIAL, "omitted-secondary-the-human-used");
  else if (sec === "extra" || sec === "different") {
    const redundant =
      se &&
      pe &&
      ((se.angle === pe.angle && se.is_crop_or_detail !== true) || se.informative_detail === false);
    if (redundant) add(CLASSE.MATERIAL, "redundant-secondary");
    else
      add(
        CLASSE.ACCEPTABLE,
        sec === "extra" ? "added-informative-secondary" : "different-informative-secondary",
      );
  }

  const cls = findings.reduce(
    (worst, f) => (RANK.indexOf(f.cls) > RANK.indexOf(worst) ? f.cls : worst),
    CLASSE.AGREE,
  );
  return { cls, findings: findings.map((f) => `${f.cls}:${f.why}`) };
}

/**
 * Re-runs the CURRENT policy on a saved item. Exact when the item saved its own
 * per-image labels; approximate (historical labels) otherwise.
 */
export function decisaoAtual(row, item) {
  const gallery = normalizeGallery(row.gallery_json);
  const ix = (u) => (u ? gallery.findIndex((g) => g.url === u) : -1);
  const images = item.images ?? row.scoring_notes?.images ?? [];
  const p = ix(item.newPrimaryUrl);
  const s = ix(item.newSecondaryUrl);
  const result = {
    images,
    primary: { index: p >= 0 ? p : null },
    secondary: { index: s >= 0 ? s : null, rule: item.rule ?? null },
    confidence: item.confidence,
    diagnostics: item.diagnostics ?? [],
    features: item.features ?? null,
  };
  return { ...avaliarPolitica(result, row.lacoste_product_name), exact: !!item.images };
}

export function resumirClasses(entries) {
  const out = { n: entries.length, auto: 0, byClassAuto: {}, byClassAll: {}, exactAgree: 0 };
  for (const e of entries) {
    out.byClassAll[e.cls] = (out.byClassAll[e.cls] ?? 0) + 1;
    if (e.cls === CLASSE.AGREE) out.exactAgree += 1;
    if (e.decision === "auto_approve") {
      out.auto += 1;
      out.byClassAuto[e.cls] = (out.byClassAuto[e.cls] ?? 0) + 1;
    }
  }
  return out;
}

// --- Production shadow mode ----------------------------------------------------

/** Builds a comparable item from a candidate scored in production (scoring_notes). */
export function itemDeSombra(row) {
  const n = row.scoring_notes ?? {};
  return {
    key: `${row.produto}:${row.cor_codigo}`,
    category: n.policy?.category ?? classifyCategory(row.lacoste_product_name),
    newPrimaryUrl: row.primary_candidate_url,
    newSecondaryUrl: row.secondary_candidate_url,
    images: n.images,
    diagnostics: n.diagnostics ?? [],
    features: n.features ?? null,
    rule: n.secondary_rule ?? null,
    confidence: n.confidence,
    storedDecision: n.policy?.decision ?? null,
    comparison: {
      secondary: compararSecundaria(row.final_secondary_url, row.secondary_candidate_url),
    },
  };
}

/** Scoring failures from worker logs: image download, malformed model output, API, other. */
export function classificarErroScore(message) {
  const m = String(message ?? "");
  if (/page\.goto|image http|image too large|ERR_|net::/i.test(m)) return "image-download";
  if (/credit|billing|authentication|x-api-key|permission/i.test(m)) return "api-fatal";
  if (
    /must be|missing reason|invalid|no tool_use|expected evaluations|out-of-range|duplicate|contradictory|flagged has_person|must differ|not null or a valid/i.test(
      m,
    )
  )
    return "malformed-response";
  return "other";
}
