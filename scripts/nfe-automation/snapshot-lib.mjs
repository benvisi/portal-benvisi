// Pure helpers for the NF-e Linx EAN snapshot (no I/O, no SQL) — unit-tested in
// test-snapshot-lib.mjs. The Python reader in process_nf.py must stay in
// agreement with gtin14() and the entry/status vocabulary below.

export const SCHEMA_VERSION = 1;

/** Zero-padded GTIN-14 key: UPC-A / EAN-13 / GTIN-14 spellings of one number
 *  collapse to one key. Returns null for anything that is not 8..14 digits
 *  (e.g. "SEM GTIN"). Never converts through Number — leading zeros are data. */
export function gtin14(raw) {
  const s = String(raw ?? "").trim();
  if (!/^\d{8,14}$/.test(s)) return null;
  return s.padStart(14, "0");
}

/** Every barcode spelling that could denote the same GTIN in Linx. */
export function variants(raw) {
  const k = gtin14(raw);
  if (!k) return [];
  const stripped = k.replace(/^0+/, "") || "0";
  const out = new Set([String(raw).trim()]);
  for (const n of [8, 12, 13, 14]) if (stripped.length <= n) out.add(stripped.padStart(n, "0"));
  return [...out];
}

/** Distinct valid GTIN keys found in cEAN / cEANTrib tags of an NF-e XML text. */
export function extractEans(xmlText) {
  const keys = new Set();
  const re = /<(cEAN|cEANTrib)>\s*([^<]*?)\s*<\/\1>/g;
  let m;
  while ((m = re.exec(xmlText))) {
    const k = gtin14(m[2]);
    if (k) keys.add(k);
  }
  return keys;
}

const skuKey = (r) => `${r.produto}|${r.cor}|${r.tamanho}`;

/** Collapse the Linx rows of one GTIN key into a snapshot entry.
 *  status: ok | conflict (several active SKUs) | inactive (only inactive rows)
 *        | no_label (size label blank). */
export function buildEntry(rows, verifiedAt) {
  const clean = rows.map((r) => ({
    ean: String(r.ean).trim(),
    produto: String(r.produto ?? "").trim(),
    cor: String(r.cor ?? "").trim(),
    tamanho: r.tamanho ?? null,
    label: String(r.label ?? "").trim(),
    ativo: !r.inativo,
  }));
  const active = clean.filter((r) => r.ativo);
  let status;
  if (active.length === 0) status = "inactive";
  else if (new Set(active.map(skuKey)).size > 1) status = "conflict";
  else if (!active[0].label || !active[0].produto || !active[0].cor) status = "no_label";
  else status = "ok";
  return { status, verified_at: verifiedAt, rows: clean };
}

/** Merge a fresh query result into the previous snapshot. `queried` = the keys
 *  asked about this run; `found` = Map(key -> rows[]). Keys not queried are
 *  kept untouched (last-known data) unless older than pruneDays. */
export function mergeSnapshot(prev, queried, found, nowIso, meta, pruneDays = 120) {
  const entries = { ...(prev?.entries ?? {}) };
  const notFound = { ...(prev?.not_found ?? {}) };
  for (const k of queried) {
    if (found.has(k)) {
      entries[k] = buildEntry(found.get(k), nowIso);
      delete notFound[k];
    } else {
      notFound[k] = nowIso;
      delete entries[k];
    }
  }
  const cutoff = Date.parse(nowIso) - pruneDays * 86400000;
  const keep = (ts) => Date.parse(ts) >= cutoff;
  for (const [k, e] of Object.entries(entries))
    if (!queried.has(k) && !keep(e.verified_at)) delete entries[k];
  for (const [k, ts] of Object.entries(notFound))
    if (!queried.has(k) && !keep(ts)) delete notFound[k];
  return {
    meta: {
      schema_version: SCHEMA_VERSION,
      generated_at: nowIso,
      entries_count: Object.keys(entries).length,
      not_found_count: Object.keys(notFound).length,
      queried_count: queried.size,
      ...meta,
    },
    entries,
    not_found: notFound,
  };
}

/** Structural validation before a snapshot is published. Throws on problems. */
export function validateSnapshot(s) {
  if (!s || typeof s !== "object") throw new Error("snapshot is not an object");
  if (s.meta?.schema_version !== SCHEMA_VERSION) throw new Error("bad schema_version");
  if (!Number.isFinite(Date.parse(s.meta.generated_at))) throw new Error("bad generated_at");
  if (typeof s.entries !== "object" || typeof s.not_found !== "object")
    throw new Error("missing sections");
  if (Object.keys(s.entries).length !== s.meta.entries_count)
    throw new Error("entries_count mismatch");
  if (Object.keys(s.not_found).length !== s.meta.not_found_count)
    throw new Error("not_found_count mismatch");
  for (const [k, e] of Object.entries(s.entries)) {
    if (!/^\d{14}$/.test(k)) throw new Error(`bad key ${k}`);
    if (!["ok", "conflict", "inactive", "no_label"].includes(e.status))
      throw new Error(`bad status for ${k}`);
    if (e.status === "ok" && e.rows.filter((r) => r.ativo).length < 1)
      throw new Error(`ok entry without active row ${k}`);
  }
  return s;
}
