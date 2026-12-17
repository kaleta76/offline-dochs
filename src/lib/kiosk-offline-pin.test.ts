import { createHash, generateKeyPairSync } from "node:crypto";
import { beforeAll, describe, expect, it, vi } from "vitest";
import {
  OFFLINE_PIN_LABEL,
  SEALED_RE,
  base64ToBytes,
  bytesToBase64,
  importOfflinePublicKey,
  isSealedPayload,
  keyIdOfSpki,
  sealOfflinePin,
  type SealedPayload,
} from "./kiosk-offline-pin";
import {
  loadOfflinePinKey,
  offlinePinCore,
  unsealOfflinePin,
  type OfflinePinKey,
  type OfflinePinRequest,
  type OfflinePinRpc,
} from "./kiosk-offline-pin.server";

const UUID = "11111111-2222-4333-8444-555555555555";
const PAYLOAD: SealedPayload = { p: "482916", s: "9000002", u: UUID };
const KEY_DEVICE = "d".repeat(64);

function makePair() {
  const { privateKey, publicKey } = generateKeyPairSync("rsa", {
    modulusLength: 2048,
    privateKeyEncoding: { type: "pkcs8", format: "der" },
    publicKeyEncoding: { type: "spki", format: "der" },
  });
  return {
    priv: privateKey.toString("base64"),
    pub: publicKey.toString("base64"),
    spki: publicKey,
  };
}

let pair: ReturnType<typeof makePair>;
let other: ReturnType<typeof makePair>;
let serverKey: OfflinePinKey;

beforeAll(async () => {
  pair = makePair();
  other = makePair();
  serverKey = (await loadOfflinePinKey(pair.priv))!;
});

const sealWith = async (spkiB64: string, payload: SealedPayload = PAYLOAD) =>
  sealOfflinePin(await importOfflinePublicKey(spkiB64), payload);

describe("loadOfflinePinKey", () => {
  it("returns null without a key and for garbage, and never logs the value", async () => {
    const err = vi.spyOn(console, "error").mockImplementation(() => undefined);
    expect(await loadOfflinePinKey(undefined)).toBeNull();
    expect(await loadOfflinePinKey("")).toBeNull();
    expect(await loadOfflinePinKey("   ")).toBeNull();
    expect(err).not.toHaveBeenCalled();
    expect(await loadOfflinePinKey("nie-je-kluc")).toBeNull();
    expect(await loadOfflinePinKey(pair.pub)).toBeNull(); // verejný kľúč nie je súkromný
    expect(err).toHaveBeenCalledTimes(2);
    for (const call of err.mock.calls) {
      expect(String(call[0])).not.toContain("nie-je-kluc");
      expect(String(call[0])).not.toContain(pair.pub.slice(0, 20));
    }
    err.mockRestore();
  });

  it("derives the public key and a stable fingerprint from the private key", async () => {
    expect(serverKey.publicSpki).toBe(pair.pub);
    expect(serverKey.keyId).toBe(createHash("sha256").update(pair.spki).digest("hex").slice(0, 16));
    expect(await keyIdOfSpki(base64ToBytes(pair.pub))).toBe(serverKey.keyId);
    expect(await loadOfflinePinKey(pair.priv)).toBe(serverKey); // z pamäte, bez opätovného načítania
    expect(await loadOfflinePinKey(`  ${pair.priv}\n`)).toBe(serverKey);
  });

  it("does not let the private key be exported", async () => {
    await expect(crypto.subtle.exportKey("pkcs8", serverKey.privateKey)).rejects.toThrow();
  });
});

