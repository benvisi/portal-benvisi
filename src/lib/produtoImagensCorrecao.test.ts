import { describe, expect, it } from "vitest";

import {
  IMAGENS_PRODUTO_ERRO_CONFIRMACAO_MESSAGE,
  IMAGENS_PRODUTO_ERRO_PESSOA_MESSAGE,
  IMAGENS_PRODUTO_ERRO_SEM_PERMISSAO_CORRECAO_MESSAGE,
} from "@/config/constants";
import {
  isAprovacaoImagemAuditoria,
  isCandidatoImagemPendente,
} from "@/integrations/supabase/contracts";
import { AVALIACOES, GALERIA, candidatoFixture } from "@/lib/produtoImagens.fixtures";
import {
  getImagensProdutoErrorMessage,
  montarGaleria,
  selecaoValidaExcecao,
  selecionavelEmExcecao,
} from "@/lib/produtoImagens";
import { criarAuditoriaPreview } from "@/lib/produtoImagensPreviewAuditoria";
import { criarCandidatosPreview } from "@/lib/produtoImagensPreview";

// Trello #64: the browser mirror of aprovar_candidato_imagem_excecao's hard
// rules must be at least as strict as the database.
describe("administrator exception selection", () => {
  const galeria = montarGaleria(GALERIA, AVALIACOES);
  const selecionaveis = galeria.filter(selecionavelEmExcecao).map((img) => img.index);

  it("allows images without AI clearance but never a person, a non-photo or a foreign URL", () => {
    // 0, 2 cleared by the AI; 6 not evaluated; 7 ambiguous (no person, not product-only).
    expect(selecionaveis).toEqual([0, 2, 6, 7]);
    // 1 person, 3 foreign host, 4 look, 5 contradictory evaluation that mentions a person.
    for (const i of [1, 3, 4, 5]) expect(selecionaveis).not.toContain(i);
  });

  it("reads has_person as the database does, including the string 'true'", () => {
    const [img] = montarGaleria(
      [GALERIA[0]],
      [{ index: 0, has_person: "true", product_only_still: true }],
    );
    expect(img.temPessoa).toBe(true);
    expect(selecionavelEmExcecao(img)).toBe(false);
  });

  it("requires at least one image without AI clearance (otherwise normal approval)", () => {
    expect(selecaoValidaExcecao(galeria, { principal: 0, secundaria: 2 })).toBe(false);
    expect(selecaoValidaExcecao(galeria, { principal: 6, secundaria: null })).toBe(true);
    expect(selecaoValidaExcecao(galeria, { principal: 0, secundaria: 7 })).toBe(true);
  });

  it("rejects hard-rule images, duplicates and a missing primary", () => {
    expect(selecaoValidaExcecao(galeria, { principal: 6, secundaria: 1 })).toBe(false);
    expect(selecaoValidaExcecao(galeria, { principal: 5, secundaria: null })).toBe(false);
    expect(selecaoValidaExcecao(galeria, { principal: 6, secundaria: 6 })).toBe(false);
    expect(selecaoValidaExcecao(galeria, { principal: null, secundaria: 6 })).toBe(false);
  });

  it("treats a never-evaluated gallery as selectable only through the exception", () => {
    const semAvaliacao = montarGaleria(GALERIA, null);
    expect(semAvaliacao.some((img) => img.elegivel)).toBe(false);
    expect(semAvaliacao.filter(selecionavelEmExcecao).map((img) => img.index)).toEqual([
      0, 1, 2, 5, 6, 7,
    ]);
  });
});

describe("correction error copy", () => {
  it("maps the new database codes to pt-BR messages", () => {
    expect(getImagensProdutoErrorMessage({ message: "IMAGEM_COM_PESSOA" })).toBe(
      IMAGENS_PRODUTO_ERRO_PESSOA_MESSAGE,
    );
    expect(
      getImagensProdutoErrorMessage({ message: "CONFIRMACAO_SOMENTE_PRODUTO_OBRIGATORIA" }),
    ).toBe(IMAGENS_PRODUTO_ERRO_CONFIRMACAO_MESSAGE);
    expect(getImagensProdutoErrorMessage({ message: "SEM_PERMISSAO_CORRECAO_IMAGENS" })).toBe(
      IMAGENS_PRODUTO_ERRO_SEM_PERMISSAO_CORRECAO_MESSAGE,
    );
  });
});

describe("contracts", () => {
  it("requires the review state on queue rows", () => {
    expect(isCandidatoImagemPendente(candidatoFixture())).toBe(true);
    expect(isCandidatoImagemPendente(candidatoFixture({ estado: "rejeitado" as never }))).toBe(
      false,
    );
    const { estado: _omitido, ...semEstado } = candidatoFixture();
    expect(isCandidatoImagemPendente(semEstado)).toBe(false);
  });

  it("accepts the audit rows of the demo data and refuses unknown origins", () => {
    const linhas = criarAuditoriaPreview(criarCandidatosPreview()).aprovacoes;
    expect(linhas.every(isAprovacaoImagemAuditoria)).toBe(true);
    expect(isAprovacaoImagemAuditoria({ ...linhas[0], origem_aprovacao: "robo" })).toBe(false);
  });
});
