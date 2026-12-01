import { useState } from "react";
import { ArrowLeft, Loader2 } from "lucide-react";

import { ConfirmarComMotivoDialog } from "@/components/imagensProduto/ImagensProdutoDialogos";
import { ImagemLacoste } from "@/components/imagensProduto/ImagensProdutoGaleria";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import {
  IMAGENS_PRODUTO_CATEGORIA_LABELS,
  IMAGENS_PRODUTO_CORRECAO_EM_ANDAMENTO_MESSAGE,
  IMAGENS_PRODUTO_CORRIGIR_CONFIRMAR_LABEL,
  IMAGENS_PRODUTO_CORRIGIR_DESCRICAO,
  IMAGENS_PRODUTO_CORRIGIR_LABEL,
  IMAGENS_PRODUTO_CORRIGIR_MOTIVO_LABEL,
  IMAGENS_PRODUTO_CORRIGIR_OK_MESSAGE,
  IMAGENS_PRODUTO_CORRIGIR_TITLE,
  IMAGENS_PRODUTO_COR_PREFIX,
  IMAGENS_PRODUTO_HISTORICO_ERRO_MESSAGE,
  IMAGENS_PRODUTO_HISTORICO_TIPOS,
  IMAGENS_PRODUTO_HISTORICO_TITLE,
  IMAGENS_PRODUTO_HISTORICO_VAZIO_MESSAGE,
  IMAGENS_PRODUTO_NAO_MAIS_RECENTE_MESSAGE,
  IMAGENS_PRODUTO_ORIGEM_APROVACAO_LABELS,
  IMAGENS_PRODUTO_PRINCIPAL_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_CONFIRMAR_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_DESCRICAO_APROVADO,
  IMAGENS_PRODUTO_REAQUISICAO_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_MOTIVO_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_OK_MESSAGE,
  IMAGENS_PRODUTO_REAQUISICAO_TITLE,
  IMAGENS_PRODUTO_REVOGAR_CONFIRMAR_LABEL,
  IMAGENS_PRODUTO_REVOGAR_DESCRICAO,
  IMAGENS_PRODUTO_REVOGAR_LABEL,
  IMAGENS_PRODUTO_REVOGAR_MOTIVO_LABEL,
  IMAGENS_PRODUTO_REVOGAR_OK_MESSAGE,
  IMAGENS_PRODUTO_REVOGAR_TITLE,
  IMAGENS_PRODUTO_SECUNDARIA_LABEL,
  IMAGENS_PRODUTO_SEM_NOME_LABEL,
  IMAGENS_PRODUTO_SEM_SECUNDARIA_LABEL,
  IMAGENS_PRODUTO_VERSAO_PREFIX,
  IMAGENS_PRODUTO_VOLTAR_FILA_LABEL,
} from "@/config/constants";
import { useHistoricoImagemCor } from "@/hooks/useAprovacoesImagemAuditoria";
import { useCandidatoImagemActions } from "@/hooks/useCandidatoImagemActions";
import type { AprovacaoImagemAuditoria } from "@/integrations/supabase/contracts";
import { resumoAprovacao, statusPublicacaoLabel } from "@/lib/produtoImagensAuditoria";
import { formatManaus } from "@/lib/session";

type Acao = "revogar" | "corrigir" | "reaquisicao";

const ACOES: Record<
  Acao,
  { titulo: string; descricao: string; motivo: string; confirmar: string; ok: string }
> = {
  revogar: {
    titulo: IMAGENS_PRODUTO_REVOGAR_TITLE,
    descricao: IMAGENS_PRODUTO_REVOGAR_DESCRICAO,
    motivo: IMAGENS_PRODUTO_REVOGAR_MOTIVO_LABEL,
    confirmar: IMAGENS_PRODUTO_REVOGAR_CONFIRMAR_LABEL,
    ok: IMAGENS_PRODUTO_REVOGAR_OK_MESSAGE,
  },
  corrigir: {
    titulo: IMAGENS_PRODUTO_CORRIGIR_TITLE,
    descricao: IMAGENS_PRODUTO_CORRIGIR_DESCRICAO,
    motivo: IMAGENS_PRODUTO_CORRIGIR_MOTIVO_LABEL,
    confirmar: IMAGENS_PRODUTO_CORRIGIR_CONFIRMAR_LABEL,
    ok: IMAGENS_PRODUTO_CORRIGIR_OK_MESSAGE,
  },
  reaquisicao: {
    titulo: IMAGENS_PRODUTO_REAQUISICAO_TITLE,
    descricao: IMAGENS_PRODUTO_REAQUISICAO_DESCRICAO_APROVADO,
    motivo: IMAGENS_PRODUTO_REAQUISICAO_MOTIVO_LABEL,
    confirmar: IMAGENS_PRODUTO_REAQUISICAO_CONFIRMAR_LABEL,
    ok: IMAGENS_PRODUTO_REAQUISICAO_OK_MESSAGE,
  },
};

