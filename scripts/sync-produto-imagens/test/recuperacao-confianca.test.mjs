import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";

import {
  LIMITE_MAXIMO,
  LIMITE_PADRAO,
  PAGINA,
  motivoDeExclusao,
  selecionar,
  temPreocupacao,
  validarLimite,
} from "../src/recuperacao-confianca.mjs";
import { parseArgs } from "../src/recuperar-confianca.mjs";

const raiz = new URL("../", import.meta.url);
const ler = (rel) => fs.readFileSync(new URL(rel, raiz), "utf8");

const row = (id, over = {}) => ({
  id,
  produto: `P${id}`,
  cor_codigo: "001",
  status: "pendente",
  exige_aprovacao_humana: false,
  verification_ok: true,
  lacoste_pid: `P${id}`,
  lacoste_color_id: "001",
  lacoste_product_name: "Polo Slim Fit",
  scoring_notes: {
    confidence: "medium",
    policy: { decision: "human_review", reasons: ["confidence-not-high"] },
  },
  limitacoes: ["Choosing the secondary is a judgement call."],
  ...over,
});

const notes = (confidence, decision, reasons) => ({
  scoring_notes: { confidence, policy: { decision, reasons } },
});

test("offers a pending medium-confidence candidate stopped only by confidence-not-high", () => {
  assert.equal(motivoDeExclusao(row(1)), null);
});

test("never offers human review, other reasons, low/high confidence or unverified identity", () => {
  const casos = {
    nao_pendente: row(1, { status: "aprovado" }),
    revisao_humana_exigida: row(2, { exige_aprovacao_humana: true }),
    identidade_nao_verificada: row(3, { verification_ok: false }),
    nao_e_somente_confianca: [
      row(4, notes("medium", "human_review", ["confidence-not-high", "secondary-redundant"])),
      row(5, notes("low", "human_review", ["confidence-not-high"])),
      row(6, notes("high", "auto_approve", [])),
      row(7, notes("medium", "human_review", ["primary-not-eligible"])),
      row(8, { scoring_notes: null }),
    ],
  };
  for (const [motivo, r] of Object.entries(casos))
    for (const x of [r].flat()) assert.equal(motivoDeExclusao(x), motivo, JSON.stringify(x.id));
  assert.equal(
    motivoDeExclusao(row(9, { lacoste_pid: "OUTRO" })),
    "identidade_nao_verificada",
    "pid must equal the product",
  );
});

test("stored limitations that point at identity or primary-image concerns keep the candidate in review", () => {
  for (const l of [
    "Image 5 appears to show a different product (white mesh shoe) and should be reviewed.",
    "The product name says 'Listrada' (striped), but the images show a solid navy.",
    "Its shell colour looks grey rather than black, probably because of lighting.",
    "The close-up is cropped, so I can't fully confirm it is the primary.",
    "The primary image is partly hidden by the strap.",
    "These images do not match the product title.",
  ])
    assert.equal(temPreocupacao([l]), true, l);
  for (const l of [
    "Choosing between close-ups 4 and 5 for the secondary is a judgement call.",
    "No back view is in the gallery, so the back of the neck cannot be checked.",
    "The secondary adds only moderate information; null is defensible.",
    "The fabric looks like plain smooth woven nylon.",
  ])
    assert.equal(temPreocupacao([l]), false, l);
  assert.equal(
    motivoDeExclusao(row(1, { limitacoes: ["Image 5 shows another product."] })),
    "preocupacao_de_identidade_ou_principal",
  );
});

test("selection is oldest-first, bounded, and counts exclusions", async () => {
  const todas = [row(1), row(2, { exige_aprovacao_humana: true }), row(3), row(4), row(5)];
  const lidas = [];
  const r = await selecionar({
    limite: 2,
    lerPagina: async (o, n) => {
      lidas.push([o, n]);
      return todas.slice(o, o + n);
    },
  });
  assert.deepEqual(
    r.escolhidos.map((c) => c.id),
    [1, 3],
  );
  assert.deepEqual(r.excluidos, { revisao_humana_exigida: 1 });
  assert.deepEqual(lidas, [[0, PAGINA]]);
  assert.equal(r.escolhidos[0].category, "polo");
});

test("selection reads at most the bounded number of pages", async () => {
  let paginas = 0;
  const r = await selecionar({
    limite: 10_000,
    lerPagina: async (o) => {
      paginas += 1;
      return Array.from({ length: PAGINA }, (_, i) => row(o + i + 1));
    },
  });
  assert.equal(paginas, 3);
  assert.equal(r.escolhidos.length, 3 * PAGINA);
});

test("limit and arguments are validated; preview is the default", () => {
  assert.equal(validarLimite(undefined), LIMITE_PADRAO);
  assert.equal(validarLimite("120"), 120);
  for (const x of ["0", "121", "abc", "1.5"]) assert.throws(() => validarLimite(x), /entre 1 e/);
  assert.equal(LIMITE_MAXIMO, 120);
  assert.equal(parseArgs([]).persist, false);
  assert.equal(parseArgs(["--persist", "--limite=10"]).limite, 10);
  assert.throws(() => parseArgs(["--persist=1"]), /não aceita valor/);
  assert.throws(() => parseArgs(["--aprovar"]), /desconhecida/);
});

test("the recovery command reopens scoring only: no model call, no approval, no direct table write", () => {
  const src = ler("src/recuperar-confianca.mjs") + ler("src/recuperacao-confianca.mjs");
  assert.doesNotMatch(
    src,
    /@anthropic-ai|new Anthropic|messages\.create|aprovar_candidato_imagem|registrarPontuacao|\.insert\(|\.update\(|\.upsert\(|\.delete\(/,
  );
  assert.equal((src.match(/\.rpc\(/g) || []).length, 1);
  assert.match(src, /reabrir_pontuacao_candidato_imagem/);
  assert.match(src, /if \(!persist\)/);
});

test("migration: service_role-only, one reopening per candidate, strict eligibility, no table grants", () => {
  const sql = ler(
    "../../supabase/migrations/20261205_001_add_reabrir_pontuacao_candidato_imagem.sql",
  );
  assert.match(sql, /unique references public\.produto_imagem_candidatos/);
  assert.match(sql, /enable row level security/);
  assert.match(
    sql,
    /revoke all on public\.produto_imagem_pontuacoes_arquivadas\s+from public, anon, authenticated, service_role/,
  );
  assert.match(
    sql,
    /revoke all on function public\.reabrir_pontuacao_candidato_imagem\(uuid, text\)\s+from public, anon, authenticated/,
  );
  assert.match(
    sql,
    /grant execute on function public\.reabrir_pontuacao_candidato_imagem\(uuid, text\) to service_role/,
  );
  assert.doesNotMatch(sql, /grant (select|insert|update|delete|all)[^;]*to (anon|authenticated)/i);
  for (const code of [
    "JA_REABERTO",
    "NAO_ELEGIVEL_REAVALIACAO",
    "APROVACAO_HUMANA_EXIGIDA",
    "IDENTIDADE_NAO_VERIFICADA",
  ])
    assert.match(sql, new RegExp(code));
  assert.match(sql, /security definer\s+set search_path = ''/);
  assert.doesNotMatch(sql, /status\s*=\s*'aprovado'/);
  assert.ok(
    fs.existsSync(
      new URL(
        "../../supabase/rollback/20261205_001_add_reabrir_pontuacao_candidato_imagem_ROLLBACK.sql",
        raiz,
      ),
    ),
  );
});
