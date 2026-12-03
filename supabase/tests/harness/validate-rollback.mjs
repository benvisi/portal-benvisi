// Validates the rollback package for 20261201_001..004 on isolated in-memory
// PGlite databases (nothing here reaches Production or QA).
//
//   cd supabase/tests/harness; node validate-rollback.mjs
//
// 1. Build the pre-migration state (everything except 001..004) and seed synthetic
//    rows: a pending candidate, a human-approved candidate with its publication.
// 2. Apply 001..004, then the rollback R0, R4, R3, R2, R1 in order.
// 3. Assert the six replaced functions are byte-identical to Production (md5 of
//    pg_get_functiondef captured read-only on 2026-12-02), the new entry points
//    are gone, kept objects remain, and every seeded row is unchanged.
// 4. Run FULL_REVERSAL: its guards pass on clean data and the schema fingerprint
//    equals the pre-migration one; with a guarded row present it aborts and
//    changes nothing.

import fs from "node:fs";
import path from "node:path";
import assert from "node:assert/strict";
import { REPO, criarBanco, lerMigracao, lerSql } from "./db.mjs";

const MIGRACOES = [
  "20261201_001_add_produto_imagem_aprovacao_automatica.sql",
  "20261201_002_add_produto_imagem_correcao_admin.sql",
  "20261201_003_add_listar_publicacoes_imagem_esgotadas.sql",
  "20261201_004_add_cancelamento_reaquisicao_imagem.sql",
];
const PACOTE = path.join(REPO, "supabase", "deploy", "20261201-produto-imagens", "rollback");
const ROLLBACKS = [
  "R0_desativar_aprovacao_automatica.sql",
  "R4_reverter_004.sql",
  "R3_reverter_003.sql",
  "R2_reverter_002.sql",
  "R1_reverter_001.sql",
];
const FULL = "FULL_REVERSAL_requires_authorization.sql";

// md5(pg_get_functiondef) in Production before the migrations (2026-12-02).
const MD5_PRODUCAO = {
  ativar_publicacao_imagem: "d3259696450df8b214c1bfb1d17aaba4",
  get_candidatos_imagem_pendentes: "facde18d5ffed348a1d51711b7a9c5a8",
  listar_cores_estoque_sem_imagem: "4a9116395e1cdb4ec76a75c94b7f9ec2",
  listar_publicacoes_imagem_pendentes: "9e6e7abe7d9eb819b2120fda79d8f079",
  registrar_pontuacao_candidato: "bd50ed4af66b478f46d992ecdac7012a",
  revogar_publicacao_imagem: "233cafc8953edac6ed5e9bc59d27ce56",
};
const NOVAS = [
  "aprovar_candidato_imagem_automatico",
  "get_aprovacao_automatica_status",
  "iniciar_tentativa_pontuacao",
  "encerrar_tentativa_pontuacao",
  "redefinir_tentativas_pontuacao",
  "produto_imagem_aprovacao_automatica_ativa",
  "corrigir_selecao_imagem",
  "solicitar_reaquisicao_imagem",
  "aprovar_candidato_imagem_excecao",
  "get_aprovacoes_imagem_auditoria",
  "get_historico_imagem_cor",
  "get_produto_imagens_permissao_correcao",
  "listar_publicacoes_imagem_esgotadas",
  "cancelar_reaquisicao_imagem",
  "get_reaquisicoes_imagem_pendentes",
  "get_candidatos_imagem_rejeitados",
];
// The deployment package describes the Production state around 001..004 only: later
// migrations (20261203_001 redefines two of the restored functions) are left out.
const SO_PRE = [...MIGRACOES, "20261203_001_harden_scoring_lease_and_reacquisition_lock.sql"];
const lerPacote = (f) => lerSql("supabase", "deploy", "20261201-produto-imagens", "rollback", f);

const rows = async (db, sql) => (await db.query(sql)).rows;
const md5Funcoes = async (db) =>
  Object.fromEntries(
    (
      await rows(
        db,
        `select p.proname, md5(pg_get_functiondef(p.oid)) as h
           from pg_proc p join pg_namespace n on n.oid = p.pronamespace
          where n.nspname = 'public' and p.proname = any (array[${Object.keys(MD5_PRODUCAO)
            .map((n) => `'${n}'`)
            .join(",")}])`,
      )
    ).map((r) => [r.proname, r.h]),
  );
const aclFuncoes = async (db) =>
  (
    await rows(
      db,
      `select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as f, p.proacl::text as acl
         from pg_proc p join pg_namespace n on n.oid = p.pronamespace
        where n.nspname = 'public' and p.proname = any (array[${Object.keys(MD5_PRODUCAO)
          .map((n) => `'${n}'`)
          .join(",")}]) order by 1`,
    )
  )
    .map((r) => `${r.f}=${r.acl}`)
    .join("\n");