interface Props {
  aprovacao: AprovacaoImagemAuditoria;
  sessionToken: string;
  podeCorrigir: boolean;
  onVoltar: () => void;
}

/**
 * One approval: final images, decision, publication, the colour's timeline and
 * the corrective actions. Revocation follows the existing image-manager rule;
 * correction and reacquisition are offered to administrators only. Every rule
 * is re-checked by the RPCs.
 */
export function ImagensProdutoAuditoriaDetalhe({
  aprovacao: a,
  sessionToken,
  podeCorrigir,
  onVoltar,
}: Props) {
  const actions = useCandidatoImagemActions(sessionToken);
  const historico = useHistoricoImagemCor(sessionToken, a.produto, a.cor_codigo);
  const [acao, setAcao] = useState<Acao | null>(null);
  const [aviso, setAviso] = useState<string | null>(null);

  const podeRevogar =
    a.publicacao_id !== null &&
    (a.publicacao_status === "ativa" || a.publicacao_status === "pendente");
  const correcaoLiberada = podeCorrigir && a.mais_recente && !a.correcao_em_andamento;
  const bloqueioCorrecao = !podeCorrigir
    ? null
    : !a.mais_recente
      ? IMAGENS_PRODUTO_NAO_MAIS_RECENTE_MESSAGE
      : a.correcao_em_andamento
        ? IMAGENS_PRODUTO_CORRECAO_EM_ANDAMENTO_MESSAGE
        : null;

  const abrir = (qual: Acao) => {
    actions.clearError();
    setAviso(null);
    setAcao(qual);
  };

  const confirmar = async (motivo: string) => {
    if (!acao) return;
    const ok =
      acao === "revogar"
        ? await actions.revogar(a.publicacao_id as string, motivo)
        : acao === "corrigir"
          ? await actions.corrigirSelecao(a.candidato_id, motivo)
          : await actions.solicitarReaquisicao(a.candidato_id, motivo);
    if (ok) {
      setAviso(ACOES[acao].ok);
      setAcao(null);
    }
  };

  return (
    <div className="flex flex-col gap-4">
      <header className="flex items-start gap-3">
        <Button
          type="button"
          variant="ghost"
          size="icon"
          className="min-touch shrink-0"
          onClick={onVoltar}
          disabled={actions.busy}
          aria-label={IMAGENS_PRODUTO_VOLTAR_FILA_LABEL}
        >
          <ArrowLeft className="h-5 w-5" aria-hidden />
        </Button>
        <div className="flex flex-col gap-0.5">
          <h2 className="text-lg font-semibold text-foreground">
            {a.produto} · {a.cor_codigo}
          </h2>
          <span className="text-sm text-foreground">
            {a.lacoste_product_name ?? IMAGENS_PRODUTO_SEM_NOME_LABEL}
          </span>
          {a.lacoste_color_label && (
            <span className="text-xs text-muted-foreground">
              {IMAGENS_PRODUTO_COR_PREFIX}: {a.lacoste_color_label}
            </span>
          )}
        </div>
      </header>

      {aviso && (
        <p role="status" className="rounded-lg border border-border bg-muted p-3 text-sm">
          {aviso}
        </p>
      )}

      <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_20rem]">
        <div className="grid grid-cols-2 gap-3">
          <figure className="flex flex-col gap-1">
            <ImagemLacoste
              url={a.final_primary_url}
              alt={IMAGENS_PRODUTO_PRINCIPAL_LABEL}
              className="aspect-square w-full rounded-lg border border-border"
            />
            <figcaption className="text-xs text-muted-foreground">
              {IMAGENS_PRODUTO_PRINCIPAL_LABEL}
            </figcaption>
          </figure>
          <figure className="flex flex-col gap-1">
            <ImagemLacoste
              url={a.final_secondary_url}
              alt={IMAGENS_PRODUTO_SECUNDARIA_LABEL}
              className="aspect-square w-full rounded-lg border border-border"
            />
            <figcaption className="text-xs text-muted-foreground">
              {a.final_secondary_url
                ? IMAGENS_PRODUTO_SECUNDARIA_LABEL
                : IMAGENS_PRODUTO_SEM_SECUNDARIA_LABEL}
            </figcaption>
          </figure>
        </div>

        <aside className="flex flex-col gap-3 rounded-xl border border-border bg-card p-4">
          <div className="flex flex-wrap gap-1">
            <Badge variant={a.origem_aprovacao === "humana" ? "secondary" : "outline"}>
              {IMAGENS_PRODUTO_ORIGEM_APROVACAO_LABELS[a.origem_aprovacao]}
            </Badge>
            <Badge variant={a.publicacao_status === "revogada" ? "destructive" : "secondary"}>
              {statusPublicacaoLabel(a)}
            </Badge>
          </div>
          <p className="text-sm text-foreground">{resumoAprovacao(a)}</p>
          {a.publicado_em && (
            <p className="text-xs text-muted-foreground">
              {IMAGENS_PRODUTO_HISTORICO_TIPOS.publicacao_ativada}: {formatManaus(a.publicado_em)}
            </p>
          )}
          {a.publicacao_motivo_encerramento && (
            <p className="text-xs text-muted-foreground">{a.publicacao_motivo_encerramento}</p>
          )}
          {(a.aprovacao_motivo || a.revisao_observacao) && (
            <p className="text-xs text-muted-foreground">
              {a.aprovacao_motivo ?? a.revisao_observacao}
            </p>
          )}
          <p className="text-xs text-muted-foreground">
            {a.categoria ? (IMAGENS_PRODUTO_CATEGORIA_LABELS[a.categoria] ?? a.categoria) : "—"}
            {a.politica_versao ? ` · ${IMAGENS_PRODUTO_VERSAO_PREFIX} ${a.politica_versao}` : ""}
          </p>

          {actions.errorMessage && acao === null && (
            <p role="alert" className="text-sm text-destructive">
              {actions.errorMessage}
            </p>
          )}

          <div className="flex flex-col gap-2 border-t border-border pt-3">
            {podeRevogar && (
              <Button
                type="button"
                variant="outline"
                className="min-touch text-destructive hover:text-destructive"
                disabled={actions.busy}
                onClick={() => abrir("revogar")}
              >
                {IMAGENS_PRODUTO_REVOGAR_LABEL}
              </Button>
            )}
            {podeCorrigir && (
              <>
                <Button
                  type="button"
                  variant="outline"
                  className="min-touch"
                  disabled={actions.busy || !correcaoLiberada}
                  onClick={() => abrir("corrigir")}
                >
                  {IMAGENS_PRODUTO_CORRIGIR_LABEL}
                </Button>
                <Button
                  type="button"
                  variant="ghost"
                  className="min-touch"
                  disabled={actions.busy || !correcaoLiberada}
                  onClick={() => abrir("reaquisicao")}
                >
                  {IMAGENS_PRODUTO_REAQUISICAO_LABEL}
                </Button>
              </>
            )}
            {bloqueioCorrecao && (
              <p className="text-xs text-muted-foreground">{bloqueioCorrecao}</p>
            )}
          </div>
        </aside>
      </div>

      <section className="flex flex-col gap-2 rounded-xl border border-border bg-card p-4">
        <h3 className="text-sm font-semibold text-foreground">{IMAGENS_PRODUTO_HISTORICO_TITLE}</h3>
        {historico.isLoading && (
          <Loader2 className="h-4 w-4 animate-spin text-muted-foreground" aria-label="Carregando" />
        )}
        {historico.isError && (
          <p className="text-sm text-destructive">{IMAGENS_PRODUTO_HISTORICO_ERRO_MESSAGE}</p>
        )}
        {historico.data && historico.data.length === 0 && (
          <p className="text-sm text-muted-foreground">{IMAGENS_PRODUTO_HISTORICO_VAZIO_MESSAGE}</p>
        )}
        {historico.data && historico.data.length > 0 && (
          <ol className="flex flex-col gap-2">
            {historico.data.map((evento, i) => (
              <li
                key={`${evento.ocorrido_em}-${evento.tipo}-${i}`}
                className="flex flex-col border-l-2 border-border pl-3"
              >
                <span className="text-sm text-foreground">
                  {IMAGENS_PRODUTO_HISTORICO_TIPOS[evento.tipo] ?? evento.tipo}
                  {evento.funcionario ? ` — ${evento.funcionario}` : ""}
                </span>
                <span className="text-xs text-muted-foreground">
                  {formatManaus(evento.ocorrido_em)}
                </span>
                {evento.motivo && (
                  <span className="text-xs text-muted-foreground">{evento.motivo}</span>
                )}
              </li>
            ))}
          </ol>
        )}
      </section>

      {acao && (
        <ConfirmarComMotivoDialog
          open
          busy={actions.busy}
          onOpenChange={(open) => !open && setAcao(null)}
          titulo={ACOES[acao].titulo}
          descricao={ACOES[acao].descricao}
          motivoLabel={ACOES[acao].motivo}
          confirmarLabel={ACOES[acao].confirmar}
          destrutivo={acao !== "corrigir"}
          erro={actions.errorMessage}
          onConfirmar={(motivo) => void confirmar(motivo)}
        />
      )}
    </div>
  );
}
