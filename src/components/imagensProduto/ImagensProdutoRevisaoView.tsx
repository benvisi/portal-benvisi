import { useState } from "react";

import {
  ImagensProdutoDetalhe,
  type DecisaoImagens,
} from "@/components/imagensProduto/ImagensProdutoDetalhe";
import { ImagensProdutoFila } from "@/components/imagensProduto/ImagensProdutoFila";
import { Button } from "@/components/ui/button";
import {
  IMAGENS_PRODUTO_APROVADO_MESSAGE,
  IMAGENS_PRODUTO_ERRO_TRANSICAO_MESSAGE,
  IMAGENS_PRODUTO_ESTADO_FILTRO_LABEL,
  IMAGENS_PRODUTO_ESTADO_LABELS,
  IMAGENS_PRODUTO_EXCECAO_APROVADO_MESSAGE,
  IMAGENS_PRODUTO_FILA_ESTADO_VAZIO_MESSAGE,
  IMAGENS_PRODUTO_FILA_TITLE,
  IMAGENS_PRODUTO_FILA_VAZIO_MESSAGE,
  IMAGENS_PRODUTO_REAQUISICAO_OK_MESSAGE,
  IMAGENS_PRODUTO_REJEITADO_MESSAGE,
} from "@/config/constants";
import { useCandidatosImagemPendentes } from "@/hooks/useCandidatosImagemPendentes";
import {
  ESTADOS_CANDIDATO_IMAGEM,
  type EstadoCandidatoImagem,
} from "@/integrations/supabase/contracts";

const AVISOS: Record<DecisaoImagens, string> = {
  aprovado: IMAGENS_PRODUTO_APROVADO_MESSAGE,
  rejeitado: IMAGENS_PRODUTO_REJEITADO_MESSAGE,
  excecao: IMAGENS_PRODUTO_EXCECAO_APROVADO_MESSAGE,
  reaquisicao: IMAGENS_PRODUTO_REAQUISICAO_OK_MESSAGE,
};

interface ImagensProdutoRevisaoViewProps {
  sessionToken: string;
  /** UI only: administrator corrections (re-checked by every corrective RPC). */
  podeCorrigir?: boolean;
}

/**
 * Queue ↔ detail container, filtered by review state (default: ready for
 * review). Mounted only after the permission was confirmed.
 */
export function ImagensProdutoRevisaoView({
  sessionToken,
  podeCorrigir = false,
}: ImagensProdutoRevisaoViewProps) {
  const query = useCandidatosImagemPendentes(sessionToken);
  const [estado, setEstado] = useState<EstadoCandidatoImagem>("pronta");
  const [selecionadoId, setSelecionadoId] = useState<string | null>(null);
  const [aviso, setAviso] = useState<string | null>(null);

  const selecionado = query.data?.find((candidato) => candidato.id === selecionadoId) ?? null;
  // The open candidate disappeared from a fresh queue: someone else already
  // reviewed it (or a failed action refetched it away).
  const sumiu = selecionadoId !== null && query.data !== undefined && selecionado === null;
  const avisoVisivel = aviso ?? (sumiu ? IMAGENS_PRODUTO_ERRO_TRANSICAO_MESSAGE : null);
  const contagem = (e: EstadoCandidatoImagem) =>
    query.data?.filter((candidato) => candidato.estado === e).length ?? 0;
  const filtrados = query.data?.filter((candidato) => candidato.estado === estado);

  if (selecionado) {
    return (
      <ImagensProdutoDetalhe
        key={selecionado.id}
        candidato={selecionado}
        sessionToken={sessionToken}
        podeCorrigir={podeCorrigir}
        onVoltar={() => setSelecionadoId(null)}
        onDecidido={(decisao) => {
          setAviso(AVISOS[decisao]);
          setSelecionadoId(null);
        }}
      />
    );
  }

  return (
    <section className="flex flex-col gap-3">
      <h2 className="text-base font-semibold text-foreground">{IMAGENS_PRODUTO_FILA_TITLE}</h2>
      {avisoVisivel && (
        <p role="status" className="rounded-lg border border-border bg-muted p-3 text-sm">
          {avisoVisivel}
        </p>
      )}
      {query.data && query.data.length > 0 && (
        <div
          role="group"
          aria-label={IMAGENS_PRODUTO_ESTADO_FILTRO_LABEL}
          className="flex flex-wrap gap-2"
        >
          {ESTADOS_CANDIDATO_IMAGEM.map((e) => (
            <Button
              key={e}
              type="button"
              size="sm"
              variant={estado === e ? "default" : "outline"}
              aria-pressed={estado === e}
              onClick={() => setEstado(e)}
            >
              {IMAGENS_PRODUTO_ESTADO_LABELS[e]} ({contagem(e)})
            </Button>
          ))}
        </div>
      )}
      <ImagensProdutoFila
        candidatos={filtrados}
        isLoading={query.isLoading}
        isError={query.isError}
        onRetry={() => void query.refetch()}
        vazioMessage={
          query.data && query.data.length > 0
            ? IMAGENS_PRODUTO_FILA_ESTADO_VAZIO_MESSAGE
            : IMAGENS_PRODUTO_FILA_VAZIO_MESSAGE
        }
        onSelecionar={(id) => {
          setAviso(null);
          setSelecionadoId(id);
        }}
      />
    </section>
  );
}
