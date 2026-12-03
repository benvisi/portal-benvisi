// Runs every NN_*.mjs scenario file against the disposable PostgreSQL server in
// CONCURRENCY_PG_URL. Each file exports `cenarios` (see lib.mjs). Exit code 1 on any failure.
//
//   node run.mjs                      all files
//   node run.mjs 03_leases_pontuacao  files whose name contains the argument

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { executarCenarios } from "./lib.mjs";

const dir = path.dirname(fileURLToPath(import.meta.url));
const filtros = process.argv.slice(2);
const arquivos = fs
  .readdirSync(dir)
  .filter(
    (f) => /^\d\d_.*\.mjs$/.test(f) && (!filtros.length || filtros.some((x) => f.includes(x))),
  )
  .sort();

let falhas = 0;
for (const f of arquivos) {
  const { cenarios } = await import(pathToFileURL(path.join(dir, f)).href);
  falhas += await executarCenarios(f, cenarios);
}
console.log(falhas ? `${falhas} scenario(s) FAILED` : "all concurrency scenarios passed");
process.exit(falhas ? 1 : 0);
