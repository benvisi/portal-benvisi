import type {
  CandidatoImagemRejeitado,
  ReaquisicaoImagemPendente,
} from "@/integrations/supabase/contracts";

/**
 * Demonstration-mode data and handlers for the reacquisition tab (cancelling a
 * request, requesting a new acquisition for a rejected candidate). In-memory
 * only, used exclusively by produtoImagensPreview.ts (opt-in demo build).
 */

type RpcResult = { data: unknown; error: { message: string } | null };
const ok = (data: unknown): RpcResult => ({ data, error: null });
const fail = (message: string): RpcResult => ({ data: null, error: { message } });

export interface PreviewReaquisicaoEstado {
  pendentes: ReaquisicaoImagemPendente[];
  rejeitadas: CandidatoImagemRejeitado[];
}

export function criarReaquisicaoPreview(): PreviewReaquisicaoEstado {
  const agora = Date.now();
  return {
    pendentes: [
      {
        evento_id: "preview-evento-1",
        produto: "TH7000-23",
        cor_codigo: "02A",
        lacoste_product_name: "Polo slim fit (demonstração)",
        lacoste_color_label: "Azul-marinho",
        solicitado_em: new Date(agora - 3_600_000).toISOString(),
        solicitado_por: "Demonstração",
        motivo: "Fotos antigas no site",
        candidato_id: "preview-cand-1",
      },
    ],
    rejeitadas: [
      {
        candidato_id: "preview-rej-1",
        produto: "AH1234-12",
        cor_codigo: "031",
        lacoste_product_name: "Camiseta gola redonda (demonstração)",
        lacoste_color_label: "Branco",
        rejeitado_em: new Date(agora - 86_400_000).toISOString(),
        rejeitado_por: "Demonstração",
        motivo: "Todas as fotos com modelo",
        candidato_origem: "aquisicao",
      },
    ],
  };
}

const motivoDe = (args: Record<string, unknown>) =>
  typeof args.p_motivo === "string" ? args.p_motivo.trim() : "";

/** Returns null for any RPC that is not part of the reacquisition tab. */
export function previewReaquisicaoRpc(
  estado: PreviewReaquisicaoEstado,
  name: string,
  args: Record<string, unknown>,
): RpcResult | null {
  switch (name) {
    case "get_reaquisicoes_imagem_pendentes":
      return ok(estado.pendentes);
    case "get_candidatos_imagem_rejeitados":
      return ok(estado.rejeitadas);
    case "cancelar_reaquisicao_imagem": {
      const alvo = estado.pendentes.find((p) => p.evento_id === args.p_evento_id);
      if (!alvo) return fail("REAQUISICAO_NAO_PENDENTE");
      if (!motivoDe(args)) return fail("MOTIVO_OBRIGATORIO");
      estado.pendentes = estado.pendentes.filter((p) => p !== alvo);
      return ok(`preview-cancelamento-${alvo.evento_id}`);
    }
    case "solicitar_reaquisicao_imagem": {
      const alvo = estado.rejeitadas.find((r) => r.candidato_id === args.p_candidato_id);
      if (!alvo) return null; // a pending or approved candidate: handled elsewhere
      const motivo = motivoDe(args);
      if (!motivo) return fail("MOTIVO_OBRIGATORIO");
      estado.rejeitadas = estado.rejeitadas.filter((r) => r !== alvo);
      estado.pendentes = [
        ...estado.pendentes,
        {
          evento_id: `preview-evento-${alvo.candidato_id}`,
          produto: alvo.produto,
          cor_codigo: alvo.cor_codigo,
          lacoste_product_name: alvo.lacoste_product_name,
          lacoste_color_label: alvo.lacoste_color_label,
          solicitado_em: new Date().toISOString(),
          solicitado_por: "Demonstração",
          motivo,
          candidato_id: alvo.candidato_id,
        },
      ];
      return ok(`preview-reaquisicao-${alvo.candidato_id}`);
    }
    default:
      return null;
  }
}
