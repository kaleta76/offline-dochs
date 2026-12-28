import { describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn() } }));

import { kioskPhonePoll, kioskPhoneStart, parsePhonePoll, parsePhoneStart } from "./kiosk-api";
import { claimPhoneLogin, loadPhoneLoginOffered, parsePhoneClaim } from "./phone-login";

const ID = "11111111-1111-4111-8111-111111111111";
const rpcWith = (data: unknown, error: { code?: string; message?: string } | null = null) =>
  vi.fn(async () => ({ data, error }));

describe("kiosk: kód na prihlásenie mobilom", () => {
  it("prijme len šesťmiestny kód s kladnou platnosťou", () => {
    expect(parsePhoneStart({ result: "ok", id: ID, code: "012345", ttl: 60 })).toEqual({
      result: "ok",
      id: ID,
      code: "012345",
      ttl: 60,
    });
    expect(parsePhoneStart({ result: "disabled" })).toEqual({ result: "disabled" });
    expect(parsePhoneStart({ result: "too_many" })).toEqual({ result: "too_many" });
    expect(parsePhoneStart({ result: "ok", id: ID, code: "12345", ttl: 60 })).toBeNull();
    expect(parsePhoneStart({ result: "ok", id: ID, code: "123456", ttl: 0 })).toBeNull();
    expect(parsePhoneStart({ result: "iné" })).toBeNull();
  });

  it("odpoveď na dopyt: čakanie, odmietnutia a vstupenka", () => {
    for (const result of ["waiting", "expired", "not_valid", "disabled", "bad_request"])
      expect(parsePhonePoll({ result })).toEqual({ result });
    expect(
      parsePhonePoll({ result: "ok", login_id: ID, sap_id: "9000001", last_punch: null }),
    ).toMatchObject({ result: "ok", loginId: ID, sapId: "9000001", lastPunch: null });
    expect(parsePhonePoll({ result: "ok", sap_id: "9000001" })).toBeNull();
    expect(parsePhonePoll({ result: "bad_login" })).toBeNull();
  });

  it("volá funkcie kiosku s kľúčom zariadenia", async () => {
    const start = rpcWith({ result: "ok", id: ID, code: "123456", ttl: 60 });
    await kioskPhoneStart("kluc", start);
    expect(start).toHaveBeenCalledWith("kiosk_phone_start", { _key: "kluc" });
    const poll = rpcWith({ result: "waiting" });
    await kioskPhonePoll("kluc", ID, poll);
    expect(poll).toHaveBeenCalledWith("kiosk_phone_poll", { _key: "kluc", _id: ID });
  });
});

describe("mobil: ponuka a potvrdenie kódu", () => {
  it("databáza bez migrácie 0038 prihlásenie neponúka, chyba spojenia je výnimka", async () => {
    expect(await loadPhoneLoginOffered({ rpc: rpcWith(true) })).toBe(true);
    expect(await loadPhoneLoginOffered({ rpc: rpcWith(false) })).toBe(false);
    expect(await loadPhoneLoginOffered({ rpc: rpcWith(null, { code: "PGRST202" }) })).toBe(false);
    await expect(
      loadPhoneLoginOffered({ rpc: rpcWith(null, { message: "Failed to fetch" }) }),
    ).rejects.toBeTruthy();
  });

  it("odpoveď na potvrdenie sa overuje", () => {
    expect(parsePhoneClaim({ result: "preview", kiosk: "Vchod A" })).toEqual({
      result: "preview",
      kiosk: "Vchod A",
    });
    expect(parsePhoneClaim({ result: "too_many" })).toEqual({ result: "too_many" });
    expect(parsePhoneClaim({ result: "čosi" })).toBeNull();
    expect(parsePhoneClaim(null)).toBeNull();
  });

  it("chyba servera neprezradí technický výpis", async () => {
    await expect(
      claimPhoneLogin("123456", false, { rpc: rpcWith(null, { message: "relation x" }) }),
    ).rejects.toThrow(/Nepodarilo sa spojiť/);
  });
});
