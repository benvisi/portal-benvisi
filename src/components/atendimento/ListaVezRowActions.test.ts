// @vitest-environment jsdom
//
// Regression coverage for the Observador Atendimento hotfix: the per-row
// "Iniciar atendimento para <nome>" (person-plus) and "Remover da Lista da
// Vez" controls must not render for an Observador, and must keep rendering
// for the cargos that were already allowed to use them.
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { createElement } from "react";
import { afterEach, describe, expect, it, vi } from "vitest";

import { getIniciarParaAriaLabel, getRemoverAriaLabel } from "@/config/constants";

import { ListaVezRowActions } from "./ListaVezRowActions";

const NOME = "Fulana Teste";

function renderFor(cargo: string) {
  const onRemover = vi.fn();
  const onIniciarPara = vi.fn();
  const view = render(
    createElement(ListaVezRowActions, { nome: NOME, cargo, onRemover, onIniciarPara }),
  );
  return { ...view, onRemover, onIniciarPara };
}

afterEach(cleanup);

describe("ListaVezRowActions", () => {
  it("renders no controls for Observador", () => {
    const { container } = renderFor("Observador");
    expect(container.firstChild).toBeNull();
    expect(screen.queryByLabelText(getIniciarParaAriaLabel(NOME))).toBeNull();
    expect(screen.queryByLabelText(getRemoverAriaLabel(NOME))).toBeNull();
  });

  it.each(["Vendedor", "Caixa"])("renders only the delegate-start control for %s", (cargo) => {
    const { onIniciarPara, onRemover } = renderFor(cargo);
    expect(screen.queryByLabelText(getRemoverAriaLabel(NOME))).toBeNull();
    fireEvent.click(screen.getByLabelText(getIniciarParaAriaLabel(NOME)));
    expect(onIniciarPara).toHaveBeenCalledTimes(1);
    expect(onRemover).not.toHaveBeenCalled();
  });

  it.each(["Gerente", "Administrador"])("renders delegate-start and remove for %s", (cargo) => {
    const { onIniciarPara, onRemover } = renderFor(cargo);
    fireEvent.click(screen.getByLabelText(getRemoverAriaLabel(NOME)));
    fireEvent.click(screen.getByLabelText(getIniciarParaAriaLabel(NOME)));
    expect(onRemover).toHaveBeenCalledTimes(1);
    expect(onIniciarPara).toHaveBeenCalledTimes(1);
  });
});
