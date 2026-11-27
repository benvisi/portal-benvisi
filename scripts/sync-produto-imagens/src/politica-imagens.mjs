// Category-aware selection policy for product images (unattended-automation
// milestone 1). Pure functions, no I/O. The AI evaluates the gallery
// (scoring.mjs); this module decides whether the proposal is safe to approve
// without a human ("auto_approve") or must go to a person ("human_review").
// It NEVER rejects: uncertainty always means human review.

export const DECISION = Object.freeze({ AUTO: "auto_approve", REVIEW: "human_review" });

// Stored with every verdict (scoring_notes.policy.version) so production shadow
// results can be measured per policy version.
export const POLICY_VERSION = "2026-11-27";

const strip = (s) =>
  String(s ?? "")
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "")
    .toLowerCase();

/** Category from the Lacoste product name (deterministic, no AI involved). */
export function classifyCategory(productName) {
  const n = strip(productName);
  if (/\b(tenis|sneaker|chuteira)s?\b/.test(n)) return "sneaker";
  if (/\b(bone|viseira|chapeu|gorro)s?\b/.test(n)) return "cap";
  if (/\bpolo\b/.test(n)) return "polo";
  if (/\b(camiseta|t-?shirt|regata)s?\b/.test(n)) return "tshirt";
  // Bottoms share the rear-view / back-crocodile rule.
  if (/\b(calca|jeans|jogger|bermuda|short|calcao|saia|legging)s?\b/.test(n)) return "pants";
  if (/\bcamisa\b/.test(n)) return "shirt";
  if (
    /\b(bolsa|mochila|cinto|carteira|meia|chinelo|oculos|necessaire|pochete|mala|cueca|perfume|munhequeira|porta-cartoes|cachecol|luva|gravata|sandalia|pantufa)s?\b/.test(
      n,
    )
  )
    return "accessory";
  return "other";
}

// Categories whose secondary rule depends on visual features the AI must report.
const FEATURE_CATEGORIES = ["tshirt", "polo", "pants", "shirt", "other"];

// Full views that can represent a cap or sneaker as the primary image.
const REPRESENTATIVE_PRIMARY = ["three_quarter", "side", "front"];

// Angles that are a materially different view of the product.
const ALT_ANGLES = ["back", "side", "top", "three_quarter", "inside"];

// Mirrors the database rule produto_imagem_elegivel: no person, product-only still.
const isEligible = (im) => !!im && im.has_person === false && im.product_only_still === true;

// A detail close-up is a legitimate secondary only for the texture/crocodile
// rules; a full-product view is required as the primary.
const isPrimaryEligible = (im) =>
  !!im &&
  im.has_person === false &&
  im.product_only_still === true &&
  im.shows_full_product === true &&
  im.is_crop_or_detail === false;

const GARMENTS = ["polo", "tshirt", "shirt", "pants", "other"];

/**
 * Which images would satisfy the category's default secondary rule.
 * { required, indices, expected }:
 *  - indices:  every image that is an acceptable secondary;
 *  - expected: the subset a human would normally pick; when it is non-empty,
 *    omitting a secondary or choosing outside it goes to human review.
 * Caps and sneakers: any informative alternative angle (the rear view is preferred,
 * which is advisory only). Garments: an informative detail close-up (crocodile/
 * logo placement, embroidery, texture, construction) plus the specific back-print,
 * back-neck-crocodile and rear-crocodile rules. A close-up counts as informative
 * unless the model explicitly marked it informative_detail=false (an explicit
 * judgement is needed to skip it). Nothing is required merely because another
 * gallery image exists.
 */
export function secondaryOptions(
  category,
  features,
  images,
  primaryIndex,
  { assumeInformative = true } = {},
) {
  const primary = images.find((i) => i.index === primaryIndex);
  const pool = images.filter((i) => i.index !== primaryIndex && isEligible(i));
  const alt = pool.filter((i) => ALT_ANGLES.includes(i.angle) && i.angle !== primary?.angle);
  const detail = pool.filter((i) => i.is_crop_or_detail === true || i.angle === "detail");
  const informative = detail.filter(
    (i) =>
      i.informative_detail === true || (assumeInformative && i.informative_detail === undefined),
  );
  const back = pool.filter((i) => i.angle === "back");
  const idx = (list) => [...new Set(list.map((i) => i.index))];
  const f = features ?? {};

  let expected = [];
  let acceptable = idx(alt);
  if (category === "cap" || category === "sneaker") {
    expected = acceptable;
  } else if (category === "accessory") {
    acceptable = idx([...alt, ...detail]);
    expected = acceptable;
  } else if (GARMENTS.includes(category)) {
    const rule = [...informative];
    if (category === "tshirt" && f.back_print) rule.push(...back);
    // Back-neck crocodile: polos, t-shirts and any other garment that has one.
    if (category !== "pants" && f.back_neck_crocodile) rule.push(...back, ...detail);
    if (category === "pants" && f.rear_crocodile) rule.push(...back, ...detail);
    if (f.distinctive_fabric) rule.push(...detail);
    expected = idx(rule);
    acceptable = expected.length > 0 ? expected : idx(alt);
  }
  return { required: expected.length > 0, indices: acceptable, expected };
}

