import { describe, expect, it, vi } from "vitest";
import {
  generateDeviceKey,
  isDeviceKey,
  isFinalRejection,
  kioskPinSet,
  kioskPunch,
  kioskRegister,
  kioskSync,
  kioskTap,
  parsePunch,
  parseRegistration,
  parseSync,
  parseTap,
  type KioskRpc,
} from "./kiosk-api";

// Všetky hodnoty sú vymyslené: kľúč, odtlačky, identifikátory a osobné čísla v rade 9000001 až 9000099.
const DEVICE_KEY = "ab".repeat(32);
const CARD_KEY = "cd".repeat(32);
const FP1 = "11".repeat(32);
const FP2 = "22".repeat(32);
const KIOSK_ID = "00000000-0000-4000-8000-0000000000aa";

const ok = (data: unknown): KioskRpc => vi.fn(async () => ({ data, error: null, status: 200 }));
const fails = (error: { message?: string; code?: string }, status = 400): KioskRpc =>
  vi.fn(async () => ({ data: null, error, status }));

describe("parseRegistration", () => {
  it("prijme čakajúci kiosk s párovacím kódom", () => {
    expect(
      parseRegistration({
        kiosk_id: KIOSK_ID,
        status: "pending",
        pairing_code: "123456",
        pairing_expires_at: "2026-12-12T19:00:00Z",
      }),
    ).toEqual({
      kioskId: KIOSK_ID,
      status: "pending",
      pairingCode: "123456",
      pairingExpiresAt: "2026-12-12T19:00:00Z",
    });
  });
  it("schválený kiosk nemá kód", () => {
    expect(
      parseRegistration({
        kiosk_id: KIOSK_ID,
        status: "active",
        pairing_code: null,
        pairing_expires_at: null,
      }),
    ).toEqual({
      kioskId: KIOSK_ID,
      status: "active",
      pairingCode: null,
      pairingExpiresAt: null,
    });
  });
  it("neznámy stav alebo chýbajúce id je neplatná odpoveď", () => {
    expect(parseRegistration({ kiosk_id: KIOSK_ID, status: "iny" })).toBeNull();
    expect(parseRegistration({ status: "pending" })).toBeNull();
    expect(parseRegistration(null)).toBeNull();
    expect(parseRegistration([])).toBeNull();
  });
});

describe("parseSync", () => {
  const base = {
    server_time: "2026-12-12T18:00:00.000Z",
    kiosk_id: KIOSK_ID,
    label: "Vchod",
    card_key: CARD_KEY,
    cards: [
      { fp: FP1, sap_id: "9000001" },
      { fp: FP2, sap_id: "9000002" },
    ],
  };
  it("prijme čas servera, kľúč organizácie a zoznam kariet", () => {
    expect(parseSync(base)).toEqual({
      serverTime: base.server_time,
      kioskId: KIOSK_ID,
      label: "Vchod",
      cardKey: CARD_KEY,
      cards: [
        { fp: FP1, sapId: "9000001" },
        { fp: FP2, sapId: "9000002" },
      ],
    });
  });
  it("organizácia bez kľúča: cardKey je null, zoznam môže byť prázdny", () => {
    expect(parseSync({ ...base, card_key: null, cards: [] })).toMatchObject({
      cardKey: null,
      cards: [],
    });
  });
  it("odmietne zlý odtlačok, zlý kľúč, zlý čas aj zoznam, ktorý nie je pole", () => {
    expect(parseSync({ ...base, cards: [{ fp: "xyz", sap_id: "9000001" }] })).toBeNull();
    expect(parseSync({ ...base, cards: [{ fp: FP1 }] })).toBeNull();
    expect(parseSync({ ...base, card_key: "AB".repeat(32) })).toBeNull();
    expect(parseSync({ ...base, server_time: "včera" })).toBeNull();
    expect(parseSync({ ...base, cards: "nic" })).toBeNull();
  });
});

describe("parseTap", () => {
  it("známa karta: osobné číslo a posledné razenie dňa", () => {
    expect(
      parseTap({
        known: true,
        sap_id: "9000001",
        last_punch: { direction: "IN", code: "WORK", client_time: "2026-12-12T07:00:00Z" },
      }),
    ).toEqual({
      known: true,
      sapId: "9000001",
      lastPunch: { direction: "IN", code: "WORK", clientTime: "2026-12-12T07:00:00Z" },
    });
    expect(parseTap({ known: true, sap_id: "9000001", last_punch: null })).toEqual({
      known: true,
      sapId: "9000001",
      lastPunch: null,
    });
  });
  it("neznáma karta: kód pre správcu", () => {
    expect(
      parseTap({ known: false, claim_code: "654321", expires_at: "2026-12-12T19:15:00Z" }),
    ).toEqual({
      known: false,
      claimCode: "654321",
      expiresAt: "2026-12-12T19:15:00Z",
    });
  });
  it("neúplná alebo cudzia odpoveď je neplatná", () => {
    expect(parseTap({ known: true })).toBeNull();
    expect(parseTap({ known: false, claim_code: "654321" })).toBeNull();
    expect(
      parseTap({
        known: true,
        sap_id: "9000001",
        last_punch: { direction: "X", code: "WORK", client_time: "t" },
      }),
    ).toBeNull();
    expect(parseTap({})).toBeNull();
  });
});

