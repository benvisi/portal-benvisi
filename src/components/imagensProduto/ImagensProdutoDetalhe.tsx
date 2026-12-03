import { useMemo, useState } from "react";
import { ArrowLeft } from "lucide-react";

import {
  ConfirmarComMotivoDialog,
  ConfirmarRejeicaoDialog,
} from "@/components/imagensProduto/ImagensProdutoDialogos";
import {
  ImagemLacoste,
  ImagensProdutoGaleria,
} from "@/components/imagensProduto/ImagensProdutoGaleria";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Textarea } from "@/components/ui/textarea";
import {
  IMAGENS_PRODUTO_APROVAR_LABEL,
  IMAGENS_PRODUTO_CONFIANCA_LABELS,
  IMAGENS_PRODUTO_CONFIANCA_PREFIX,
  IMAGENS_PRODUTO_COR_PREFIX,
  IMAGENS_PRODUTO_ENVIANDO_LABEL,
  IMAGENS_PRODUTO_ESTADO_AVISOS,
  IMAGENS_PRODUTO_EXCECAO_ATIVAR_LABEL,
  IMAGENS_PRODUTO_EXCECAO_CHECKBOX_LABEL,
  IMAGENS_PRODUTO_EXCECAO_CONFIRMAR_LABEL,
  IMAGENS_PRODUTO_EXCECAO_CONFIRMAR_TITLE,
  IMAGENS_PRODUTO_EXCECAO_DESCRICAO,
  IMAGENS_PRODUTO_EXCECAO_MODO_MESSAGE,
  IMAGENS_PRODUTO_EXCECAO_MOTIVO_LABEL,
  IMAGENS_PRODUTO_EXCECAO_SAIR_LABEL,
  IMAGENS_PRODUTO_EXCECAO_SELECAO_MESSAGE,
  IMAGENS_PRODUTO_EXIGE_HUMANO_LABEL,
  IMAGENS_PRODUTO_LIMITACOES_HINT,
  IMAGENS_PRODUTO_LIMITACOES_TITLE,
  IMAGENS_PRODUTO_LIMPAR_SECUNDARIA_LABEL,
  IMAGENS_PRODUTO_OBSERVACAO_HELP,
  IMAGENS_PRODUTO_OBSERVACAO_LABEL,
  IMAGENS_PRODUTO_ORIGEM_CORRECAO_LABEL,
  IMAGENS_PRODUTO_ORIGEM_MOTIVO_PREFIX,
  IMAGENS_PRODUTO_ORIGEM_REAQUISICAO_LABEL,
  IMAGENS_PRODUTO_PRINCIPAL_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_CONFIRMAR_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_DESCRICAO_PENDENTE,
  IMAGENS_PRODUTO_REAQUISICAO_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_MOTIVO_LABEL,
  IMAGENS_PRODUTO_REAQUISICAO_TITLE,
  IMAGENS_PRODUTO_REJEITAR_LABEL,
  IMAGENS_PRODUTO_SECUNDARIA_LABEL,
  IMAGENS_PRODUTO_SELECAO_TITLE,
  IMAGENS_PRODUTO_SELECAO_VAZIA_MESSAGE,
  IMAGENS_PRODUTO_SEM_ELEGIVEIS_MESSAGE,
  IMAGENS_PRODUTO_SEM_IMAGENS_MESSAGE,
  IMAGENS_PRODUTO_SEM_NOME_LABEL,
  IMAGENS_PRODUTO_SEM_SECUNDARIA_LABEL,
  IMAGENS_PRODUTO_USAR_RECOMENDACAO_LABEL,
  IMAGENS_PRODUTO_VOLTAR_FILA_LABEL,
} from "@/config/constants";
import { useCandidatoImagemActions } from "@/hooks/useCandidatoImagemActions";
import type { CandidatoImagemPendente } from "@/integrations/supabase/contracts";
import {
  indiceDaRecomendacao,
  montarGaleria,
  selecaoInicial,
  selecaoValida,
  selecaoValidaExcecao,
  selecionavelEmExcecao,
  type SelecaoImagens,
} from "@/lib/produtoImagens";

export type DecisaoImagens = "aprovado" | "rejeitado" | "excecao" | "reaquisicao";
type Dialogo = "rejeitar" | "excecao" | "reaquisicao" | null;

interface ImagensProdutoDetalheProps {
  candidato: CandidatoImagemPendente;
  sessionToken: string;
  /** UI only: the corrective RPCs re-check the administrator capability. */
  podeCorrigir?: boolean;
  onVoltar: () => void;
  /** Called only after the RPC confirmed the decision. */
  onDecidido: (decisao: DecisaoImagens) => void;
}

