// Pure scoring helpers for the advisory vision scorer (Trello #10, Slice 3):
// gallery normalization, prompt/tool-schema construction and strict
// validation of the model's selections against the ORIGINAL gallery. No I/O.

export const MAX_IMAGES = 10;
// Longest edge, in pixels, of every image sent to the model (score.mjs resizes to it).
export const MAX_EDGE_PX = 768;

/** Scoring model: ANTHROPIC_SCORING_MODEL or the default. Priced in orcamento-ia.mjs. */
export const scoringModel = (env = process.env) =>
  env.ANTHROPIC_SCORING_MODEL || "claude-sonnet-5-5";

// Strict allowlist: https only, host is lacoste.com or a true subdomain.
export function assertLacosteImageUrl(url) {
  let u;
  try {
    u = new URL(url);
  } catch {
    throw new Error("invalid image url");
  }
  if (
    u.protocol !== "https:" ||
    u.username ||
    u.password ||
    !/^([a-z0-9-]+\.)*lacoste\.com$/i.test(u.hostname)
  ) {
    throw new Error("refusing non-Lacoste image host");
  }
  return u;
}

export function normalizeGallery(galleryJson) {
  if (!Array.isArray(galleryJson)) throw new Error("gallery_json is not an array");
  return galleryJson.slice(0, MAX_IMAGES).map((img, index) => {
    const raw = typeof img?.desktopUrl === "string" ? img.desktopUrl : "";
    const url = raw.startsWith("//") ? `https:${raw}` : raw;
    return {
      index,
      url,
      alt: typeof img?.alt === "string" ? img.alt : "",
      type: img?.type ?? null,
    };
  });
}

const ANGLES = [
  "front",
  "back",
  "side",
  "top",
  "three_quarter",
  "detail",
  "inside",
  "lifestyle",
  "other",
];

const slotSchema = {
  type: "object",
  additionalProperties: false,
  required: ["index", "reason"],
  properties: { index: { type: ["integer", "null"] }, reason: { type: "string" } },
};

export const SECONDARY_RULES = [
  "alternate_angle",
  "front_and_back",
  "back_neck_crocodile",
  "fabric_texture",
  "rear_view",
  "alternative_view",
  "none",
];

const FEATURE_KEYS = ["back_print", "back_neck_crocodile", "distinctive_fabric", "rear_crocodile"];

const secondarySchema = {
  type: "object",
  additionalProperties: false,
  required: ["index", "reason", "rule"],
  properties: {
    index: { type: ["integer", "null"] },
    reason: { type: "string" },
    rule: { type: "string", enum: SECONDARY_RULES },
  },
};

const featuresSchema = {
  type: "object",
  additionalProperties: false,
  required: FEATURE_KEYS,
  properties: Object.fromEntries(FEATURE_KEYS.map((k) => [k, { type: "boolean" }])),
};

export const SCORE_TOOL = {
  name: "report_gallery_scoring",
  description:
    "Report an advisory evaluation of the product image gallery. Refer to images ONLY by their 0-based index.",
  input_schema: {
    type: "object",
    additionalProperties: false,
    required: ["images", "primary", "secondary", "features", "confidence", "limitations"],
    properties: {
      images: {
        type: "array",
        items: {
          type: "object",
          additionalProperties: false,
          required: [
            "index",
            "has_person",
            "shows_full_product",
            "is_crop_or_detail",
            "angle",
            "product_only_still",
            "informative_detail",
            "notes",
          ],
          properties: {
            index: { type: "integer" },
            has_person: { type: "boolean" },
            shows_full_product: { type: "boolean" },
            is_crop_or_detail: { type: "boolean" },
            angle: { type: "string", enum: ANGLES },
            product_only_still: { type: "boolean" },
            informative_detail: { type: "boolean" },
            notes: { type: "string" },
          },
        },
      },
      primary: slotSchema,
      secondary: secondarySchema,
      features: featuresSchema,
      confidence: { type: "string", enum: ["high", "medium", "low"] },
      limitations: { type: "array", items: { type: "string" } },
    },
  },
};

