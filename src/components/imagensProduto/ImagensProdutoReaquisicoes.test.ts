// @vitest-environment jsdom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { createElement } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const rpc = vi.hoisted(() => vi.fn());
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc } }));
vi.mock("@/hooks/useSessionErrorHandler", () => ({ useSessionErrorHandler: () => () => false }));

import { ImagensProdutoReaquisicoes } from "@/components/imagensProduto/ImagensProdutoReaquisicoes";
import type {
  CandidatoImagemRejeitado,
  ReaquisicaoImagemPendente,
} from "@/integrations/supabase/contracts";

const PENDENTE: ReaquisicaoImagemPendente = {
  evento_id: "evt-1",
  produto: "TST-001",
  cor_codigo: "T01",
  lacoste_product_name: "Polo de teste",
  lacoste_color_label: "Azul",
  solicitado_em: "2026-12-01T14:05:00Z",
  solicitado_por: "ana",
  motivo: "Fotos antigas",
  candidato_id: "cand-1",
};
const REJEITADA: CandidatoImagemRejeitado = {
  candidato_id: "cand-2",
  produto: "TST-002",
  cor_codigo: "T02",
  lacoste_product_name: "Camiseta de teste",
  lacoste_color_label: "Branco",
  rejeitado_em: "2026-11-30T10:00:00Z",
  rejeitado_por: "bia",
  motivo: "Só fotos com modelo",
  candidato_origem: "aquisicao",
};

type RpcResult = { data: unknown; error: { message: string } | null };

function mockRpc(
  pendentes: ReaquisicaoImagemPendente[],
  rejeitadas: CandidatoImagemRejeitado[],
  mutacao: RpcResult = { data: "ok", error: null },
) {
  rpc.mockImplementation(async (name: string) => {
    if (name === "get_reaquisicoes_imagem_pendentes") return { data: pendentes, error: null };
    if (name === "get_candidatos_imagem_rejeitados") return { data: rejeitadas, error: null };
    return mutacao;
  });
}

function renderAba(podeCorrigir: boolean) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    createElement(
      QueryClientProvider,
      { client: queryClient },
      createElement(ImagensProdutoReaquisicoes, { sessionToken: "tok", podeCorrigir }),
    ),
  );
}

const callsTo = (name: string) => rpc.mock.calls.filter(([n]) => n === name);

beforeEach(() => rpc.mockReset());
afterEach(cleanup);

