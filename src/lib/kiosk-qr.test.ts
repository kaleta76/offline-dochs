import { describe, expect, it } from "vitest";
import jsQR from "jsqr";
import { kioskQrText, parseKioskQr, qrSvgPath } from "./kiosk-qr";

/** Vykreslí cestu SVG do bodov tak, ako ju vidí fotoaparát (biely podklad, tmavé moduly). */
function raster(text: string, scale: number) {
  const { size, path } = qrSvgPath(text);
  const w = size * scale;
  const data = new Uint8ClampedArray(w * w * 4).fill(255);
  for (const m of path.matchAll(/M(\d+) (\d+)h/g))
    for (let dy = 0; dy < scale; dy++)
      for (let dx = 0; dx < scale; dx++) {
        const i = ((Number(m[2]) * scale + dy) * w + Number(m[1]) * scale + dx) * 4;
        data[i] = data[i + 1] = data[i + 2] = 0;
      }
  return { data, w };
}

describe("QR kód kiosku", () => {
  it("čo kiosk nakreslí, mobil prečíta (aj kód s nulami na začiatku)", () => {
    for (const code of ["000000", "012345", "987654", "111111"]) {
      const { data, w } = raster(kioskQrText(code), 6);
      const found = jsQR(data, w, w, { inversionAttempts: "dontInvert" });
      expect(parseKioskQr(found?.data ?? "")).toBe(code);
    }
  });

  it("cudzí alebo poškodený obsah sa neprijme", () => {
    for (const t of [
      "",
      "123456",
      "https://example.test/123456",
      "DOCHADZKA-KIOSK:12345",
      "DOCHADZKA-KIOSK:1234567",
      "DOCHADZKA-KIOSK:12345a",
    ])
      expect(parseKioskQr(t)).toBeNull();
  });
});