/** Tables/columns/constraint definitions/indexes of the objects the migrations touch. */
const impressaoEsquema = async (db) =>
  JSON.stringify([
    await rows(
      db,
      `select table_name, column_name, data_type, is_nullable, column_default
         from information_schema.columns
        where table_schema = 'public'
          and (table_name like 'produto_imagem%' or (table_name = 'funcionarios'))
        order by 1, 2`,
    ),
    await rows(
      db,
      `select conrelid::regclass::text as t, pg_get_constraintdef(oid) as d
         from pg_constraint
        where connamespace = 'public'::regnamespace and conrelid::regclass::text like 'public.produto_imagem%'
        order by 1, 2`,
    ),
    await rows(
      db,
      `select tablename, regexp_replace(indexdef, 'INDEX \\S+', 'INDEX x') as d from pg_indexes
        where schemaname = 'public' and tablename like 'produto_imagem%' order by 1, 2`,
    ),
    await rows(
      db,
      `select tgrelid::regclass::text as t, tgname from pg_trigger
        where not tgisinternal and tgrelid::regclass::text like 'public.produto_imagem%' order by 1, 2`,
    ),
  ]);

/** Rows of the original columns, so added columns do not matter. */
const dados = async (db) =>
  JSON.stringify([
    await rows(
      db,
      `select id, status, revisado_por, produto, cor_codigo from public.produto_imagem_candidatos order by id`,
    ),
    await rows(
      db,
      `select id, candidato_id, status, tentativas, produto, cor_codigo from public.produto_imagem_publicacoes order by id`,
    ),
    await rows(db, `select id, nome, cargo from public.funcionarios order by id`),
  ]);

async function semear(db) {
  await db.exec(`
    insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_gerenciar_imagens_produto)
      values ('Teste Gestor', 'rb-gestor', 'x', 'Gerente', true);
    insert into public.produto_imagem_execucoes (modo, status) values ('aquisicao', 'executando');
    insert into public.produto_imagem_candidatos (execucao_id, produto, cor_codigo, lacoste_pid,
        lacoste_color_id, lacoste_color_label, lacoste_product_name, resolved_url, verification_ok, gallery_json)
      select e.id, p, c, p, c, 'Teste', 'Polo Teste', 'https://www.lacoste.com/br/x.html', true,
             '[{"desktopUrl":"//imagesa1.lacoste.com/x/TST_24.jpg","type":"image"}]'::jsonb
        from public.produto_imagem_execucoes e, (values ('RB1','A01'), ('RB2','B01')) v(p, c);
    update public.produto_imagem_candidatos
       set status = 'aprovado', revisado_por = (select id from public.funcionarios where apelido = 'rb-gestor'),
           revisado_em = now(), primary_candidate_url = 'https://imagesa1.lacoste.com/x/TST_24.jpg',
           primary_candidate_reason = 'teste',
           final_primary_url = 'https://imagesa1.lacoste.com/x/TST_24.jpg'
     where produto = 'RB2';
    insert into public.produto_imagem_publicacoes (candidato_id, produto, cor_codigo)
      select id, produto, cor_codigo from public.produto_imagem_candidatos where produto = 'RB2';
  `);
}

const resultados = [];
const passo = (nome) => resultados.push(nome) && console.log(`ok   ${nome}`);

// ---------------------------------------------------------------------------
// Static properties of the scripts
// ---------------------------------------------------------------------------
for (const f of ROLLBACKS) {
  const sql = lerPacote(f)
    .split("\n")
    .filter((l) => !l.trim().startsWith("--"))
    .join("\n")
    .toLowerCase();
  assert.ok(/\bbegin;/.test(sql) && /\bcommit;/.test(sql), `${f}: not atomic`);
  for (const proibido of [
    /\bdelete\s+from\b/,
    /\btruncate\b/,
    /\bdrop\s+table\b/,
    /\bdrop\s+column\b/,
    /\bdrop\s+constraint\b/,
    /\bcascade\b/,
  ])
    assert.ok(!proibido.test(sql), `${f}: destructive statement ${proibido}`);
}
passo("rollback scripts are atomic and contain no destructive statement");