// Strict variant (Anthropic "strict tool use": the API constrains the tool input to the
// schema). Differences from SCORE_TOOL, both required by the strict-schema subset:
// nullable indexes use anyOf (never a type array) and nothing else is changed. Opt-in
// through ANTHROPIC_SCORING_STRICT=1 because it has not been exercised against the live API.
const nullableIndex = { anyOf: [{ type: "integer" }, { type: "null" }] };
export function buildScoreTool({ strict = false } = {}) {
  if (!strict) return SCORE_TOOL;
  const props = SCORE_TOOL.input_schema.properties;
  const withIndex = (slot) => ({
    ...slot,
    properties: { ...slot.properties, index: nullableIndex },
  });
  return {
    ...SCORE_TOOL,
    strict: true,
    input_schema: {
      ...SCORE_TOOL.input_schema,
      properties: {
        ...props,
        primary: withIndex(props.primary),
        secondary: withIndex(props.secondary),
      },
    },
  };
}

// Output-token ceiling for one scoring call. max_tokens also covers the model's
// reasoning, and the tool input lists every image BEFORE the trailing confidence and
// limitations fields, so a ceiling that is too low cuts exactly those fields off. The
// ceiling is only a cap: billing is for tokens actually generated (a normal 6-image
// result used ~1,000). Bounded so a runaway response cannot exceed it.
export const MIN_OUTPUT_TOKENS = 4000;
export const MAX_OUTPUT_TOKENS = 8000;
export function maxOutputTokens(imageCount) {
  const n = Number.isInteger(imageCount) && imageCount > 0 ? imageCount : MAX_IMAGES;
  return Math.min(MAX_OUTPUT_TOKENS, MIN_OUTPUT_TOKENS + 250 * n);
}

// A failed scoring response, classified so diagnostics can tell a response that was cut
// off (raise the ceiling) from one that is malformed (model/schema problem).
export class ScoringResponseError extends Error {
  constructor(causa, detail, resp, maxTokens) {
    const usage = resp?.usage ?? {};
    const stopReason = resp?.stop_reason ?? null;
    super(
      `[${causa}] ${detail} (stop_reason=${stopReason}, output_tokens=${usage.output_tokens ?? "?"}/${maxTokens ?? "?"}, input_tokens=${usage.input_tokens ?? "?"})`,
    );
    this.name = "ScoringResponseError";
    this.causa = causa; // truncada | recusada | sem_ferramenta | malformada
    this.stopReason = stopReason;
    this.usage = {
      input_tokens: usage.input_tokens ?? null,
      output_tokens: usage.output_tokens ?? null,
    };
    this.maxTokens = maxTokens ?? null;
  }
}

// Turns a Messages response into a validated result or a classified error. A response
// that hit max_tokens is NEVER validated: its tool input is partial, and a partial input
// could otherwise pass validation with fields silently missing or shortened.
export function interpretScoringResponse(resp, gallery, maxTokens) {
  if (resp?.stop_reason === "max_tokens")
    throw new ScoringResponseError(
      "truncada",
      "response hit the output-token ceiling",
      resp,
      maxTokens,
    );
  if (resp?.stop_reason === "refusal")
    throw new ScoringResponseError("recusada", "model refused the request", resp, maxTokens);
  const block = resp?.content?.find((b) => b.type === "tool_use");
  if (!block)
    throw new ScoringResponseError(
      "sem_ferramenta",
      "model returned no tool_use block",
      resp,
      maxTokens,
    );
  try {
    return validateScoring(block.input, gallery);
  } catch (e) {
    throw new ScoringResponseError("malformada", e.message, resp, maxTokens);
  }
}

