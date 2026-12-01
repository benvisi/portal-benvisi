// @vitest-environment jsdom
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { createElement } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const rpc = vi.hoisted(() => vi.fn());
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc } }));
vi.mock("@/hooks/useSessionErrorHandler", () => ({ useSessionErrorHandler: () => () => false }));

import { ImagensProdutoAuditoria } from "@/components/imagensProduto/ImagensProdutoAuditoria";
import type { AprovacaoImagemAuditoria } from "@/integrations/supabase/contracts";
import { CDN } from "@/lib/produtoImagens.fixtures";

function aprovacao(overrides: Partial<AprovacaoImagemAuditoria> = {}): AprovacaoImagemAuditoria {
  return {
    candidato_id: "cand-1",
    produto: "TST-001",
    cor_codigo: "T01",
    lacoste_product_name: "Polo de teste",
    lacoste_color_label: "Azul",
    origem_aprovacao: "automatica",
    aprovado_em: "2026-11-30T14:05:00Z",
    aprovado_por: null,
    politica_versao: "2026-11-27",
    categoria: "polo",
    aprovacao_motivo: "Política 2026-11-27: aprovação automática",
    revisao_observacao: null,
    final_primary_url: `https:${CDN}/dwaaaa1111/TST_24.jpg`,
    final_secondary_url: null,
    candidato_origem: "aquisicao",
    publicacao_id: "pub-1",
    publicacao_status: "ativa",
    publicado_em: "2026-11-30T15:00:00Z",
    publicacao_encerrada_em: null,
    publicacao_motivo_encerramento: null,
    mais_recente: true,
    correcao_em_andamento: false,
    ...overrides,
  };
}

const HISTORICO = [
  {
    ocorrido_em: "2026-11-30T14:05:00Z",
    tipo: "aprovacao_automatica",
    funcionario: null,
    motivo: "Política 2026-11-27",
    candidato_id: "cand-1",
    publicacao_id: null,
    detalhes: {},
  },
];

type RpcResult = { data: unknown; error: { message: string } | null };

function mockRpc(
  linhas: AprovacaoImagemAuditoria[],
  mutacao: RpcResult = { data: "ok", error: null },
) {
  rpc.mockImplementation(async (name: string) => {
    if (name === "get_aprovacoes_imagem_auditoria") return { data: linhas, error: null };
    if (name === "get_historico_imagem_cor") return { data: HISTORICO, error: null };
    return mutacao;
  });
}

function renderAuditoria(podeCorrigir: boolean) {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    createElement(
      QueryClientProvider,
      { client: queryClient },
      createElement(ImagensProdutoAuditoria, { sessionToken: "tok", podeCorrigir }),
    ),
  );
}

const click = (el: HTMLElement) => fireEvent.click(el);
const button = (name: string | RegExp) => screen.getByRole("button", { name }) as HTMLButtonElement;
const callsTo = (name: string) => rpc.mock.calls.filter(([n]) => n === name);

beforeEach(() => rpc.mockReset());
afterEach(cleanup);

