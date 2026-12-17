import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// Všetky hodnoty sú vymyslené (kľúč zariadenia, kód, čas).
const DEVICE_KEY = "ab".repeat(32);

const h = vi.hoisted(() => ({
  rpc: vi.fn(),
  punchFn: vi.fn(),
}));

vi.mock("@/integrations/supabase/client", () => ({
  supabase: { rpc: (fn: string, args: Record<string, unknown>) => h.rpc(fn, args) },
}));
vi.mock("./kiosk-offline-pin.functions", () => ({
  kioskOfflinePinPunch: (arg: unknown) => h.punchFn(arg),
  kioskOfflinePublicKey: vi.fn(),
}));

import { defaultKioskRpc, kioskSync, timedKioskRpc, type KioskRpc } from "./kiosk-api";
import { KIOSK_CALL_TIMEOUT_MS, KioskTimeoutError, withKioskTimeout } from "./kiosk-timeout";
import { sendKioskPin } from "./kiosk-pin-send";
import { classifySyncError } from "./sync-error";

type RpcResult = Awaited<ReturnType<KioskRpc>>;

/** Tvar, aký vráti klient databázy: dá sa na neho počkať a dá sa mu nastaviť signál na prerušenie. */
function builder(result: Promise<RpcResult>) {
  const abortSignal = vi.fn((signal: AbortSignal) => {
    void signal;
    return result;
  });
  const b = { abortSignal, then: result.then.bind(result) };
  return { b, abortSignal };
}

beforeEach(() => {
  vi.useFakeTimers();
  h.rpc.mockReset();
  h.punchFn.mockReset();
});
afterEach(() => {
  vi.useRealTimers();
});

describe("withKioskTimeout", () => {
  it("limit je 15 sekúnd", () => {
    expect(KIOSK_CALL_TIMEOUT_MS).toBe(15_000);
  });

  it("odpoveď v limite sa vráti a časovač sa zruší", async () => {
    const value = await withKioskTimeout(async () => "ok");
    expect(value).toBe("ok");
    expect(vi.getTimerCount()).toBe(0);
  });

  it("chyba z volania sa vráti nezmenená a časovač sa zruší", async () => {
    const boom = new Error("Failed to fetch");
    await expect(
      withKioskTimeout(async () => {
        throw boom;
      }),
    ).rejects.toBe(boom);
    expect(vi.getTimerCount()).toBe(0);
  });

  it("výnimka hneď pri spustení sa vráti ako chyba a časovač sa zruší", async () => {
    const boom = new Error("zlyhalo");
    await expect(
      withKioskTimeout(() => {
        throw boom;
      }),
    ).rejects.toBe(boom);
    expect(vi.getTimerCount()).toBe(0);
  });

  it("bez odpovede sa po limite zruší signál a vráti KioskTimeoutError (nie skôr)", async () => {
    let signal: AbortSignal | undefined;
    const p = withKioskTimeout((s) => {
      signal = s;
      return new Promise<never>(() => undefined);
    });
    const outcome = p.then(
      () => "resolved",
      (e: unknown) => e,
    );
    await vi.advanceTimersByTimeAsync(KIOSK_CALL_TIMEOUT_MS - 1);
    expect(signal?.aborted).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    const e = await outcome;
    expect(e).toBeInstanceOf(KioskTimeoutError);
    expect((e as Error).message).toMatch(/15 s/);
    expect(signal?.aborted).toBe(true);
  });

  it("volanie, ktoré skončí chybou až po limite, nespôsobí nespracovanú výnimku", async () => {
    let fail: (e: Error) => void = () => undefined;
    const p = withKioskTimeout(
      () =>
        new Promise<never>((_, reject) => {
          fail = reject;
        }),
      1000,
    );
    const outcome = p.then(
      () => "resolved",
      (e: unknown) => e,
    );
    await vi.advanceTimersByTimeAsync(1000);
    expect(await outcome).toBeInstanceOf(KioskTimeoutError);
    fail(new Error("AbortError: signal is aborted"));
    await vi.advanceTimersByTimeAsync(0);
  });

  it("vlastný limit sa dodrží", async () => {
    const outcome = withKioskTimeout(() => new Promise<never>(() => undefined), 2000).then(
      () => "resolved",
      (e: unknown) => e,
    );
    await vi.advanceTimersByTimeAsync(2000);
    expect(await outcome).toBeInstanceOf(KioskTimeoutError);
  });

  it("limit sa pre kiosk počíta ako chyba prenosu (spojenie), nie ako iná chyba", () => {
    expect(classifySyncError(new KioskTimeoutError(KIOSK_CALL_TIMEOUT_MS))).toBe("transport");
  });
});