// Confidence is defined as certainty about product/colour identity and primary-image suitability ONLY.
// An uncertain optional secondary becomes "no secondary" plus a limitation and never lowers confidence
// (calibration 2026-12-05: 9/20 -> 18/20 auto-eligible on the same sample, US$1.01; see the README).
// Every hard eligibility rule is unchanged. SYSTEM_PROMPT_ANTERIOR is the previous text, kept as the
// control arm of calibrar-confianca.mjs.
export const SYSTEM_PROMPT = `You evaluate retail product photo galleries. You are advisory only; a human decides.
Images are labelled "Image N" (0-based). Judge by actual visual content, never by file name, alt text or type label.
Primary = the single best product-only still: no person/model, whole product visible, uncropped, clean background, ideally front or most representative view.
Secondary = optional, at most one, also with no person; never pick one merely to fill the slot, because another image exists, or because it repeats the primary view or an earlier detail. Otherwise index null, rule "none". Choose it by product category:
- Caps: prefer a three-quarter view as primary and an informative rear view as secondary (rule "alternate_angle").
- Sneakers: prefer a three-quarter view as primary and an informative rear or side view as secondary (rule "alternate_angle").
- For caps and sneakers these are preferences: when the preferred view is missing or clearly inferior (cropped, blurred, poorly lit, partly hidden), use the best other full view (side or front) as primary, or another informative angle as secondary, and say why in the reason.
- T-shirts with a back print: the back view showing the print, rule "front_and_back".
- Polos, t-shirts and other garments with a crocodile at the back of the neck: the image showing that placement (back or close-up), rule "back_neck_crocodile".
- Pants with a crocodile on the back: the rear view or the close-up of that placement, rule "rear_view".
- Other garments (shirts, polos, t-shirts, pants, shorts, knitwear...): prefer a detail close-up when it reveals crocodile or logo placement, embroidery, texture, construction or another distinctive feature, rule "fabric_texture"; it must add information the primary does not already show.
- Other accessories: an informative alternative view, rule "alternative_view".
For every image set informative_detail: true only for a close-up that reveals one of the distinctive features above; false for every other image, including close-ups that repeat what the primary shows or show nothing distinctive. Prefer index null over a doubtful, marginal or redundant secondary. When you choose null for that reason, keep rule "none" and start the limitation with "secondary:" followed by the doubt.
Set the features flags from what the gallery actually shows: back_print, back_neck_crocodile, distinctive_fabric, rear_crocodile (false when absent or unclear).
If no image qualifies as primary, set primary.index null and explain. Confidence describes ONLY how sure you are of two things: (1) the images show the product and colour named in the request, and (2) the primary is valid (no person, whole product, uncropped, product-only still, representative view). high = certain of both. medium = real doubt about either one: the gallery may show another product or another colour, the name does not match what is visible, or the primary is cropped, partly hidden or possibly not a product-only still. low = no valid primary or probably the wrong product. The secondary is optional and never changes confidence: do not lower it because the secondary choice is a judgement call, marginal or ambiguous, or because no secondary qualifies. When only the secondary is uncertain, set secondary.index null, rule "none", record the doubt in limitations and keep confidence high if (1) and (2) hold. Never invent indices. State every other uncertainty in limitations.`;

