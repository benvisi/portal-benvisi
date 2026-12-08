// =============================================================================
// Estoque reconciliation capture — the ORIGINAL Linx balance of the store.
//
// Runs after the Consulta de Estoque sync (sync-estoque.mjs), from its own
// Linx read (linx-reconciliacao-query.sql), and publishes through
// estoque_reconciliacao_publicar into the small snapshot behind René's
// rene_estoque_total / rene_estoque_excecoes. It never touches estoque_atual
// and it never throws into the caller: any failure is recorded as a failed
// capture attempt and the existing inventory sync keeps its own result and
// exit code.
//
// Pure logic (summarizeLinxCapture) is separated from I/O so it is tested with
// fixtures (test-reconciliacao.mjs), including cross-checks against the SQL
// test fixture.
//
// Definitions (the Linx column ESTOQUE_PRODUTOS.ESTOQUE is the "aggregate",
// ES1..ES48 are the "size cells"):
//   unidades_total       signed sum of the aggregate over EVERY row of the store
//   unidades_positivas   sum of aggregates > 0
//   unidades_negativas   sum of aggregates < 0 (a negative number or 0)
//   referencias_com_estoque / skus_com_estoque
//                        distinct references / labelled (reference, colour,
//                        size position) cells with a POSITIVE cell quantity,
//                        counted from the source cells (no Portal filtering),
//                        independent of the sign of their group's aggregate
//   negative aggregate   a group whose ESTOQUE < 0          -> exception, level "agregado"
//   negative size cell   any ES<n> < 0                      -> exception, level "sku"
//                        (a position with no grade label is flagged
//                        posicao_rotulada = false, tamanho_venda null)
//   divergence           aggregate <> sum of its 48 cells   -> exception
//                        "divergencia_agregado_tamanhos", quantidade =
//                        aggregate - sum of cells. Informational: the cells do
//                        not necessarily reconcile with the aggregate.
// The two kinds of negative are never added together.
// =============================================================================

export const QUERY_VERSION = "v1";
export const MAX_EXCEPTIONS = 10_000; // mirrors the database limit; exceeding it fails the capture, never truncates
export const CELL_COUNT = 48;

const MAX_PRODUCT_TEXT = {
  desc_produto: 200,
  tipo_produto: 100,
  linha: 100,
  grade: 100,
  cor_descricao_linx: 100,
};

const CATEGORIAS = {
  estoque_negativo: { status: "disponivel" },
  estoque_reservado: {
    status: "indisponivel",
    motivo: "sem fonte identificada no Linx: quantidade desconhecida, nunca zero",
  },
  estoque_defeituoso: {
    status: "indisponivel",
    motivo: "sem fonte identificada no Linx: quantidade desconhecida, nunca zero",
  },
  estoque_em_transito: {
    status: "indisponivel",
    motivo: "sem fonte identificada no Linx: quantidade desconhecida, nunca zero",
  },
};

/** A failed capture with a stable, loggable code (stored in the attempt log). */
export class CaptureError extends Error {
  constructor(code, message) {
    super(message);
    this.name = "CaptureError";
    this.code = code;
  }
}

const trimOrNull = (v) => (v == null ? null : String(v).trim());

function integerOrThrow(value, what, ctx) {
  const n = Number(value);
  if (value == null || !Number.isInteger(n)) {
    throw new CaptureError(
      "INVALID_QUANTITY",
      `${what} is not an integer (${ctx}): ${String(value)}`,
    );
  }
  return n;
}

function clip(value, max) {
  const s = trimOrNull(value);
  return s == null ? null : s.slice(0, max);
}

/**
 * @param {Array<object>} rows  the rows of linx-reconciliacao-query.sql
 * @param {{ filial: string, repairText?: (s: string) => string, allowEmpty?: boolean }} opts
 * @returns {{ resumo: object, excecoes: object[], stats: object }}
 */
