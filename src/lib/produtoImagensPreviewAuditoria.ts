import type {
  AprovacaoImagemAuditoria,
  CandidatoImagemPendente,
  EventoHistoricoImagem,
} from "@/integrations/supabase/contracts";

/**
 * Demonstration-mode data and handlers for the approvals audit and the
 * administrator corrections (Trello #64). In-memory only, used exclusively by
 * produtoImagensPreview.ts (opt-in demo build); fictitious approvals built
 * from the public Lacoste CDN images of the demo candidates.
 */

type RpcResult = { data: unknown; error: { message: string } | null };
const ok = (data: unknown): RpcResult => ({ data, error: null });
const fail = (message: string): RpcResult => ({ data: null, error: { message } });

const urlDe = (c: CandidatoImagemPendente, index: number) =>
  `https:${(c.galeria as { desktopUrl: string }[])[index].desktopUrl}`;

function linha(
  base: CandidatoImagemPendente,
  campos: Partial<AprovacaoImagemAuditoria> &
    Pick<
      AprovacaoImagemAuditoria,
      "candidato_id" | "cor_codigo" | "origem_aprovacao" | "aprovado_em"
    >,
  principal: number,
  secundaria: number | null,
): AprovacaoImagemAuditoria {
  return {
    produto: base.produto,
    lacoste_product_name: base.lacoste_product_name,
    lacoste_color_label: base.lacoste_color_label,
    aprovado_por: null,
    politica_versao: "2026-11-27",
    categoria: null,
    aprovacao_motivo: null,
    revisao_observacao: null,
    final_primary_url: urlDe(base, principal),
    final_secondary_url: secundaria === null ? null : urlDe(base, secundaria),
    candidato_origem: "aquisicao",
    publicacao_id: `pub-${campos.candidato_id}`,
    publicacao_status: "ativa",
    publicado_em: campos.aprovado_em,
    publicacao_encerrada_em: null,
    publicacao_motivo_encerramento: null,
    mais_recente: true,
    correcao_em_andamento: false,
    ...campos,
  };
}

export interface PreviewAuditoriaEstado {
  aprovacoes: AprovacaoImagemAuditoria[];
  eventos: Record<string, EventoHistoricoImagem[]>;
}

export function criarAuditoriaPreview(
  candidatos: CandidatoImagemPendente[],
): PreviewAuditoriaEstado {
  const [tenis, , bolsa, polo, poloBranca, camiseta] = candidatos;
  return {
    aprovacoes: [
      linha(
        camiseta,
        {
          candidato_id: "aud-auto-1",
          cor_codigo: "031",
          origem_aprovacao: "automatica",
          aprovado_em: "2026-11-30T14:05:00Z",
          categoria: "tshirt",
          aprovacao_motivo:
            "Política 2026-11-27: aprovação automática (categoria tshirt, confiança alta, sem ressalvas)",
        },
        0,
        null,
      ),
      linha(
        poloBranca,
        {
          candidato_id: "aud-humana-1",
          cor_codigo: "001",
          origem_aprovacao: "humana",
          aprovado_em: "2026-11-29T18:20:00Z",
          aprovado_por: "Joana",
          categoria: "polo",
        },
        3,
        null,
      ),
      linha(
        bolsa,
        {
          candidato_id: "aud-revogada-1",
          cor_codigo: "B12",
          origem_aprovacao: "humana",
          aprovado_em: "2026-11-27T13:40:00Z",
          aprovado_por: "Carlos",
          categoria: "accessory",
          publicacao_status: "revogada",
          publicacao_encerrada_em: "2026-11-28T10:00:00Z",
          publicacao_motivo_encerramento: "Cor da bolsa não confere com a etiqueta",
        },
        0,
        4,
      ),
      linha(
        polo,
        {
          candidato_id: "aud-excecao-1",
          cor_codigo: "001",
          origem_aprovacao: "excecao",
          aprovado_em: "2026-11-26T16:15:00Z",
          aprovado_por: "Ana",
          politica_versao: null,
          revisao_observacao: "Foto conferida com a peça na loja",
          publicacao_status: "pendente",
          publicado_em: null,
        },
        4,
        null,
      ),
      linha(
        tenis,
        {
          candidato_id: "aud-auto-2",
          cor_codigo: "21G",
          origem_aprovacao: "automatica",
          aprovado_em: "2026-11-25T12:00:00Z",
          categoria: "sneaker",
          aprovacao_motivo:
            "Política 2026-11-27: aprovação automática (categoria sneaker, confiança alta, sem ressalvas)",
        },
        1,
        2,
      ),
    ],
    eventos: {},
  };
}

