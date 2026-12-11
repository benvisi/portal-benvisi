#!/usr/bin/env node
// Targeted, read-only refresh of the Linx EAN snapshot used by process_nf.py.
//
// It scans the pending NF-e XMLs (Incoming + the local Input workspace), asks
// Linx (dbo.PRODUTOS_BARRA, SELECT only) about exactly those EANs and merges
// the answer into a small JSON snapshot. It never exports the 1M-row table and
// is independent of the inventory sync (sync-estoque).
//
//   node scripts/nfe-automation/export-linx-snapshot.mjs [--dry-run]
//        [--scan <dir>]... [--eans-file <txt>] [--snapshot-dir <dir>] [--env-file <path>]
//
// Exit codes: 0 ok · 2 Linx/IO failure (snapshot left untouched, last-good kept)
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { gtin14, variants, extractEans, mergeSnapshot, validateSnapshot } from "./snapshot-lib.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const args = process.argv.slice(2);
const opt = (name) => {
  const r = [];
  args.forEach((a, i) => a === name && r.push(args[i + 1]));
  return r;
};
const dryRun = args.includes("--dry-run");

const DEFAULT_SCAN = [
  "C:\\Users\\benvi\\OneDrive - Benvisi Comercio de Confeccoes Ltda\\Benvisi_Automation\\Incoming",
  "C:\\Benvisi_Automation\\Input",
];
const scanDirs = opt("--scan").length
  ? opt("--scan")
  : (process.env.NFE_SCAN_DIRS?.split(";").filter(Boolean) ?? DEFAULT_SCAN);
const snapDir =
  opt("--snapshot-dir")[0] ??
  process.env.NFE_SNAPSHOT_DIR ??
  "C:\\Benvisi_Automation\\linx_snapshot";
const envFile = opt("--env-file")[0] ?? process.env.NFE_ENV_FILE ?? path.join(HERE, ".env");
const CUR = path.join(snapDir, "linx_ean_snapshot.json");
const LKG = path.join(snapDir, "linx_ean_snapshot.last-good.json");
const STATUS = path.join(snapDir, "linx_ean_snapshot.status.json");

function loadEnv(file) {
  if (!fs.existsSync(file)) return;
  for (const l of fs.readFileSync(file, "utf8").split(/\r?\n/)) {
    const m = l.match(/^\s*([A-Z_0-9]+)\s*=\s*(.*?)\s*$/);
    if (m && !(m[1] in process.env)) process.env[m[1]] = m[2].replace(/^["']|["']$/g, "");
  }
}
function atomicWrite(file, text) {
  const tmp = `${file}.tmp-${process.pid}`;
  const fd = fs.openSync(tmp, "w");
  try {
    fs.writeSync(fd, text);
    fs.fsyncSync(fd);
  } finally {
    fs.closeSync(fd);
  }
  for (let i = 0; ; i++) {
    try {
      fs.renameSync(tmp, file);
      return;
    } catch (e) {
      if (i >= 5 || !["EPERM", "EBUSY", "EACCES"].includes(e.code)) {
        fs.rmSync(tmp, { force: true });
        throw e;
      }
      Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 300);
    }
  }
}
function readJson(file) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch {
    return null;
  }
}

