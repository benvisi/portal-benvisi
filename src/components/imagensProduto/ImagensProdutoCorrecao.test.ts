// @vitest-environment jsdom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { createElement } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { IMAGENS_PRODUTO_ERRO_PESSOA_MESSAGE } from "@/config/constants";

const rpc = vi.hoisted(() => vi.fn());
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc } }));
vi.mock("@/hooks/useSessionErrorHandler", () => ({ useSessionErrorHandler: () => () => false }));

import { ImagensProdutoDetalhe } from "@/components/imagensProduto/ImagensProdutoDetalhe";
import { ImagensProdutoRevisaoView } from "@/components/imagensProduto/ImagensProdutoRevisaoView";
import type { CandidatoImagemPendente } from "@/integrations/supabase/contracts";
import { candidatoFixture } from "@/lib/produtoImagens.fixtures";

const onDecidido = vi.fn();

function comQuery(el: ReturnType<typeof createElement>) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(createElement(QueryClientProvider, { client: queryClient }, el));
}

function renderDetalhe(candidato: CandidatoImagemPendente, podeCorrigir: boolean) {
  return comQuery(
    createElement(ImagensProdutoDetalhe, {
      candidato,
      sessionToken: "tok",
      podeCorrigir,
      onVoltar: () => {},
      onDecidido,
    }),
  );
}

const click = (el: HTMLElement) => fireEvent.click(el);
const button = (name: string | RegExp) => screen.getByRole("button", { name }) as HTMLButtonElement;
const thumb = (n: number) =>
  screen.getByRole("button", { name: new RegExp(`^Ver imagem ${n}( |$)`) }) as HTMLButtonElement;
const callsTo = (name: string) => rpc.mock.calls.filter(([n]) => n === name);

beforeEach(() => {
  rpc.mockReset();
  onDecidido.mockReset();
});
afterEach(cleanup);

describe("review queue states (Trello #64)", () => {
  const fila = [
    candidatoFixture({ id: "p1", produto: "PRONTO-1" }),
    candidatoFixture({
      id: "a1",
      produto: "AGUARDA-1",
      estado: "aguardando_avaliacao",
      avaliacoes_ia: null,
      pontuacao_tentativas: 1,
    }),
    candidatoFixture({
      id: "e1",
      produto: "ESGOTOU-1",
      estado: "avaliacao_esgotada",
      avaliacoes_ia: null,
      pontuacao_tentativas: 3,
    }),
    candidatoFixture({ id: "s1", produto: "SEMELEG-1", estado: "sem_imagem_elegivel" }),
  ];

  it("defaults to candidates ready for review and counts every state", async () => {
    rpc.mockResolvedValue({ data: fila, error: null });
    comQuery(createElement(ImagensProdutoRevisaoView, { sessionToken: "tok" }));

    expect(await screen.findByText("PRONTO-1 · T01")).toBeTruthy();
    expect(screen.queryByText("AGUARDA-1 · T01")).toBeNull();
    expect(button("Prontos para revisão (1)").getAttribute("aria-pressed")).toBe("true");
    expect(button("Aguardando avaliação da IA (1)")).toBeTruthy();
    expect(button("Avaliação da IA não concluída (1)")).toBeTruthy();
    expect(button("Sem imagem elegível (1)")).toBeTruthy();
  });

  it("never presents a missing AI evaluation as a rejection", async () => {
    rpc.mockResolvedValue({ data: fila, error: null });
    comQuery(createElement(ImagensProdutoRevisaoView, { sessionToken: "tok" }));

    click(await screen.findByRole("button", { name: "Avaliação da IA não concluída (1)" }));
    expect(screen.getByText("ESGOTOU-1 · T01")).toBeTruthy();
    expect(screen.getByText("IA não concluiu")).toBeTruthy();
    expect(screen.getByText("Tentativas da IA: 3/3")).toBeTruthy();
    expect(screen.queryByText(/rejeitad/i)).toBeNull();

    click(button("Revisar"));
    expect(screen.getByRole("note").textContent).toMatch(/não é uma rejeição/);
  });

  it("shows the administrator's reason on a reacquired candidate", () => {
    renderDetalhe(
      candidatoFixture({
        origem: "reaquisicao",
        exige_aprovacao_humana: true,
        origem_motivo: "Fotos antigas",
      }),
      false,
    );
    expect(screen.getByText("Nova aquisição")).toBeTruthy();
    expect(screen.getByText("Exige aprovação humana")).toBeTruthy();
    expect(screen.getByText(/Motivo do administrador: Fotos antigas/)).toBeTruthy();
  });
});

