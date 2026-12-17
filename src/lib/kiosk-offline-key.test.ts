import { IDBFactory } from "fake-indexeddb";
import { beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { metaGet, metaPut } from "./kiosk-db";
import {
  canSealOfflinePin,
  clearOfflinePinKey,
  loadOfflinePinKey,
  refreshOfflinePinKey,
  type FetchedOfflineKey,
} from "./kiosk-offline-key";
import { bytesToBase64, keyIdOfSpki, sealOfflinePin } from "./kiosk-offline-pin";

let good: FetchedOfflineKey;
let other: FetchedOfflineKey;

async function makeKey(): Promise<FetchedOfflineKey> {
  const pair = await crypto.subtle.generateKey(
    {
      name: "RSA-OAEP",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["encrypt", "decrypt"],
  );
  const spki = new Uint8Array(await crypto.subtle.exportKey("spki", pair.publicKey));
  return { publicKey: bytesToBase64(spki), keyId: await keyIdOfSpki(spki) };
}

beforeAll(async () => {
  good = await makeKey();
  other = await makeKey();
});

beforeEach(() => {
  globalThis.indexedDB = new IDBFactory();
});

describe("refreshOfflinePinKey and loadOfflinePinKey", () => {
  it("stores the public key from the server and loads it ready for sealing", async () => {
    expect(await loadOfflinePinKey()).toBeNull();
    expect(await refreshOfflinePinKey(async () => good, new Date("2026-12-17T10:00:00Z"))).toBe(
      "updated",
    );
    const handle = await loadOfflinePinKey();
    expect(handle?.keyId).toBe(good.keyId);
    const sealed = await sealOfflinePin(handle!.publicKey, {
      p: "264913",
      s: "9000003",
      u: "00000000-0000-4000-8000-0000000000cc",
    });
    expect(sealed).toHaveLength(344);
    const stored = await metaGet<{ spki: string; keyId: string; fetchedAt: string }>(
      "offline_pin_key",
    );
    expect(stored).toEqual({
      spki: good.publicKey,
      keyId: good.keyId,
      fetchedAt: "2026-12-17T10:00:00.000Z",
    });
  });

  it("does not rewrite an unchanged key and replaces it when the server rotates the key", async () => {
    await refreshOfflinePinKey(async () => good);
    expect(await refreshOfflinePinKey(async () => good)).toBe("unchanged");
    expect(await refreshOfflinePinKey(async () => other)).toBe("updated");
    expect((await loadOfflinePinKey())?.keyId).toBe(other.keyId);
  });

  it("keeps the stored copy when the server cannot be reached", async () => {
    await refreshOfflinePinKey(async () => good);
    const down = vi.fn(async (): Promise<FetchedOfflineKey> => {
      throw new TypeError("Failed to fetch");
    });
    expect(await refreshOfflinePinKey(down)).toBe("failed");
    expect((await loadOfflinePinKey())?.keyId).toBe(good.keyId);
  });

  it("clears the stored copy when the server has no key, and says unchanged when there was none", async () => {
    expect(await refreshOfflinePinKey(async () => ({ publicKey: null, keyId: null }))).toBe(
      "unchanged",
    );
    await refreshOfflinePinKey(async () => good);
    expect(await refreshOfflinePinKey(async () => ({ publicKey: null, keyId: null }))).toBe(
      "cleared",
    );
    expect(await loadOfflinePinKey()).toBeNull();
  });

  it("refuses a key whose fingerprint does not match or that is not a key, and keeps what it had", async () => {
    await refreshOfflinePinKey(async () => good);
    expect(
      await refreshOfflinePinKey(async () => ({ publicKey: other.publicKey, keyId: good.keyId })),
    ).toBe("failed");
    expect(
      await refreshOfflinePinKey(async () => ({ publicKey: "QUJD", keyId: "0".repeat(16) })),
    ).toBe("failed");
    expect(await refreshOfflinePinKey(async () => ({ publicKey: "!!!", keyId: "x" }))).toBe(
      "failed",
    );
    expect((await loadOfflinePinKey())?.keyId).toBe(good.keyId);
  });

  it("ignores a damaged stored copy instead of throwing", async () => {
    await metaPut("offline_pin_key", { spki: "nie-kluc", keyId: "x", fetchedAt: "" });
    expect(await loadOfflinePinKey()).toBeNull();
    await metaPut("offline_pin_key", {
      spki: good.publicKey,
      keyId: "0".repeat(16),
      fetchedAt: "",
    });
    expect(await loadOfflinePinKey()).toBeNull();
    await metaPut("offline_pin_key", "text");
    expect(await loadOfflinePinKey()).toBeNull();
  });

  it("clearOfflinePinKey forgets the key", async () => {
    await refreshOfflinePinKey(async () => good);
    await clearOfflinePinKey();
    expect(await loadOfflinePinKey()).toBeNull();
  });

  it("reports whether the browser can seal", () => {
    expect(canSealOfflinePin()).toBe(true);
  });
});
