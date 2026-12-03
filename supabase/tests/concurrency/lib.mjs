// Shared plumbing for the real-PostgreSQL concurrency tests.
//
// A disposable PostgreSQL 17 server is required (GitHub Actions service container
// or a throwaway local one). The server is reached ONLY through CONCURRENCY_PG_URL;
// there is no default, and the script refuses anything that is not a loopback host
// or the CI service host, so it cannot be pointed at Production or QA by accident.
//
// Each scenario file gets its own database cloned from a template that holds the
// Supabase API roles, supabase/baseline and every migration after its watermark
// (the same sources as the PGlite harness). Everything is synthetic.

import { createHash, randomUUID } from "node:crypto";
import pg from "pg";
import { lerMigracao, lerSql, migracoes } from "../harness/db.mjs";

const { Client } = pg;

// The template name carries a hash of its sources, so a reused server never serves a stale one.
const TEMPLATE = `portal_concorrencia_tpl_${createHash("sha256")
  .update(
    [
      ...["00_prerequisites.sql", "10_schema_public.sql", "20_reference_data.sql"].map((f) =>
        lerSql("supabase", "baseline", f),
      ),
      ...migracoes().map((f) => lerMigracao(f)),
    ].join(String.fromCharCode(10)),
  )
  .digest("hex")
  .slice(0, 10)}`;

function adminUrl() {
  const raw = process.env.CONCURRENCY_PG_URL;
  if (!raw) {
    throw new Error(
      "CONCURRENCY_PG_URL is not set (e.g. postgres://postgres:postgres@127.0.0.1:5432/postgres). " +
        "Point it at a DISPOSABLE PostgreSQL 17 server only.",
    );
  }
  const url = new URL(raw);
  const permitido = new Set(["127.0.0.1", "localhost", "::1", "[::1]"]);
  if (!permitido.has(url.hostname)) {
    throw new Error(
      `Refusing host "${url.hostname}": only loopback hosts are allowed (the CI job reaches its service container on 127.0.0.1).`,
    );
  }
  return url;
}

export function urlDoBanco(nome) {
  const url = new URL(adminUrl());
  url.pathname = `/${nome}`;
  return url.toString();
}

async function conectar(nome) {
  const c = new Client({ connectionString: urlDoBanco(nome) });
  await c.connect();
  return c;
}

/** Creates the template database once per process (idempotent across files). */
export async function prepararTemplate({ log = () => {} } = {}) {
  const admin = await conectar("postgres");
  try {
    const { rows } = await admin.query("select current_setting('server_version_num')::int as v");
    if (Math.floor(rows[0].v / 10000) !== 17) {
      throw new Error(`PostgreSQL 17 expected, server reports version_num ${rows[0].v}`);
    }
    const existe = await admin.query("select 1 from pg_database where datname = $1", [TEMPLATE]);
    if (existe.rowCount) return;
    await admin.query(`create database ${TEMPLATE}`);
  } finally {
    await admin.end();
  }
  const c = await conectar(TEMPLATE);
  try {
    // What a blank Supabase project provides before the baseline runs.
    await c.query(`
      do $r$
      begin
        if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
        if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
        if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
      end
      $r$;
      create schema if not exists extensions;
      grant usage on schema public to anon, authenticated, service_role;
    `);
    for (const f of ["00_prerequisites.sql", "10_schema_public.sql", "20_reference_data.sql"]) {
      log(`baseline ${f}`);
      await c.query(lerSql("supabase", "baseline", f));
    }
    for (const f of migracoes()) {
      log(`migration ${f}`);
      await c.query(lerMigracao(f));
    }
  } finally {
    await c.end();
  }
}

/** A fresh database cloned from the template, with helpers to open connections. */
export async function novoBanco() {
  const nome = `conc_${randomUUID().replaceAll("-", "").slice(0, 16)}`;
  const admin = await conectar("postgres");
  try {
    await admin.query(`create database ${nome} template ${TEMPLATE}`);
  } finally {
    await admin.end();
  }
  const abertos = [];
  return {
    nome,
    /** A new independent session (its own backend process), optionally under an API role. */
    async cliente(papel) {
      const c = await conectar(nome);
      c.on("error", () => {});
      if (papel) await c.query(`set role ${papel}`);
      abertos.push(c);
      return c;
    },
    async fechar() {
      await Promise.allSettled(abertos.map((c) => c.end()));
      const a = await conectar("postgres");
      try {
        await a.query(`drop database if exists ${nome} with (force)`);
      } finally {
        await a.end();
      }
    },
  };
}

/** Result of a call as plain data: { ok, value } or { ok: false, erro } (the RAISE message). */
export async function tentar(cliente, sql, params = []) {
  try {
    const r = await cliente.query(sql, params);
    return { ok: true, rows: r.rows };
  } catch (e) {
    return { ok: false, erro: e.message, codigo: e.code };
  }
}