// Previous scoring instructions (until 2026-12-05). Only used as the control of the calibration experiment.
export const SYSTEM_PROMPT_ANTERIOR = `You evaluate retail product photo galleries. You are advisory only; a human decides.
Images are labelled "Image N" (0-based). Judge by actual visual content, never by file name, alt text or type label.
Primary = the single best product-only still: no person/model, whole product visible, uncropped, clean background, ideally front or most representative view.
Secondary = optional, at most one, also with no person; never pick one merely to fill the slot, because another image exists, or because it repeats the primary view or an earlier detail. Otherwise index null, rule "none". Choose it by product category:
- Caps: prefer a three-quarter view as primary and an informative rear view as secondary (rule "alternate_angle").
- Sneakers: prefer a three-quarter view as primary and an informative rear or side view as secondary (rule "alternate_angle").
- For caps and sneakers these are preferences: when the preferred view is missing or clearly inferior (cropped, blurred, poorly lit, partly hidden), use the best other full view (side or front) as primary, or another informative angle as secondary, and say why in the reason.
- T-shirts with a back print: the back view showing the print, rule "front_and_back".
- Polos, t-shirts and other garments with a crocodile at the back of the neck: the image showing that placement (back or close-up), rule "back_neck_crocodile".
- Pants with a crocodile on the back: the rear view or the close-up of that placement, rule "rear_view".
- Other garments (shirts, polos, t-shirts, pants, shorts, knitwear...): prefer a detail close-up when it reveals crocodile or logo placement, embroidery, texture, construction or another distinctive feature, rule "fabric_texture"; it must add information the primary does not already show.
- Other accessories: an informative alternative view, rule "alternative_view".
For every image set informative_detail: true only for a close-up that reveals one of the distinctive features above; false for every other image, including close-ups that repeat what the primary shows or show nothing distinctive. Prefer index null over a doubtful or redundant secondary, and say so in limitations.
Set the features flags from what the gallery actually shows: back_print, back_neck_crocodile, distinctive_fabric, rear_crocodile (false when absent or unclear).
If no image qualifies as primary, set primary.index null and explain. Never invent indices. State uncertainty in limitations and lower confidence when images are ambiguous.`;
export function buildPromptText(candidate) {
  return `Product: ${candidate.lacoste_product_name} (ref ${candidate.produto}, color ${candidate.lacoste_color_label} / ${candidate.cor_codigo}). Evaluate the gallery as a set and respond ONLY by calling the report_gallery_scoring tool.`;
}

// Contradictory model classifications (a person is visible yet the image is
// called a product-only still). Reported verbatim, never auto-corrected; such
// images are ineligible as primary/secondary (see validateScoring).
export function findInconsistencies(images) {
  return images
    .filter((im) => im.has_person === true && im.product_only_still === true)
    .map((im) => ({
      index: im.index,
      issue: "has_person=true contradicts product_only_still=true",
    }));
}

const isIdx = (v, n) => Number.isInteger(v) && v >= 0 && v < n;

