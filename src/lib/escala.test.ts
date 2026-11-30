import { describe, expect, it } from "vitest";

import {
  agruparEntradasPorSecao,
  ESCALA_SECAO_ORDEM,
  formatHora,
  formatHoraFim,
} from "@/lib/escala";

describe("formatHoraFim", () => {
  it("displays the 23:59 end-time sentinel as 00:00", () => {
    expect(formatHoraFim("23:59:00")).toBe("00:00");
    expect(formatHoraFim("23:59")).toBe("00:00");
    expect(`${formatHora("18:00:00")}–${formatHoraFim("23:59:00")}`).toBe("18:00–00:00");
  });

  it("leaves every other end time unchanged", () => {
    expect(formatHoraFim("23:00:00")).toBe("23:00");
    expect(formatHoraFim("22:00:00")).toBe("22:00");
    expect(formatHoraFim(null)).toBe("");
  });

  it("does not change start times or the generic formatter", () => {
    expect(formatHora("23:59:00")).toBe("23:59");
  });
});

describe("feriado section", () => {
  it("is ordered after the absences and before A confirmar", () => {
    const ordem = [...ESCALA_SECAO_ORDEM];
    expect(ordem.indexOf("feriado")).toBe(ordem.indexOf("ferias") + 1);
    expect(ordem.indexOf("feriado")).toBe(ordem.indexOf("a_confirmar") - 1);
  });

  it("groups a closed-holiday day under FERIADO, not FOLGA or A confirmar", () => {
    const grupos = agruparEntradasPorSecao([
      { secao: "feriado" as const, apelido: "Vitor" },
      { secao: "feriado" as const, apelido: "Amanda" },
    ]);
    expect(grupos.get("feriado")?.map((m) => m.apelido)).toEqual(["Amanda", "Vitor"]);
    expect(grupos.get("folga")).toEqual([]);
    expect(grupos.get("a_confirmar")).toEqual([]);
  });
});