describe("approvals audit list", () => {
  it("shows images, origin, publication status, date and policy version", async () => {
    mockRpc([
      aprovacao(),
      aprovacao({
        candidato_id: "cand-2",
        cor_codigo: "T02",
        origem_aprovacao: "humana",
        aprovado_por: "Joana",
        publicacao_status: "revogada",
      }),
    ]);
    renderAuditoria(false);

    expect(await screen.findByText("TST-001 · T01")).toBeTruthy();
    // Filter button plus the row badge.
    expect(screen.getAllByText("Automática")).toHaveLength(2);
    expect(screen.getByText("Publicada")).toBeTruthy();
    expect(screen.getAllByText("Política 2026-11-27")).toHaveLength(2);
    expect(screen.getByText("Revogada")).toBeTruthy();
    expect(screen.getByText(/por Joana/)).toBeTruthy();
    expect(screen.getByAltText("Principal TST-001 T01").getAttribute("src")).toContain(
      "dwaaaa1111",
    );
  });

  it("filters by origin, date and policy version through the RPC", async () => {
    mockRpc([aprovacao()]);
    renderAuditoria(false);
    await screen.findByText("TST-001 · T01");

    click(button("Exceção do administrador"));
    await waitFor(() =>
      expect(callsTo("get_aprovacoes_imagem_auditoria").at(-1)?.[1]).toMatchObject({
        p_origem: "excecao",
      }),
    );
    fireEvent.change(screen.getByLabelText("De"), { target: { value: "2026-11-01" } });
    fireEvent.change(screen.getByLabelText("Versão da política"), {
      target: { value: "2026-11-27" },
    });
    await waitFor(() =>
      expect(callsTo("get_aprovacoes_imagem_auditoria").at(-1)?.[1]).toMatchObject({
        p_origem: "excecao",
        p_de: "2026-11-01",
        p_versao: "2026-11-27",
        p_categoria: null,
      }),
    );
  });
});

describe("audit detail and corrections", () => {
  it("lets an image manager revoke with an explicit reason but offers no correction", async () => {
    mockRpc([aprovacao()], { data: null, error: null });
    renderAuditoria(false);
    click(await screen.findByRole("button", { name: "Detalhes" }));

    expect(await screen.findByText("Aprovado automaticamente")).toBeTruthy(); // timeline
    expect(screen.queryByRole("button", { name: "Corrigir seleção" })).toBeNull();
    click(button("Revogar publicação"));
    expect(screen.getByText(/não pode ser desfeita/)).toBeTruthy();
    const revogar = button("Revogar");
    expect(revogar.disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("Motivo da revogação (obrigatório)"), {
      target: { value: "Imagem com defeito" },
    });
    click(revogar);

    expect(await screen.findByText("Publicação revogada.")).toBeTruthy();
    expect(callsTo("revogar_publicacao_imagem")[0][1]).toEqual({
      p_session_token: "tok",
      p_publicacao_id: "pub-1",
      p_motivo: "Imagem com defeito",
    });
  });

  it("reopens the selection for an administrator (no new AI call)", async () => {
    mockRpc([aprovacao()], { data: "novo-cand", error: null });
    renderAuditoria(true);
    click(await screen.findByRole("button", { name: "Detalhes" }));

    click(button("Corrigir seleção"));
    expect(screen.getByText(/sem nova avaliação paga da IA/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText("O que está errado (obrigatório)"), {
      target: { value: "Principal com outra cor" },
    });
    click(button("Enviar para revisão"));

    expect(await screen.findByText(/Seleção reaberta/)).toBeTruthy();
    expect(callsTo("corrigir_selecao_imagem")[0][1]).toEqual({
      p_session_token: "tok",
      p_candidato_id: "cand-1",
      p_motivo: "Principal com outra cor",
    });
  });

  it("explains why corrections are unavailable on a superseded or busy colour", async () => {
    mockRpc([aprovacao({ mais_recente: false })]);
    renderAuditoria(true);
    click(await screen.findByRole("button", { name: "Detalhes" }));
    expect(button("Corrigir seleção").disabled).toBe(true);
    expect(button("Solicitar nova aquisição").disabled).toBe(true);
    expect(screen.getByText(/decisão mais recente/)).toBeTruthy();
    cleanup();

    mockRpc([aprovacao({ correcao_em_andamento: true })]);
    renderAuditoria(true);
    click(await screen.findByRole("button", { name: "Detalhes" }));
    expect(button("Corrigir seleção").disabled).toBe(true);
    expect(screen.getByText(/em andamento para esta cor/)).toBeTruthy();
  });

  it("offers no revocation for a publication that is no longer live", async () => {
    mockRpc([aprovacao({ publicacao_status: "revogada" })]);
    renderAuditoria(true);
    click(await screen.findByRole("button", { name: "Detalhes" }));
    expect(screen.queryByRole("button", { name: "Revogar publicação" })).toBeNull();
  });
});