// Throws on any contract violation; returns a clean result otherwise.
export function validateScoring(input, gallery) {
  const n = gallery.length;
  if (!input || typeof input !== "object") throw new Error("scoring output is not an object");
  if (!Array.isArray(input.images)) throw new Error("images must be an array");
  const seen = new Set();
  for (const im of input.images) {
    if (!isIdx(im?.index, n))
      throw new Error(`image evaluation has out-of-range index ${im?.index}`);
    if (seen.has(im.index)) throw new Error(`duplicate evaluation for index ${im.index}`);
    seen.add(im.index);
    for (const k of [
      "has_person",
      "shows_full_product",
      "is_crop_or_detail",
      "product_only_still",
    ]) {
      if (typeof im[k] !== "boolean") throw new Error(`image ${im.index}: ${k} must be boolean`);
    }
    if (!ANGLES.includes(im.angle)) throw new Error(`image ${im.index}: invalid angle`);
    if (im.informative_detail !== undefined && typeof im.informative_detail !== "boolean")
      throw new Error(`image ${im.index}: informative_detail must be boolean`);
  }
  if (seen.size !== n) throw new Error(`expected evaluations for ${n} images, got ${seen.size}`);
  for (const slot of ["primary", "secondary"]) {
    const s = input[slot];
    if (!s || typeof s.reason !== "string") throw new Error(`${slot} missing reason`);
    if (s.index !== null && !isIdx(s.index, n))
      throw new Error(`${slot}.index ${s.index} is not null or a valid gallery index`);
  }
  if (input.secondary.index !== null && input.secondary.index === input.primary.index)
    throw new Error("secondary must differ from primary");
  if (!["high", "medium", "low"].includes(input.confidence)) throw new Error("invalid confidence");
  // A lone non-empty string is the only tolerated deviation (wrapped into an array);
  // anything else is malformed and rejected (fail closed).
  if (typeof input.limitations === "string" && input.limitations.trim() !== "")
    input = { ...input, limitations: [input.limitations] };
  if (!Array.isArray(input.limitations) || input.limitations.some((l) => typeof l !== "string"))
    throw new Error(
      `limitations must be string[] (got ${Array.isArray(input.limitations) ? "array with non-strings" : typeof input.limitations})`,
    );

  let features = null;
  if (input.features !== undefined) {
    if (!input.features || FEATURE_KEYS.some((k) => typeof input.features[k] !== "boolean"))
      throw new Error("features must be an object of booleans");
    features = Object.fromEntries(FEATURE_KEYS.map((k) => [k, input.features[k]]));
  }
  const rule = input.secondary.rule ?? null;
  if (rule !== null && !SECONDARY_RULES.includes(rule)) throw new Error("invalid secondary rule");

  const byIndex = new Map(input.images.map((im) => [im.index, im]));
  for (const slot of ["primary", "secondary"]) {
    const i = input[slot].index;
    const im = i === null ? null : byIndex.get(i);
    if (im && im.has_person && im.product_only_still)
      throw new Error(
        `${slot} index ${i} has contradictory classification (has_person and product_only_still)`,
      );
    if (im && im.has_person) throw new Error(`${slot} index ${i} was itself flagged has_person`);
  }
  // Selections resolve to URLs from OUR gallery, never from model text.
  const url = (i) => (i === null ? null : gallery[i].url);
  return {
    images: [...input.images].sort((a, b) => a.index - b.index),
    primary: {
      index: input.primary.index,
      url: url(input.primary.index),
      reason: input.primary.reason,
    },
    secondary: {
      index: input.secondary.index,
      url: url(input.secondary.index),
      reason: input.secondary.reason,
      rule,
    },
    features,
    confidence: input.confidence,
    limitations: input.limitations,
    diagnostics: findInconsistencies(input.images),
  };
}

// Maps a validated scoring result to the RPC parameters. No image payloads;
// scoring_notes carries the per-image evaluation and run metadata only.
// tentativaId is the attempt id issued by iniciar_tentativa_pontuacao: the database
// (migration 20261203_001) refuses a result for an expired, superseded or completed attempt.
export function buildPersistParams(
  candidateId,
  scored,
  { model, usage, imageCount, policy, tentativaId, stopReason },
) {
  if (!tentativaId) throw new Error("buildPersistParams: tentativaId is required");
  const { result } = scored;
  return {
    p_candidato_id: candidateId,
    p_tentativa_id: tentativaId,
    p_primary_url: result.primary.url,
    p_primary_reason: result.primary.index === null ? null : result.primary.reason,
    p_secondary_url: result.secondary.url,
    p_secondary_reason: result.secondary.index === null ? null : result.secondary.reason,
    p_scoring_notes: {
      model,
      scored_at: new Date().toISOString(),
      confidence: result.confidence,
      primary_index: result.primary.index,
      secondary_index: result.secondary.index,
      no_primary_reason: result.primary.index === null ? result.primary.reason : null,
      image_count: imageCount,
      usage: {
        input_tokens: usage?.input_tokens ?? null,
        output_tokens: usage?.output_tokens ?? null,
      },
      stop_reason: stopReason ?? null,
      images: result.images,
      diagnostics: findInconsistencies(result.images),
      // Category policy (advisory only; approval is still a separate step).
      secondary_rule: result.secondary.rule ?? null,
      features: result.features ?? null,
      policy: policy ?? null,
    },
    p_limitacoes: result.limitations,
  };
}

/**
 * True for Anthropic errors that will fail every following request too
 * (authentication/permission, exhausted credits), so a run must stop at once.
 */
export function isFatalApiError(e) {
  const status = e?.status;
  if (status === 401 || status === 402 || status === 403) return true;
  return /credit balance|billing|authentication|invalid x-api-key/i.test(String(e?.message ?? ""));
}
