import { useEffect } from "react";
import { useQuery } from "@tanstack/react-query";

import { supabase } from "@/integrations/supabase/client";
import { useSessionErrorHandler } from "@/hooks/useSessionErrorHandler";

export const IMAGENS_PRODUTO_PERMISSAO_CORRECAO_QUERY_KEY = [
  "imagens-produto-permissao-correcao",
] as const;

/**
 * Whether the current employee may use the administrator corrections
 * (funcionarios.pode_corrigir_imagens_produto AND pode_gerenciar_imagens_produto).
 * UI only: every corrective RPC re-checks both capabilities server-side. A
 * failed check is treated as "no" — corrections are never offered by default.
 */
export function useImagensProdutoPermissaoCorrecao(sessionToken: string | null) {
  const handleSessionError = useSessionErrorHandler();

  const query = useQuery({
    queryKey: IMAGENS_PRODUTO_PERMISSAO_CORRECAO_QUERY_KEY,
    queryFn: async () => {
      const { data, error } = await supabase.rpc("get_produto_imagens_permissao_correcao", {
        p_session_token: sessionToken as string,
      });
      if (error) throw error;
      return data === true;
    },
    enabled: sessionToken !== null,
    staleTime: 5 * 60_000,
  });

  useEffect(() => {
    if (query.error) handleSessionError(query.error);
  }, [query.error, handleSessionError]);

  return query.data === true;
}