function historico(estado: PreviewAuditoriaEstado, row: AprovacaoImagemAuditoria) {
  const base: EventoHistoricoImagem[] = [
    {
      ocorrido_em: new Date(Date.parse(row.aprovado_em) - 86_400_000).toISOString(),
      tipo: "candidato_aquisicao",
      funcionario: null,
      motivo: null,
      candidato_id: row.candidato_id,
      publicacao_id: null,
      detalhes: {},
    },
    {
      ocorrido_em: row.aprovado_em,
      tipo: `aprovacao_${row.origem_aprovacao}`,
      funcionario: row.aprovado_por,
      motivo: row.revisao_observacao ?? row.aprovacao_motivo,
      candidato_id: row.candidato_id,
      publicacao_id: null,
      detalhes: {},
    },
  ];
  if (row.publicado_em)
    base.push({
      ocorrido_em: row.publicado_em,
      tipo: "publicacao_ativada",
      funcionario: null,
      motivo: null,
      candidato_id: row.candidato_id,
      publicacao_id: row.publicacao_id,
      detalhes: {},
    });
  if (row.publicacao_status === "revogada" && !estado.eventos[row.candidato_id])
    base.push({
      ocorrido_em: row.publicacao_encerrada_em ?? row.aprovado_em,
      tipo: "revogacao",
      funcionario: "Carlos",
      motivo: row.publicacao_motivo_encerramento,
      candidato_id: row.candidato_id,
      publicacao_id: row.publicacao_id,
      detalhes: {},
    });
  return [...base, ...(estado.eventos[row.candidato_id] ?? [])].sort((a, b) =>
    b.ocorrido_em.localeCompare(a.ocorrido_em),
  );
}

function registrar(
  estado: PreviewAuditoriaEstado,
  row: AprovacaoImagemAuditoria,
  tipo: string,
  motivo: string,
) {
  (estado.eventos[row.candidato_id] ??= []).push({
    ocorrido_em: new Date().toISOString(),
    tipo,
    funcionario: "Demonstração",
    motivo,
    candidato_id: row.candidato_id,
    publicacao_id: row.publicacao_id,
    detalhes: {},
  });
}

const motivoDe = (args: Record<string, unknown>) =>
  typeof args.p_motivo === "string" ? args.p_motivo.trim() : "";

/**
 * Audit/correction RPCs of the demo client. Returns null for any other name.
 * `reabrir` receives a corrected copy to put back in the review queue.
 */
export function previewAuditoriaRpc(
  estado: PreviewAuditoriaEstado,
  name: string,
  args: Record<string, unknown>,
  reabrir: (row: AprovacaoImagemAuditoria, motivo: string) => void,
): RpcResult | null {
  switch (name) {
    case "get_produto_imagens_permissao_correcao":
      return ok(true);
    case "get_aprovacoes_imagem_auditoria": {
      const dia = (iso: string) => iso.slice(0, 10);
      return ok(
        estado.aprovacoes.filter(
          (r) =>
            (!args.p_origem || r.origem_aprovacao === args.p_origem) &&
            (!args.p_categoria || r.categoria === args.p_categoria) &&
            (!args.p_versao || r.politica_versao === args.p_versao) &&
            (!args.p_de || dia(r.aprovado_em) >= (args.p_de as string)) &&
            (!args.p_ate || dia(r.aprovado_em) <= (args.p_ate as string)),
        ),
      );
    }
    case "get_historico_imagem_cor": {
      const row = estado.aprovacoes.find(
        (r) => r.produto === args.p_produto && r.cor_codigo === args.p_cor_codigo,
      );
      return ok(row ? historico(estado, row) : []);
    }
    case "revogar_publicacao_imagem": {
      const row = estado.aprovacoes.find((r) => r.publicacao_id === args.p_publicacao_id);
      if (!row) return fail("PUBLICACAO_NAO_ENCONTRADA");
      const motivo = motivoDe(args);
      if (!motivo) return fail("MOTIVO_OBRIGATORIO");
      if (row.publicacao_status !== "ativa" && row.publicacao_status !== "pendente")
        return fail("TRANSICAO_INVALIDA");
      Object.assign(row, {
        publicacao_status: "revogada",
        publicacao_encerrada_em: new Date().toISOString(),
        publicacao_motivo_encerramento: motivo,
      });
      registrar(estado, row, "revogacao", motivo);
      return ok(null);
    }
    case "corrigir_selecao_imagem":
    case "solicitar_reaquisicao_imagem": {
      const row = estado.aprovacoes.find((r) => r.candidato_id === args.p_candidato_id);
      if (!row) return null; // a pending candidate: handled by the review mock
      const motivo = motivoDe(args);
      if (!motivo) return fail("MOTIVO_OBRIGATORIO");
      if (!row.mais_recente) return fail("CANDIDATO_NAO_E_O_MAIS_RECENTE");
      if (row.correcao_em_andamento) return fail("REAQUISICAO_PENDENTE");
      row.correcao_em_andamento = true;
      if (name === "corrigir_selecao_imagem") {
        row.mais_recente = false;
        registrar(estado, row, "correcao_selecao", motivo);
        reabrir(row, motivo);
      } else {
        registrar(estado, row, "reaquisicao", motivo);
      }
      return ok(`preview-${name}-${row.candidato_id}`);
    }
    default:
      return null;
  }
}
