// Runs supabase/tests/*.sql against a freshly built isolated database each.
//
//   cd supabase/tests/harness; npm install   (once; run inside this folder)
//   npm test                                  (all files)
//   node run.mjs <file.sql> ...
//
// Two test styles exist: a DO block that ends by raising
// 'ALL_TESTS_PASSED_ROLLBACK' (any other error is a failure), and
// begin; ... assert ...; rollback; (completing without error is a pass).

import fs from "node:fs";
import path from "node:path";
import { REPO, criarBanco, semMetaComandos } from "./db.mjs";

const MARKER = "ALL_TESTS_PASSED_ROLLBACK";

const arquivos = process.argv.slice(2).length
  ? process.argv.slice(2).map((f) => path.resolve(f))
  : fs
      .readdirSync(path.join(REPO, "supabase", "tests"))
      .filter((f) => f.endsWith(".sql"))
      .sort()
      .map((f) => path.join(REPO, "supabase", "tests", f));

let falhas = 0;
for (const arquivo of arquivos) {
  const sql = fs.readFileSync(arquivo, "utf8");
  const usaMarcador = sql.includes(MARKER);
  const db = await criarBanco();
  let resultado;
  try {
    await db.exec(semMetaComandos(sql));
    resultado = usaMarcador ? `FAIL: terminou sem ${MARKER}` : "ok";
  } catch (e) {
    const msg = String(e.message).split("\n")[0];
    resultado = usaMarcador && msg === MARKER ? "ok" : `FAIL: ${msg}`;
  }
  await db.close();
  if (resultado !== "ok") falhas += 1;
  console.log(
    `${resultado === "ok" ? "ok  " : "FAIL"} ${path.basename(arquivo)}${resultado === "ok" ? "" : ` — ${resultado}`}`,
  );
}
console.log(`${arquivos.length - falhas}/${arquivos.length} SQL test file(s) passed`);
process.exitCode = falhas ? 1 : 0;
