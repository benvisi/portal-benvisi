import { Loader2 } from "lucide-react";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import {
  IMAGENS_PRODUTO_ADQUIRIDO_PREFIX,
  IMAGENS_PRODUTO_COR_PREFIX,
  IMAGENS_PRODUTO_ERRO_CARREGAR_MESSAGE,
  IMAGENS_PRODUTO_ESTADO_BADGES,
  IMAGENS_PRODUTO_FILA_VAZIO_MESSAGE,
  IMAGENS_PRODUTO_ORIGEM_CORRECAO_LABEL,
  IMAGENS_PRODUTO_ORIGEM_REAQUISICAO_LABEL,
  IMAGENS_PRODUTO_REVISAR_LABEL,
  IMAGENS_PRODUTO_SEM_NOME_LABEL,
  IMAGENS_PRODUTO_TENTAR_NOVAMENTE_LABEL,
  IMAGENS_PRODUTO_TENTATIVAS_LABEL,
} from "@/config/constants";
import type { CandidatoImagemPendente } from "@/integrations/supabase/contracts";
import { formatManaus } from "@/lib/session";

interface ImagensProdutoFilaProps {
  candidatos: CandidatoImagemPendente[] | undefined;
  isLoading: boolean;
  isError: boolean;
  onRetry: () => void;
  onSelecionar: (id: string) => void;
  /** Message when the (filtered) list is empty. */
  vazioMessage?: string;
}

const ORIGEM_LABELS = {
  aquisicao: null,
  correcao: IMAGENS_PRODUTO_ORIGEM_CORRECAO_LABEL,
  reaquisicao: IMAGENS_PRODUTO_ORIGEM_REAQUISICAO_LABEL,
} as const;

/** Pending review queue; one row per produto/cor candidate, with its review state. */
export function ImagensProdutoFila({
  candidatos,
  isLoading,
  isError,
  onRetry,
  onSelecionar,
  vazioMessage = IMAGENS_PRODUTO_FILA_VAZIO_MESSAGE,
}: ImagensProdutoFilaProps) {
  if (isLoading) {
    return (
      <div className="flex items-center justify-center py-10">
        <Loader2 className="h-5 w-5 animate-spin text-muted-foreground" aria-label="Carregando" />
      </div>
    );
  }

  if (isError) {
    return (
      <div className="flex flex-col items-center gap-4 py-10 text-center">
        <p className="text-sm text-destructive">{IMAGENS_PRODUTO_ERRO_CARREGAR_MESSAGE}</p>
        <Button type="button" variant="outline" onClick={onRetry}>
          {IMAGENS_PRODUTO_TENTAR_NOVAMENTE_LABEL}
        </Button>
      </div>
    );
  }

  if (!candidatos || candidatos.length === 0) {
    return <p className="py-10 text-center text-sm text-muted-foreground">{vazioMessage}</p>;
  }

  return (
    <ul className="flex flex-col gap-3">
      {candidatos.map((candidato) => (
        <li key={candidato.id}>
          <article className="flex flex-col gap-3 rounded-xl border border-border bg-card p-4 sm:flex-row sm:items-center sm:justify-between">
            <div className="flex flex-col gap-0.5">
              <span className="text-base font-semibold text-foreground">
                {candidato.produto} · {candidato.cor_codigo}
              </span>
              <span className="text-sm text-foreground">
                {candidato.lacoste_product_name ?? IMAGENS_PRODUTO_SEM_NOME_LABEL}
              </span>
              {candidato.lacoste_color_label && (
                <span className="text-xs text-muted-foreground">
                  {IMAGENS_PRODUTO_COR_PREFIX}: {candidato.lacoste_color_label}
                </span>
              )}
              <span className="text-xs text-muted-foreground">
                {IMAGENS_PRODUTO_ADQUIRIDO_PREFIX} {formatManaus(candidato.criado_em)}
              </span>
              {candidato.pontuacao_tentativas > 0 && candidato.estado !== "pronta" && (
                <span className="text-xs text-muted-foreground">
                  {IMAGENS_PRODUTO_TENTATIVAS_LABEL}: {candidato.pontuacao_tentativas}/3
                </span>
              )}
            </div>
            <div className="flex flex-wrap items-center gap-2 sm:gap-3">
              {ORIGEM_LABELS[candidato.origem] && (
                <Badge variant="outline">{ORIGEM_LABELS[candidato.origem]}</Badge>
              )}
              <Badge variant="secondary">{IMAGENS_PRODUTO_ESTADO_BADGES[candidato.estado]}</Badge>
              <Button
                type="button"
                className="min-touch"
                onClick={() => onSelecionar(candidato.id)}
              >
                {IMAGENS_PRODUTO_REVISAR_LABEL}
              </Button>
            </div>
          </article>
        </li>
      ))}
    </ul>
  );
}
