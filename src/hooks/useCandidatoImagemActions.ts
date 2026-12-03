import { useCallback, useRef, useState } from "react";
import { useQueryClient } from "@tanstack/react-query";

import { supabase } from "@/integrations/supabase/client";
import {
  APROVACOES_IMAGEM_AUDITORIA_QUERY_KEY,
  HISTORICO_IMAGEM_COR_QUERY_KEY,
} from "@/hooks/useAprovacoesImagemAuditoria";
import { CANDIDATOS_IMAGEM_PENDENTES_QUERY_KEY } from "@/hooks/useCandidatosImagemPendentes";
import {
  CANDIDATOS_IMAGEM_REJEITADOS_QUERY_KEY,
  REAQUISICOES_IMAGEM_PENDENTES_QUERY_KEY,
} from "@/hooks/useReaquisicoesImagem";
import { useSessionErrorHandler } from "@/hooks/useSessionErrorHandler";
import { getImagensProdutoErrorMessage, type SelecaoImagens } from "@/lib/produtoImagens";

const QUERIES_AFETADAS = [
  CANDIDATOS_IMAGEM_PENDENTES_QUERY_KEY,
  APROVACOES_IMAGEM_AUDITORIA_QUERY_KEY,
  HISTORICO_IMAGEM_COR_QUERY_KEY,
  REAQUISICOES_IMAGEM_PENDENTES_QUERY_KEY,
  CANDIDATOS_IMAGEM_REJEITADOS_QUERY_KEY,
];

/**
 * Review mutations: aprovar_candidato_imagem and rejeitar_candidato_imagem,
 * plus the administrator corrections of Trello #64 (revogar_publicacao_imagem,
 * corrigir_selecao_imagem, solicitar_reaquisicao_imagem,
 * cancelar_reaquisicao_imagem,
 * aprovar_candidato_imagem_excecao). Approval only records a decision (it
 * creates a PENDING publication for the worker); nothing here uploads or
 * publishes an image. Every permission and rule is enforced by the RPCs;
 * the browser never sends a reviewer identity or a role.
 *
 * A ref (not state) guards double submission so two calls in the same tick
 * cannot both reach the RPC. Success is only reported once the RPC resolves
 * without error, after which the queue, the audit list and the history are
 * refetched.
 */
export function useCandidatoImagemActions(sessionToken: string | null) {
  const queryClient = useQueryClient();
  const handleSessionError = useSessionErrorHandler();
  const inFlight = useRef(false);
  const [busy, setBusy] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  const invalidar = useCallback(
    () =>
      Promise.all(QUERIES_AFETADAS.map((queryKey) => queryClient.invalidateQueries({ queryKey }))),
    [queryClient],
  );

  const run = useCallback(
    async (call: () => Promise<boolean>): Promise<boolean> => {
      if (inFlight.current || !sessionToken) return false;
      inFlight.current = true;
      setBusy(true);
      setErrorMessage(null);
      try {
        const ok = await call();
        if (!ok) throw new Error("review RPC did not report success");
        await invalidar();
        return true;
      } catch (error) {
        if (handleSessionError(error)) return false;
        setErrorMessage(getImagensProdutoErrorMessage(error));
        // The lists may be stale (e.g. already reviewed elsewhere).
        void invalidar();
        return false;
      } finally {
        inFlight.current = false;
        setBusy(false);
      }
    },
    [sessionToken, invalidar, handleSessionError],
  );

  const aprovar = useCallback(
    (candidatoId: string, selecao: SelecaoImagens, observacao: string) =>
      run(async () => {
        if (selecao.principal === null) throw new Error("primary image not selected");
        const { data, error } = await supabase.rpc("aprovar_candidato_imagem", {
          p_session_token: sessionToken as string,
          p_candidato_id: candidatoId,
          p_indice_principal: selecao.principal,
          p_indice_secundaria: selecao.secundaria,
          p_observacao: observacao.trim() || null,
        });
        if (error) throw error;
        return typeof data === "string" && data.length > 0;
      }),
    [run, sessionToken],
  );

  const rejeitar = useCallback(
    (candidatoId: string, motivo: string) =>
      run(async () => {
        const { error } = await supabase.rpc("rejeitar_candidato_imagem", {
          p_session_token: sessionToken as string,
          p_candidato_id: candidatoId,
          p_observacao: motivo.trim(),
        });
        if (error) throw error;
        return true;
      }),
    [run, sessionToken],
  );

  /** Administrator exception: the product-only confirmation is an explicit user act. */
  const aprovarExcecao = useCallback(
    (candidatoId: string, selecao: SelecaoImagens, motivo: string, confirmado: boolean) =>
      run(async () => {
        if (selecao.principal === null) throw new Error("primary image not selected");
        const { data, error } = await supabase.rpc("aprovar_candidato_imagem_excecao", {
          p_session_token: sessionToken as string,
          p_candidato_id: candidatoId,
          p_indice_principal: selecao.principal,
          p_indice_secundaria: selecao.secundaria,
          p_motivo: motivo.trim(),
          p_confirmo_somente_produto: confirmado,
        });
        if (error) throw error;
        return typeof data === "string" && data.length > 0;
      }),
    [run, sessionToken],
  );

  const revogar = useCallback(
    (publicacaoId: string, motivo: string) =>
      run(async () => {
        const { error } = await supabase.rpc("revogar_publicacao_imagem", {
          p_session_token: sessionToken as string,
          p_publicacao_id: publicacaoId,
          p_motivo: motivo.trim(),
        });
        if (error) throw error;
        return true;
      }),
    [run, sessionToken],
  );

  const corrigirSelecao = useCallback(
    (candidatoId: string, motivo: string) =>
      run(async () => {
        const { data, error } = await supabase.rpc("corrigir_selecao_imagem", {
          p_session_token: sessionToken as string,
          p_candidato_id: candidatoId,
          p_motivo: motivo.trim(),
        });
        if (error) throw error;
        return typeof data === "string" && data.length > 0;
      }),
    [run, sessionToken],
  );

  const solicitarReaquisicao = useCallback(
    (candidatoId: string, motivo: string) =>
      run(async () => {
        const { data, error } = await supabase.rpc("solicitar_reaquisicao_imagem", {
          p_session_token: sessionToken as string,
          p_candidato_id: candidatoId,
          p_motivo: motivo.trim(),
        });
        if (error) throw error;
        return typeof data === "string" && data.length > 0;
      }),
    [run, sessionToken],
  );

  const cancelarReaquisicao = useCallback(
    (eventoId: string, motivo: string) =>
      run(async () => {
        const { data, error } = await supabase.rpc("cancelar_reaquisicao_imagem", {
          p_session_token: sessionToken as string,
          p_evento_id: eventoId,
          p_motivo: motivo.trim(),
        });
        if (error) throw error;
        return typeof data === "string" && data.length > 0;
      }),
    [run, sessionToken],
  );

  const clearError = useCallback(() => setErrorMessage(null), []);

  return {
    busy,
    errorMessage,
    clearError,
    aprovar,
    rejeitar,
    aprovarExcecao,
    revogar,
    corrigirSelecao,
    solicitarReaquisicao,
    cancelarReaquisicao,
  };
}