describe("reacquisition tab", () => {
  it("lists outstanding requests and rejected candidates", async () => {
    mockRpc([PENDENTE], [REJEITADA]);
    renderAba(true);
    expect(await screen.findByText("TST-001 · T01")).toBeTruthy();
    expect(screen.getByText(/Fotos antigas/)).toBeTruthy();
    expect(screen.getByText(/Solicitado por ana/)).toBeTruthy();
    expect(screen.getByText("TST-002 · T02")).toBeTruthy();
    expect(screen.getByText(/Rejeitado por bia/)).toBeTruthy();
    expect(screen.getByText(/Só fotos com modelo/)).toBeTruthy();
  });

  it("shows empty states", async () => {
    mockRpc([], []);
    renderAba(true);
    expect(await screen.findByText("Nenhuma nova aquisição aguardando.")).toBeTruthy();
    expect(screen.getByText("Nenhuma rejeição para rever.")).toBeTruthy();
  });

  it("hides every action from employees without the correction capability", async () => {
    mockRpc([PENDENTE], [REJEITADA]);
    renderAba(false);
    await screen.findByText("TST-001 · T01");
    expect(screen.queryByRole("button", { name: "Cancelar solicitação" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Solicitar nova aquisição" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Reavaliar imagens" })).toBeNull();
  });

  it("re-evaluates the already acquired images of a rejected candidate", async () => {
    mockRpc([], [REJEITADA]);
    renderAba(true);
    fireEvent.click(await screen.findByRole("button", { name: "Reavaliar imagens" }));
    const dialogo = await screen.findByRole("alertdialog");
    expect(within(dialogo).getByText(/mesmas imagens já adquiridas/)).toBeTruthy();
    expect(within(dialogo).getByText(/aprovação humana/)).toBeTruthy();
    const confirmar = within(dialogo).getByRole("button", {
      name: "Enviar para revisão",
    }) as HTMLButtonElement;
    expect(confirmar.disabled).toBe(true);
    fireEvent.change(within(dialogo).getByRole("textbox"), { target: { value: " IA foi dura " } });
    fireEvent.click(confirmar);
    await waitFor(() => expect(callsTo("corrigir_selecao_imagem")).toHaveLength(1));
    expect(callsTo("corrigir_selecao_imagem")[0][1]).toEqual({
      p_session_token: "tok",
      p_candidato_id: "cand-2",
      p_motivo: "IA foi dura",
    });
    expect(callsTo("solicitar_reaquisicao_imagem")).toHaveLength(0);
    expect(await screen.findByText(/Seleção reaberta/)).toBeTruthy();
  });

  it("shows a pt-BR message and keeps the dialog when re-evaluation is refused", async () => {
    mockRpc([], [REJEITADA], { data: null, error: { message: "SEM_IMAGENS" } });
    renderAba(true);
    fireEvent.click(await screen.findByRole("button", { name: "Reavaliar imagens" }));
    const dialogo = await screen.findByRole("alertdialog");
    fireEvent.change(within(dialogo).getByRole("textbox"), { target: { value: "x" } });
    fireEvent.click(within(dialogo).getByRole("button", { name: "Enviar para revisão" }));
    expect(
      await within(dialogo).findByText(
        "Não há imagens adquiridas para corrigir. Solicite uma nova aquisição.",
      ),
    ).toBeTruthy();
    expect(screen.getByRole("alertdialog")).toBeTruthy();
  });

  it("cancels a request only after a reason is given", async () => {
    mockRpc([PENDENTE], []);
    renderAba(true);
    fireEvent.click(await screen.findByRole("button", { name: "Cancelar solicitação" }));
    const dialogo = await screen.findByRole("alertdialog");
    const confirmar = within(dialogo).getByRole("button", {
      name: "Cancelar solicitação",
    }) as HTMLButtonElement;
    expect(confirmar.disabled).toBe(true);
    fireEvent.change(within(dialogo).getByRole("textbox"), {
      target: { value: "  Já resolvido  " },
    });
    expect(confirmar.disabled).toBe(false);
    fireEvent.click(confirmar);
    await waitFor(() => expect(callsTo("cancelar_reaquisicao_imagem")).toHaveLength(1));
    expect(callsTo("cancelar_reaquisicao_imagem")[0][1]).toEqual({
      p_session_token: "tok",
      p_evento_id: "evt-1",
      p_motivo: "Já resolvido",
    });
    expect(await screen.findByText("Solicitação cancelada.")).toBeTruthy();
  });

  it("requests a new acquisition for a rejected candidate", async () => {
    mockRpc([], [REJEITADA]);
    renderAba(true);
    fireEvent.click(await screen.findByRole("button", { name: "Solicitar nova aquisição" }));
    const dialogo = await screen.findByRole("alertdialog");
    fireEvent.change(within(dialogo).getByRole("textbox"), { target: { value: "Site atualizou" } });
    fireEvent.click(within(dialogo).getByRole("button", { name: "Solicitar" }));
    await waitFor(() => expect(callsTo("solicitar_reaquisicao_imagem")).toHaveLength(1));
    expect(callsTo("solicitar_reaquisicao_imagem")[0][1]).toEqual({
      p_session_token: "tok",
      p_candidato_id: "cand-2",
      p_motivo: "Site atualizou",
    });
    expect(
      await screen.findByText("Nova aquisição solicitada. O novo resultado aparecerá na revisão."),
    ).toBeTruthy();
  });

  it("keeps the dialog open and shows the server error in pt-BR", async () => {
    mockRpc([PENDENTE], [], { data: null, error: { message: "REAQUISICAO_NAO_PENDENTE" } });
    renderAba(true);
    fireEvent.click(await screen.findByRole("button", { name: "Cancelar solicitação" }));
    const dialogo = await screen.findByRole("alertdialog");
    fireEvent.change(within(dialogo).getByRole("textbox"), { target: { value: "x" } });
    fireEvent.click(within(dialogo).getByRole("button", { name: "Cancelar solicitação" }));
    expect(await within(dialogo).findByRole("alert")).toBeTruthy();
    expect(within(dialogo).getByRole("alert").textContent).toMatch(/já foi atendida ou cancelada/);
  });
});
