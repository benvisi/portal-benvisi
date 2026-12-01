// @vitest-environment jsdom
//
// Regression coverage for Card #48: signing out as an Observador must return
// to the Observador login (/observador), while every other cargo keeps
// returning to the normal employee login (/). Session revocation, local
// session cleanup and query-cache cleanup must behave the same for both.
import { act, renderHook } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

import { SESSION_STORAGE_KEY } from "@/config/constants";
import { ROUTES } from "@/config/routes";

const navigateMock = vi.fn();
const rpcMock = vi.fn();
const clearCacheMock = vi.fn();

vi.mock("@tanstack/react-router", () => ({
  useNavigate: () => navigateMock,
}));

vi.mock("@tanstack/react-query", () => ({
  useQueryClient: () => ({ clear: clearCacheMock }),
}));

vi.mock("@/integrations/supabase/client", () => ({
  supabase: { rpc: (...args: unknown[]) => rpcMock(...args) },
}));

import { useSignOut } from "./useSignOut";

function sessionFor(cargo: string) {
  return {
    funcionario_id: "11111111-1111-1111-1111-111111111111",
    nome: "Pessoa Teste",
    apelido: "Teste",
    cargo,
    timestamp_login: "2026-11-27T12:00:00.000Z",
    session_token: "token-abc",
  };
}

async function signOutWith(cargo: string | null) {
  if (cargo) {
    window.localStorage.setItem(SESSION_STORAGE_KEY, JSON.stringify(sessionFor(cargo)));
  }
  const { result } = renderHook(() => useSignOut());
  await act(async () => {
    await result.current();
  });
}

describe("useSignOut", () => {
  beforeEach(() => {
    window.localStorage.clear();
    navigateMock.mockClear();
    clearCacheMock.mockClear();
    rpcMock.mockReset();
    rpcMock.mockResolvedValue({ data: true, error: null });
  });

  it("redirects an Observador to the Observador login", async () => {
    await signOutWith("Observador");
    expect(navigateMock).toHaveBeenCalledWith({ to: ROUTES.OBSERVADOR_LOGIN, replace: true });
  });

  it.each(["Vendedor", "Caixa", "Gerente", "Administrador"])(
    "redirects %s to the normal employee login",
    async (cargo) => {
      await signOutWith(cargo);
      expect(navigateMock).toHaveBeenCalledWith({ to: ROUTES.LOGIN, replace: true });
    },
  );

  it("redirects to the normal login when there is no stored session", async () => {
    await signOutWith(null);
    expect(rpcMock).not.toHaveBeenCalled();
    expect(navigateMock).toHaveBeenCalledWith({ to: ROUTES.LOGIN, replace: true });
  });

  it.each(["Observador", "Vendedor"])(
    "revokes the server session and clears local state for %s",
    async (cargo) => {
      await signOutWith(cargo);
      expect(rpcMock).toHaveBeenCalledWith("revoke_employee_session", {
        p_session_token: "token-abc",
      });
      expect(window.localStorage.getItem(SESSION_STORAGE_KEY)).toBeNull();
      expect(clearCacheMock).toHaveBeenCalledTimes(1);
    },
  );

  it("still cleans up and redirects an Observador when revocation fails", async () => {
    rpcMock.mockRejectedValue(new Error("network"));
    const consoleSpy = vi.spyOn(console, "error").mockImplementation(() => {});
    await signOutWith("Observador");
    consoleSpy.mockRestore();
    expect(window.localStorage.getItem(SESSION_STORAGE_KEY)).toBeNull();
    expect(clearCacheMock).toHaveBeenCalledTimes(1);
    expect(navigateMock).toHaveBeenCalledWith({ to: ROUTES.OBSERVADOR_LOGIN, replace: true });
  });
});
