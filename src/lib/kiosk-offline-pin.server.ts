// PIN na kiosku bez siete (migrácia 0028): serverová strana. Súkromný kľúč je serverové tajomstvo KIOSK_PIN_PRIVATE_KEY
// (RSA 2048, PKCS#8 DER v base64; vygeneruje ho tools/server/aplikacia/kluc-offline-pin.sh). Nikdy sa nezapisuje do databázy,
// logov ani odpovedí; z neho sa odvodí verejný kľúč pre kiosky. Tento súbor je len pre server (`*.server.ts`).
import {
  OFFLINE_PIN_LABEL,
  OFFLINE_PIN_OUTCOMES,
  SEALED_RE,
  base64ToBytes,
  bytesToBase64,
  isSealedPayload,
  keyIdOfSpki,
  type OfflinePinOutcome,
  type SealedPayload,
} from "./kiosk-offline-pin";

export interface OfflinePinKey {
  privateKey: CryptoKey;
  /** Verejný kľúč (SPKI v base64) pre kiosky. */
  publicSpki: string;
  /** Odtlačok verejného kľúča (16 hexadecimálnych znakov). */
  keyId: string;
}

let cache: { raw: string; key: OfflinePinKey } | null = null;

/**
 * Načíta súkromný kľúč z prostredia. Bez kľúča (alebo s neplatným) vráti null: kiosk potom offline PIN neponúka.
 * Hodnota kľúča sa nikdy neloguje; pri neplatnom kľúči sa zapíše len všeobecné upozornenie.
 */
export async function loadOfflinePinKey(
  raw: string | undefined = process.env["KIOSK_PIN_PRIVATE_KEY"],
): Promise<OfflinePinKey | null> {
  const value = raw?.trim();
  if (!value) return null;
  if (cache?.raw === value) return cache.key;
  try {
    const der = base64ToBytes(value) as BufferSource;
    const algorithm = { name: "RSA-OAEP", hash: "SHA-256" } as const;
    // Na rozpečatenie sa používa kľúč, ktorý sa nedá exportovať; exportovateľná kópia slúži len na odvodenie verejného kľúča.
    const privateKey = await crypto.subtle.importKey("pkcs8", der, algorithm, false, ["decrypt"]);
    const exportable = await crypto.subtle.importKey("pkcs8", der, algorithm, true, ["decrypt"]);
    const jwk = await crypto.subtle.exportKey("jwk", exportable);
    if (!jwk.n || !jwk.e) throw new Error("kľúč nie je RSA");
    const publicKey = await crypto.subtle.importKey(
      "jwk",
      { kty: "RSA", n: jwk.n, e: jwk.e, alg: "RSA-OAEP-256", ext: true },
      algorithm,
      true,
      ["encrypt"],
    );
    const spki = new Uint8Array(await crypto.subtle.exportKey("spki", publicKey));
    const key: OfflinePinKey = {
      privateKey,
      publicSpki: bytesToBase64(spki),
      keyId: await keyIdOfSpki(spki),
    };
    cache = { raw: value, key };
    return key;
  } catch {
    console.error(
      "[kiosk-offline-pin] KIOSK_PIN_PRIVATE_KEY nie je platný kľúč (RSA 2048, PKCS#8, base64).",
    );
    return null;
  }
}

/** Rozpečatí dávku z kiosku. Neplatná, cudzia alebo poškodená dávka dá null (nikdy nevyhodí výnimku s údajmi). */
export async function unsealOfflinePin(
  key: OfflinePinKey,
  sealed: string,
): Promise<SealedPayload | null> {
  if (!SEALED_RE.test(sealed)) return null;
  try {
    const plain = await crypto.subtle.decrypt(
      { name: "RSA-OAEP", label: new TextEncoder().encode(OFFLINE_PIN_LABEL) as BufferSource },
      key.privateKey,
      base64ToBytes(sealed) as BufferSource,
    );
    const parsed: unknown = JSON.parse(new TextDecoder().decode(plain));
    return isSealedPayload(parsed) ? parsed : null;
  } catch {
    return null;
  }
}

export interface OfflinePinRequest {
  key: string;
  sealed: string;
  code: string;
  direction: "IN" | "OUT";
  clientUuid: string;
  clientTime: string;
}

export type OfflinePinRpc = (
  fn: string,
  args: Record<string, unknown>,
) => PromiseLike<{ data: unknown; error: unknown }>;

/**
 * Rozpečatí PIN a zavolá databázovú funkciu `kiosk_offline_pin_punch` (smie ju volať len serverová funkcia s kľúčom služby). Odpoveď nikdy neprezradí,
 * či PIN sedel: `accepted` znamená len „spracované“ (razenie vzniklo, alebo sa zapísalo ako nepotvrdené). Výnimka znamená
 * „skús neskôr“ (zrušený kiosk, výpadok databázy) a nenesie žiadne údaje.
 */
export async function offlinePinCore(
  req: OfflinePinRequest,
  key: OfflinePinKey | null,
  rpc: OfflinePinRpc,
): Promise<OfflinePinOutcome> {
  if (!key) return "unavailable";
  const payload = await unsealOfflinePin(key, req.sealed);
  if (!payload || payload.u !== req.clientUuid) return "bad_seal";
  const res = await rpc("kiosk_offline_pin_punch", {
    _key: req.key,
    _sap: payload.s,
    _pin: payload.p,
    _code: req.code,
    _direction: req.direction,
    _client_uuid: req.clientUuid,
    _client_time: req.clientTime,
  });
  if (res.error) throw new Error("Overenie PIN-u sa teraz nepodarilo. Skúste neskôr.");
  const result = (res.data as { result?: unknown } | null)?.result;
  if (typeof result !== "string" || !(OFFLINE_PIN_OUTCOMES as readonly string[]).includes(result))
    throw new Error("Overenie PIN-u sa teraz nepodarilo. Skúste neskôr.");
  if (result === "bad_seal" || result === "unavailable") throw new Error("Neočakávaná odpoveď.");
  return result as OfflinePinOutcome;
}