describe("administrator-only actions", () => {
  it("are hidden from image managers without the correction capability", () => {
    renderDetalhe(candidatoFixture(), false);
    expect(screen.queryByRole("button", { name: /Aprovar com exceção/ })).toBeNull();
    expect(screen.queryByRole("button", { name: "Solicitar nova aquisição" })).toBeNull();
  });
});

describe("exception approval", () => {
  const esgotado = candidatoFixture({
    estado: "avaliacao_esgotada",
    pontuacao_tentativas: 3,
    primary_candidate_url: null,
    secondary_candidate_url: null,
  });

  it("keeps hard-rule images blocked and needs a reason plus the product-only confirmation", async () => {
    rpc.mockResolvedValue({ data: "pub-1", error: null });
    renderDetalhe(esgotado, true);

    click(button("Aprovar com exceção…"));
    expect(screen.getByText(/Modo exceção/)).toBeTruthy();
    // Person (2), foreign URL (4), non-photo (5) and person-in-contradiction (6) stay blocked.
    for (const n of [2, 4, 5, 6])
      expect(thumb(n).getAttribute("aria-label")).toContain("não elegível");
    click(thumb(2));
    expect(button("Usar como principal").disabled).toBe(true);

    // Image 7 was never evaluated: selectable only through the exception.
    click(thumb(7));
    expect(screen.getByText(/Selecionável com exceção: Sem avaliação da IA/)).toBeTruthy();
    click(button("Usar como principal"));
    click(button("Aprovar com exceção"));

    const confirmar = button("Confirmar aprovação");
    expect(confirmar.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("Motivo da exceção (obrigatório)"), {
      target: { value: "Conferido na loja" },
    });
    expect(confirmar.disabled).toBe(true);
    click(screen.getByRole("checkbox"));
    expect(confirmar.disabled).toBe(false);
    click(confirmar);

    await waitFor(() => expect(onDecidido).toHaveBeenCalledWith("excecao"));
    expect(callsTo("aprovar_candidato_imagem_excecao")[0][1]).toEqual({
      p_session_token: "tok",
      p_candidato_id: "c1",
      p_indice_principal: 6,
      p_indice_secundaria: null,
      p_motivo: "Conferido na loja",
      p_confirmo_somente_produto: true,
    });
    expect(callsTo("aprovar_candidato_imagem")).toHaveLength(0);
  });

  it("refuses to submit images the AI already cleared (use normal approval)", () => {
    renderDetalhe(candidatoFixture(), true);
    click(button("Aprovar com exceção…"));
    // Preselected AI recommendation (two cleared images): the exception is not valid.
    expect(button("Aprovar com exceção").disabled).toBe(true);
    expect(screen.getByText(/use a aprovação normal/)).toBeTruthy();
  });

  it("shows a database refusal inside the dialog and does not report success", async () => {
    rpc.mockResolvedValue({ data: null, error: { message: "IMAGEM_COM_PESSOA" } });
    renderDetalhe(esgotado, true);
    click(button("Aprovar com exceção…"));
    click(thumb(7));
    click(button("Usar como principal"));
    click(button("Aprovar com exceção"));
    fireEvent.change(screen.getByLabelText("Motivo da exceção (obrigatório)"), {
      target: { value: "x" },
    });
    click(screen.getByRole("checkbox"));
    click(button("Confirmar aprovação"));

    expect(await screen.findByText(IMAGENS_PRODUTO_ERRO_PESSOA_MESSAGE)).toBeTruthy();
    expect(onDecidido).not.toHaveBeenCalled();
  });
});

describe("reacquisition request from the review", () => {
  it("requires a reason and calls the RPC with the candidate only", async () => {
    rpc.mockResolvedValue({ data: "evt-1", error: null });
    renderDetalhe(candidatoFixture(), true);

    click(button("Solicitar nova aquisição"));
    expect(screen.getByText(/exigirá aprovação humana/)).toBeTruthy();
    expect(button("Solicitar").disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("Motivo (obrigatório)"), {
      target: { value: "Fotos da coleção anterior" },
    });
    click(button("Solicitar"));

    await waitFor(() => expect(onDecidido).toHaveBeenCalledWith("reaquisicao"));
    expect(callsTo("solicitar_reaquisicao_imagem")[0][1]).toEqual({
      p_session_token: "tok",
      p_candidato_id: "c1",
      p_motivo: "Fotos da coleção anterior",
    });
  });
});