describe("parsePunch a isFinalRejection", () => {
  it("pozná všetky výsledky databázy", () => {
    for (const result of [
      "ok",
      "duplicate",
      "bad_request",
      "bad_code",
      "bad_time",
      "unknown_card",
      "card_not_valid",
      "closed_month",
    ]) {
      expect(parsePunch({ result })?.result).toBe(result);
    }
    expect(parsePunch({ result: "ok", sap_id: "9000001" })).toEqual({
      result: "ok",
      sapId: "9000001",
    });
  });
  it("neznámy výsledok je neplatná odpoveď (nesmie sa tváriť ako úspech)", () => {
    expect(parsePunch({ result: "hotovo" })).toBeNull();
    expect(parsePunch({})).toBeNull();
  });
  it("ok a duplicate sú hotové, ostatné sú trvalé odmietnutia", () => {
    expect(isFinalRejection("ok")).toBe(false);
    expect(isFinalRejection("duplicate")).toBe(false);
    for (const r of [
      "bad_request",
      "bad_code",
      "bad_time",
      "unknown_card",
      "card_not_valid",
      "closed_month",
    ] as const) {
      expect(isFinalRejection(r)).toBe(true);
    }
  });
});

describe("volania funkcií kiosku", () => {
  it("kioskPunch posiela presné názvy parametrov z migrácie 0024", async () => {
    const rpc = ok({ result: "ok", punch_id: "x", sap_id: "9000001" });
    const r = await kioskPunch(
      DEVICE_KEY,
      {
        fp: FP1,
        code: "WORK",
        direction: "IN",
        clientUuid: "u-1",
        clientTime: "2026-12-12T07:00:00Z",
      },
      rpc,
    );
    expect(r).toEqual({ ok: true, value: { result: "ok", sapId: "9000001" } });
    expect(rpc).toHaveBeenCalledWith("kiosk_punch", {
      _key: DEVICE_KEY,
      _fp: FP1,
      _code: "WORK",
      _direction: "IN",
      _client_uuid: "u-1",
      _client_time: "2026-12-12T07:00:00Z",
    });
  });
  it("ostatné volania používajú svoje parametre", async () => {
    const reg = ok({
      kiosk_id: KIOSK_ID,
      status: "pending",
      pairing_code: "123456",
      pairing_expires_at: "2026-12-12T19:00:00Z",
    });
    expect((await kioskRegister(DEVICE_KEY, "Vchod", reg)).ok).toBe(true);
    expect(reg).toHaveBeenCalledWith("kiosk_register", { _key: DEVICE_KEY, _name_hint: "Vchod" });
    const sync = ok({
      server_time: "2026-12-12T18:00:00.000Z",
      kiosk_id: KIOSK_ID,
      label: null,
      card_key: CARD_KEY,
      cards: [],
    });
    expect((await kioskSync(DEVICE_KEY, sync)).ok).toBe(true);
    expect(sync).toHaveBeenCalledWith("kiosk_sync", { _key: DEVICE_KEY });
    const tap = ok({ known: false, claim_code: "654321", expires_at: "2026-12-12T19:15:00Z" });
    expect((await kioskTap(DEVICE_KEY, FP1, tap)).ok).toBe(true);
    expect(tap).toHaveBeenCalledWith("kiosk_tap", { _key: DEVICE_KEY, _fp: FP1 });
    const pin = ok({ result: "ok" });
    expect(await kioskPinSet(DEVICE_KEY, FP1, "1234", pin)).toEqual({ ok: true, value: "ok" });
    expect(pin).toHaveBeenCalledWith("kiosk_pin_set", { _key: DEVICE_KEY, _fp: FP1, _pin: "1234" });
  });
  it("chyba databázy (napr. zlý kľúč, 28000) je „skús neskôr“, nie výsledok", async () => {
    const r = await kioskSync(
      DEVICE_KEY,
      fails({ message: "Neplatný kľúč zariadenia", code: "28000" }, 400),
    );
    expect(r).toEqual({
      ok: false,
      error: { kind: "other", message: "Neplatný kľúč zariadenia", code: "28000" },
    });
  });
  it("chyba spojenia sa rozpozná ako transport a certifikát ako certifikát", async () => {
    const down: KioskRpc = vi.fn(async () => {
      throw new TypeError("Failed to fetch");
    });
    expect(await kioskSync(DEVICE_KEY, down)).toMatchObject({
      ok: false,
      error: { kind: "transport" },
    });
    const cert = fails({ message: "net::ERR_CERT_AUTHORITY_INVALID" }, 0);
    expect(await kioskSync(DEVICE_KEY, cert)).toMatchObject({
      ok: false,
      error: { kind: "certificate" },
    });
  });
  it("odpoveď, ktorú nepoznáme, je bad_response a nenesie kľúč zariadenia ani odtlačok", async () => {
    const r = await kioskTap(DEVICE_KEY, FP1, ok({ nieco: 1 }));
    expect(r.ok).toBe(false);
    if (!r.ok) {
      expect(r.error.kind).toBe("bad_response");
      expect(r.error.message).not.toContain(DEVICE_KEY);
      expect(r.error.message).not.toContain(FP1);
    }
  });
});

describe("kľúč zariadenia", () => {
  it("je 64 malých hexadecimálnych znakov a pri každom vytvorení iný", () => {
    const a = generateDeviceKey();
    const b = generateDeviceKey();
    expect(isDeviceKey(a)).toBe(true);
    expect(a).not.toBe(b);
    expect(isDeviceKey("ABC")).toBe(false);
    expect(isDeviceKey(undefined)).toBe(false);
  });
});