/**
 * Decide whether a validated scoring result may be approved automatically.
 * `result` has the validateScoring shape. With `requireFeatures: false`
 * (historical replay of scores made before features existed) the
 * feature-dependent rules are skipped instead of forcing human review.
 */
export function avaliarPolitica(result, productName, { requireFeatures = true } = {}) {
  const category = classifyCategory(productName);
  const reasons = [];
  const advisories = []; // non-blocking, for audit
  const images = result.images ?? [];
  const byIndex = new Map(images.map((i) => [i.index, i]));
  const features = result.features ?? null;
  const p = result.primary?.index ?? null;
  const s = result.secondary?.index ?? null;

  if (result.confidence !== "high") reasons.push("confidence-not-high");

  if (p === null) reasons.push("no-primary");
  else if (!isPrimaryEligible(byIndex.get(p))) reasons.push("primary-not-eligible");

  const flagged = new Set((result.diagnostics ?? []).map((d) => d.index));
  if ((p !== null && flagged.has(p)) || (s !== null && flagged.has(s)))
    reasons.push("inconsistent-classification");

  if (requireFeatures && features === null) reasons.push("features-missing");

  if (p !== null && byIndex.has(p)) {
    const pim = byIndex.get(p);
    // Caps and sneakers (owner decision): three-quarter primary and rear secondary are
    // PREFERENCES. Another representative full view (side, front) is acceptable, so it is
    // only recorded as an advisory; a non-representative primary (back, top, inside...)
    // is a quality problem and goes to human review.
    if (category === "cap" || category === "sneaker") {
      if (!REPRESENTATIVE_PRIMARY.includes(pim.angle))
        reasons.push("primary-view-not-representative");
      else if (
        pim.angle !== "three_quarter" &&
        images.some((i) => i.index !== p && isPrimaryEligible(i) && i.angle === "three_quarter")
      )
        advisories.push("preferred-primary-view-not-used");
      if (
        s !== null &&
        byIndex.get(s)?.angle !== "back" &&
        images.some((i) => i.index !== p && isEligible(i) && i.angle === "back")
      )
        advisories.push("preferred-secondary-view-not-used");
    }

    const opts = secondaryOptions(category, features, images, p, {
      assumeInformative: requireFeatures,
    });
    if (s !== null) {
      const sim = byIndex.get(s);
      if (!isEligible(sim)) reasons.push("secondary-not-eligible");
      else if (
        sim.angle === pim.angle ||
        (sim.informative_detail === false && (sim.is_crop_or_detail || sim.angle === "detail"))
      )
        reasons.push("secondary-redundant");
      else if (
        !opts.indices.includes(s) &&
        !(features === null && FEATURE_CATEGORIES.includes(category))
      )
        reasons.push("secondary-violates-category-rule");
      else if (opts.expected.length > 0 && !opts.expected.includes(s))
        reasons.push("secondary-not-preferred");
      if (result.secondary?.rule === "none") reasons.push("secondary-without-rule");
    } else if (opts.required) {
      reasons.push("informative-secondary-missing");
    }
  }

  return {
    category,
    version: POLICY_VERSION,
    decision: reasons.length === 0 ? DECISION.AUTO : DECISION.REVIEW,
    reasons,
    advisories,
    // Routine approvals leave the internal observation blank.
    observacao: null,
  };
}

/** Rebuilds a result from persisted scoring_notes (scores made before features existed). */
export function resultFromNotes(notes) {
  if (!notes || !Array.isArray(notes.images)) return null;
  return {
    images: notes.images,
    primary: { index: notes.primary_index ?? null },
    secondary: { index: notes.secondary_index ?? null, rule: notes.secondary_rule ?? null },
    confidence: notes.confidence,
    diagnostics: notes.diagnostics ?? [],
    features: notes.features ?? null,
  };
}

/**
 * Compares the policy's verdict on a stored score with what the human did.
 * Returns { policy, humanOutcome } where humanOutcome is
 * "as-proposed" | "changed" | "rejected" | "pending".
 */
export function compararComHumano(row) {
  const result = resultFromNotes(row.scoring_notes);
  if (!result) return null;
  const policy = avaliarPolitica(result, row.lacoste_product_name, { requireFeatures: false });
  let humanOutcome = "pending";
  const diff = {
    primary: row.final_primary_url !== row.primary_candidate_url,
    secondary: (row.final_secondary_url ?? null) !== (row.secondary_candidate_url ?? null),
  };
  if (row.status === "rejeitado") humanOutcome = "rejected";
  else if (row.status === "aprovado") {
    const same =
      row.final_primary_url === row.primary_candidate_url &&
      (row.final_secondary_url ?? null) === (row.secondary_candidate_url ?? null);
    humanOutcome = same ? "as-proposed" : "changed";
  }
  const ai = row.secondary_candidate_url ?? null;
  const human = row.final_secondary_url ?? null;
  const secondaryChange = !diff.secondary
    ? null
    : ai === null
      ? "human-added"
      : human === null
        ? "human-removed"
        : "human-swapped";
  return { policy, humanOutcome, diff, secondaryChange };
}
