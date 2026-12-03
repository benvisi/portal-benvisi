// Builds an isolated, in-memory Portal database: Supabase API roles, the
// clean-environment baseline (supabase/baseline) and every migration after its
// watermark, in order. PGlite runs Postgres inside this Node process; nothing
// here can reach Production, QA or any other server.

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { PGlite } from "@electric-sql/pglite";
import { citext } from "@electric-sql/pglite/contrib/citext";
import { pgcrypto } from "@electric-sql/pglite/contrib/pgcrypto";

export const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..", "..", "..");
// Must match "Last migration represented" in supabase/baseline/README.md.
export const WATERMARK = "20260927_107_fix_estoque_cor_2r3_pink_mismatch.sql";

/** psql meta-commands (\set, ...) are not SQL; comment them out. */
export const semMetaComandos = (sql) =>
  sql
    .split(/\r?\n/)
    .map((l) => (l.trimStart().startsWith("\\") ? `-- ${l}` : l))
    .join("\n");

export const lerSql = (...parts) =>
  semMetaComandos(fs.readFileSync(path.join(REPO, ...parts), "utf8"));

/**
 * A migration as executed by the harness. The Observador migration keeps its PINs
 * out of source control as placeholders and refuses to run with them; here they are
 * replaced with throwaway synthetic PINs (never real ones) so it can run.
 */
export const lerMigracao = (f) =>
  lerSql("supabase", "migrations", f)
    .replaceAll("__OBSERVADOR_PIN_BENJAMIN__", "0001")
    .replaceAll("__OBSERVADOR_PIN_DANIEL__", "0002");

export function migracoes({ exceto = [] } = {}) {
  return fs
    .readdirSync(path.join(REPO, "supabase", "migrations"))
    .filter((f) => f.endsWith(".sql") && f > WATERMARK && !exceto.includes(f))
    .sort();
}

/**
 * @param {{ exceto?: string[], substituir?: Record<string, string>, log?: (msg: string) => void }} opts
 *   substituir: migration file name -> SQL applied in its place (mutation checks).
 */
export async function criarBanco({ exceto = [], substituir = {}, log = () => {} } = {}) {
  const db = await PGlite.create({ extensions: { citext, pgcrypto } });
  // What a blank Supabase project provides before the baseline runs.
  await db.exec(`
    create role anon nologin;
    create role authenticated nologin;
    create role service_role nologin bypassrls;
    create schema extensions;
    grant usage on schema public to anon, authenticated, service_role;
  `);
  for (const f of ["00_prerequisites.sql", "10_schema_public.sql", "20_reference_data.sql"]) {
    log(`baseline ${f}`);
    await db.exec(lerSql("supabase", "baseline", f));
  }
  for (const f of migracoes({ exceto })) {
    log(`migration ${f}`);
    await db.exec(f in substituir ? semMetaComandos(substituir[f]) : lerMigracao(f));
  }
  // pg_dump output clears search_path for its session; a fresh psql session would not.
  await db.exec(`set search_path = "$user", public`);
  return db;
}
