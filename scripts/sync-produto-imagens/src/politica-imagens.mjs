// Category-aware selection policy for product images (unattended-automation
// milestone 1). Pure functions, no I/O. The AI evaluates the gallery
// (scoring.mjs); this module decides whether the proposal is safe to approve
// without a human ("auto_approve") or must go to a person ("human_review").
// It NEVER rejects: uncertainty always means human review.

export const DECISION = Object.freeze({ AUTO: "auto_approve", REVIEW: "human_review" });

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

/**
 * Which images would satisfy the category's default secondary rule.
 * { known, required, indices }: `required` means a human would expect a
 * secondary when at least one such image exists.
 */
export function secondaryOptions(category, features, images, primaryIndex) {
  const primary = images.find((i) => i.index === primaryIndex);
  const pool = images.filter((i) => i.index !== primaryIndex && isEligible(i));
  const alt = pool.filter((i) => ALT_ANGLES.includes(i.angle) && i.angle !== primary?.angle);
  const detail = pool.filter((i) => i.is_crop_or_detail === true || i.angle === "detail");
  const back = pool.filter((i) => i.angle === "back");
  const idx = (list) => list.map((i) => i.index);
  const f = features ?? {};

  let required = false;
  let indices = idx(alt);
  if (category === "sneaker" || category === "cap") {
    required = true;
  } else if (category === "accessory") {
    required = true;
    indices = idx([...alt, ...detail.filter((d) => !alt.includes(d))]);
  } else if (category === "tshirt" && f.back_print) {
    required = true;
    indices = idx(back);
  } else if (category === "polo" && f.back_neck_crocodile) {
    required = true;
    indices = idx([...back, ...detail.filter((d) => !back.includes(d))]);
  } else if (category === "pants" && f.rear_crocodile) {
    required = true;
    indices = idx(back);
  }
  if (f.distinctive_fabric) {
    // A texture close-up is also an informative secondary for any garment.
    indices = [...new Set([...indices, ...idx(detail)])];
    if (!required && detail.length > 0) required = true;
  }
  return { required, indices };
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
    const opts = secondaryOptions(category, features, images, p);
    if (s !== null) {
      const sim = byIndex.get(s);
      const pim = byIndex.get(p);
      if (!isEligible(sim)) reasons.push("secondary-not-eligible");
      else if (sim.angle === pim.angle && !(sim.is_crop_or_detail && features?.distinctive_fabric))
        reasons.push("secondary-redundant");
      else if (
        !opts.indices.includes(s) &&
        !(features === null && FEATURE_CATEGORIES.includes(category))
      )
        reasons.push("secondary-violates-category-rule");
      if (result.secondary?.rule === "none") reasons.push("secondary-without-rule");
    } else if (opts.required && opts.indices.length > 0) {
      reasons.push("informative-secondary-missing");
    }
  }

  return {
    category,
    decision: reasons.length === 0 ? DECISION.AUTO : DECISION.REVIEW,
    reasons,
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