/** Waits until the backend `pid` is blocked on a lock (so an interleaving is certain, not hoped for). */
export async function esperarBloqueio(su, pid, ms = 10000) {
  const fim = Date.now() + ms;
  while (Date.now() < fim) {
    const { rows } = await su.query(
      "select 1 from pg_stat_activity where pid = $1 and wait_event_type = 'Lock'",
      [pid],
    );
    if (rows.length) return;
    await new Promise((r) => setTimeout(r, 20));
  }
  throw new Falha(`backend ${pid} never blocked on a lock`);
}

/** Starts every call in the same tick on already-open, independent sessions. */
export const emParalelo = (chamadas) => Promise.all(chamadas.map((f) => f()));

/** Counts the outcomes: { OK: n, <error message>: n }. */
export function contar(resultados) {
  const out = {};
  for (const r of resultados) {
    const k = r.ok ? "OK" : r.erro;
    out[k] = (out[k] ?? 0) + 1;
  }
  return out;
}

// ---------------------------------------------------------------------------------
// Assertions and scenario runner
// ---------------------------------------------------------------------------------

export class Falha extends Error {}

export function afirmar(condicao, mensagem) {
  if (!condicao) throw new Falha(mensagem);
}

const ordenado = (v) =>
  JSON.stringify(v, (_k, x) =>
    x && typeof x === "object" && !Array.isArray(x)
      ? Object.fromEntries(Object.entries(x).sort(([a], [b]) => (a < b ? -1 : 1)))
      : x,
  );

export function igual(obtido, esperado, mensagem) {
  const a = ordenado(obtido);
  const b = ordenado(esperado);
  if (a !== b) throw new Falha(`${mensagem}: expected ${b}, got ${a}`);
}

/**
 * Runs scenarios: [{ nome, repeticoes?, defeitoConhecido?, executar(banco) }]. Each repetition
 * gets a fresh database so a race cannot be masked by leftovers. A scenario with
 * `defeitoConhecido` documents a defect found in the application SQL that has not been
 * fixed yet: its failure is reported as KNOWN (not counted), and if it starts passing the
 * run fails so the flag gets removed. Returns the failure count.
 */
export async function executarCenarios(arquivo, cenarios) {
  await prepararTemplate();
  let falhas = 0;
  for (const cenario of cenarios) {
    const repeticoes = cenario.repeticoes ?? 1;
    let erro = null;
    for (let i = 1; i <= repeticoes && !erro; i += 1) {
      const banco = await novoBanco();
      try {
        await cenario.executar(banco);
      } catch (e) {
        erro = `${e.message} (repetition ${i}/${repeticoes})`;
      } finally {
        await banco.fechar();
      }
    }
    let marca = "ok  ";
    let detalhe = "";
    if (cenario.defeitoConhecido) {
      if (erro) {
        marca = "KNOWN";
        detalhe = ` — defect not fixed yet (${cenario.defeitoConhecido}): ${erro}`;
      } else {
        falhas += 1;
        marca = "FAIL";
        detalhe = ` — passes now; remove defeitoConhecido (${cenario.defeitoConhecido})`;
      }
    } else if (erro) {
      falhas += 1;
      marca = "FAIL";
      detalhe = ` — ${erro}`;
    }
    console.log(`${marca} ${arquivo} › ${cenario.nome}${detalhe}`);
  }
  return falhas;
}

// ---------------------------------------------------------------------------------
// Synthetic fixtures (shape copied from supabase/tests/produto_imagem_aprovacao_automatica.sql)
// ---------------------------------------------------------------------------------

const GALERIA = [
  { desktopUrl: "//imagesa1.lacoste.com/dw/image/v2/X/dwaaaa1111/TST_A01_24.jpg", type: "image" },
  { desktopUrl: "//imagesa1.lacoste.com/dw/image/v2/X/dwbbbb2222/TST_A01_20.jpg", type: "image" },
  { desktopUrl: "//imagesa1.lacoste.com/dw/image/v2/X/dwcccc3333/TST_A01_31.jpg", type: "image" },
];
export const URL_PRINCIPAL = `https:${GALERIA[0].desktopUrl}`;
export const URL_SECUNDARIA = `https:${GALERIA[2].desktopUrl}`;

/** Scoring verdict that passes every automatic-approval rule (0 full product, 2 detail). */
export const NOTAS_AUTO = {
  confidence: "high",
  primary_index: 0,
  secondary_index: 2,
  images: [
    {
      index: 0,
      has_person: false,
      product_only_still: true,
      shows_full_product: true,
      is_crop_or_detail: false,
    },
    {
      index: 1,
      has_person: true,
      product_only_still: false,
      shows_full_product: true,
      is_crop_or_detail: false,
    },
    {
      index: 2,
      has_person: false,
      product_only_still: true,
      shows_full_product: false,
      is_crop_or_detail: true,
    },
  ],
  policy: {
    version: "2026-11-27",
    decision: "auto_approve",
    category: "polo",
    reasons: [],
    advisories: [],
  },
};

