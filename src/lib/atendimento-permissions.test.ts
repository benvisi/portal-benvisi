// Regression coverage for the Observador Atendimento hotfix: Observador must
// never be offered Atendimento / Lista da Vez action controls, while every
// other cargo keeps the controls it had before.
import { describe, expect, it } from "vitest";

import { getAtendimentoCapabilities } from "./atendimento-permissions";

describe("getAtendimentoCapabilities", () => {
  it("gives Observador no operational or management capability", () => {
    expect(getAtendimentoCapabilities("Observador")).toEqual({
      podeOperar: false,
      podeGerenciar: false,
    });
  });

  it.each(["Vendedor", "Caixa"])("lets %s operate without managing", (cargo) => {
    expect(getAtendimentoCapabilities(cargo)).toEqual({ podeOperar: true, podeGerenciar: false });
  });

  it.each(["Gerente", "Administrador"])("lets %s operate and manage", (cargo) => {
    expect(getAtendimentoCapabilities(cargo)).toEqual({ podeOperar: true, podeGerenciar: true });
  });

  it("does not hide controls for an unknown or missing cargo (the server decides)", () => {
    expect(getAtendimentoCapabilities(undefined).podeGerenciar).toBe(false);
    expect(getAtendimentoCapabilities(null).podeOperar).toBe(true);
  });
});
