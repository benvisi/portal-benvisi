import { useState } from "react";
import { Loader2 } from "lucide-react";

import { ImagensProdutoAuditoriaDetalhe } from "@/components/imagensProduto/ImagensProdutoAuditoriaDetalhe";
import { ImagemLacoste } from "@/components/imagensProduto/ImagensProdutoGaleria";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import {
  IMAGENS_PRODUTO_AUDITORIA_ERRO_MESSAGE,
  IMAGENS_PRODUTO_AUDITORIA_TITLE,
  IMAGENS_PRODUTO_AUDITORIA_VAZIO_MESSAGE,
  IMAGENS_PRODUTO_CATEGORIA_LABELS,
  IMAGENS_PRODUTO_DETALHES_LABEL,
  IMAGENS_PRODUTO_FILTRO_ATE_LABEL,
  IMAGENS_PRODUTO_FILTRO_CATEGORIA_LABEL,
  IMAGENS_PRODUTO_FILTRO_DE_LABEL,
  IMAGENS_PRODUTO_FILTRO_LIMPAR_LABEL,
  IMAGENS_PRODUTO_FILTRO_ORIGEM_LABEL,
  IMAGENS_PRODUTO_FILTRO_TODAS_LABEL,
  IMAGENS_PRODUTO_FILTRO_VERSAO_LABEL,
  IMAGENS_PRODUTO_ORIGEM_APROVACAO_LABELS,
  IMAGENS_PRODUTO_PRINCIPAL_LABEL,
  IMAGENS_PRODUTO_SECUNDARIA_LABEL,
  IMAGENS_PRODUTO_SEM_NOME_LABEL,
  IMAGENS_PRODUTO_TENTAR_NOVAMENTE_LABEL,
  IMAGENS_PRODUTO_VERSAO_PREFIX,
} from "@/config/constants";
import {
  FILTROS_AUDITORIA_VAZIOS,
  useAprovacoesImagemAuditoria,
  type FiltrosAuditoriaImagem,
} from "@/hooks/useAprovacoesImagemAuditoria";
import type { OrigemAprovacaoImagem } from "@/integrations/supabase/contracts";
import { resumoAprovacao, statusPublicacaoLabel } from "@/lib/produtoImagensAuditoria";

const ORIGENS: (OrigemAprovacaoImagem | null)[] = [null, "automatica", "humana", "excecao"];
const TODAS = "todas";

interface ImagensProdutoAuditoriaProps {
  sessionToken: string;
  podeCorrigir: boolean;
}

