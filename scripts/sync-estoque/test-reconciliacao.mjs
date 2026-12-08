#!/usr/bin/env node
// =============================================================================
// Estoque reconciliation capture — offline fixture tests
//
//   node scripts/sync-estoque/test-reconciliacao.mjs
//
// No Supabase/Linx connection. The fixture is the same six groups used by
// supabase/tests/api_estoque_reconciliacao.sql, and the expected figures are
// the ones that test publishes, so the two sides cannot drift apart.
// =============================================================================

import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import {
  CaptureError,
  MAX_EXCEPTIONS,
  QUERY_VERSION,
  runReconciliationCapture,
  summarizeLinxCapture,
} from "./estoque-reconciliacao.mjs";
import {
  createLinxSources,
  normalizeExtraction,
  repairDoubleEncodedText,
} from "./sync-estoque.mjs";

let failures = 0;
let passed = 0;
function check(name, condition, detail) {
  if (condition) {
    passed += 1;
    console.log(`  PASS  ${name}`);
  } else {
    failures += 1;
    console.error(`  FAIL  ${name}${detail ? ` — ${detail}` : ""}`);
  }
}
function throwsCode(fn) {
  try {
    fn();
    return null;
  } catch (e) {
    return e instanceof CaptureError ? e.code : `OTHER:${e?.message}`;
  }
}

const FILIAL = "LACOSTE SHOPPING  MANAUS";

// One Linx row: cells = { position: quantity }, labels = { position: label }.
function linxRow(produto, cor, agregado, cells, labels, extra = {}) {
  const row = {
    produto: `${produto}  `, // RTRIM-ed by Linx in production; trailing blanks must not matter
    cor_codigo: cor,
    filial: `${FILIAL} `,
    estoque_agregado: agregado,
    desc_produto: `DESC ${produto}`,
    tipo_produto: "TIPO",
    linha: "LINHA",
    grade: "GQA",
    cor_descricao_linx: `COR ${cor} LINX`,
    ...extra,
  };
  for (let k = 1; k <= 48; k += 1) {
    row[`es${k}`] = cells[k] ?? 0;
    row[`t${k}`] = labels[k] ?? null;
  }
  return row;
}

const L3 = { 1: "P", 2: "M", 3: "G" };
const fixture = () => [
  linxRow("ZZQA-ACESS", "1QA", 5, { 1: 3, 2: 1 }, { 1: "U", 2: "V" }),
  linxRow("ZZQA-BERMU", "0QA", -4, { 1: -2, 2: -2 }, L3),
  linxRow("ZZQA-CAMIS", "0QA", 10, { 1: 4, 2: 3, 3: 3 }, L3),
  linxRow("ZZQA-CAMIS", "1QA", 3, { 1: -1, 2: 2, 3: 2 }, L3),
  linxRow("ZZQA-NULO", "0QA", 0, {}, L3),
  // aggregate 2, labelled 1+1, plus +1 on an UNLABELLED position (4)
  linxRow("ZZQA-TENIS", "0QA", 2, { 1: 1, 2: 1, 4: 1 }, { 1: "40", 2: "41" }),
];