// ---------------------------------------------------------------------------
// Dynamic: apply, roll back, compare
// ---------------------------------------------------------------------------
const db = await criarBanco({ exceto: SO_PRE });
await semear(db);
const esquemaAntes = await impressaoEsquema(db);
const dadosAntes = await dados(db);
const md5Antes = await md5Funcoes(db);
const aclAntes = await aclFuncoes(db);
// listar_cores_estoque_sem_imagem: Production holds a whitespace-compacted copy of the
// repository's 20261106 text (same logic), so only the whitespace-normalised bodies
// can match before the migrations; after the rollback it is byte-identical again.
const { listar_cores_estoque_sem_imagem: _a, ...antesSemListar } = md5Antes;
const { listar_cores_estoque_sem_imagem: _b, ...prodSemListar } = MD5_PRODUCAO;
assert.deepEqual(antesSemListar, prodSemListar, "pre-migration functions differ from Production");
const normalizar = (t) => t.replace(/\s+/g, "");
const defListar = async (d) =>
  (
    await rows(
      d,
      `select pg_get_functiondef('public.listar_cores_estoque_sem_imagem(integer)'::regprocedure) as d`,
    )
  )[0].d;
const snapshotSql = fs.readFileSync(path.join(PACOTE, "pre-migration-functions.sql"), "utf8");
const ini = snapshotSql.indexOf(
  "CREATE OR REPLACE FUNCTION public.listar_cores_estoque_sem_imagem(",
);
const fim = snapshotSql.indexOf("$function$", snapshotSql.indexOf("AS $function$", ini) + 13);
const blocoProducao = snapshotSql.slice(ini, fim + "$function$".length);
assert.equal(
  normalizar(await defListar(db)),
  normalizar(blocoProducao),
  "listar_cores logic differs from Production",
);
passo(
  "pre-migration functions match Production (5 byte-identical, listar_cores whitespace-only difference)",
);

for (const f of MIGRACOES) await db.exec(lerMigracao(f));
const md5Meio = await md5Funcoes(db);
assert.notDeepEqual(md5Meio, MD5_PRODUCAO, "migrations did not change anything (test is vacuous)");
assert.equal(
  (
    await rows(
      db,
      `select count(*)::int as n from pg_proc where proname = any (array[${NOVAS.map((n) => `'${n}'`).join(",")}])`,
    )
  )[0].n >= NOVAS.length,
  true,
);
passo("001..004 applied: functions replaced and new entry points present");

for (const f of ROLLBACKS) await db.exec(lerPacote(f));

assert.deepEqual(
  await md5Funcoes(db),
  MD5_PRODUCAO,
  "functions are not byte-identical to Production",
);
assert.equal(await aclFuncoes(db), aclAntes, "function ACLs changed");
passo("rollback restores the six functions byte-identically, with the same ACLs");

const restantes = await rows(
  db,
  `select proname from pg_proc where pronamespace = 'public'::regnamespace
      and proname = any (array[${NOVAS.map((n) => `'${n}'`).join(",")}])`,
);
assert.deepEqual(restantes, [], "new entry points still present");
passo("all 16 new entry points removed");

assert.equal(await dados(db), dadosAntes, "seeded rows changed");
for (const t of ["produto_imagem_eventos_admin", "produto_imagem_aprovacao_automatica_config"])
  assert.equal(
    (await rows(db, `select to_regclass('public.${t}') is not null as e`))[0].e,
    true,
    `${t} dropped`,
  );
const cfg = (
  await rows(
    db,
    `select habilitada, limite_diario from public.produto_imagem_aprovacao_automatica_config`,
  )
)[0];
assert.deepEqual(cfg, { habilitada: false, limite_diario: 0 });
passo("rows unchanged; audit/config tables kept; automatic approval off, cap 0");

// Old entry points work again.
const pend = await rows(db, `select produto from public.listar_publicacoes_imagem_pendentes(5)`);
assert.deepEqual(
  pend.map((r) => r.produto),
  ["RB2"],
);
const cores = await rows(
  db,
  `select pg_get_function_result('public.get_candidatos_imagem_pendentes(text)'::regprocedure) as r`,
);
assert.ok(!/estado|origem/.test(cores[0].r), "old return shape not restored");
passo("original RPCs usable again (pending publications listed, old review shape)");

// Idempotent: every script can be run twice.
for (const f of ROLLBACKS) await db.exec(lerPacote(f));
assert.deepEqual(await md5Funcoes(db), MD5_PRODUCAO);
passo("rollback scripts are idempotent");

// Full reversal on clean data restores the exact pre-migration schema.
await db.exec(lerPacote(FULL));
assert.equal(await impressaoEsquema(db), esquemaAntes, "schema differs after full reversal");
assert.equal(await dados(db), dadosAntes);
passo("FULL_REVERSAL on clean data restores the pre-migration schema fingerprint");
await db.close();