/** Approvals audit (Trello #64): every approval, its images and publication state. */
export function ImagensProdutoAuditoria({
  sessionToken,
  podeCorrigir,
}: ImagensProdutoAuditoriaProps) {
  const [filtros, setFiltros] = useState<FiltrosAuditoriaImagem>(FILTROS_AUDITORIA_VAZIOS);
  const [selecionadoId, setSelecionadoId] = useState<string | null>(null);
  const query = useAprovacoesImagemAuditoria(sessionToken, filtros);
  const definir = (parcial: Partial<FiltrosAuditoriaImagem>) =>
    setFiltros((atual) => ({ ...atual, ...parcial }));

  const selecionado = query.data?.find((row) => row.candidato_id === selecionadoId) ?? null;
  if (selecionado) {
    return (
      <ImagensProdutoAuditoriaDetalhe
        aprovacao={selecionado}
        sessionToken={sessionToken}
        podeCorrigir={podeCorrigir}
        onVoltar={() => setSelecionadoId(null)}
      />
    );
  }

  return (
    <section className="flex flex-col gap-3">
      <h2 className="text-base font-semibold text-foreground">{IMAGENS_PRODUTO_AUDITORIA_TITLE}</h2>

      <div className="flex flex-col gap-3 rounded-xl border border-border bg-card p-3">
        <div
          role="group"
          aria-label={IMAGENS_PRODUTO_FILTRO_ORIGEM_LABEL}
          className="flex flex-wrap gap-2"
        >
          {ORIGENS.map((origem) => (
            <Button
              key={origem ?? TODAS}
              type="button"
              size="sm"
              variant={filtros.origem === origem ? "default" : "outline"}
              aria-pressed={filtros.origem === origem}
              onClick={() => definir({ origem })}
            >
              {origem
                ? IMAGENS_PRODUTO_ORIGEM_APROVACAO_LABELS[origem]
                : IMAGENS_PRODUTO_FILTRO_TODAS_LABEL}
            </Button>
          ))}
        </div>
        <div className="grid grid-cols-2 gap-2 sm:grid-cols-4">
          <label className="flex flex-col gap-1 text-xs text-muted-foreground">
            {IMAGENS_PRODUTO_FILTRO_DE_LABEL}
            <Input
              type="date"
              value={filtros.de ?? ""}
              onChange={(event) => definir({ de: event.target.value || null })}
            />
          </label>
          <label className="flex flex-col gap-1 text-xs text-muted-foreground">
            {IMAGENS_PRODUTO_FILTRO_ATE_LABEL}
            <Input
              type="date"
              value={filtros.ate ?? ""}
              onChange={(event) => definir({ ate: event.target.value || null })}
            />
          </label>
          <div className="flex flex-col gap-1 text-xs text-muted-foreground">
            <span id="imagens-auditoria-categoria">{IMAGENS_PRODUTO_FILTRO_CATEGORIA_LABEL}</span>
            <Select
              value={filtros.categoria ?? TODAS}
              onValueChange={(v) => definir({ categoria: v === TODAS ? null : v })}
            >
              <SelectTrigger aria-labelledby="imagens-auditoria-categoria">
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                <SelectItem value={TODAS}>{IMAGENS_PRODUTO_FILTRO_TODAS_LABEL}</SelectItem>
                {Object.entries(IMAGENS_PRODUTO_CATEGORIA_LABELS).map(([valor, label]) => (
                  <SelectItem key={valor} value={valor}>
                    {label}
                  </SelectItem>
                ))}
              </SelectContent>
            </Select>
          </div>
          <label className="flex flex-col gap-1 text-xs text-muted-foreground">
            {IMAGENS_PRODUTO_FILTRO_VERSAO_LABEL}
            <Input
              value={filtros.versao ?? ""}
              placeholder="ex.: 2026-11-27"
              maxLength={40}
              onChange={(event) => definir({ versao: event.target.value || null })}
            />
          </label>
        </div>
        <div>
          <Button
            type="button"
            variant="ghost"
            size="sm"
            onClick={() => setFiltros(FILTROS_AUDITORIA_VAZIOS)}
          >
            {IMAGENS_PRODUTO_FILTRO_LIMPAR_LABEL}
          </Button>
        </div>
      </div>

      {query.isLoading && (
        <div className="flex items-center justify-center py-10">
          <Loader2 className="h-5 w-5 animate-spin text-muted-foreground" aria-label="Carregando" />
        </div>
      )}
      {query.isError && (
        <div className="flex flex-col items-center gap-4 py-10 text-center">
          <p className="text-sm text-destructive">{IMAGENS_PRODUTO_AUDITORIA_ERRO_MESSAGE}</p>
          <Button type="button" variant="outline" onClick={() => void query.refetch()}>
            {IMAGENS_PRODUTO_TENTAR_NOVAMENTE_LABEL}
          </Button>
        </div>
      )}
      {query.data && query.data.length === 0 && (
        <p className="py-10 text-center text-sm text-muted-foreground">
          {IMAGENS_PRODUTO_AUDITORIA_VAZIO_MESSAGE}
        </p>
      )}
      {query.data && query.data.length > 0 && (
        <ul className="flex flex-col gap-3">
          {query.data.map((row) => (
            <li key={row.candidato_id}>
              <article className="flex flex-col gap-3 rounded-xl border border-border bg-card p-4 sm:flex-row sm:items-center">
                <div className="flex shrink-0 gap-2">
                  <ImagemLacoste
                    url={row.final_primary_url}
                    alt={`${IMAGENS_PRODUTO_PRINCIPAL_LABEL} ${row.produto} ${row.cor_codigo}`}
                    className="h-20 w-20 rounded-lg border border-border"
                  />
                  <ImagemLacoste
                    url={row.final_secondary_url}
                    alt={`${IMAGENS_PRODUTO_SECUNDARIA_LABEL} ${row.produto} ${row.cor_codigo}`}
                    className="h-20 w-20 rounded-lg border border-border"
                  />
                </div>
                <div className="flex min-w-0 flex-1 flex-col gap-1">
                  <span className="text-base font-semibold text-foreground">
                    {row.produto} · {row.cor_codigo}
                  </span>
                  <span className="truncate text-sm text-foreground">
                    {row.lacoste_product_name ?? IMAGENS_PRODUTO_SEM_NOME_LABEL}
                  </span>
                  <span className="text-xs text-muted-foreground">{resumoAprovacao(row)}</span>
                  <div className="flex flex-wrap gap-1">
                    <Badge variant={row.origem_aprovacao === "humana" ? "secondary" : "outline"}>
                      {IMAGENS_PRODUTO_ORIGEM_APROVACAO_LABELS[row.origem_aprovacao]}
                    </Badge>
                    <Badge
                      variant={row.publicacao_status === "revogada" ? "destructive" : "secondary"}
                    >
                      {statusPublicacaoLabel(row)}
                    </Badge>
                    {row.categoria && (
                      <Badge variant="outline">
                        {IMAGENS_PRODUTO_CATEGORIA_LABELS[row.categoria] ?? row.categoria}
                      </Badge>
                    )}
                    {row.politica_versao && (
                      <Badge variant="outline">
                        {IMAGENS_PRODUTO_VERSAO_PREFIX} {row.politica_versao}
                      </Badge>
                    )}
                  </div>
                </div>
                <Button
                  type="button"
                  variant="outline"
                  className="min-touch"
                  onClick={() => setSelecionadoId(row.candidato_id)}
                >
                  {IMAGENS_PRODUTO_DETALHES_LABEL}
                </Button>
              </article>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