export function summarizeLinxCapture(rows, { filial, repairText = (s) => s, allowEmpty = false }) {
  if (!Array.isArray(rows))
    throw new CaptureError("INVALID_SOURCE", "extraction did not return rows");
  if (rows.length === 0 && !allowEmpty) {
    throw new CaptureError(
      "EMPTY_SOURCE",
      "Linx returned 0 rows for the branch; refusing to publish an empty inventory (use --allow-empty-capture if that is genuinely expected)",
    );
  }
  const expectedFilial = String(filial).trim();
  const text = (v) => (v == null ? null : repairText(String(v).trim()));

  const seen = new Set();
  const referenciasComEstoque = new Set();
  const excecoes = [];
  const t = {
    unidades_total: 0,
    unidades_positivas: 0,
    unidades_negativas: 0,
    grupos_total: 0,
    grupos_positivos: 0,
    grupos_negativos: 0,
    grupos_zero: 0,
    skus_com_estoque: 0,
    celulas_negativas: 0,
    unidades_celulas_negativas: 0,
    grupos_divergentes: 0,
    divergencia_liquida: 0,
    celulas_sem_rotulo_com_saldo: 0,
    unidades_sem_rotulo: 0,
  };
  let somaCelulasRotuladas = 0;
  let unidadesCelulasPositivasRotuladas = 0;

  for (const row of rows) {
    const produto = trimOrNull(row.produto);
    const cor = trimOrNull(row.cor_codigo);
    if (!produto || !cor)
      throw new CaptureError("INVALID_KEY", "a Linx row has an empty produto or cor_codigo");
    const ctx = `${produto}/${cor}`;

    if (trimOrNull(row.filial) !== expectedFilial) {
      throw new CaptureError(
        "FILIAL_MISMATCH",
        `a Linx row belongs to branch "${trimOrNull(row.filial)}", expected "${expectedFilial}" (${ctx})`,
      );
    }
    const key = `${produto}\u0000${cor}`;
    if (seen.has(key)) {
      throw new CaptureError(
        "DUPLICATE_GROUP",
        `produto/cor_codigo appears twice in the branch: ${ctx}`,
      );
    }
    seen.add(key);

    const agregado = integerOrThrow(row.estoque_agregado, "aggregate ESTOQUE", ctx);

    let somaTodas = 0;
    const descritivo = {
      desc_produto: clip(text(row.desc_produto), MAX_PRODUCT_TEXT.desc_produto),
      tipo_produto: clip(text(row.tipo_produto), MAX_PRODUCT_TEXT.tipo_produto),
      linha: clip(text(row.linha), MAX_PRODUCT_TEXT.linha),
      grade: clip(row.grade, MAX_PRODUCT_TEXT.grade),
      // Internal Linx colour text: kept exactly as supplied (it is half of the curated-mapping key).
      cor_descricao_linx: clip(row.cor_descricao_linx, MAX_PRODUCT_TEXT.cor_descricao_linx),
    };

    for (let k = 1; k <= CELL_COUNT; k += 1) {
      const raw = row[`es${k}`];
      const q = raw == null ? 0 : integerOrThrow(raw, `cell ES${k}`, ctx);
      somaTodas += q;
      const label = trimOrNull(row[`t${k}`]);
      const rotulada = label != null && label !== "";

      if (rotulada) {
        somaCelulasRotuladas += q;
        if (q > 0) {
          t.skus_com_estoque += 1;
          unidadesCelulasPositivasRotuladas += q;
          referenciasComEstoque.add(produto);
        }
      } else if (q !== 0) {
        t.celulas_sem_rotulo_com_saldo += 1;
        t.unidades_sem_rotulo += q;
      }

      if (q < 0) {
        t.celulas_negativas += 1;
        t.unidades_celulas_negativas += q;
        excecoes.push({
          categoria: "estoque_negativo",
          nivel: "sku",
          produto: produto.slice(0, 100),
          cor_codigo: cor.slice(0, 100),
          tamanho_key: k,
          tamanho_venda: rotulada ? label.slice(0, 40) : null,
          posicao_rotulada: rotulada,
          quantidade: q,
          quantidade_agregada: null,
          soma_celulas: null,
          ...descritivo,
        });
      }
    }

    t.grupos_total += 1;
    t.unidades_total += agregado;
    if (agregado > 0) {
      t.grupos_positivos += 1;
      t.unidades_positivas += agregado;
    } else if (agregado < 0) {
      t.grupos_negativos += 1;
      t.unidades_negativas += agregado;
      excecoes.push({
        categoria: "estoque_negativo",
        nivel: "agregado",
        produto: produto.slice(0, 100),
        cor_codigo: cor.slice(0, 100),
        tamanho_key: null,
        tamanho_venda: null,
        posicao_rotulada: null,
        quantidade: agregado,
        quantidade_agregada: agregado,
        soma_celulas: somaTodas,
        ...descritivo,
      });
    } else {
      t.grupos_zero += 1;
    }

    if (agregado !== somaTodas) {
      t.grupos_divergentes += 1;
      t.divergencia_liquida += agregado - somaTodas;
      excecoes.push({
        categoria: "divergencia_agregado_tamanhos",
        nivel: "agregado",
        produto: produto.slice(0, 100),
        cor_codigo: cor.slice(0, 100),
        tamanho_key: null,
        tamanho_venda: null,
        posicao_rotulada: null,
        quantidade: agregado - somaTodas,
        quantidade_agregada: agregado,
        soma_celulas: somaTodas,
        ...descritivo,
      });
    }
  }

  if (excecoes.length > MAX_EXCEPTIONS) {
    throw new CaptureError(
      "TOO_MANY_EXCEPTIONS",
      `${excecoes.length} exceptions exceed the limit of ${MAX_EXCEPTIONS}; nothing was truncated, the capture was not published`,
    );
  }

  const resumo = {
    ...t,
    referencias_com_estoque: referenciasComEstoque.size,
    categorias: CATEGORIAS,
  };

  return {
    resumo,
    excecoes,
    stats: {
      grupos: t.grupos_total,
      unidades_total: t.unidades_total,
      unidades_positivas: t.unidades_positivas,
      unidades_negativas: t.unidades_negativas,
      referencias_com_estoque: referenciasComEstoque.size,
      skus_com_estoque: t.skus_com_estoque,
      // Informational comparisons with the Consulta de Estoque (not published):
      soma_celulas_rotuladas: somaCelulasRotuladas,
      unidades_celulas_positivas_rotuladas: unidadesCelulasPositivasRotuladas,
      celulas_negativas: t.celulas_negativas,
      grupos_negativos: t.grupos_negativos,
      grupos_divergentes: t.grupos_divergentes,
      excecoes: excecoes.length,
    },
  };
}

