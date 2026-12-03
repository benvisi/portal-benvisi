// Static guards on the automatic-approval / scoring-retry migration and the
// worker's use of it. Behaviour is covered by
// supabase/tests/produto_imagem_aprovacao_automatica.sql, which needs an
// isolated database and is not run by this suite.
import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";

import { resultadoDaFalha } from "../src/score.mjs";
import { parseChaves } from "../src/tentativas-pontuacao.mjs";
import { MAX_SCORE_ATTEMPTS } from "../src/lote-selecao.mjs";

const root = new URL("../../../", import.meta.url);
const sql = fs.readFileSync(
  new URL("supabase/migrations/20261201_001_add_produto_imagem_aprovacao_automatica.sql", root),
  "utf8",
);
const src = (f) => fs.readFileSync(new URL(`../src/${f}`, import.meta.url), "utf8");

const SERVICE_ONLY = [
  "aprovar_candidato_imagem_automatico(uuid)",
  "get_aprovacao_automatica_status()",
  "iniciar_tentativa_pontuacao(uuid)",
  "encerrar_tentativa_pontuacao(uuid, uuid, text, text)",
  "redefinir_tentativas_pontuacao(uuid)",
];

test("every new RPC is security definer, empty search_path, service_role only", () => {
  for (const fn of SERVICE_ONLY) {
    const name = fn.split("(")[0];
    const body = sql.split(`create or replace function public.${name}(`)[1];
    assert.ok(body, name);
    const header = body.slice(0, body.indexOf("$$"));
    assert.match(header, /security definer/, name);
    assert.match(header, /set search_path = ''/, name);
    assert.ok(
      sql.includes(`revoke all on function public.${fn} from public, anon, authenticated;`),
      name,
    );
    assert.ok(sql.includes(`grant execute on function public.${fn} to service_role;`), name);
  }
  assert.doesNotMatch(sql, /to (anon|authenticated)\b/);
  assert.doesNotMatch(sql, /grant (select|insert|update|delete|all) on (table )?public\./i);
});

test("automatic approval ships disabled with an empty allowlist and zero cap", () => {
  assert.match(sql, /habilitada boolean not null default false/);
  assert.match(sql, /limite_diario integer not null default 0/);
  assert.match(sql, /categorias_permitidas text\[\] not null default '\{\}'/);
  assert.match(sql, /versoes_politica_aceitas text\[\] not null default '\{\}'/);
  assert.match(
    sql,
    /insert into public\.produto_imagem_aprovacao_automatica_config \(id\) values \(true\);/,
  );
  assert.match(
    sql,
    /revoke all on public\.produto_imagem_aprovacao_automatica_config\s+from public, anon, authenticated, service_role;/,
  );
});

test("caller supplies only the candidate id; decision and images come from stored data", () => {
  assert.match(sql, /function public\.aprovar_candidato_imagem_automatico\(p_candidato_id uuid\)/);
  for (const code of [
    "APROVACAO_AUTOMATICA_DESATIVADA",
    "VEREDITO_NAO_AUTOMATICO",
    "VEREDITO_COM_RESSALVAS",
    "VERSAO_POLITICA_NAO_ACEITA",
    "CATEGORIA_NAO_HABILITADA",
    "CONFIANCA_INSUFICIENTE",
    "SELECAO_INCONSISTENTE",
    "IMAGEM_NAO_ELEGIVEL_PESSOA_OU_AVALIACAO_AUSENTE",
    "PRINCIPAL_RECORTADA_OU_INCOMPLETA",
    "PUBLICACAO_EXISTENTE",
    "LIMITE_DIARIO_ATINGIDO",
  ])
    assert.ok(sql.includes(`message = '${code}'`), code);
});

test("lock order: global cap lock, then the per-colour lock, then the row", () => {
  const body = sql.split(
    "create or replace function public.aprovar_candidato_imagem_automatico(",
  )[1];
  const global = body.indexOf("'produto_imagem:aprovacao_automatica'");
  const colour = body.indexOf("perform public.produto_imagem_lock(");
  const row = body.indexOf("for update;");
  const cap = body.indexOf("LIMITE_DIARIO_ATINGIDO");
  assert.ok(global > 0 && global < colour && colour < row && row < cap);
  // The global lock is taken nowhere else (no colour-then-global path exists).
  assert.equal(sql.split("'produto_imagem:aprovacao_automatica'").length, 2);
});

test("audit: no fictitious reviewer, blank observation, version and reason recorded", () => {
  assert.match(sql, /revisado_por = null,/);
  assert.match(sql, /revisao_observacao = null,/);
  assert.match(sql, /aprovacao_politica_versao = v_pol ->> 'version'/);
  assert.match(sql, /when aprovacao_automatica then status = 'aprovado' and revisado_por is null/);
  assert.match(sql, /else revisado_por is not null/);
  assert.doesNotMatch(sql, /insert into public\.funcionarios/);
});

test("scoring retry limit: 3 attempts, reserved before paying, reset on success", () => {
  assert.equal(MAX_SCORE_ATTEMPTS, 3);
  assert.match(sql, /pontuacao_tentativas between 0 and 3/);
  assert.match(sql, /if v_c\.pontuacao_tentativas >= 3 then/);
  assert.match(sql, /pontuacao_tentativas\s+= 0,/);
  const score = src("score.mjs");
  const reserve = score.indexOf("await iniciarTentativaPontuacao(");
  const paid = score.indexOf("await scoreCandidate(anthropic");
  assert.ok(reserve > 0 && reserve < paid, "attempt must be reserved before the paid call");
  // Exhausted or in-progress candidates are skipped; any other reservation error fails closed.
  assert.match(score, /if \(e\.code === ESGOTADAS\)/);
  assert.match(score, /if \(e\.code === EM_ANDAMENTO\)/);
  assert.match(score, /continue;\s*\}\s*throw e;\s*\}\s*\}\s*try \{/);
  // The close carries the attempt id, so a refund applies at most once.
  assert.match(score, /encerrarTentativaPontuacao\(\s*supabase,\s*data\.id,\s*tentativaId,/);
  assert.match(sql, /and pontuacao_tentativa_id = p_tentativa_id;/);
  assert.match(sql, /message = 'PONTUACAO_EM_ANDAMENTO'/);
  for (const f of ["lote.mjs"])
    assert.doesNotMatch(src(f), /ScoreAttempts|registrarTentativasScore/);
});

test("credit/auth outages are refunded; other failures count", () => {
  assert.equal(
    resultadoDaFalha({ status: 400, message: "Your credit balance is too low" }),
    "falha_sistemica",
  );
  assert.equal(resultadoDaFalha({ status: 401, message: "invalid x-api-key" }), "falha_sistemica");
  assert.equal(
    resultadoDaFalha(new Error("limitations must be string[] (got undefined)")),
    "falha",
  );
  assert.equal(resultadoDaFalha(new Error("page.goto: Timeout 20000ms exceeded.")), "falha");
});

test("reset CLI accepts only PRODUTO:COR keys", () => {
  assert.deepEqual(parseChaves("CH1028-23:IC3, RK0342-23:031"), [
    { produto: "CH1028-23", cor: "IC3" },
    { produto: "RK0342-23", cor: "031" },
  ]);
  assert.throws(() => parseChaves("CH1028-23"), /chave inválida/);
  assert.throws(() => parseChaves("x:y;drop"), /chave inválida/);
});
