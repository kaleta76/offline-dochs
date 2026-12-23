import { describe, expect, it } from "vitest";
import { explainDenied } from "./approval-error";

describe("explainDenied", () => {
  it("k odmietnutiu pre chýbajúce oprávnenie pridá, kto smie rozhodnúť (žiadosti)", () => {
    const text = explainDenied("Nemáte oprávnenie", "decision");
    expect(text.startsWith("Nemáte oprávnenie. ")).toBe(true);
    expect(text).toMatch(/priamy vedúci/);
    expect(text).toMatch(/vlastnej žiadosti/);
  });

  it("pri zariadeniach pridá, kto ich spravuje", () => {
    expect(explainDenied("Nemáte oprávnenie.", "device")).toMatch(
      /^Nemáte oprávnenie\. Zariadenia spravuje vedúci/,
    );
  });

  it("iné chyby nechá bez zmeny", () => {
    expect(explainDenied("Mesiac je už uzavretý.", "decision")).toBe("Mesiac je už uzavretý.");
  });
});