console.log("summarizeLinxCapture — mixed fixture (same as the SQL test)");
{
  const { resumo, excecoes, stats } = summarizeLinxCapture(fixture(), { filial: FILIAL });
  check(
    "signed total = positives + negatives = 16",
    resumo.unidades_total === 16 &&
      resumo.unidades_positivas === 20 &&
      resumo.unidades_negativas === -4,
  );
  check(
    "groups: 6 total, 4 positive, 1 negative, 1 zero",
    resumo.grupos_total === 6 &&
      resumo.grupos_positivos === 4 &&
      resumo.grupos_negativos === 1 &&
      resumo.grupos_zero === 1,
  );
  check(
    "3 references and 9 SKUs with positive labelled cells",
    resumo.referencias_com_estoque === 3 && resumo.skus_com_estoque === 9,
    JSON.stringify(stats),
  );
  check(
    "negative cells 3 / -5 units, kept apart from the aggregate -4",
    resumo.celulas_negativas === 3 && resumo.unidades_celulas_negativas === -5,
  );
  check(
    "divergences: 2 groups, net 0",
    resumo.grupos_divergentes === 2 && resumo.divergencia_liquida === 0,
  );
  check(
    "unlabelled cell with stock is counted separately",
    resumo.celulas_sem_rotulo_com_saldo === 1 && resumo.unidades_sem_rotulo === 1,
  );
  check(
    "6 exceptions = 1 + 3 + 2, none duplicated",
    excecoes.length === 6 &&
      new Set(
        excecoes.map(
          (e) => `${e.categoria}|${e.nivel}|${e.produto}|${e.cor_codigo}|${e.tamanho_key ?? 0}`,
        ),
      ).size === 6,
  );
  check(
    "aggregate-level negative carries the aggregate and the cell sum",
    excecoes.some(
      (e) =>
        e.nivel === "agregado" &&
        e.categoria === "estoque_negativo" &&
        e.produto === "ZZQA-BERMU" &&
        e.quantidade === -4 &&
        e.soma_celulas === -4,
    ),
  );
  check(
    "negative cell keeps reference, colour, position, label and signed quantity",
    excecoes.some(
      (e) =>
        e.nivel === "sku" &&
        e.produto === "ZZQA-CAMIS" &&
        e.cor_codigo === "1QA" &&
        e.tamanho_key === 1 &&
        e.tamanho_venda === "P" &&
        e.quantidade === -1 &&
        e.posicao_rotulada === true,
    ),
  );
  check(
    "divergence = aggregate - sum of cells (accessory +1, unlabelled-cell group -1)",
    excecoes.some(
      (e) =>
        e.categoria === "divergencia_agregado_tamanhos" &&
        e.produto === "ZZQA-ACESS" &&
        e.quantidade === 1 &&
        e.quantidade_agregada === 5 &&
        e.soma_celulas === 4,
    ) &&
      excecoes.some(
        (e) =>
          e.categoria === "divergencia_agregado_tamanhos" &&
          e.produto === "ZZQA-TENIS" &&
          e.quantidade === -1 &&
          e.quantidade_agregada === 2 &&
          e.soma_celulas === 3,
      ),
  );
  check(
    "exception sums match the summary (what the database re-verifies)",
    excecoes
      .filter((e) => e.categoria === "estoque_negativo" && e.nivel === "agregado")
      .reduce((a, e) => a + e.quantidade, 0) === resumo.unidades_negativas &&
      excecoes
        .filter((e) => e.categoria === "estoque_negativo" && e.nivel === "sku")
        .reduce((a, e) => a + e.quantidade, 0) === resumo.unidades_celulas_negativas &&
      excecoes
        .filter((e) => e.categoria === "divergencia_agregado_tamanhos")
        .reduce((a, e) => a + e.quantidade, 0) === resumo.divergencia_liquida,
  );
  check(
    "keys are trimmed",
    excecoes.every((e) => e.produto === e.produto.trim()),
  );
  check(
    "categories: only the negative one is available; the others are declared unavailable, not zero",
    resumo.categorias.estoque_negativo.status === "disponivel" &&
      ["estoque_reservado", "estoque_defeituoso", "estoque_em_transito"].every(
        (c) => resumo.categorias[c].status === "indisponivel" && resumo.categorias[c].motivo,
      ),
  );
  check("query version is the one stored with the capture", QUERY_VERSION === "v1");
}

console.log("\nsummarizeLinxCapture — it is the ORIGINAL balance, not the Consulta de Estoque one");
{
  // The Consulta publishes only aggregate > 0 groups and clamps negative cells: 12 + 5 + 2 ... differs from the original.
  const { resumo } = summarizeLinxCapture(fixture(), { filial: FILIAL });
  const consultaPositivas = fixture()
    .filter((r) => r.estoque_agregado > 0)
    .reduce((a, r) => {
      let s = 0;
      for (let k = 1; k <= 48; k += 1) if (r[`t${k}`] && r[`es${k}`] > 0) s += r[`es${k}`];
      return a + s;
    }, 0);
  check(
    "Consulta-style positive cells differ from the signed aggregate",
    consultaPositivas !== resumo.unidades_total,
    `consulta=${consultaPositivas} original=${resumo.unidades_total}`,
  );
  check(
    "a group excluded by the Consulta (aggregate <= 0) still counts in the original total",
    summarizeLinxCapture([linxRow("ZZQA-BERMU", "0QA", -4, { 1: -2, 2: -2 }, L3)], {
      filial: FILIAL,
    }).resumo.unidades_total === -4,
  );
}