/** Same verdict but with a different (still valid) reason, to tell two results apart. */
export const notasRotuladas = (rotulo) => ({
  ...NOTAS_AUTO,
  images: NOTAS_AUTO.images.map((i) => ({ ...i })),
  policy: { ...NOTAS_AUTO.policy, advisories: [rotulo] },
});

/** Execution, one manager (image review), one administrator (corrections) and sessions. */
export async function semear(banco) {
  const su = await banco.cliente();
  const { rows: ex } = await su.query(
    "insert into public.produto_imagem_execucoes (modo, status) values ('aquisicao', 'executando') returning id",
  );
  const func = async (apelido, cargo, corrigir) => {
    const { rows } = await su.query(
      `insert into public.funcionarios (nome, apelido, token_pin, cargo, pode_gerenciar_imagens_produto, pode_corrigir_imagens_produto)
       values ($1, $2, 'x', $3, true, $4) returning id`,
      [`Teste ${apelido}`, apelido, cargo, corrigir],
    );
    const t = await su.query("select public.issue_employee_session($1) as t", [rows[0].id]);
    return { id: rows[0].id, token: t.rows[0].t };
  };
  const gestor = await func("conc-gestor", "Gerente", false);
  const admin = await func("conc-admin", "Administrador", true);
  return { su, execucaoId: ex[0].id, gestor, admin };
}

/** Plain candidate insert, as the acquisition worker does (no advisory lock). */
export async function criarCandidato(
  cliente,
  execucaoId,
  { produto, cor, notas = null, tentativas = 0 },
) {
  const { rows } = await cliente.query(
    `insert into public.produto_imagem_candidatos (execucao_id, produto, cor_codigo, lacoste_pid,
       lacoste_color_id, lacoste_color_label, lacoste_product_name, resolved_url, verification_ok,
       gallery_json, primary_candidate_url, primary_candidate_reason, secondary_candidate_url,
       secondary_candidate_reason, scoring_notes, pontuacao_tentativas)
     values ($1, $2, $3, $2, $3, 'Teste', 'Polo Teste', 'https://www.lacoste.com/br/x.html', true,
       $4::jsonb, $5, $6, $7, $8, $9::jsonb, $10)
     returning id`,
    [
      execucaoId,
      produto,
      cor,
      JSON.stringify(GALERIA),
      notas ? URL_PRINCIPAL : null,
      notas ? "r" : null,
      notas ? URL_SECUNDARIA : null,
      notas ? "r" : null,
      notas ? JSON.stringify(notas) : null,
      tentativas,
    ],
  );
  return rows[0].id;
}

/** Enables automatic approval for the synthetic policy (cap as given). */
export async function habilitarAuto(su, limite) {
  await su.query(
    `update public.produto_imagem_aprovacao_automatica_config
        set habilitada = true, limite_diario = $1,
            categorias_permitidas = array['polo'], versoes_politica_aceitas = array['2026-11-27']`,
    [limite],
  );
}

export const desabilitarAuto = (su) =>
  su.query("update public.produto_imagem_aprovacao_automatica_config set habilitada = false");

/** Marks every file of a publication as uploaded through the worker RPC. */
export async function marcarArquivosEnviados(su, publicacaoId) {
  const { rows } = await su.query(
    "select id from public.produto_imagem_publicacao_arquivos where publicacao_id = $1",
    [publicacaoId],
  );
  for (const a of rows) {
    await su.query(
      "select public.registrar_envio_arquivo_publicacao($1, repeat('b', 64), repeat('a', 64), 1000, 800, 800)",
      [a.id],
    );
  }
}

/** Integrity invariants that must hold after any race. Throws Falha with the offender. */
export async function verificarInvariantes(su) {
  const q = async (sql) => (await su.query(sql)).rows;
  const dup = await q(`select produto, cor_codigo, status, count(*)::int as n
      from public.produto_imagem_publicacoes where status in ('pendente', 'ativa')
     group by 1, 2, 3 having count(*) > 1`);
  igual(dup, [], "more than one pending/active publication for a colour");

  const semCand = await q(`select p.id from public.produto_imagem_publicacoes p
      left join public.produto_imagem_candidatos c on c.id = p.candidato_id
     where c.id is null or (p.status in ('pendente','ativa') and c.status <> 'aprovado')`);
  igual(semCand, [], "publication without an approved candidate");

  const dupPub = await q(`select candidato_id from public.produto_imagem_publicacoes
     group by 1 having count(*) > 1`);
  igual(dupPub, [], "two publications for one candidate");

  const canceladaAtendida = await q(`select x.cancela_evento_id as evento_id
      from public.produto_imagem_eventos_admin x
      join public.produto_imagem_candidatos c on c.evento_origem_id = x.cancela_evento_id
     where x.acao = 'cancelamento_reaquisicao'`);
  igual(canceladaAtendida, [], "a cancelled reacquisition request also produced a candidate");

  const tent = await q(`select id from public.produto_imagem_candidatos
     where pontuacao_tentativas < 0 or pontuacao_tentativas > 3`);
  igual(tent, [], "scoring attempt counter out of 0..3");
}
