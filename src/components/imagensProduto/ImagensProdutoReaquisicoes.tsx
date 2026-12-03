import { useState } from "react";
import { Loader2 } from "lucide-react";

import { ConfirmarComMotivoDialog } from "@/components/imagensProduto/ImagensProdutoDialogos";
import { Button } from "@/components/ui/button";
import {
  IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_CONFIRMAR_LABEL,
  IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_DESCRICAO,
  IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_LABEL,
  IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_MOTIVO_LABEL,
  IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_OK_MESSAGE,
  IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_TITLE,
  IMAGENS_PRODUTO_MOTIVO_PREFIX,
  IMAGENS_PRODUTO_CORRIGIR_OK_MESSAGE,
  IMAGENS_PRODUTO_REAQUISICAO_CONFIRMAR_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_MOTIVO_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_OK_MESSAGE,
  IMAGENS_PRODUTO_REAQUISICAO_REJEITADA_DESCRICAO,
  IMAGENS_PRODUTO_REAQUISICAO_TITLE,
  IMAGENS_PRODUTO_REAQUISICOES_ERRO_MESSAGE,
  IMAGENS_PRODUTO_REAQUISICOES_PENDENTES_AJUDA,
  IMAGENS_PRODUTO_REAQUISICOES_PENDENTES_TITLE,
  IMAGENS_PRODUTO_REAQUISICOES_PENDENTES_VAZIO_MESSAGE,
  IMAGENS_PRODUTO_REAVALIAR_CONFIRMAR_LABEL,
  IMAGENS_PRODUTO_REAVALIAR_DESCRICAO,
  IMAGENS_PRODUTO_REAVALIAR_LABEL,
  IMAGENS_PRODUTO_REAVALIAR_MOTIVO_LABEL,
  IMAGENS_PRODUTO_REAVALIAR_TITLE,
  IMAGENS_PRODUTO_REJEITADAS_AJUDA,
  IMAGENS_PRODUTO_REJEITADAS_TITLE,
  IMAGENS_PRODUTO_REJEITADAS_VAZIO_MESSAGE,
  IMAGENS_PRODUTO_REJEITADO_POR_PREFIX,
  IMAGENS_PRODUTO_SEM_NOME_LABEL,
  IMAGENS_PRODUTO_SOLICITADO_POR_PREFIX,
  IMAGENS_PRODUTO_TENTAR_NOVAMENTE_LABEL,
} from "@/config/constants";
import { useCandidatoImagemActions } from "@/hooks/useCandidatoImagemActions";
import {
  useCandidatosImagemRejeitados,
  useReaquisicoesImagemPendentes,
} from "@/hooks/useReaquisicoesImagem";
import { formatManaus } from "@/lib/session";

type Alvo =
  | { tipo: "solicitar"; candidatoId: string }
  | { tipo: "reavaliar"; candidatoId: string }
  | { tipo: "cancelar"; eventoId: string }
  | null;

interface ImagensProdutoReaquisicoesProps {
  sessionToken: string;
  podeCorrigir: boolean;
}

function Carregando() {
  return (
    <div className="flex items-center justify-center py-6">
      <Loader2 className="h-5 w-5 animate-spin text-muted-foreground" aria-label="Carregando" />
    </div>
  );
}

function Erro({ onTentar }: { onTentar: () => void }) {
  return (
    <div className="flex flex-col items-center gap-3 py-6 text-center">
      <p className="text-sm text-destructive">{IMAGENS_PRODUTO_REAQUISICOES_ERRO_MESSAGE}</p>
      <Button type="button" variant="outline" onClick={onTentar}>
        {IMAGENS_PRODUTO_TENTAR_NOVAMENTE_LABEL}
      </Button>
    </div>
  );
}

/**
 * Reacquisition requests (Trello #64): outstanding requests, which can be
 * cancelled, and rejected candidates, for which a new acquisition can be
 * requested, or whose already acquired images can be sent back to review
 * (corrigir_selecao_imagem). All actions need the correction capability (re-checked by the
 * RPCs); a new acquisition always requires human approval.
 */
