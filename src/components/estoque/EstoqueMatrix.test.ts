// @vitest-environment jsdom
// Barcode Slice 2: the scanned cell is revealed by scrolling the matrix
// horizontally. jsdom has no layout, so geometry is stubbed: every size
// column is 52px wide after a 136px sticky colour column, in a 375px viewport.
import { cleanup, render } from "@testing-library/react";
import { createElement } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { EstoqueMatrix } from "@/components/estoque/EstoqueMatrix";
import type { EstoqueProdutoDetalheLinha } from "@/integrations/supabase/contracts";
import { buildEstoqueMatriz, type EstoqueMatriz } from "@/lib/estoque";

const TAMANHOS = ["PP", "P", "M", "G", "GG", "XG", "2", "3", "4", "5", "6", "7"];
const FIXA = 136;
const COLUNA = 52;
const VIEWPORT = 375;

function matriz(cores: string[]): EstoqueMatriz {
  const linhas = cores.flatMap((cor) =>
    TAMANHOS.map((t, i) => ({
      produto: "PH4012",
      desc_produto: "Polo",
      tipo_produto: "1 - MASCULINO",
      linha: "POLO",
      grade: "99",
      cor_codigo: cor,
      cor_nome_portal: "Cor " + cor,
      cor_familia: "Cor",
      tamanho_key: i + 1,
      tamanho_venda: t,
      quantidade_estoque: 1,
      preco: 399,
      sync_concluido_em: "2026-11-30T12:00:00Z",
    })),
  ) as EstoqueProdutoDetalheLinha[];
  return buildEstoqueMatriz(linhas) as EstoqueMatriz;
}

function rect(left: number, width: number): DOMRect {
  return {
    left,
    right: left + width,
    width,
    top: 0,
    bottom: 0,
    height: 0,
    x: left,
    y: 0,
  } as DOMRect;
}

beforeEach(() => {
  vi.spyOn(HTMLElement.prototype, "clientWidth", "get").mockReturnValue(VIEWPORT);
  vi.spyOn(HTMLElement.prototype, "getBoundingClientRect").mockImplementation(function (
    this: HTMLElement,
  ) {
    if (this.tagName === "TH" && this.closest("thead")) return rect(0, FIXA);
    if (this.tagName === "TD") {
      // Position = index among the size cells of its row (content coordinates
      // minus the current scroll, as a real browser reports).
      const linha = this.parentElement as HTMLElement;
      const tds = Array.from(linha.querySelectorAll("td"));
      const container = this.closest("div.overflow-auto") as HTMLElement;
      const scroll = container?.scrollLeft ?? 0;
      return rect(FIXA + tds.indexOf(this as HTMLTableCellElement) * COLUNA - scroll, COLUNA);
    }
    return rect(0, VIEWPORT);
  });
});

afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

function container(): HTMLDivElement {
  return document.querySelector("div.overflow-auto") as HTMLDivElement;
}

function celulaDestacada(): HTMLElement {
  return document.querySelector('td[data-destaque="true"]') as HTMLElement;
}

describe("EstoqueMatrix scanned-cell reveal", () => {
  it("scrolls horizontally just enough to show a size near the end of a wide grade", () => {
    render(
      createElement(EstoqueMatrix, {
        matriz: matriz(["001"]),
        destaque: { corCodigo: "001", tamanhoKey: 12 },
      }),
    );
    const c = container();
    const r = celulaDestacada().getBoundingClientRect();
    // the cell's right edge now sits exactly at the viewport's right edge
    expect(c.scrollLeft).toBeGreaterThan(0);
    expect(r.right).toBeLessThanOrEqual(VIEWPORT);
    expect(r.left).toBeGreaterThanOrEqual(FIXA);
  });

  it("does not scroll when the scanned size is already visible", () => {
    render(
      createElement(EstoqueMatrix, {
        matriz: matriz(["001"]),
        destaque: { corCodigo: "001", tamanhoKey: 1 },
      }),
    );
    expect(container().scrollLeft).toBe(0);
  });

  it("brings a cell hidden behind the sticky colour column back into view", () => {
    const { rerender } = render(
      createElement(EstoqueMatrix, {
        matriz: matriz(["001"]),
        destaque: { corCodigo: "001", tamanhoKey: 12 },
      }),
    );
    container().scrollLeft = 900; // employee scrolled far right
    rerender(
      createElement(EstoqueMatrix, {
        matriz: matriz(["001", "166"]),
        destaque: { corCodigo: "001", tamanhoKey: 3 },
      }),
    );
    const r = celulaDestacada().getBoundingClientRect();
    expect(r.left).toBeGreaterThanOrEqual(FIXA);
    expect(r.right).toBeLessThanOrEqual(VIEWPORT);
  });

  it("re-reveals on an Esta cor / Todas as cores switch, but not on an identical re-render", () => {
    const destaque = { corCodigo: "001", tamanhoKey: 12 };
    const { rerender } = render(
      createElement(EstoqueMatrix, { matriz: matriz(["001"]), destaque }),
    );
    container().scrollLeft = 0; // manual scroll back
    rerender(createElement(EstoqueMatrix, { matriz: matriz(["001"]), destaque: { ...destaque } }));
    expect(container().scrollLeft).toBe(0); // refetch / re-render: manual scroll kept
    rerender(createElement(EstoqueMatrix, { matriz: matriz(["001", "166"]), destaque }));
    expect(container().scrollLeft).toBeGreaterThan(0); // colour view switched
  });

  it("ordinary reference search (no destaque) never scrolls", () => {
    render(createElement(EstoqueMatrix, { matriz: matriz(["001"]) }));
    expect(container().scrollLeft).toBe(0);
  });
});
