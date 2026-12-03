import { useEffect } from "react";
import { useQuery } from "@tanstack/react-query";

import { supabase } from "@/integrations/supabase/client";
import {
  isCandidatoImagemRejeitado,
  isReaquisicaoImagemPendente,
  type CandidatoImagemRejeitado,
  type ReaquisicaoImagemPendente,
} from "@/integrations/supabase/contracts";
import { useSessionErrorHandler } from "@/hooks/useSessionErrorHandler";

export const REAQUISICOES_IMAGEM_PENDENTES_QUERY_KEY = ["reaquisicoes-imagem-pendentes"] as const;
export const CANDIDATOS_IMAGEM_REJEITADOS_QUERY_KEY = ["candidatos-imagem-rejeitados"] as const;

const LIMITE_REJEITADOS = 200;

/** Outstanding reacquisition requests (image managers; the RPC enforces the capability). */
export function useReaquisicoesImagemPendentes(sessionToken: string | null) {
  const handleSessionError = useSessionErrorHandler();
  const query = useQuery({
    queryKey: REAQUISICOES_IMAGEM_PENDENTES_QUERY_KEY,
    queryFn: async (): Promise<ReaquisicaoImagemPendente[]> => {
      const { data, error } = await supabase.rpc("get_reaquisicoes_imagem_pendentes", {
        p_session_token: sessionToken as string,
      });
      if (error) throw error;
      const rows = Array.isArray(data) ? data : [];
      if (!rows.every(isReaquisicaoImagemPendente)) {
        throw new Error("get_reaquisicoes_imagem_pendentes returned an unexpected row shape");
      }
      return rows;
    },
    enabled: sessionToken !== null,
    staleTime: 15_000,
  });
  useEffect(() => {
    if (query.error) handleSessionError(query.error);
  }, [query.error, handleSessionError]);
  return query;
}

/** Rejected candidates that are the latest of their colour, for a new acquisition request. */
export function useCandidatosImagemRejeitados(sessionToken: string | null) {
  const handleSessionError = useSessionErrorHandler();
  const query = useQuery({
    queryKey: CANDIDATOS_IMAGEM_REJEITADOS_QUERY_KEY,
    queryFn: async (): Promise<CandidatoImagemRejeitado[]> => {
      const { data, error } = await supabase.rpc("get_candidatos_imagem_rejeitados", {
        p_session_token: sessionToken as string,
        p_limite: LIMITE_REJEITADOS,
      });
      if (error) throw error;
      const rows = Array.isArray(data) ? data : [];
      if (!rows.every(isCandidatoImagemRejeitado)) {
        throw new Error("get_candidatos_imagem_rejeitados returned an unexpected row shape");
      }
      return rows;
    },
    enabled: sessionToken !== null,
    staleTime: 15_000,
  });
  useEffect(() => {
    if (query.error) handleSessionError(query.error);
  }, [query.error, handleSessionError]);
  return query;
}
