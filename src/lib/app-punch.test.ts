import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn() } }));

import {
  appPunchCacheKey,
  appPunchState,
  INVALID_APP_PUNCH_MESSAGE,
  loadAppPunch,
  readAppPunchCache,
  resetAppPunchStateForTests,
  writeAppPunchCache,
  type AppPunchRpc,
} from "./app-punch";

const client = (reply: { data?: unknown; error?: { code?: string; message?: string } | null }) => {
  const rpc = vi.fn(() =>
    Promise.resolve({ data: reply.data ?? null, error: reply.error ?? null }),
  );
  return { rpc, client: { rpc } as unknown as AppPunchRpc };
};

describe("loadAppPunch", () => {
  beforeEach(() => resetAppPunchStateForTests());

  it("vráti odpoveď servera a volá funkciu bez parametrov", async () => {
    const yes = client({ data: true });
    expect(await loadAppPunch(yes.client)).toBe(true);
    expect(yes.rpc).toHaveBeenCalledWith("my_app_punch");
    expect(await loadAppPunch(client({ data: false }).client)).toBe(false);
  });

  it("chýbajúca funkcia (databáza bez migrácie 0027) znamená, že razenie je povolené, a už sa nepýta", async () => {
    const missing = client({ error: { code: "PGRST202", message: "Could not find the function" } });
    expect(await loadAppPunch(missing.client)).toBe(true);
    expect(await loadAppPunch(missing.client)).toBe(true);
    expect(missing.rpc).toHaveBeenCalledTimes(1);
  });

  it("chyba spojenia alebo servera je výnimka (volajúci ponechá poslednú známu hodnotu), nie „vypnuté“", async () => {
    await expect(
      loadAppPunch(client({ error: { message: "Network unavailable" } }).client),
    ).rejects.toMatchObject({
      message: "Network unavailable",
    });
  });

  it("odpoveď, ktorá nie je áno/nie, je chyba a nikdy sa nepovažuje za vypnuté", async () => {
    await expect(loadAppPunch(client({ data: null }).client)).rejects.toThrow(
      INVALID_APP_PUNCH_MESSAGE,
    );
    await expect(loadAppPunch(client({ data: "false" }).client)).rejects.toThrow(
      INVALID_APP_PUNCH_MESSAGE,
    );
    await expect(loadAppPunch(client({ data: 0 }).client)).rejects.toThrow(
      INVALID_APP_PUNCH_MESSAGE,
    );
  });
});

describe("pamäť zariadenia pre voľbu razenia z aplikácie", () => {
  beforeEach(() => localStorage.clear());

  it("ukladá len áno/nie podľa účtu a číta ich späť", () => {
    expect(readAppPunchCache(localStorage, "u1")).toBeNull();
    writeAppPunchCache(localStorage, "u1", false);
    writeAppPunchCache(localStorage, "u2", true);
    expect(readAppPunchCache(localStorage, "u1")).toBe(false);
    expect(readAppPunchCache(localStorage, "u2")).toBe(true);
    expect(localStorage.getItem(appPunchCacheKey("u1"))).toBe("0");
    expect(localStorage.getItem(appPunchCacheKey("u2"))).toBe("1");
  });

  it("poškodená hodnota alebo nedostupné úložisko dá null a nikdy nevyhodí chybu", () => {
    localStorage.setItem(appPunchCacheKey("u1"), "možno");
    expect(readAppPunchCache(localStorage, "u1")).toBeNull();
    const broken = {
      getItem: () => {
        throw new Error("zakázané");
      },
      setItem: () => {
        throw new Error("zakázané");
      },
    };
    expect(readAppPunchCache(broken, "u1")).toBeNull();
    expect(() => writeAppPunchCache(broken, "u1", true)).not.toThrow();
  });
});

describe("appPunchState", () => {
  it("neznáma voľba nezakazuje razenie", () => {
    expect(appPunchState(true)).toBe("allowed");
    expect(appPunchState(false)).toBe("denied");
    expect(appPunchState(null)).toBe("unknown");
    expect(appPunchState(undefined)).toBe("unknown");
  });
});