// Guards: protected data makes FULL_REVERSAL abort and change nothing.
const db2 = await criarBanco({ exceto: SO_PRE });
await semear(db2);
for (const f of MIGRACOES) await db2.exec(lerMigracao(f));
for (const f of ROLLBACKS) await db2.exec(lerPacote(f));
await db2.exec(
  `update public.funcionarios set pode_corrigir_imagens_produto = true where apelido = 'rb-gestor'`,
);
const antesGuarda = await impressaoEsquema(db2);
await assert.rejects(() => db2.exec(lerPacote(FULL)), /ABORT: 1 employee/);
await db2.exec("rollback"); // the aborted transaction (psql with ON_ERROR_STOP exits and rolls back)
assert.equal(await impressaoEsquema(db2), antesGuarda, "guard abort changed the schema");
passo("FULL_REVERSAL aborts atomically when protected data exists");
await db2.close();

// ---------------------------------------------------------------------------
// Verification queries and history registration, step by step as in the runbook
// ---------------------------------------------------------------------------
const DEPLOY = path.join(REPO, "supabase", "deploy", "20261201-produto-imagens");
const lerDeploy = (...p) => fs.readFileSync(path.join(DEPLOY, ...p), "utf8");
const registros = lerDeploy("register_history.sql")
  .split("\n")
  .filter((l) => !l.startsWith("--"))
  .join("\n")
  .split(";")
  .map((s) => s.trim())
  .filter(Boolean);
assert.equal(registros.length, 4);

async function verificar(db3, arquivo) {
  const linhas = await rows(db3, lerDeploy("verify", arquivo).replace(/;\s*$/, ""));
  const falhas = linhas.filter((r) => r.ok === false).map((r) => r.check);
  assert.deepEqual(falhas, [], `${arquivo}: failed checks`);
  assert.ok(
    linhas.some((r) => r.ok === true),
    `${arquivo}: no check ran`,
  );
  return linhas;
}

const db3 = await criarBanco({ exceto: SO_PRE });
await semear(db3);
// What Production has: the migration-history table with its latest row, and the
// compacted listar_cores_estoque_sem_imagem text captured from Production.
await db3.exec(`
  create schema supabase_migrations;
  create table supabase_migrations.schema_migrations (
    version text primary key, statements text[], name text, created_by text, idempotency_key text, rollback text[]);
  insert into supabase_migrations.schema_migrations (version, name)
  values ('20261201000002', '20261130_101_exclude_observador_from_escala_periodo');`);
{
  const sql = lerDeploy("rollback", "pre-migration-functions.sql");
  const ini = sql.indexOf("CREATE OR REPLACE FUNCTION public.listar_cores_estoque_sem_imagem(");
  const marca = "$function$";
  const fim = sql.indexOf(marca, sql.indexOf("AS $function$", ini) + 13) + marca.length;
  await db3.exec(sql.slice(ini, fim) + ";");
}
const v0 = await verificar(db3, "V0_preflight.sql");
assert.ok(v0.filter((r) => r.info !== null).length >= 6, "V0 baseline rows missing");
const baseline = Object.fromEntries(
  v0.filter((r) => r.info !== null).map((r) => [r.check, r.info]),
);
passo("V0 pre-flight passes on the Production-equivalent pre-state");

const etapas = [
  ["V1_after_001.sql", MIGRACOES[0]],
  ["V2_after_002.sql", MIGRACOES[1]],
  ["V3_after_003.sql", MIGRACOES[2]],
  ["V4_after_004.sql", MIGRACOES[3]],
];
for (const [i, [v, m]] of etapas.entries()) {
  await db3.exec(lerMigracao(m));
  await db3.query(registros[i]);
  const linhas = await verificar(db3, v);
  for (const r of linhas.filter((x) => x.info !== null && x.check.startsWith("unchanged")))
    if (r.check.includes("candidates / approved / publications"))
      assert.equal(
        r.info,
        baseline["baseline: candidates / approved / publications"],
        `${v}: counts changed`,
      );
    else if (r.check.includes("candidate fingerprint"))
      assert.equal(
        r.info,
        baseline["baseline: candidate fingerprint (md5 of id,status,revisado_por)"],
        `${v}: candidates changed`,
      );
    else if (r.check.includes("publication fingerprint"))
      assert.equal(
        r.info,
        baseline["baseline: publication fingerprint (md5 of id,status)"],
        `${v}: publications changed`,
      );
    else if (r.check.includes("listar_publicacoes_imagem_pendentes"))
      assert.equal(
        r.info,
        baseline["baseline: listar_publicacoes_imagem_pendentes(20) rows"],
        `${v}: pending publications changed`,
      );
  passo(`${m.slice(0, 12)}: applied, registered, ${v} passes and baseline unchanged`);
}
const historico = await rows(
  db3,
  `select version, name from supabase_migrations.schema_migrations order by version`,
);
assert.deepEqual(
  historico.map((r) => r.version),
  ["20261201000002", "20261203000001", "20261203000002", "20261203000003", "20261203000004"],
);
await db3.close();

console.log(`\n${resultados.length} rollback checks passed`);
