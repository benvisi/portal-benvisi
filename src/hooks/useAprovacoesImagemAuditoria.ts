import { useEffect } from "react";
import { useQuery } from "@tanstack/react-query";

import { supabase } from "@/integrations/supabase/client";
import {
  isAprovacaoImagemAuditoria,
  isEventoHistoricoImagem,
  type AprovacaoImagemAuditoria,
  type EventoHistoricoImagem,
  type OrigemAprovacaoImagem,
} from "@/integrations/supabase/contracts";
import { useSessionErrorHandler } from "@/hooks/useSessionErrorHandler";

export const APROVACOES_IMAGEM_AUDITORIA_QUERY_KEY = ["aprovacoes-imagem-auditoria"] as const;
export const HISTORICO_IMAGEM_COR_QUERY_KEY = ["historico-imagem-cor"] as const;

/** Approvals audit filters; null means "any". Dates are yyyy-mm-dd (Manaus calendar days). */
export interface FiltrosAuditoriaImagem {
  origem: OrigemAprovacaoImagem | null;
  de: string | null;
  ate: string | null;
  categoria: string | null;
  versao: string | null;
}

export const FILTROS_AUDITORIA_VAZIOS: FiltrosAuditoriaImagem = {
  origem: null,
  de: null,
  ate: null,
  categoria: null,
  versao: null,
};

const LIMITE_AUDITORIA = 200;

export async function fetchAprovacoesImagemAuditoria(
  sessionToken: string,
  filtros: FiltrosAuditoriaImagem,
): Promise<AprovacaoImagemAuditoria[]> {
  const { data, error } = await supabase.rpc("get_aprovacoes_imagem_auditoria", {
    p_session_token: sessionToken,
    p_origem: filtros.origem,
    p_de: filtros.de,
    p_ate: filtros.ate,
    p_categoria: filtros.categoria,
    p_versao: filtros.versao?.trim() || null,
    p_limite: LIMITE_AUDITORIA,
  });
  if (error) throw error;
  const rows = Array.isArray(data) ? data : [];
  if (!rows.every(isAprovacaoImagemAuditoria)) {
    throw new Error("get_aprovacoes_imagem_auditoria returned an unexpected row shape");
  }
  return rows;
}

/** Approvals audit list (image managers; the RPC enforces the capability). */
export function useAprovacoesImagemAuditoria(
  sessionToken: string | null,
  filtros: FiltrosAuditoriaImagem,
) {
  const handleSessionError = useSessionErrorHandler();
  const query = useQuery({
    queryKey: [...APROVACOES_IMAGEM_AUDITORIA_QUERY_KEY, filtros],
    queryFn: () => fetchAprovacoesImagemAuditoria(sessionToken as string, filtros),
    enabled: sessionToken !== null,
    staleTime: 15_000,
  });
  useEffect(() => {
    if (query.error) handleSessionError(query.error);
  }, [query.error, handleSessionError]);
  return query;
}

/** Read-only timeline of one colour: acquisitions, decisions, publications, admin actions. */
export function useHistoricoImagemCor(
  sessionToken: string | null,
  produto: string,
  corCodigo: string,
) {
  const handleSessionError = useSessionErrorHandler();
  const query = useQuery({
    queryKey: [...HISTORICO_IMAGEM_COR_QUERY_KEY, produto, corCodigo],
    queryFn: async (): Promise<EventoHistoricoImagem[]> => {
      const { data, error } = await supabase.rpc("get_historico_imagem_cor", {
        p_session_token: sessionToken as string,
        p_produto: produto,
        p_cor_codigo: corCodigo,
      });
      if (error) throw error;
      const rows = Array.isArray(data) ? data : [];
      if (!rows.every(isEventoHistoricoImagem)) {
        throw new Error("get_historico_imagem_cor returned an unexpected row shape");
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