const ORIGEM_LABELS = {
  aquisicao: null,
  correcao: IMAGENS_PRODUTO_ORIGEM_CORRECAO_LABEL,
  reaquisicao: IMAGENS_PRODUTO_ORIGEM_REAQUISICAO_LABEL,
} as const;

/**
 * Detailed review of one candidate: gallery, selection, approve / reject and,
 * for administrators, the exception approval and a new acquisition request.
 */
export function ImagensProdutoDetalhe({
  candidato,
  sessionToken,
  podeCorrigir = false,
  onVoltar,
  onDecidido,
}: ImagensProdutoDetalheProps) {
  const galeria = useMemo(
    () => montarGaleria(candidato.galeria, candidato.avaliacoes_ia),
    [candidato.galeria, candidato.avaliacoes_ia],
  );
  const recomendadas = useMemo<SelecaoImagens>(
    () => ({
      principal: indiceDaRecomendacao(galeria, candidato.primary_candidate_url),
      secundaria: indiceDaRecomendacao(galeria, candidato.secondary_candidate_url),
    }),
    [galeria, candidato.primary_candidate_url, candidato.secondary_candidate_url],
  );
  const inicial = useMemo(
    () =>
      selecaoInicial(galeria, candidato.primary_candidate_url, candidato.secondary_candidate_url),
    [galeria, candidato.primary_candidate_url, candidato.secondary_candidate_url],
  );

  const [selecao, setSelecao] = useState<SelecaoImagens>(inicial);
  const [focada, setFocada] = useState(
    inicial.principal ?? galeria.find((img) => img.elegivel)?.index ?? 0,
  );
  const [observacao, setObservacao] = useState("");
  const [dialogo, setDialogo] = useState<Dialogo>(null);
  const [modoExcecao, setModoExcecao] = useState(false);
  const actions = useCandidatoImagemActions(sessionToken);
  const { busy, errorMessage } = actions;

  const temElegivel = galeria.some((img) => img.elegivel);
  // The exception exists only for images lacking AI clearance without a hard-rule hit.
  const excecaoDisponivel =
    podeCorrigir && galeria.some((img) => !img.elegivel && selecionavelEmExcecao(img));
  const selecaoOk = modoExcecao
    ? selecaoValidaExcecao(galeria, selecao)
    : selecaoValida(galeria, selecao);
  const podeAprovar = selecaoOk && !busy;
  const aviso = IMAGENS_PRODUTO_ESTADO_AVISOS[candidato.estado];
  const origemLabel = ORIGEM_LABELS[candidato.origem];
  const urlDe = (index: number | null) =>
    index === null ? null : (galeria.find((img) => img.index === index)?.url ?? null);

  const definirPrincipal = (index: number) =>
    setSelecao((atual) => ({
      principal: index,
      secundaria: atual.secundaria === index ? null : atual.secundaria,
    }));
  const definirSecundaria = (index: number) =>
    setSelecao((atual) => (atual.principal === index ? atual : { ...atual, secundaria: index }));

  const abrirDialogo = (qual: Dialogo) => {
    actions.clearError();
    setDialogo(qual);
  };
  const alternarExcecao = () => {
    actions.clearError();
    if (modoExcecao) setSelecao(inicial);
    setModoExcecao(!modoExcecao);
  };

  const aprovarAgora = async () => {
    if (await actions.aprovar(candidato.id, selecao, observacao)) onDecidido("aprovado");
  };
  const confirmarRejeicao = async (motivo: string) => {
    const ok = await actions.rejeitar(candidato.id, motivo);
    setDialogo(null);
    if (ok) onDecidido("rejeitado");
  };
  const confirmarExcecao = async (motivo: string, confirmado: boolean) => {
    if (await actions.aprovarExcecao(candidato.id, selecao, motivo, confirmado))
      onDecidido("excecao");
  };
  const confirmarReaquisicao = async (motivo: string) => {
    if (await actions.solicitarReaquisicao(candidato.id, motivo)) onDecidido("reaquisicao");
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
          disabled={busy}
          aria-label={IMAGENS_PRODUTO_VOLTAR_FILA_LABEL}
        >
          <ArrowLeft className="h-5 w-5" aria-hidden />
        </Button>
        <div className="flex flex-col gap-0.5">
          <h2 className="text-lg font-semibold text-foreground">
            {candidato.produto} · {candidato.cor_codigo}
          </h2>
          <span className="text-sm text-foreground">
            {candidato.lacoste_product_name ?? IMAGENS_PRODUTO_SEM_NOME_LABEL}
          </span>
          {candidato.lacoste_color_label && (
            <span className="text-xs text-muted-foreground">
              {IMAGENS_PRODUTO_COR_PREFIX}: {candidato.lacoste_color_label}
            </span>
          )}
          {candidato.confianca && (
            <span className="text-xs text-muted-foreground">
              {IMAGENS_PRODUTO_CONFIANCA_PREFIX}{" "}
              {IMAGENS_PRODUTO_CONFIANCA_LABELS[candidato.confianca] ?? candidato.confianca}
            </span>
          )}
          {(origemLabel || candidato.exige_aprovacao_humana) && (
            <div className="flex flex-wrap gap-1 pt-1">
              {origemLabel && <Badge variant="outline">{origemLabel}</Badge>}
              {candidato.exige_aprovacao_humana && (
                <Badge variant="outline">{IMAGENS_PRODUTO_EXIGE_HUMANO_LABEL}</Badge>
              )}
            </div>
          )}
          {candidato.origem_motivo && (
            <span className="text-xs text-muted-foreground">
              {IMAGENS_PRODUTO_ORIGEM_MOTIVO_PREFIX} {candidato.origem_motivo}
            </span>
          )}
        </div>
      </header>

      {aviso && (
        <p role="note" className="rounded-lg border border-border bg-muted p-3 text-sm">
          {aviso}
        </p>
      )}
      {modoExcecao && (
        <p
          role="note"
          className="rounded-lg border border-amber-400 bg-amber-50 p-3 text-sm text-amber-900"
        >
          {IMAGENS_PRODUTO_EXCECAO_MODO_MESSAGE}
        </p>
      )}

      {galeria.length === 0 && (
        <p className="text-sm text-muted-foreground">{IMAGENS_PRODUTO_SEM_IMAGENS_MESSAGE}</p>
      )}
      {galeria.length > 0 && !temElegivel && !modoExcecao && (
        <p className="text-sm text-destructive">{IMAGENS_PRODUTO_SEM_ELEGIVEIS_MESSAGE}</p>
      )}

      <div className="grid gap-4 lg:grid-cols-[minmax(0,1fr)_20rem]">
        <ImagensProdutoGaleria
          galeria={galeria}
          selecao={selecao}
          recomendadas={recomendadas}
          focada={focada}
          disabled={busy}
          modoExcecao={modoExcecao}
          onFocar={setFocada}
          onPrincipal={definirPrincipal}
          onSecundaria={definirSecundaria}
        />

        <aside className="flex flex-col gap-3 rounded-xl border border-border bg-card p-4">
          <h3 className="text-sm font-semibold text-foreground">{IMAGENS_PRODUTO_SELECAO_TITLE}</h3>

          <div className="grid grid-cols-2 gap-2">
            <figure className="flex flex-col gap-1">
              <ImagemLacoste
                url={urlDe(selecao.principal)}
                alt={IMAGENS_PRODUTO_PRINCIPAL_LABEL}
                className="aspect-square w-full rounded-lg"
              />
              <figcaption className="text-xs text-muted-foreground">
                {IMAGENS_PRODUTO_PRINCIPAL_LABEL}
              </figcaption>
            </figure>
            <figure className="flex flex-col gap-1">
              <ImagemLacoste
                url={urlDe(selecao.secundaria)}
                alt={IMAGENS_PRODUTO_SECUNDARIA_LABEL}
                className="aspect-square w-full rounded-lg"
              />
              <figcaption className="text-xs text-muted-foreground">
                {selecao.secundaria === null
                  ? IMAGENS_PRODUTO_SEM_SECUNDARIA_LABEL
                  : IMAGENS_PRODUTO_SECUNDARIA_LABEL}
              </figcaption>
            </figure>
          </div>

          {selecao.principal === null && (
            <p className="text-xs text-muted-foreground">{IMAGENS_PRODUTO_SELECAO_VAZIA_MESSAGE}</p>
          )}
          {modoExcecao && selecao.principal !== null && !selecaoOk && (
            <p className="text-xs text-muted-foreground">
              {IMAGENS_PRODUTO_EXCECAO_SELECAO_MESSAGE}
            </p>
          )}

          <div className="flex flex-wrap gap-2">
            <Button
              type="button"
              variant="outline"
              size="sm"
              disabled={busy || selecao.secundaria === null}
              onClick={() => setSelecao((atual) => ({ ...atual, secundaria: null }))}
            >
              {IMAGENS_PRODUTO_LIMPAR_SECUNDARIA_LABEL}
            </Button>
            <Button
              type="button"
              variant="outline"
              size="sm"
              disabled={busy}
              onClick={() => setSelecao(inicial)}
            >
              {IMAGENS_PRODUTO_USAR_RECOMENDACAO_LABEL}
            </Button>
          </div>

          {!modoExcecao && (
            <>
              <label htmlFor="imagens-produto-observacao" className="text-xs text-muted-foreground">
                {IMAGENS_PRODUTO_OBSERVACAO_LABEL}
              </label>
              <Textarea
                id="imagens-produto-observacao"
                value={observacao}
                disabled={busy}
                maxLength={500}
                aria-describedby="imagens-produto-observacao-help"
                onChange={(event) => setObservacao(event.target.value)}
              />
              <p id="imagens-produto-observacao-help" className="text-xs text-muted-foreground">
                {IMAGENS_PRODUTO_OBSERVACAO_HELP}
              </p>
            </>
          )}

          {errorMessage && dialogo === null && (
            <p role="alert" className="text-sm text-destructive">
              {errorMessage}
            </p>
          )}

          <div className="flex flex-col gap-2">
            {modoExcecao ? (
              <Button
                type="button"
                className="min-touch"
                disabled={!podeAprovar}
                onClick={() => abrirDialogo("excecao")}
              >
                {IMAGENS_PRODUTO_EXCECAO_ATIVAR_LABEL}
              </Button>
            ) : (
              <Button
                type="button"
                className="min-touch"
                disabled={!podeAprovar}
                onClick={() => void aprovarAgora()}
              >
                {busy ? IMAGENS_PRODUTO_ENVIANDO_LABEL : IMAGENS_PRODUTO_APROVAR_LABEL}
              </Button>
            )}
            <Button
              type="button"
              variant="outline"
              className="min-touch text-destructive hover:text-destructive"
              disabled={busy}
              onClick={() => abrirDialogo("rejeitar")}
            >
              {IMAGENS_PRODUTO_REJEITAR_LABEL}
            </Button>
            {excecaoDisponivel && (
              <Button
                type="button"
                variant="outline"
                className="min-touch"
                disabled={busy}
                aria-pressed={modoExcecao}
                onClick={alternarExcecao}
              >
                {modoExcecao
                  ? IMAGENS_PRODUTO_EXCECAO_SAIR_LABEL
                  : `${IMAGENS_PRODUTO_EXCECAO_ATIVAR_LABEL}…`}
              </Button>
            )}
            {podeCorrigir && (
              <Button
                type="button"
                variant="ghost"
                className="min-touch"
                disabled={busy}
                onClick={() => abrirDialogo("reaquisicao")}
              >
                {IMAGENS_PRODUTO_REAQUISICAO_LABEL}
              </Button>
            )}
          </div>

          {candidato.limitacoes && candidato.limitacoes.length > 0 && (
            <div className="flex flex-col gap-1 border-t border-border pt-3">
              <span className="text-xs font-semibold text-foreground">
                {IMAGENS_PRODUTO_LIMITACOES_TITLE}
              </span>
              <span className="text-xs text-muted-foreground">
                {IMAGENS_PRODUTO_LIMITACOES_HINT}
              </span>
              <ul className="list-disc pl-4 text-xs text-muted-foreground">
                {candidato.limitacoes.map((limitacao) => (
                  <li key={limitacao}>{limitacao}</li>
                ))}
              </ul>
            </div>
          )}
        </aside>
      </div>

      <ConfirmarRejeicaoDialog
        open={dialogo === "rejeitar"}
        busy={busy}
        onOpenChange={(open) => setDialogo(open ? "rejeitar" : null)}
        onConfirmar={(motivo) => void confirmarRejeicao(motivo)}
      />
      {dialogo === "excecao" && (
        <ConfirmarComMotivoDialog
          open
          busy={busy}
          onOpenChange={(open) => !open && setDialogo(null)}
          titulo={IMAGENS_PRODUTO_EXCECAO_CONFIRMAR_TITLE}
          descricao={IMAGENS_PRODUTO_EXCECAO_DESCRICAO}
          motivoLabel={IMAGENS_PRODUTO_EXCECAO_MOTIVO_LABEL}
          confirmacaoLabel={IMAGENS_PRODUTO_EXCECAO_CHECKBOX_LABEL}
          confirmarLabel={IMAGENS_PRODUTO_EXCECAO_CONFIRMAR_LABEL}
          erro={errorMessage}
          onConfirmar={(motivo, confirmado) => void confirmarExcecao(motivo, confirmado)}
        />
      )}
      {dialogo === "reaquisicao" && (
        <ConfirmarComMotivoDialog
          open
          busy={busy}
          onOpenChange={(open) => !open && setDialogo(null)}
          titulo={IMAGENS_PRODUTO_REAQUISICAO_TITLE}
          descricao={IMAGENS_PRODUTO_REAQUISICAO_DESCRICAO_PENDENTE}
          motivoLabel={IMAGENS_PRODUTO_REAQUISICAO_MOTIVO_LABEL}
          confirmarLabel={IMAGENS_PRODUTO_REAQUISICAO_CONFIRMAR_LABEL}
          destrutivo
          erro={errorMessage}
          onConfirmar={(motivo) => void confirmarReaquisicao(motivo)}
        />
      )}
    </div>
  );
}