// -----------------------------------------------------------------------------
// I/O: capture and publish. Never throws.
// -----------------------------------------------------------------------------

/** PostgREST "function not found" (migration not applied yet). */
function isMissingFunction(error) {
  const m = `${error?.code ?? ""} ${error?.message ?? ""}`;
  return /PGRST202|42883|could not find the function/i.test(m);
}

/**
 * @param {object} supabase  supabase-js client (service role)
 * @param {{ extractReconciliation: () => Promise<object[]> }} sources
 * @param {{ filial: string, dryRun?: boolean, allowEmpty?: boolean, repairText?: Function, log?: Function, now?: () => Date }} opts
 * @returns {Promise<{ status: 'publicado'|'dry_run'|'erro'|'migracao_ausente', ... }>}
 */
export async function runReconciliationCapture(supabase, sources, opts) {
  const log = opts.log ?? (() => {});
  const now = opts.now ?? (() => new Date());
  const startedAt = now();

  const registrarErro = async (code, message) => {
    try {
      const { error } = await supabase.rpc("estoque_reconciliacao_registrar_erro", {
        p_iniciado_em: startedAt.toISOString(),
        p_error_code: code,
        p_mensagem: String(message ?? "").slice(0, 500),
      });
      if (error) {
        if (isMissingFunction(error)) {
          log(
            "WARNING: reconciliation migration is not applied; the failed capture could not be recorded",
          );
        } else {
          log(`WARNING: could not record the failed reconciliation capture: ${error.message}`);
        }
      }
    } catch (e) {
      log(`WARNING: could not record the failed reconciliation capture: ${e?.message ?? e}`);
    }
  };

  let captured;
  try {
    // The source time is taken BEFORE the Linx statement is issued: the statement reads one
    // snapshot taken at or after this instant, so the stamp can understate the freshness of
    // the data by the length of the read but never overstate it.
    const lidoEm = now();
    const rows = await sources.extractReconciliation();
    const summary = summarizeLinxCapture(rows, {
      filial: opts.filial,
      repairText: opts.repairText,
      allowEmpty: opts.allowEmpty,
    });
    captured = { ...summary, lidoEm, rawRows: rows.length };
  } catch (err) {
    const code = err instanceof CaptureError ? err.code : "EXTRACTION_FAILED";
    const message = err?.message ?? String(err);
    log(
      `WARNING: reconciliation capture failed (${code}): ${message} — the inventory sync is not affected`,
    );
    if (!opts.dryRun) await registrarErro(code, message);
    return { status: "erro", errorCode: code, message };
  }

  log("--- reconciliation capture (original Linx balance) ---");
  log(`rows read:                     ${captured.rawRows}`);
  log(`signed total (ESTOQUE):        ${captured.resumo.unidades_total}`);
  log(
    `positive / negative groups:    ${captured.resumo.unidades_positivas} / ${captured.resumo.unidades_negativas}`,
  );
  log(
    `groups (+/-/0):                ${captured.resumo.grupos_positivos} / ${captured.resumo.grupos_negativos} / ${captured.resumo.grupos_zero}`,
  );
  log(
    `references / SKUs with stock:  ${captured.resumo.referencias_com_estoque} / ${captured.resumo.skus_com_estoque}`,
  );
  log(
    `negative size cells:           ${captured.resumo.celulas_negativas} (${captured.resumo.unidades_celulas_negativas} units)`,
  );
  log(
    `aggregate vs cells differences:${captured.resumo.grupos_divergentes} group(s), net ${captured.resumo.divergencia_liquida}`,
  );
  log(`exceptions to publish:         ${captured.excecoes.length}`);
  log("------------------------------------------------------");

  if (opts.dryRun) return { status: "dry_run", ...captured };

  try {
    const { data, error } = await supabase.rpc("estoque_reconciliacao_publicar", {
      p_iniciado_em: startedAt.toISOString(),
      p_fonte_lida_em: captured.lidoEm.toISOString(),
      p_filial: opts.filial,
      p_versao_consulta: QUERY_VERSION,
      p_resumo: captured.resumo,
      p_excecoes: captured.excecoes,
    });
    if (error) {
      if (isMissingFunction(error)) {
        log(
          "WARNING: reconciliation migration is not applied yet — capture skipped. " +
            "The inventory sync is not affected (apply 20261207_101 to enable it).",
        );
        return { status: "migracao_ausente" };
      }
      const code = /^[A-Z0-9_]{3,60}$/.test(error.message ?? "") ? error.message : "PUBLISH_FAILED";
      log(
        `WARNING: reconciliation publish rejected (${code}): ${error.message} — the inventory sync is not affected`,
      );
      await registrarErro(code, error.message);
      return { status: "erro", errorCode: code, message: error.message };
    }
    const row = Array.isArray(data) ? data[0] : data;
    log(
      `reconciliation capture ${row?.captura_id} published (${row?.excecoes_gravadas} exception(s))`,
    );
    return { status: "publicado", captura: row, ...captured };
  } catch (err) {
    const message = err?.message ?? String(err);
    log(`WARNING: reconciliation publish failed: ${message} — the inventory sync is not affected`);
    await registrarErro("PUBLISH_FAILED", message);
    return { status: "erro", errorCode: "PUBLISH_FAILED", message };
  }
}