export function ImagensProdutoReaquisicoes({
  sessionToken,
  podeCorrigir,
}: ImagensProdutoReaquisicoesProps) {
  const pendentes = useReaquisicoesImagemPendentes(sessionToken);
  const rejeitadas = useCandidatosImagemRejeitados(sessionToken);
  const actions = useCandidatoImagemActions(sessionToken);
  const [alvo, setAlvo] = useState<Alvo>(null);
  const [aviso, setAviso] = useState<string | null>(null);

  const fechar = () => {
    setAlvo(null);
    actions.clearError();
  };

  const confirmar = async (motivo: string) => {
    if (!alvo) return;
    const ok =
      alvo.tipo === "solicitar"
        ? await actions.solicitarReaquisicao(alvo.candidatoId, motivo)
        : alvo.tipo === "reavaliar"
          ? await actions.corrigirSelecao(alvo.candidatoId, motivo)
          : await actions.cancelarReaquisicao(alvo.eventoId, motivo);
    if (!ok) return;
    setAviso(
      alvo.tipo === "solicitar"
        ? IMAGENS_PRODUTO_REAQUISICAO_OK_MESSAGE
        : alvo.tipo === "reavaliar"
          ? IMAGENS_PRODUTO_CORRIGIR_OK_MESSAGE
          : IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_OK_MESSAGE,
    );
    fechar();
  };

  return (
    <div className="flex flex-col gap-6">
      {aviso && (
        <p role="status" className="rounded-lg border border-border bg-card p-3 text-sm">
          {aviso}
        </p>
      )}

      <section className="flex flex-col gap-3" aria-labelledby="reaquisicoes-pendentes">
        <div>
          <h2 id="reaquisicoes-pendentes" className="text-base font-semibold text-foreground">
            {IMAGENS_PRODUTO_REAQUISICOES_PENDENTES_TITLE}
          </h2>
          <p className="text-xs text-muted-foreground">
            {IMAGENS_PRODUTO_REAQUISICOES_PENDENTES_AJUDA}
          </p>
        </div>
        {pendentes.isLoading && <Carregando />}
        {pendentes.isError && <Erro onTentar={() => void pendentes.refetch()} />}
        {pendentes.data?.length === 0 && (
          <p className="py-4 text-center text-sm text-muted-foreground">
            {IMAGENS_PRODUTO_REAQUISICOES_PENDENTES_VAZIO_MESSAGE}
          </p>
        )}
        {pendentes.data && pendentes.data.length > 0 && (
          <ul className="flex flex-col gap-3">
            {pendentes.data.map((row) => (
              <li key={row.evento_id}>
                <article className="flex flex-col gap-3 rounded-xl border border-border bg-card p-4 sm:flex-row sm:items-center">
                  <div className="flex min-w-0 flex-1 flex-col gap-1">
                    <span className="text-base font-semibold text-foreground">
                      {row.produto} · {row.cor_codigo}
                    </span>
                    <span className="truncate text-sm text-foreground">
                      {row.lacoste_product_name ?? IMAGENS_PRODUTO_SEM_NOME_LABEL}
                    </span>
                    <span className="text-xs text-muted-foreground">
                      {IMAGENS_PRODUTO_SOLICITADO_POR_PREFIX} {row.solicitado_por ?? "—"} ·{" "}
                      {formatManaus(row.solicitado_em)}
                    </span>
                    <span className="text-xs text-muted-foreground">
                      {IMAGENS_PRODUTO_MOTIVO_PREFIX} {row.motivo}
                    </span>
                  </div>
                  {podeCorrigir && (
                    <Button
                      type="button"
                      variant="outline"
                      className="min-touch"
                      onClick={() => setAlvo({ tipo: "cancelar", eventoId: row.evento_id })}
                    >
                      {IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_LABEL}
                    </Button>
                  )}
                </article>
              </li>
            ))}
          </ul>
        )}
      </section>

      <section className="flex flex-col gap-3" aria-labelledby="candidatos-rejeitados">
        <div>
          <h2 id="candidatos-rejeitados" className="text-base font-semibold text-foreground">
            {IMAGENS_PRODUTO_REJEITADAS_TITLE}
          </h2>
          <p className="text-xs text-muted-foreground">{IMAGENS_PRODUTO_REJEITADAS_AJUDA}</p>
        </div>
        {rejeitadas.isLoading && <Carregando />}
        {rejeitadas.isError && <Erro onTentar={() => void rejeitadas.refetch()} />}
        {rejeitadas.data?.length === 0 && (
          <p className="py-4 text-center text-sm text-muted-foreground">
            {IMAGENS_PRODUTO_REJEITADAS_VAZIO_MESSAGE}
          </p>
        )}
        {rejeitadas.data && rejeitadas.data.length > 0 && (
          <ul className="flex flex-col gap-3">
            {rejeitadas.data.map((row) => (
              <li key={row.candidato_id}>
                <article className="flex flex-col gap-3 rounded-xl border border-border bg-card p-4 sm:flex-row sm:items-center">
                  <div className="flex min-w-0 flex-1 flex-col gap-1">
                    <span className="text-base font-semibold text-foreground">
                      {row.produto} · {row.cor_codigo}
                    </span>
                    <span className="truncate text-sm text-foreground">
                      {row.lacoste_product_name ?? IMAGENS_PRODUTO_SEM_NOME_LABEL}
                    </span>
                    <span className="text-xs text-muted-foreground">
                      {IMAGENS_PRODUTO_REJEITADO_POR_PREFIX} {row.rejeitado_por ?? "—"}
                      {row.rejeitado_em ? ` · ${formatManaus(row.rejeitado_em)}` : ""}
                    </span>
                    {row.motivo && (
                      <span className="text-xs text-muted-foreground">
                        {IMAGENS_PRODUTO_MOTIVO_PREFIX} {row.motivo}
                      </span>
                    )}
                  </div>
                  {podeCorrigir && (
                    <div className="flex flex-col gap-2 sm:flex-row">
                      <Button
                        type="button"
                        variant="outline"
                        className="min-touch"
                        onClick={() =>
                          setAlvo({ tipo: "reavaliar", candidatoId: row.candidato_id })
                        }
                      >
                        {IMAGENS_PRODUTO_REAVALIAR_LABEL}
                      </Button>
                      <Button
                        type="button"
                        variant="outline"
                        className="min-touch"
                        onClick={() =>
                          setAlvo({ tipo: "solicitar", candidatoId: row.candidato_id })
                        }
                      >
                        {IMAGENS_PRODUTO_REAQUISICAO_LABEL}
                      </Button>
                    </div>
                  )}
                </article>
              </li>
            ))}
          </ul>
        )}
      </section>

      {alvo?.tipo === "solicitar" && (
        <ConfirmarComMotivoDialog
          open
          busy={actions.busy}
          onOpenChange={(aberto) => !aberto && fechar()}
          titulo={IMAGENS_PRODUTO_REAQUISICAO_TITLE}
          descricao={IMAGENS_PRODUTO_REAQUISICAO_REJEITADA_DESCRICAO}
          motivoLabel={IMAGENS_PRODUTO_REAQUISICAO_MOTIVO_LABEL}
          confirmarLabel={IMAGENS_PRODUTO_REAQUISICAO_CONFIRMAR_LABEL}
          erro={actions.errorMessage}
          onConfirmar={(motivo) => void confirmar(motivo)}
        />
      )}
      {alvo?.tipo === "reavaliar" && (
        <ConfirmarComMotivoDialog
          open
          busy={actions.busy}
          onOpenChange={(aberto) => !aberto && fechar()}
          titulo={IMAGENS_PRODUTO_REAVALIAR_TITLE}
          descricao={IMAGENS_PRODUTO_REAVALIAR_DESCRICAO}
          motivoLabel={IMAGENS_PRODUTO_REAVALIAR_MOTIVO_LABEL}
          confirmarLabel={IMAGENS_PRODUTO_REAVALIAR_CONFIRMAR_LABEL}
          erro={actions.errorMessage}
          onConfirmar={(motivo) => void confirmar(motivo)}
        />
      )}
      {alvo?.tipo === "cancelar" && (
        <ConfirmarComMotivoDialog
          open
          busy={actions.busy}
          onOpenChange={(aberto) => !aberto && fechar()}
          titulo={IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_TITLE}
          descricao={IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_DESCRICAO}
          motivoLabel={IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_MOTIVO_LABEL}
          confirmarLabel={IMAGENS_PRODUTO_CANCELAR_REAQUISICAO_CONFIRMAR_LABEL}
          destrutivo
          erro={actions.errorMessage}
          onConfirmar={(motivo) => void confirmar(motivo)}
        />
      )}
    </div>
  );
}
