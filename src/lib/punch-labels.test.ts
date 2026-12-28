import { describe, expect, it } from "vitest";
import { punchLabeler } from "./punch-labels";

const config = {
  names: [
    { code: "SKOLENIE", label: "Školenie" },
    { code: "DOCTOR", label: "Iný názov" },
  ],
};

describe("punchLabeler", () => {
  it("bez konfigurácie ostáva doterajší text (pevné názvy, inak surový kód)", () => {
    const label = punchLabeler(null);
    expect(label("WORK", "IN")).toBe("Príchod");
    expect(label("DOCTOR", "OUT")).toBe("Lekár");
    expect(label("SKOLENIE", "OUT")).toBe("SKOLENIE OUT");
  });

  it("kód z Accessu ukáže pod názvom z konfigurácie", () => {
    expect(punchLabeler(config)("SKOLENIE", "OUT")).toBe("Školenie");
  });

  it("pevné názvy aplikácie majú prednosť pred názvom z konfigurácie", () => {
    expect(punchLabeler(config)("DOCTOR", "OUT")).toBe("Lekár");
  });

  it("názov sa použije len pri odchode; návrat z prerušenia zostáva surový, kým ho nepozná aplikácia", () => {
    expect(punchLabeler(config)("SKOLENIE", "IN")).toBe("SKOLENIE IN");
  });

  it("neznámy kód ostáva surový", () => {
    expect(punchLabeler(config)("NEZNAMY", "OUT")).toBe("NEZNAMY OUT");
  });
});