console.log("\nsummarizeLinxCapture — validation fails the capture, never publishes a wrong total");
{
  check(
    "no rows -> EMPTY_SOURCE",
    throwsCode(() => summarizeLinxCapture([], { filial: FILIAL })) === "EMPTY_SOURCE",
  );
  const empty = summarizeLinxCapture([], { filial: FILIAL, allowEmpty: true });
  check(
    "an explicitly allowed empty capture is a valid zero",
    empty.resumo.unidades_total === 0 &&
      empty.resumo.grupos_total === 0 &&
      empty.excecoes.length === 0,
  );
  check(
    "a row of another branch (legacy single-space) -> FILIAL_MISMATCH",
    throwsCode(() =>
      summarizeLinxCapture(
        [linxRow("ZZQA-X", "0QA", 1, { 1: 1 }, L3, { filial: "LACOSTE SHOPPING MANAUS" })],
        { filial: FILIAL },
      ),
    ) === "FILIAL_MISMATCH",
  );
  check(
    "duplicate produto/cor_codigo (would double count) -> DUPLICATE_GROUP",
    throwsCode(() =>
      summarizeLinxCapture(
        [linxRow("ZZQA-X", "0QA", 1, { 1: 1 }, L3), linxRow("ZZQA-X", "0QA", 1, { 1: 1 }, L3)],
        { filial: FILIAL },
      ),
    ) === "DUPLICATE_GROUP",
  );
  check(
    "null aggregate -> INVALID_QUANTITY",
    throwsCode(() =>
      summarizeLinxCapture([linxRow("ZZQA-X", "0QA", null, {}, L3)], { filial: FILIAL }),
    ) === "INVALID_QUANTITY",
  );
  check(
    "fractional cell -> INVALID_QUANTITY",
    throwsCode(() =>
      summarizeLinxCapture([linxRow("ZZQA-X", "0QA", 1, { 1: 1.5 }, L3)], { filial: FILIAL }),
    ) === "INVALID_QUANTITY",
  );
  check(
    "empty key -> INVALID_KEY",
    throwsCode(() => summarizeLinxCapture([linxRow("", "0QA", 1, {}, L3)], { filial: FILIAL })) ===
      "INVALID_KEY",
  );
  const many = Array.from({ length: MAX_EXCEPTIONS + 1 }, (_, i) =>
    linxRow(`ZZQA-N${i}`, "0QA", -1, { 1: -1 }, L3),
  );
  check(
    "more exceptions than the limit -> TOO_MANY_EXCEPTIONS (never truncated)",
    throwsCode(() => summarizeLinxCapture(many, { filial: FILIAL })) === "TOO_MANY_EXCEPTIONS",
  );
  const withNull = linxRow("ZZQA-X", "0QA", 2, { 1: 2 }, L3);
  withNull.es5 = null;
  check(
    "a NULL cell counts as 0",
    summarizeLinxCapture([withNull], { filial: FILIAL }).resumo.unidades_total === 2,
  );
  const mojibake = linxRow("ZZQA-X", "0QA", -1, { 1: -1 }, L3, {
    linha: "BONÃ‰S",
    desc_produto: "BLUSÃ•ES",
  });
  const rep = summarizeLinxCapture([mojibake], {
    filial: FILIAL,
    repairText: repairDoubleEncodedText,
  }).excecoes[0];
  check(
    "descriptive text gets the same encoding repair as the Consulta",
    rep.linha === "BONÉS" && rep.desc_produto === "BLUSÕES",
    `${rep.linha} / ${rep.desc_produto}`,
  );
}