describe("volania kiosku na server", () => {
  it("timedKioskRpc pošle funkciu a údaje, nastaví signál a vráti odpoveď", async () => {
    const result = { data: { x: 1 }, error: null, status: 200 };
    const { b, abortSignal } = builder(Promise.resolve(result));
    h.rpc.mockReturnValue(b);
    const res = await timedKioskRpc("kiosk_sync", { _key: DEVICE_KEY });
    expect(res).toBe(result);
    expect(h.rpc).toHaveBeenCalledWith("kiosk_sync", { _key: DEVICE_KEY });
    expect(abortSignal).toHaveBeenCalledTimes(1);
    expect(abortSignal.mock.calls[0]![0]).toBeInstanceOf(AbortSignal);
    expect(vi.getTimerCount()).toBe(0);
  });

  it("server, ktorý neodpovie, skončí po 15 s ako chyba spojenia a dopyt sa preruší", async () => {
    const { b, abortSignal } = builder(new Promise<RpcResult>(() => undefined));
    h.rpc.mockReturnValue(b);
    const outcome = kioskSync(DEVICE_KEY);
    await vi.advanceTimersByTimeAsync(KIOSK_CALL_TIMEOUT_MS);
    const res = await outcome;
    expect(res.ok).toBe(false);
    if (!res.ok) {
      expect(res.error.kind).toBe("transport");
      expect(res.error.message).toMatch(/časový limit/);
      expect(res.error.code).toBeNull();
      expect(res.error.message).not.toContain(DEVICE_KEY);
    }
    expect((abortSignal.mock.calls[0]![0] as AbortSignal).aborted).toBe(true);
  });

  it("pomalá, ale včasná odpoveď (14 s) sa prijme", async () => {
    const data = {
      server_time: "2026-12-17T20:00:00.000Z",
      kiosk_id: "00000000-0000-4000-8000-0000000000aa",
      label: "Kiosk A",
      card_key: "cd".repeat(32),
      cards: [],
    };
    const slow = new Promise<RpcResult>((resolve) =>
      setTimeout(() => resolve({ data, error: null, status: 200 }), 14_000),
    );
    const { b } = builder(slow);
    h.rpc.mockReturnValue(b);
    const outcome = kioskSync(DEVICE_KEY);
    await vi.advanceTimersByTimeAsync(14_000);
    const res = await outcome;
    expect(res.ok).toBe(true);
  });

  it("správcovské volania (defaultKioskRpc) ostávajú bez limitu a bez signálu", async () => {
    const result = { data: { ok: true }, error: null, status: 200 };
    const { b, abortSignal } = builder(Promise.resolve(result));
    h.rpc.mockReturnValue(b);
    const res = await defaultKioskRpc("employee_delete", { _user: "u" });
    expect(res).toBe(result);
    expect(abortSignal).not.toHaveBeenCalled();
  });
});

describe("odoslanie PIN-u z fronty", () => {
  const input = {
    sealed: "A".repeat(340) + "bcd=",
    code: "WORK",
    direction: "IN" as const,
    clientUuid: "00000000-0000-4000-8000-0000000000bb",
    clientTime: "2026-12-17T20:03:00.000Z",
  };

  it("odpoveď servera v limite sa prijme", async () => {
    h.punchFn.mockResolvedValue({ result: "accepted" });
    const res = await sendKioskPin(DEVICE_KEY, input);
    expect(res).toEqual({ ok: true, value: "accepted" });
  });

  it("server bez odpovede po 15 s: chyba spojenia (položka ostane vo fronte a zopakuje sa), bez kľúča a dávky v hlásení", async () => {
    h.punchFn.mockReturnValue(new Promise(() => undefined));
    const outcome = sendKioskPin(DEVICE_KEY, input);
    await vi.advanceTimersByTimeAsync(KIOSK_CALL_TIMEOUT_MS);
    const res = await outcome;
    expect(res.ok).toBe(false);
    if (!res.ok) {
      expect(res.error.kind).toBe("transport");
      expect(res.error.message).not.toContain(DEVICE_KEY);
      expect(res.error.message).not.toContain(input.sealed);
    }
  });
});
