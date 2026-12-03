// Supabase writes for the acquisition worker (Trello #10, Slice 2).
// service_role access only — produto_imagem_execucoes/candidatos have RLS
// enabled with zero browser-facing policies (Slice 1 migration), so this is
// the only key that can write to them. Never imported by src/ (Portal UI).

import { createClient } from "@supabase/supabase-js";

export function createWorkerClient() {
  const url = process.env.SUPABASE_URL;
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) {
    throw new Error("SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY must be set (see .env.example)");
  }
  return createClient(url, key, { auth: { persistSession: false } });
}

export async function createExecucao(supabase, modo = "aquisicao") {
  const { data, error } = await supabase
    .from("produto_imagem_execucoes")
    .insert({ modo, status: "executando" })
    .select("id")
    .single();
  if (error) throw new Error(`createExecucao failed: ${error.message}`);
  return data.id;
}

export async function completeExecucao(
  supabase,
  execucaoId,
  { status, produtosProcessados, candidatosNovos, erro },
) {
  const { error } = await supabase
    .from("produto_imagem_execucoes")
    .update({
      status,
      concluido_em: new Date().toISOString(),
      produtos_processados: produtosProcessados,
      candidatos_novos: candidatosNovos,
      erro: erro ?? null,
    })
    .eq("id", execucaoId);
  if (error) throw new Error(`completeExecucao failed: ${error.message}`);
}

// Respects the production partial unique index
// (produto_imagem_candidatos_pendente_uidx on (produto, cor_codigo) WHERE
// status = 'pendente'): checks for an existing pending row first so a
// rerun of the same exact combination is a reported no-op, not a crash.
// Approved/rejected history rows are never touched or deleted.
export async function findPendingCandidate(supabase, produto, corCodigo) {
  const { data, error } = await supabase
    .from("produto_imagem_candidatos")
    .select("id, criado_em")
    .eq("produto", produto)
    .eq("cor_codigo", corCodigo)
    .eq("status", "pendente")
    .maybeSingle();
  if (error) throw new Error(`findPendingCandidate failed: ${error.message}`);
  return data;
}

export async function insertCandidate(supabase, { execucaoId, produto, corCodigo, candidate }) {
  const row = {
    execucao_id: execucaoId,
    produto,
    cor_codigo: corCodigo,
    status: "pendente",
    lacoste_pid: candidate.lacoste_pid,
    lacoste_color_id: candidate.lacoste_color_id,
    lacoste_color_label: candidate.lacoste_color_label,
    lacoste_product_name: candidate.lacoste_product_name,
    resolved_url: candidate.resolved_url,
    verification_ok: candidate.verification_ok,
    gallery_json: candidate.gallery_json,
    limitacoes: [],
  };

  const { data, error } = await supabase
    .from("produto_imagem_candidatos")
    .insert(row)
    .select("id")
    .single();

  if (error) {
    // 23505 = unique_violation. A concurrent run could race past the
    // findPendingCandidate check above; treat that race the same as the
    // pre-check hit rather than crashing the worker.
    if (error.code === "23505") {
      return { alreadyPending: true };
    }
    throw new Error(`insertCandidate failed: ${error.message}`);
  }
  return { id: data.id };
}

// Persists advisory scoring via the narrow SECURITY DEFINER RPC (Slice 4A);
// service_role has no table-level UPDATE on candidates by design.
// Durable scoring retry limit (migration 20261201_001). An attempt is reserved
// before any paid call as a 15-minute lease with its own id; the database
// refuses a 4th consecutive attempt (TENTATIVAS_PONTUACAO_ESGOTADAS) and a
// candidate another run is scoring right now (PONTUACAO_EM_ANDAMENTO). Success
// (registrar_pontuacao_candidato, which must present the attempt id and only
// accepts the open, unexpired one) resets it.
export const ESGOTADAS = "TENTATIVAS_PONTUACAO_ESGOTADAS";
export const EM_ANDAMENTO = "PONTUACAO_EM_ANDAMENTO";

export async function iniciarTentativaPontuacao(supabase, candidatoId) {
  const { data, error } = await supabase.rpc("iniciar_tentativa_pontuacao", {
    p_candidato_id: candidatoId,
  });
  if (error) {
    const err = new Error(`iniciar_tentativa_pontuacao failed: ${error.message}`);
    err.code = error.message;
    throw err;
  }
  const row = Array.isArray(data) ? data[0] : data;
  if (!row?.tentativa_id) throw new Error("iniciar_tentativa_pontuacao: resposta sem tentativa_id");
  return { tentativa: row.tentativa, tentativaId: row.tentativa_id };
}

/**
 * Closes the attempt `tentativaId` that did not score. resultado: 'falha'
 * (counted) or 'falha_sistemica' (credits/auth outage, refunded). The database
 * accepts each attempt id once, so a refund can never be applied twice.
 */
export async function encerrarTentativaPontuacao(
  supabase,
  candidatoId,
  tentativaId,
  resultado,
  erro,
) {
  const { error } = await supabase.rpc("encerrar_tentativa_pontuacao", {
    p_candidato_id: candidatoId,
    p_tentativa_id: tentativaId,
    p_resultado: resultado,
    p_erro: String(erro ?? "").slice(0, 500),
  });
  if (error) throw new Error(`encerrar_tentativa_pontuacao failed: ${error.message}`);
}

export async function redefinirTentativasPontuacao(supabase, candidatoId) {
  const { error } = await supabase.rpc("redefinir_tentativas_pontuacao", {
    p_candidato_id: candidatoId,
  });
  if (error) throw new Error(`redefinir_tentativas_pontuacao failed: ${error.message}`);
}

/**
 * True when registrar_pontuacao_candidato refused the result because the attempt is
 * no longer the open one (lease expired or superseded, or the candidate was already
 * scored). The result was discarded by the database and there is nothing to close.
 */
export function resultadoDescartado(err) {
  return /TENTATIVA_NAO_ABERTA|JA_PONTUADO/.test(String(err?.message ?? ""));
}

export async function registrarPontuacao(supabase, params) {
  const { error } = await supabase.rpc("registrar_pontuacao_candidato", params);
  if (error) throw new Error(`registrar_pontuacao_candidato failed: ${error.message}`);
}