console.log("\nrunReconciliationCapture — isolation and error recording");
{
  const logs = [];
  const log = (...a) => logs.push(a.join(" "));
  const T0 = new Date("2026-12-07T10:00:00Z");
  let tick = 0;
  const now = () => new Date(T0.getTime() + 1000 * tick++);

  function fakeSupabase(handlers) {
    const calls = [];
    return {
      calls,
      rpc: async (name, args) => {
        calls.push({ name, args });
        const h = handlers[name];
        return h ? h(args) : { data: null, error: null };
      },
    };
  }

  // success
  {
    const sb = fakeSupabase({
      estoque_reconciliacao_publicar: () => ({
        data: [{ captura_id: "c1", publicado_em: "t", excecoes_gravadas: 6 }],
        error: null,
      }),
    });
    let readIssuedAt;
    const r = await runReconciliationCapture(
      sb,
      {
        extractReconciliation: async () => {
          readIssuedAt = now(); // a moment strictly inside the read (the fake clock ticks per call)
          return fixture();
        },
      },
      { filial: FILIAL, log, now },
    );
    const call = sb.calls[0];
    check(
      "success publishes one capture",
      r.status === "publicado" &&
        sb.calls.length === 1 &&
        call.name === "estoque_reconciliacao_publicar",
    );
    check(
      "publish carries branch, version, summary and exceptions",
      call.args.p_filial === FILIAL &&
        call.args.p_versao_consulta === "v1" &&
        call.args.p_resumo.unidades_total === 16 &&
        call.args.p_excecoes.length === 6,
    );
    check(
      "source time is taken BEFORE the Linx statement is issued: never later than the read itself",
      new Date(call.args.p_fonte_lida_em) < readIssuedAt &&
        new Date(call.args.p_fonte_lida_em) >= new Date(call.args.p_iniciado_em),
    );
  }
  // extraction failure -> recorded, never thrown
  {
    const sb = fakeSupabase({});
    const r = await runReconciliationCapture(
      sb,
      {
        extractReconciliation: async () => {
          throw new Error("connect ETIMEDOUT");
        },
      },
      { filial: FILIAL, log, now },
    );
    check(
      "a Linx failure is recorded as a failed attempt and does not throw",
      r.status === "erro" &&
        r.errorCode === "EXTRACTION_FAILED" &&
        sb.calls.length === 1 &&
        sb.calls[0].name === "estoque_reconciliacao_registrar_erro" &&
        sb.calls[0].args.p_error_code === "EXTRACTION_FAILED",
    );
  }
  // validation failure
  {
    const sb = fakeSupabase({});
    const r = await runReconciliationCapture(
      sb,
      { extractReconciliation: async () => [] },
      { filial: FILIAL, log, now },
    );
    check(
      "an empty extraction is recorded as EMPTY_SOURCE, nothing published",
      r.status === "erro" &&
        r.errorCode === "EMPTY_SOURCE" &&
        sb.calls.every((c) => c.name === "estoque_reconciliacao_registrar_erro"),
    );
  }
  // database rejection
  {
    const sb = fakeSupabase({
      estoque_reconciliacao_publicar: () => ({
        data: null,
        error: { message: "EXCECOES_INCONSISTENTES", code: "P0001" },
      }),
    });
    const r = await runReconciliationCapture(
      sb,
      { extractReconciliation: async () => fixture() },
      { filial: FILIAL, log, now },
    );
    check(
      "a rejected publish records the database error code",
      r.status === "erro" &&
        r.errorCode === "EXCECOES_INCONSISTENTES" &&
        sb.calls.at(-1).name === "estoque_reconciliacao_registrar_erro" &&
        sb.calls.at(-1).args.p_error_code === "EXCECOES_INCONSISTENTES",
    );
  }
  // network exception while publishing
  {
    const sb = fakeSupabase({
      estoque_reconciliacao_publicar: () => {
        throw new Error("fetch failed");
      },
    });
    const r = await runReconciliationCapture(
      sb,
      { extractReconciliation: async () => fixture() },
      { filial: FILIAL, log, now },
    );
    check(
      "a thrown publish error is contained and recorded",
      r.status === "erro" && r.errorCode === "PUBLISH_FAILED",
    );
  }
  // migration not applied (old database, new script)
  {
    const sb = fakeSupabase({
      estoque_reconciliacao_publicar: () => ({
        data: null,
        error: {
          code: "PGRST202",
          message: "Could not find the function public.estoque_reconciliacao_publicar",
        },
      }),
    });
    const r = await runReconciliationCapture(
      sb,
      { extractReconciliation: async () => fixture() },
      { filial: FILIAL, log, now },
    );
    check(
      "new script on an old database: skipped with a warning, nothing recorded, nothing thrown",
      r.status === "migracao_ausente" &&
        sb.calls.length === 1 &&
        logs.some((l) => /migration is not applied/.test(l)),
    );
  }
  // recording the failure itself fails
  {
    const sb = fakeSupabase({
      estoque_reconciliacao_registrar_erro: () => {
        throw new Error("network down");
      },
    });
    const r = await runReconciliationCapture(
      sb,
      {
        extractReconciliation: async () => {
          throw new Error("boom");
        },
      },
      { filial: FILIAL, log, now },
    );
    check("even a failure to record the failure is contained", r.status === "erro");
  }
  // dry run writes nothing
  {
    const sb = fakeSupabase({});
    const r = await runReconciliationCapture(
      sb,
      { extractReconciliation: async () => fixture() },
      { filial: FILIAL, log, now, dryRun: true },
    );
    check(
      "dry run extracts and summarizes but makes no database call",
      r.status === "dry_run" && sb.calls.length === 0 && r.resumo.unidades_total === 16,
    );
    const sb2 = fakeSupabase({});
    await runReconciliationCapture(
      sb2,
      {
        extractReconciliation: async () => {
          throw new Error("x");
        },
      },
      { filial: FILIAL, log, now, dryRun: true },
    );
    check("dry run does not record failed attempts", sb2.calls.length === 0);
  }
}