describe("seal and unseal", () => {
  it("round-trips PIN, personal number and client uuid", async () => {
    const sealed = await sealWith(serverKey.publicSpki);
    expect(sealed).toMatch(SEALED_RE);
    expect(sealed).toHaveLength(344);
    expect(sealed).not.toContain(PAYLOAD.p);
    expect(await unsealOfflinePin(serverKey, sealed)).toEqual(PAYLOAD);
  });

  it("seals the same payload differently each time (randomised padding)", async () => {
    const a = await sealWith(serverKey.publicSpki);
    const b = await sealWith(serverKey.publicSpki);
    expect(a).not.toBe(b);
  });

  it("refuses to seal bad input", async () => {
    const pub = await importOfflinePublicKey(serverKey.publicSpki);
    await expect(sealOfflinePin(pub, { ...PAYLOAD, p: "12345" })).rejects.toThrow();
    await expect(sealOfflinePin(pub, { ...PAYLOAD, p: "1234567890" })).rejects.toThrow();
    await expect(sealOfflinePin(pub, { ...PAYLOAD, s: "123" })).rejects.toThrow();
    await expect(sealOfflinePin(pub, { ...PAYLOAD, u: "nie-uuid" })).rejects.toThrow();
  });

  it("rejects a batch sealed for another key, a tampered one and garbage", async () => {
    const foreign = await sealWith(other.pub);
    expect(await unsealOfflinePin(serverKey, foreign)).toBeNull();
    const good = await sealWith(serverKey.publicSpki);
    const bytes = base64ToBytes(good);
    bytes[10] = bytes[10]! ^ 0xff;
    expect(await unsealOfflinePin(serverKey, bytesToBase64(bytes))).toBeNull();
    expect(await unsealOfflinePin(serverKey, "A".repeat(344))).toBeNull();
    expect(await unsealOfflinePin(serverKey, "nie je base64")).toBeNull();
    expect(await unsealOfflinePin(serverKey, "")).toBeNull();
  });

  it("rejects a batch sealed with another label or with a wrong payload shape", async () => {
    const pub = await importOfflinePublicKey(serverKey.publicSpki);
    const raw = async (label: string, body: unknown) =>
      bytesToBase64(
        new Uint8Array(
          await crypto.subtle.encrypt(
            { name: "RSA-OAEP", label: new TextEncoder().encode(label) as BufferSource },
            pub,
            new TextEncoder().encode(JSON.stringify(body)) as BufferSource,
          ),
        ),
      );
    expect(await unsealOfflinePin(serverKey, await raw(OFFLINE_PIN_LABEL, PAYLOAD))).toEqual(
      PAYLOAD,
    );
    expect(await unsealOfflinePin(serverKey, await raw("ine-v1", PAYLOAD))).toBeNull();
    expect(
      await unsealOfflinePin(serverKey, await raw(OFFLINE_PIN_LABEL, { ...PAYLOAD, x: 1 })),
    ).toBeNull();
    expect(
      await unsealOfflinePin(serverKey, await raw(OFFLINE_PIN_LABEL, { ...PAYLOAD, p: "12" })),
    ).toBeNull();
    expect(await unsealOfflinePin(serverKey, await raw(OFFLINE_PIN_LABEL, "text"))).toBeNull();
  });

  it("validates the payload shape", () => {
    expect(isSealedPayload(PAYLOAD)).toBe(true);
    expect(isSealedPayload({ ...PAYLOAD, s: "12345678" })).toBe(true);
    expect(isSealedPayload({ ...PAYLOAD, s: "123456" })).toBe(false);
    expect(isSealedPayload({ p: PAYLOAD.p, s: PAYLOAD.s })).toBe(false);
    expect(isSealedPayload(null)).toBe(false);
  });
});

describe("offlinePinCore", () => {
  const request = async (over: Partial<OfflinePinRequest> = {}): Promise<OfflinePinRequest> => ({
    key: KEY_DEVICE,
    sealed: await sealWith(serverKey.publicSpki),
    code: "WORK",
    direction: "IN",
    clientUuid: UUID,
    clientTime: "2026-12-17T08:00:00.000Z",
    ...over,
  });
  const rpcOk = (result: unknown = "accepted") =>
    vi.fn<OfflinePinRpc>().mockResolvedValue({ data: { result }, error: null });

  it("is unavailable without a key and calls nothing", async () => {
    const rpc = rpcOk();
    expect(await offlinePinCore(await request(), null, rpc)).toBe("unavailable");
    expect(rpc).not.toHaveBeenCalled();
  });

  it("refuses a batch that is foreign, damaged or sealed for another punch, without calling the database", async () => {
    const rpc = rpcOk();
    expect(
      await offlinePinCore(await request({ sealed: await sealWith(other.pub) }), serverKey, rpc),
    ).toBe("bad_seal");
    expect(await offlinePinCore(await request({ sealed: "A".repeat(344) }), serverKey, rpc)).toBe(
      "bad_seal",
    );
    expect(
      await offlinePinCore(
        await request({ clientUuid: "99999999-2222-4333-8444-555555555555" }),
        serverKey,
        rpc,
      ),
    ).toBe("bad_seal");
    expect(rpc).not.toHaveBeenCalled();
  });

  it("passes the unsealed PIN and number to kiosk_offline_pin_punch and returns accepted", async () => {
    const rpc = rpcOk();
    expect(await offlinePinCore(await request(), serverKey, rpc)).toBe("accepted");
    expect(rpc).toHaveBeenCalledTimes(1);
    expect(rpc).toHaveBeenCalledWith("kiosk_offline_pin_punch", {
      _key: KEY_DEVICE,
      _sap: "9000002",
      _pin: "482916",
      _code: "WORK",
      _direction: "IN",
      _client_uuid: UUID,
      _client_time: "2026-12-17T08:00:00.000Z",
    });
  });

  it.each(["bad_request", "bad_code", "bad_time", "disabled", "throttled"] as const)(
    "returns %s from the database unchanged",
    async (result) => {
      expect(await offlinePinCore(await request(), serverKey, rpcOk(result))).toBe(result);
    },
  );

  it("throws a generic error (no PIN, number or key) when the database fails or answers nonsense", async () => {
    const cases: OfflinePinRpc[] = [
      vi.fn<OfflinePinRpc>().mockResolvedValue({
        data: null,
        error: { message: `PIN 482916 sap 9000002 ${KEY_DEVICE}` },
      }),
      rpcOk("nieco-ine"),
      vi.fn<OfflinePinRpc>().mockResolvedValue({ data: {}, error: null }),
      vi.fn<OfflinePinRpc>().mockResolvedValue({ data: null, error: null }),
      rpcOk("bad_seal"),
      rpcOk("unavailable"),
    ];
    for (const rpc of cases) {
      const error = await offlinePinCore(await request(), serverKey, rpc).then(
        () => null,
        (e: unknown) => e as Error,
      );
      expect(error).toBeInstanceOf(Error);
      expect(error!.message).not.toMatch(/482916|9000002|dddd/);
    }
  });
});
