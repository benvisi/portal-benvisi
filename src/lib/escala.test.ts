import { describe, expect, it } from "vitest";

import {
  addDaysISO,
  agruparEntradasPorSecao,
  ESCALA_SECAO_ORDEM,
  formatHora,
  formatHoraFim,
  isDiaDeMesPublicado,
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

describe("isDiaDeMesPublicado — unpublished months are never shown as A confirmar", () => {
  const publicados = new Set(["2026-11-01"]);

  it("treats every day of an unpublished month (December before Publish) as not published", () => {
    expect(isDiaDeMesPublicado(publicados, "2026-12-01")).toBe(false);
    expect(isDiaDeMesPublicado(publicados, "2026-12-25")).toBe(false);
  });

  it("treats days of a published month as published", () => {
    expect(isDiaDeMesPublicado(publicados, "2026-11-01")).toBe(true);
    expect(isDiaDeMesPublicado(publicados, "2026-11-30")).toBe(true);
  });

  it("gates a Semana window crossing into an unpublished month day by day", () => {
    const semana = Array.from({ length: 7 }, (_, i) => addDaysISO("2026-11-27", i));
    expect(semana.map((dia) => isDiaDeMesPublicado(publicados, dia))).toEqual([
      true, // 27/11
      true, // 28/11
      true, // 29/11
      true, // 30/11
      false, // 01/12
      false, // 02/12
      false, // 03/12
    ]);
  });

  it("shows December once it is published", () => {
    expect(isDiaDeMesPublicado(new Set(["2026-11-01", "2026-12-01"]), "2026-12-25")).toBe(true);
  });
});
