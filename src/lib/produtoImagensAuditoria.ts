import {
  IMAGENS_PRODUTO_APROVADO_EM_PREFIX,
  IMAGENS_PRODUTO_APROVADO_POR_PREFIX,
  IMAGENS_PRODUTO_PUBLICACAO_STATUS_LABELS,
  IMAGENS_PRODUTO_SEM_PUBLICACAO_LABEL,
} from "@/config/constants";
import type { AprovacaoImagemAuditoria } from "@/integrations/supabase/contracts";
import { formatManaus } from "@/lib/session";

/** "Aprovado em dd/mm/aaaa hh:mm por <apelido>" (no reviewer for automatic approvals). */
export function resumoAprovacao(row: AprovacaoImagemAuditoria): string {
  const quem = row.aprovado_por
    ? ` ${IMAGENS_PRODUTO_APROVADO_POR_PREFIX} ${row.aprovado_por}`
    : "";
  return `${IMAGENS_PRODUTO_APROVADO_EM_PREFIX} ${formatManaus(row.aprovado_em)}${quem}`;
}

export function statusPublicacaoLabel(row: AprovacaoImagemAuditoria): string {
  return row.publicacao_status
    ? IMAGENS_PRODUTO_PUBLICACAO_STATUS_LABELS[row.publicacao_status]
    : IMAGENS_PRODUTO_SEM_PUBLICACAO_LABEL;
}