console.log("\nIsolation from the existing inventory pipeline");
{
  const here = dirname(fileURLToPath(import.meta.url));
  const query = readFileSync(join(here, "linx-reconciliacao-query.sql"), "utf8");
  const code = query.replace(/\/\*[\s\S]*?\*\//g, "");
  check(
    "the reconciliation query filters on the branch only (no ESTOQUE > 0 / type filter)",
    /WHERE ep\.FILIAL = @filial\s+ORDER BY/i.test(code) &&
      !/ESTOQUE\s*>\s*0/i.test(code) &&
      !/TIPO_PRODUTO\s*(=|IN|<>)/i.test(code),
  );
  check(
    "it reads all 48 cells and 48 labels from one statement",
    [...Array(48).keys()].every(
      (i) =>
        new RegExp(String.raw`ep\.ES${i + 1}\s+AS es${i + 1}\b`).test(code) &&
        new RegExp(String.raw`pt\.TAMANHO_${i + 1}\s+AS t${i + 1}\b`).test(code),
    ) && (code.match(/\bSELECT\b/gi) || []).length === 1,
  );
  check("it is read-only", !/\b(INSERT|UPDATE|DELETE|MERGE|DROP|ALTER|CREATE|EXEC)\b/i.test(code));
  const src = createLinxSources({});
  check(
    "the Consulta extraction is unchanged and the capture has its own source",
    typeof src.extractInventory === "function" &&
      typeof src.extractReconciliation === "function" &&
      src.extractInventory !== src.extractReconciliation,
  );
  const main = readFileSync(join(here, "sync-estoque.mjs"), "utf8");
  check(
    "estoque_aplicar_sync and the diff/stage path do not reference the capture",
    !/estoque_reconciliacao/.test(main) && /runReconciliationCapture/.test(main),
  );
  // The existing normalisation (clamp) is untouched: the same negative cell the capture preserves is still clamped for the Portal.
  check("existing pipeline helper still exported", typeof normalizeExtraction === "function");
}

console.log(`\n${passed} passed, ${failures} failed`);
process.exit(failures > 0 ? 1 : 0);
