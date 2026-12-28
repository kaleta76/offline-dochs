import { describe, expect, it, vi } from "vitest";
import { accessVersion, forMonthResponse } from "./__fixtures__/settings-fixtures";
import {
  generateDeviceKey,
  isDeviceKey,
  isFinalRejection,
  kioskCorrectionRequest,
  kioskForgotRequest,
  kioskFunctionMissing,
  kioskLoginPunch,
  kioskMonth,
  kioskPinEnroll,
  kioskPinLogin,
  kioskPinSet,
  kioskPunch,
  kioskRegister,
  kioskSync,
  kioskTap,
  kioskTerminalConfig,
  kioskUnverifiedAct,
  kioskUnverifiedList,
  kioskVoidRequest,
  parseCorrectionResult,
  parseForgot,
  parseKioskMonth,
  parseLoginPunch,
  parsePinEnroll,
  parsePinLogin,
  parsePunch,
  parseRegistration,
  parseSync,
  parseTap,
  parseTerminalConfigReply,
  parseUnverifiedAct,
  parseUnverifiedList,
  parseVoidResult,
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
      pinLogin: false,
      phoneLogin: false,
    });
  });
  it("phone_login: zapnuté, vypnuté, chýbajúce (starší server) aj nezmyselné", () => {
    expect(parseSync({ ...base, phone_login: true })?.phoneLogin).toBe(true);
    expect(parseSync({ ...base, phone_login: false })?.phoneLogin).toBe(false);
    expect(parseSync({ ...base, phone_login: null })?.phoneLogin).toBe(false);
    expect(parseSync({ ...base, phone_login: "true" })).toBeNull();
  });

  it("pin_login: zapnuté, vypnuté, chýbajúce (starší server) aj nezmyselné", () => {
    expect(parseSync({ ...base, pin_login: true })?.pinLogin).toBe(true);
    expect(parseSync({ ...base, pin_login: false })?.pinLogin).toBe(false);
    expect(parseSync({ ...base, pin_login: null })?.pinLogin).toBe(false);
    // Nič iné než pravda nesmie zapnúť ponuku PIN-u.
    expect(parseSync({ ...base, pin_login: "true" })).toBeNull();
    expect(parseSync({ ...base, pin_login: 1 })).toBeNull();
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
      hasPin: null,
    });
    expect(parseTap({ known: true, sap_id: "9000001", last_punch: null })).toEqual({
      known: true,
      sapId: "9000001",
      lastPunch: null,
      hasPin: null,
    });
  });
  it("známa karta: has_pin (0027) sa prečíta; nezmyselná hodnota je neplatná odpoveď", () => {
    expect(
      parseTap({ known: true, sap_id: "9000001", last_punch: null, has_pin: true }),
    ).toMatchObject({ hasPin: true });
    expect(
      parseTap({ known: true, sap_id: "9000001", last_punch: null, has_pin: false }),
    ).toMatchObject({ hasPin: false });
    expect(
      parseTap({ known: true, sap_id: "9000001", last_punch: null, has_pin: "ano" }),
    ).toBeNull();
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

describe("parsePinLogin", () => {
  const LOGIN_ID = "00000000-0000-4000-8000-0000000000bb";
  it("úspech: vstupenka, osobné číslo, posledné razenie a platnosť", () => {
    expect(
      parsePinLogin({
        result: "ok",
        login_id: LOGIN_ID,
        sap_id: "9000003",
        last_punch: { direction: "IN", code: "WORK", client_time: "2026-12-16T07:00:00Z" },
        expires_at: "2026-12-16T07:01:30Z",
      }),
    ).toEqual({
      result: "ok",
      loginId: LOGIN_ID,
      sapId: "9000003",
      lastPunch: { direction: "IN", code: "WORK", clientTime: "2026-12-16T07:00:00Z" },
      expiresAt: "2026-12-16T07:01:30Z",
    });
    expect(
      parsePinLogin({ result: "ok", login_id: LOGIN_ID, sap_id: "9000003", last_punch: null }),
    ).toEqual({
      result: "ok",
      loginId: LOGIN_ID,
      sapId: "9000003",
      lastPunch: null,
      expiresAt: null,
    });
  });
  it("neúspech je výsledok bez ďalších údajov", () => {
    for (const result of ["bad_login", "disabled", "bad_request"] as const) {
      expect(parsePinLogin({ result })).toEqual({ result });
    }
  });
  it("úspech bez vstupenky či čísla, neznámy výsledok a zlé posledné razenie sú neplatná odpoveď", () => {
    expect(parsePinLogin({ result: "ok", sap_id: "9000003" })).toBeNull();
    expect(parsePinLogin({ result: "ok", login_id: LOGIN_ID })).toBeNull();
    expect(
      parsePinLogin({
        result: "ok",
        login_id: LOGIN_ID,
        sap_id: "9000003",
        last_punch: { direction: "X" },
      }),
    ).toBeNull();
    expect(parsePinLogin({ result: "locked" })).toBeNull();
    expect(parsePinLogin({})).toBeNull();
  });
});

describe("parseLoginPunch a parsePinEnroll", () => {
  it("pozná všetky výsledky razenia po prihlásení", () => {
    for (const result of [
      "ok",
      "duplicate",
      "bad_request",
      "bad_code",
      "closed_month",
      "expired",
      "not_valid",
    ]) {
      expect(parseLoginPunch({ result })?.result).toBe(result);
    }
    expect(parseLoginPunch({ result: "ok", sap_id: "9000003", punch_id: 5 })).toEqual({
      result: "ok",
      sapId: "9000003",
    });
    expect(parseLoginPunch({ result: "unknown_card" })).toBeNull();
    expect(parseLoginPunch({})).toBeNull();
  });
  it("pozná výsledky prvého PIN-u", () => {
    for (const result of ["ok", "bad_pin", "bad_login", "disabled", "bad_request"]) {
      expect(parsePinEnroll({ result })).toBe(result);
    }
    expect(parsePinEnroll({ result: "already_set" })).toBeNull();
    expect(parsePinEnroll(null)).toBeNull();
  });
});

describe("kioskPinLogin, kioskLoginPunch, kioskPinEnroll", () => {
  const LOGIN_ID = "00000000-0000-4000-8000-0000000000bb";
  const UUID = "00000000-0000-4000-8000-0000000000cc";

  it("kioskPinLogin posiela kľúč, osobné číslo a PIN pod názvami parametrov databázy", async () => {
    const rpc = ok({ result: "bad_login" });
    expect(await kioskPinLogin(DEVICE_KEY, "9000003", "264913", rpc)).toEqual({
      ok: true,
      value: { result: "bad_login" },
    });
    expect(rpc).toHaveBeenCalledWith("kiosk_pin_login", {
      _key: DEVICE_KEY,
      _sap: "9000003",
      _pin: "264913",
    });
  });
  it("kioskLoginPunch posiela vstupenku, kód, smer a UUID (bez času: ten určí server)", async () => {
    const rpc = ok({ result: "ok", sap_id: "9000003" });
    const res = await kioskLoginPunch(
      DEVICE_KEY,
      { loginId: LOGIN_ID, code: "WORK", direction: "IN", clientUuid: UUID },
      rpc,
    );
    expect(res).toEqual({ ok: true, value: { result: "ok", sapId: "9000003" } });
    expect(rpc).toHaveBeenCalledWith("kiosk_login_punch", {
      _key: DEVICE_KEY,
      _login_id: LOGIN_ID,
      _code: "WORK",
      _direction: "IN",
      _client_uuid: UUID,
    });
  });
  it("kioskPinEnroll posiela osobné číslo, kód a nový PIN", async () => {
    const rpc = ok({ result: "ok" });
    expect(await kioskPinEnroll(DEVICE_KEY, "9000003", "48291657", "264913", rpc)).toEqual({
      ok: true,
      value: "ok",
    });
    expect(rpc).toHaveBeenCalledWith("kiosk_pin_enroll", {
      _key: DEVICE_KEY,
      _sap: "9000003",
      _code: "48291657",
      _pin: "264913",
    });
  });
  it("chyba spojenia je chyba (skús neskôr), nie výsledok; hlásenie neobsahuje PIN ani kľúč", async () => {
    const rpc: KioskRpc = vi.fn(async () => {
      throw new TypeError("Failed to fetch");
    });
    const res = await kioskPinLogin(DEVICE_KEY, "9000003", "264913", rpc);
    expect(res.ok).toBe(false);
    if (!res.ok) {
      expect(JSON.stringify(res.error)).not.toContain("264913");
      expect(JSON.stringify(res.error)).not.toContain(DEVICE_KEY);
    }
  });
  it("neznáma odpoveď servera je bad_response", async () => {
    const res = await kioskPinLogin(DEVICE_KEY, "9000003", "264913", ok({ result: "locked" }));
    expect(res).toMatchObject({ ok: false, error: { kind: "bad_response" } });
  });
});

describe("nepotvrdené razenia a zabudnuté razenie (migrácia 0028)", () => {
  const LOGIN_ID = "00000000-0000-4000-8000-0000000000bb";
  const REJECT_ID = "00000000-0000-4000-8000-0000000000dd";
  const item = {
    id: REJECT_ID,
    direction: "IN",
    code: "WORK",
    client_time: "2026-12-17T06:45:00Z",
    can_request: true,
  };

  it("parseUnverifiedList prijme zoznam a not_valid, všetko ostatné je neplatné", () => {
    expect(parseUnverifiedList({ result: "ok", items: [item] })).toEqual({
      result: "ok",
      items: [
        {
          id: REJECT_ID,
          direction: "IN",
          code: "WORK",
          clientTime: "2026-12-17T06:45:00Z",
          canRequest: true,
        },
      ],
    });
    expect(parseUnverifiedList({ result: "ok", items: [] })).toEqual({ result: "ok", items: [] });
    expect(parseUnverifiedList({ result: "not_valid" })).toEqual({ result: "not_valid" });
    expect(parseUnverifiedList({ result: "ok" })).toBeNull();
    expect(parseUnverifiedList({ result: "ok", items: [{ ...item, direction: "X" }] })).toBeNull();
    expect(
      parseUnverifiedList({ result: "ok", items: [{ ...item, client_time: "zle" }] }),
    ).toBeNull();
    expect(
      parseUnverifiedList({ result: "ok", items: [{ ...item, can_request: "áno" }] }),
    ).toBeNull();
    expect(parseUnverifiedList({ result: "ok", items: [null] })).toBeNull();
    expect(parseUnverifiedList({ result: "iné" })).toBeNull();
    expect(parseUnverifiedList(null)).toBeNull();
  });

  it("parseUnverifiedAct a parseForgot prijmú len známe výsledky", () => {
    for (const r of [
      "ok",
      "duplicate",
      "not_valid",
      "not_found",
      "bad_request",
      "closed_month",
      "bad_time",
      "too_many",
    ])
      expect(parseUnverifiedAct({ result: r })).toBe(r);
    for (const r of [
      "ok",
      "duplicate",
      "not_valid",
      "bad_request",
      "bad_code",
      "bad_time",
      "closed_month",
      "too_many",
    ])
      expect(parseForgot({ result: r })).toBe(r);
    expect(parseUnverifiedAct({ result: "bad_code" })).toBeNull();
    expect(parseForgot({ result: "not_found" })).toBeNull();
    expect(parseForgot({})).toBeNull();
    expect(parseUnverifiedAct("ok")).toBeNull();
  });

  it("kioskUnverifiedList posiela kartu alebo vstupenku (nikdy obe)", async () => {
    const rpc = ok({ result: "ok", items: [] });
    await kioskUnverifiedList(DEVICE_KEY, { fp: FP1 }, rpc);
    expect(rpc).toHaveBeenLastCalledWith("kiosk_unverified_list", {
      _key: DEVICE_KEY,
      _fp: FP1,
      _login_id: null,
    });
    await kioskUnverifiedList(DEVICE_KEY, { loginId: LOGIN_ID }, rpc);
    expect(rpc).toHaveBeenLastCalledWith("kiosk_unverified_list", {
      _key: DEVICE_KEY,
      _fp: null,
      _login_id: LOGIN_ID,
    });
  });

  it("kioskUnverifiedAct posiela id razenia a akciu", async () => {
    const rpc = ok({ result: "ok" });
    expect(await kioskUnverifiedAct(DEVICE_KEY, { fp: FP1 }, REJECT_ID, "request", rpc)).toEqual({
      ok: true,
      value: "ok",
    });
    expect(rpc).toHaveBeenCalledWith("kiosk_unverified_act", {
      _key: DEVICE_KEY,
      _fp: FP1,
      _login_id: null,
      _reject_id: REJECT_ID,
      _action: "request",
    });
    await kioskUnverifiedAct(DEVICE_KEY, { loginId: LOGIN_ID }, REJECT_ID, "dismiss", rpc);
    expect(rpc).toHaveBeenLastCalledWith("kiosk_unverified_act", {
      _key: DEVICE_KEY,
      _fp: null,
      _login_id: LOGIN_ID,
      _reject_id: REJECT_ID,
      _action: "dismiss",
    });
  });

  it("kioskForgotRequest posiela kód, smer a čas", async () => {
    const rpc = ok({ result: "duplicate" });
    expect(
      await kioskForgotRequest(
        DEVICE_KEY,
        { loginId: LOGIN_ID },
        { code: "WORK", direction: "OUT", atTime: "2026-12-17T14:30:00.000Z" },
        rpc,
      ),
    ).toEqual({ ok: true, value: "duplicate" });
    expect(rpc).toHaveBeenCalledWith("kiosk_forgot_request", {
      _key: DEVICE_KEY,
      _fp: null,
      _login_id: LOGIN_ID,
      _code: "WORK",
      _direction: "OUT",
      _at_time: "2026-12-17T14:30:00.000Z",
    });
  });

  it("chyba spojenia je chyba a neobsahuje kľúč ani odtlačok; neznáma odpoveď je bad_response", async () => {
    const down: KioskRpc = vi.fn(async () => {
      throw new TypeError("Failed to fetch");
    });
    const res = await kioskUnverifiedList(DEVICE_KEY, { fp: FP1 }, down);
    expect(res.ok).toBe(false);
    if (!res.ok) {
      expect(res.error.kind).toBe("transport");
      expect(JSON.stringify(res.error)).not.toContain(DEVICE_KEY);
      expect(JSON.stringify(res.error)).not.toContain(FP1);
    }
    const odd = await kioskForgotRequest(
      DEVICE_KEY,
      { fp: FP1 },
      { code: "WORK", direction: "IN", atTime: "2026-12-17T06:45:00.000Z" },
      ok({ result: "hocico" }),
    );
    expect(odd.ok).toBe(false);
    if (!odd.ok) expect(odd.error.kind).toBe("bad_response");
  });
});

describe("Môj mesiac a žiadosti z kiosku (migrácia 0031)", () => {
  const LOGIN_ID = "00000000-0000-4000-8000-0000000000bb";

  /** Odpoveď `kiosk_month` v tvare z migrácie 0031 (nastavenia ako `settings_for_month`, plán null = mesiac bez plánu). */
  const monthResponse = (over: Record<string, unknown> = {}) => ({
    result: "ok",
    month: "2026-11",
    daily_fund: 7.5,
    settings: forMonthResponse("terminal"),
    plan: null,
    punches: [
      {
        id: 41,
        code: "WORK",
        direction: "IN",
        client_time: "2026-11-02T07:00:00.000Z",
        drift_minutes: 0,
        source: "terminal",
        voided: false,
        device_verification: "verified",
      },
    ],
    pending_voids: [41],
    pending_corrections: [
      { code: "DOCTOR", direction: "OUT", at_time: "2026-11-03T09:00:00.000Z" },
    ],
    ...over,
  });

  it("parseKioskMonth prečíta razenia, čakajúce žiadosti, nastavenia a fond", () => {
    const r = parseKioskMonth(monthResponse());
    expect(r?.result).toBe("ok");
    if (r?.result !== "ok") return;
    expect(r.data.month).toBe("2026-11");
    expect([r.data.year, r.data.monthNumber, r.data.dailyFund]).toEqual([2026, 11, 7.5]);
    expect(r.data.plan).toBeNull();
    expect(r.data.settings.month).toBe("2026-11");
    expect(r.data.punches).toEqual([
      {
        id: 41,
        code: "WORK",
        direction: "IN",
        clientTime: "2026-11-02T07:00:00.000Z",
        driftMinutes: 0,
        source: "terminal",
        voided: false,
        deviceVerification: "verified",
      },
    ]);
    expect(r.data.pendingVoids).toEqual([41]);
    expect(r.data.pendingCorrections).toEqual([
      { code: "DOCTOR", direction: "OUT", atTime: "2026-11-03T09:00:00.000Z" },
    ]);
  });

  it("parseKioskMonth: not_valid a bad_month sú výsledky bez údajov", () => {
    expect(parseKioskMonth({ result: "not_valid" })).toEqual({ result: "not_valid" });
    expect(parseKioskMonth({ result: "bad_month" })).toEqual({ result: "bad_month" });
  });

  it("parseKioskMonth: plán, ktorý nesedí s mesiacom, je „plán nie je“, nie chyba odpovede", () => {
    const wrongPlan = { month: "2026-11", version_id: accessVersion.id, day_types: [] };
    const r = parseKioskMonth(monthResponse({ plan: wrongPlan }));
    expect(r?.result).toBe("ok");
    if (r?.result === "ok") expect(r.data.plan).toBeNull();
  });

  it("parseKioskMonth odmietne všetko, čomu sa nedá veriť", () => {
    const bad: unknown[] = [
      null,
      "ok",
      {},
      { result: "ok" },
      { result: "iný" },
      monthResponse({ month: "2026-13" }),
      monthResponse({ month: "november" }),
      // nastavenia za iný mesiac než odpoveď
      monthResponse({ month: "2026-10" }),
      monthResponse({ settings: { month: "2026-11" } }),
      monthResponse({ settings: null }),
      monthResponse({ daily_fund: "7.5" }),
      monthResponse({ punches: "nie pole" }),
      monthResponse({ pending_voids: null }),
      monthResponse({ pending_corrections: {} }),
      monthResponse({ punches: [{ id: "41" }] }),
      monthResponse({ pending_voids: ["41"] }),
      monthResponse({ pending_voids: [1.5] }),
      monthResponse({ pending_corrections: [{ code: "WORK", direction: "IN", at_time: "zle" }] }),
      monthResponse({
        punches: [
          {
            id: 1,
            code: "WORK",
            direction: "BOTH",
            client_time: "2026-11-02T07:00:00.000Z",
            source: "terminal",
            voided: false,
          },
        ],
      }),
      monthResponse({
        punches: [
          {
            id: 1,
            code: "WORK",
            direction: "IN",
            client_time: "nie čas",
            source: "terminal",
            voided: false,
          },
        ],
      }),
      monthResponse({
        punches: [
          {
            id: 1,
            code: "WORK",
            direction: "IN",
            client_time: "2026-11-02T07:00:00.000Z",
            source: "terminal",
            voided: "nie",
          },
        ],
      }),
    ];
    for (const b of bad) expect(parseKioskMonth(b)).toBeNull();
  });

  it("parseKioskMonth: daily_fund aj device_verification môžu byť null", () => {
    const r = parseKioskMonth(
      monthResponse({
        daily_fund: null,
        punches: [
          {
            id: 2,
            code: "WORK",
            direction: "OUT",
            client_time: "2026-11-02T15:00:00.000Z",
            drift_minutes: null,
            source: "correction",
            voided: true,
            device_verification: null,
          },
        ],
      }),
    );
    expect(r?.result).toBe("ok");
    if (r?.result !== "ok") return;
    expect(r.data.dailyFund).toBeNull();
    expect(r.data.punches[0]).toMatchObject({
      driftMinutes: 0,
      deviceVerification: null,
      voided: true,
    });
  });

  it("kioskMonth posiela kartu alebo vstupenku (nikdy obe) a mesiac ako prvý deň; bez mesiaca null", async () => {
    const rpc = ok(monthResponse());
    await kioskMonth(DEVICE_KEY, { fp: FP1 }, null, rpc);
    expect(rpc).toHaveBeenLastCalledWith("kiosk_month", {
      _key: DEVICE_KEY,
      _fp: FP1,
      _login_id: null,
      _month: null,
    });
    await kioskMonth(DEVICE_KEY, { loginId: LOGIN_ID }, { y: 2026, m: 11 }, rpc);
    expect(rpc).toHaveBeenLastCalledWith("kiosk_month", {
      _key: DEVICE_KEY,
      _fp: null,
      _login_id: LOGIN_ID,
      _month: "2026-11-01",
    });
  });

  it("kioskMonth: odpoveď za iný mesiac, než sa pýtalo, je bad_response", async () => {
    const res = await kioskMonth(DEVICE_KEY, { fp: FP1 }, { y: 2026, m: 10 }, ok(monthResponse()));
    expect(res.ok).toBe(false);
    if (!res.ok) expect(res.error.kind).toBe("bad_response");
    const good = await kioskMonth(DEVICE_KEY, { fp: FP1 }, { y: 2026, m: 11 }, ok(monthResponse()));
    expect(good.ok).toBe(true);
  });

  it("kioskCorrectionRequest posiela položky (jedna alebo dve) a dôvod pod názvami z migrácie", async () => {
    const rpc = ok({ result: "ok" });
    const res = await kioskCorrectionRequest(
      DEVICE_KEY,
      { fp: FP1 },
      [
        { code: "DOCTOR", direction: "OUT", atTime: "2026-12-17T09:00:00.000Z" },
        { code: "WORK", direction: "IN", atTime: "2026-12-17T10:30:00.000Z" },
      ],
      "Bol som mimo pracoviska",
      rpc,
    );
    expect(res).toEqual({ ok: true, value: "ok" });
    expect(rpc).toHaveBeenLastCalledWith("kiosk_correction_request", {
      _key: DEVICE_KEY,
      _fp: FP1,
      _login_id: null,
      _items: [
        { code: "DOCTOR", direction: "OUT", at_time: "2026-12-17T09:00:00.000Z" },
        { code: "WORK", direction: "IN", at_time: "2026-12-17T10:30:00.000Z" },
      ],
      _reason: "Bol som mimo pracoviska",
    });
  });

  it("kioskVoidRequest posiela id razenia a dôvod", async () => {
    const rpc = ok({ result: "ok" });
    const res = await kioskVoidRequest(
      DEVICE_KEY,
      { loginId: LOGIN_ID },
      41,
      "Dvojité razenie",
      rpc,
    );
    expect(res).toEqual({ ok: true, value: "ok" });
    expect(rpc).toHaveBeenLastCalledWith("kiosk_void_request", {
      _key: DEVICE_KEY,
      _fp: null,
      _login_id: LOGIN_ID,
      _punch_id: 41,
      _reason: "Dvojité razenie",
    });
  });

  it("parseCorrectionResult a parseVoidResult prijmú len výsledky z migrácie", () => {
    for (const r of [
      "ok",
      "duplicate",
      "not_valid",
      "bad_request",
      "bad_code",
      "bad_time",
      "closed_month",
      "too_many",
    ])
      expect(parseCorrectionResult({ result: r })).toBe(r);
    for (const r of [
      "ok",
      "duplicate",
      "not_valid",
      "not_found",
      "already_voided",
      "closed_month",
      "too_old",
      "bad_request",
      "too_many",
    ])
      expect(parseVoidResult({ result: r })).toBe(r);
    for (const bad of [null, {}, { result: 1 }, { result: "approved" }, { result: "too_old" }])
      expect(parseCorrectionResult(bad)).toBeNull();
    for (const bad of [null, {}, { result: 1 }, { result: "bad_code" }, { result: "bad_time" }])
      expect(parseVoidResult(bad)).toBeNull();
  });

  it("server bez migrácie 0031 (funkcia neexistuje) je chyba, ktorú kiosk vie rozpoznať, nie výsledok", async () => {
    const res = await kioskMonth(
      DEVICE_KEY,
      { fp: FP1 },
      null,
      fails({ message: "Could not find the function public.kiosk_month", code: "PGRST202" }, 404),
    );
    expect(res.ok).toBe(false);
    if (res.ok) return;
    expect(kioskFunctionMissing(res.error)).toBe(true);
    // zlý kľúč zariadenia nie je „chýbajúca migrácia“
    const bad = await kioskMonth(
      DEVICE_KEY,
      { fp: FP1 },
      null,
      fails({ message: "x", code: "28000" }),
    );
    if (!bad.ok) expect(kioskFunctionMissing(bad.error)).toBe(false);
    // chyba spojenia a chyba v kľúči tiež nie
    expect(
      kioskFunctionMissing({ kind: "transport", message: "Failed to fetch", code: null }),
    ).toBe(false);
  });

  it("chyba v hlásení neobsahuje kľúč zariadenia ani odtlačok karty", async () => {
    const res = await kioskVoidRequest(
      DEVICE_KEY,
      { fp: FP1 },
      41,
      "Dvojité razenie",
      fails({ message: "chyba servera", code: "XX000" }, 500),
    );
    expect(res.ok).toBe(false);
    if (!res.ok) expect(JSON.stringify(res.error)).not.toMatch(new RegExp(`${DEVICE_KEY}|${FP1}`));
  });
});

describe("konfigurácia tlačidiel pre kiosk (migrácia 0035)", () => {
  const DOC = {
    rules: { correction_deadline_day: 5 },
    interruptions: [{ code: 2, name: "Lekár", terminal_button: true }],
    terminal_code_map: [{ code: "DOCTOR", interruption: 2 }],
  };

  it("kioskTerminalConfig volá kiosk_terminal_config s kľúčom zariadenia a nič iné neposiela", async () => {
    const rpc = ok({ config_version: "2026.12.23.1800", ord: 3, doc: DOC });
    const res = await kioskTerminalConfig(DEVICE_KEY, rpc);
    expect(res).toEqual({
      ok: true,
      value: { configVersion: "2026.12.23.1800", ord: 3, doc: DOC },
    });
    expect(rpc).toHaveBeenCalledWith("kiosk_terminal_config", { _key: DEVICE_KEY });
  });

  it("organizácia bez verzie nastavení vráti doc = null (kiosk ostane pri pevnom menu)", () => {
    expect(parseTerminalConfigReply({ config_version: null, ord: null, doc: null })).toEqual({
      configVersion: "",
      ord: 0,
      doc: null,
    });
    expect(parseTerminalConfigReply({ doc: null })).toMatchObject({ doc: null });
  });

  it("chýbajúca verzia konfigurácie v dokumente je prázdny text, nie chyba", () => {
    expect(parseTerminalConfigReply({ config_version: null, ord: 1, doc: DOC })).toEqual({
      configVersion: "",
      ord: 1,
      doc: DOC,
    });
  });

  it("odpoveď iného tvaru sa neprijme", () => {
    for (const bad of [
      null,
      "x",
      [],
      { config_version: "v", ord: 0, doc: DOC },
      { config_version: "v", ord: 1.5, doc: DOC },
      { config_version: "v", ord: "1", doc: DOC },
      { config_version: 5, ord: 1, doc: DOC },
      { config_version: "v", ord: 1, doc: "nie" },
      { config_version: "v", ord: 1, doc: [] },
    ])
      expect(parseTerminalConfigReply(bad)).toBeNull();
  });

  it("neznáma odpoveď servera je bad_response a server bez migrácie 0035 je rozpoznateľná chyba", async () => {
    const odd = await kioskTerminalConfig(DEVICE_KEY, ok({ ord: "x", doc: {} }));
    expect(odd).toMatchObject({ ok: false, error: { kind: "bad_response" } });
    const missing = await kioskTerminalConfig(
      DEVICE_KEY,
      fails(
        { message: "Could not find the function public.kiosk_terminal_config", code: "PGRST202" },
        404,
      ),
    );
    expect(missing.ok).toBe(false);
    if (!missing.ok) expect(kioskFunctionMissing(missing.error)).toBe(true);
  });

  it("chyba v hlásení neobsahuje kľúč zariadenia", async () => {
    const res = await kioskTerminalConfig(
      DEVICE_KEY,
      fails({ message: "Zariadenie nie je schválené alebo bolo zrušené", code: "28000" }),
    );
    expect(res.ok).toBe(false);
    expect(JSON.stringify(res)).not.toContain(DEVICE_KEY);
  });
});