async function main() {
  const t0 = Date.now();
  const nowIso = new Date().toISOString();
  const needed = new Set();
  let xmlCount = 0;
  for (const d of scanDirs) {
    if (!fs.existsSync(d)) continue;
    for (const f of fs.readdirSync(d)) {
      if (!f.toLowerCase().endsWith(".xml")) continue;
      xmlCount++;
      for (const k of extractEans(fs.readFileSync(path.join(d, f), "utf8"))) needed.add(k);
    }
  }
  const extra = opt("--eans-file")[0];
  if (extra)
    for (const l of fs.readFileSync(extra, "utf8").split(/\r?\n/)) {
      const k = gtin14(l);
      if (k) needed.add(k);
    }

  let prev = readJson(CUR);
  try {
    validateSnapshot(prev);
  } catch {
    prev = readJson(LKG);
    try {
      validateSnapshot(prev);
    } catch {
      prev = null;
    }
  }

  let found = new Map();
  let sqlMs = 0;
  if (!dryRun || needed.size) {
    loadEnv(envFile);
    const req = createRequire(import.meta.url);
    let sql;
    try {
      sql = req("mssql");
    } catch {
      sql = createRequire(
        path.join(process.env.NFE_NODE_MODULES_ROOT ?? process.cwd(), "package.json"),
      )("mssql");
    }
    for (const v of ["LINX_SQL_SERVER", "LINX_SQL_DATABASE", "LINX_SQL_USER", "LINX_SQL_PASSWORD"])
      if (!process.env[v])
        throw new Error(
          `missing ${v} (create scripts/nfe-automation/.env from .env.example, or set NFE_ENV_FILE)`,
        );
    const pool = await sql.connect({
      server: process.env.LINX_SQL_SERVER,
      port: Number(process.env.LINX_SQL_PORT || 1433),
      database: process.env.LINX_SQL_DATABASE,
      user: process.env.LINX_SQL_USER,
      password: process.env.LINX_SQL_PASSWORD,
      options: {
        encrypt: /^true$/i.test(process.env.LINX_SQL_ENCRYPT || "false"),
        trustServerCertificate: true,
        readOnlyIntent: true,
      },
      connectionTimeout: 15000,
      requestTimeout: 60000,
    });
    try {
      const ts = Date.now();
      await pool.request().query("SELECT 1 AS ok"); // liveness even when nothing is pending
      const keys = [...needed];
      for (let i = 0; i < keys.length; i += 300) {
        const chunk = keys.slice(i, i + 300);
        const vs = [...new Set(chunk.flatMap(variants))];
        const rq = pool.request();
        vs.forEach((v, j) => rq.input(`p${j}`, sql.VarChar(25), v)); // VarChar: keeps the index on CODIGO_BARRA usable
        const r = await rq.query(
          `SELECT CODIGO_BARRA, RTRIM(PRODUTO) AS PRODUTO, RTRIM(COR_PRODUTO) AS COR, TAMANHO, RTRIM(GRADE) AS LABEL, INATIVO
             FROM dbo.PRODUTOS_BARRA WHERE CODIGO_BARRA IN (${vs.map((_, j) => `@p${j}`).join(",")})`,
        );
        for (const x of r.recordset) {
          const k = gtin14(x.CODIGO_BARRA);
          if (!k || !needed.has(k)) continue;
          if (!found.has(k)) found.set(k, []);
          found.get(k).push({
            ean: x.CODIGO_BARRA,
            produto: x.PRODUTO,
            cor: x.COR,
            tamanho: x.TAMANHO,
            label: x.LABEL,
            inativo: !!x.INATIVO,
          });
        }
      }
      sqlMs = Date.now() - ts;
    } finally {
      await pool.close();
    }
  }

  const snap = mergeSnapshot(prev, needed, found, nowIso, {
    source: "Linx dbo.PRODUTOS_BARRA (SELECT only, targeted by pending NF-e EANs)",
    pending_xml_files: xmlCount,
    sql_ms: sqlMs,
    tool: "export-linx-snapshot.mjs",
  });
  validateSnapshot(snap);
  const summary = {
    queried: needed.size,
    found: found.size,
    not_found: needed.size - found.size,
    entries: snap.meta.entries_count,
    xml_scanned: xmlCount,
    sql_ms: sqlMs,
    total_ms: Date.now() - t0,
  };
  if (dryRun) {
    console.log(JSON.stringify({ dryRun: true, ...summary }));
    return;
  }

  fs.mkdirSync(snapDir, { recursive: true });
  const text = JSON.stringify(snap);
  if (
    fs.existsSync(CUR) &&
    (() => {
      try {
        validateSnapshot(readJson(CUR));
        return true;
      } catch {
        return false;
      }
    })()
  )
    atomicWrite(LKG, fs.readFileSync(CUR, "utf8")); // last-known-good = previous validated current
  atomicWrite(CUR, text);
  validateSnapshot(readJson(CUR)); // read-back check
  atomicWrite(
    STATUS,
    JSON.stringify({
      ok: true,
      at: nowIso,
      sha256: crypto.createHash("sha256").update(text).digest("hex"),
      bytes: text.length,
      ...summary,
    }),
  );
  console.log(JSON.stringify({ ok: true, bytes: text.length, ...summary }));
}

main().catch((e) => {
  const msg = String(e?.message ?? e).replace(/password[^,;\s]*/gi, "password=***");
  console.error(`[export-linx-snapshot] FAILED: ${msg}`);
  try {
    if (!dryRun) {
      fs.mkdirSync(snapDir, { recursive: true });
      atomicWrite(
        STATUS,
        JSON.stringify({ ok: false, at: new Date().toISOString(), error: msg.slice(0, 500) }),
      );
    }
  } catch {}
  process.exit(2);
});
