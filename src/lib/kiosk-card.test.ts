import { createHmac } from "node:crypto";
import { describe, expect, it } from "vitest";
import { CARD_FP_VERSION, cardFingerprint, isCardKey, normalizeUid, shortUid } from "./kiosk-card";

// Skúšobný kľúč a čísla kariet sú vymyslené, nepatria žiadnej skutočnej karte ani organizácii.
const KEY = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f";

describe("normalizeUid", () => {
  it("prijme UID s oddeľovačmi aj bez nich a vráti veľké hexadecimálne znaky", () => {
    expect(normalizeUid("04:a1:b2:c3")).toBe("04A1B2C3");
    expect(normalizeUid(" 04-A1-B2-C3 ")).toBe("04A1B2C3");
    expect(normalizeUid("04a1b2c3")).toBe("04A1B2C3");
    expect(normalizeUid("04 A1 B2 C3 D4 E5 F6")).toBe("04A1B2C3D4E5F6");
  });

  it("prijme len dĺžky UID podľa ISO 14443 (4, 7 a 10 bajtov)", () => {
    expect(normalizeUid("04A1B2")).toBeNull();
    expect(normalizeUid("04A1B2C3D4")).toBeNull();
    expect(normalizeUid("04A1B2C3D4E5F6A7B8C9")).toBe("04A1B2C3D4E5F6A7B8C9");
  });

  it("odmietne všetko, čo nie je hexadecimálny text", () => {
    expect(normalizeUid("")).toBeNull();
    expect(normalizeUid("ZZZZZZZZ")).toBeNull();
    expect(normalizeUid(null)).toBeNull();
    expect(normalizeUid(12345678)).toBeNull();
    expect(normalizeUid({ uid: "04A1B2C3" })).toBeNull();
  });
});

describe("cardFingerprint", () => {
  it("je HMAC-SHA256 kľúča organizácie (32 bajtov z hexadecimálneho zápisu) a UID veľkými písmenami", async () => {
    const expected = createHmac("sha256", Buffer.from(KEY, "hex"))
      .update("04A1B2C3", "utf8")
      .digest("hex");
    expect(await cardFingerprint(KEY, "04A1B2C3")).toBe(expected);
  });

  it("tvar zmrazenej verzie 1 sa nemení (pevný skúšobný vektor)", async () => {
    expect(CARD_FP_VERSION).toBe(1);
    const expected = createHmac("sha256", Buffer.from(KEY, "hex"))
      .update("04A1B2C3D4E5F6", "utf8")
      .digest("hex");
    const fp = await cardFingerprint(KEY, "04:a1:b2:c3:d4:e5:f6");
    expect(fp).toBe(expected);
    expect(fp).toMatch(/^[0-9a-f]{64}$/);
  });

  it("rovnaká karta dáva rovnaký odtlačok bez ohľadu na zápis, iná karta alebo iný kľúč iný", async () => {
    const a = await cardFingerprint(KEY, "04:A1:B2:C3");
    expect(await cardFingerprint(KEY, "04a1b2c3")).toBe(a);
    expect(await cardFingerprint(KEY, "04A1B2C4")).not.toBe(a);
    const otherKey = "ff".repeat(32);
    expect(await cardFingerprint(otherKey, "04A1B2C3")).not.toBe(a);
  });

  it("číslo, ktoré nie je UID, nedá odtlačok (kiosk ho ignoruje)", async () => {
    expect(await cardFingerprint(KEY, "xyz")).toBeNull();
    expect(await cardFingerprint(KEY, undefined)).toBeNull();
  });

  it("neplatný kľúč organizácie je chyba, nie ticho zlý odtlačok", async () => {
    await expect(cardFingerprint("", "04A1B2C3")).rejects.toThrow();
    await expect(cardFingerprint("AB".repeat(32), "04A1B2C3")).rejects.toThrow(); // veľké písmená databáza nepovolí
    await expect(cardFingerprint("00".repeat(31), "04A1B2C3")).rejects.toThrow();
  });

  it("výsledok neobsahuje číslo karty", async () => {
    const fp = await cardFingerprint(KEY, "04A1B2C3");
    expect(fp).not.toContain("04a1b2c3");
  });
});

describe("isCardKey", () => {
  it("požaduje presne 64 malých hexadecimálnych znakov", () => {
    expect(isCardKey(KEY)).toBe(true);
    expect(isCardKey(KEY.toUpperCase())).toBe(false);
    expect(isCardKey(KEY + "0")).toBe(false);
    expect(isCardKey(undefined)).toBe(false);
  });
});

describe("shortUid", () => {
  it("do výpisov ukáže len poslednú päticu", () => {
    expect(shortUid("04:A1:B2:C3")).toBe("…B2C3");
    expect(shortUid("nie je uid")).toBe("…");
  });
});
