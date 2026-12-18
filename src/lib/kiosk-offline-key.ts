// Verejný kľúč servera pre PIN na kiosku bez siete (migrácia 0028). Kiosk si ho stiahne, kým je online, a uloží do IndexedDB
// (`meta`), aby ho mal aj bez spojenia. Je to VEREJNÝ kľúč: nič tajné; súkromný kľúč má len server.
//
// Pravidlá: kľúč sa po stiahnutí overí (odtlačok z SPKI musí sedieť s odtlačkom od servera a kľúč sa musí dať načítať).
// Keď server povie, že kľúč nemá (odpoveď null), uložená kópia sa zmaže a offline PIN sa neponúka. Keď sa server nedá
// zavolať, uložená kópia ostáva (kiosk môže byť práve bez spojenia, a to je presne prípad, na ktorý sa kľúč ukladá).
import { metaDelete, metaGet, metaPut } from "./kiosk-db";
import { withKioskTimeout } from "./kiosk-timeout";
import { importOfflinePublicKey, keyIdOfSpki, base64ToBytes } from "./kiosk-offline-pin";

const META_KEY = "offline_pin_key";

interface StoredKey {
  spki: string;
  keyId: string;
  fetchedAt: string;
}

export interface OfflinePinKeyHandle {
  publicKey: CryptoKey;
  /** Odtlačok kľúča (16 hex znakov). */
  keyId: string;
}

export interface FetchedOfflineKey {
  publicKey: string | null;
  keyId: string | null;
}
export type OfflineKeyFetcher = () => Promise<FetchedOfflineKey>;

const defaultFetch: OfflineKeyFetcher = async () => {
  const { kioskOfflinePublicKey } = await import("./kiosk-offline-pin.functions");
  return withKioskTimeout(() => kioskOfflinePublicKey());
};

/** Prehliadač vie zapečatiť PIN (WebCrypto je len v zabezpečenom kontexte, teda cez https). */
export const canSealOfflinePin = (): boolean =>
  typeof crypto !== "undefined" && typeof crypto.subtle !== "undefined";

/** Uložený verejný kľúč, pripravený na zapečatenie; null, keď nie je uložený, je poškodený alebo ho prehliadač nevie použiť. */
export async function loadOfflinePinKey(): Promise<OfflinePinKeyHandle | null> {
  if (!canSealOfflinePin()) return null;
  try {
    const stored = await metaGet<StoredKey>(META_KEY);
    if (!stored || typeof stored.spki !== "string" || typeof stored.keyId !== "string") return null;
    const publicKey = await importOfflinePublicKey(stored.spki);
    if ((await keyIdOfSpki(base64ToBytes(stored.spki))) !== stored.keyId) return null;
    return { publicKey, keyId: stored.keyId };
  } catch {
    return null;
  }
}

export type OfflineKeyRefresh = "updated" | "unchanged" | "cleared" | "failed";

/**
 * Stiahne verejný kľúč zo servera a uloží ho. `failed` = server sa nedal zavolať alebo vrátil nepoužiteľný kľúč; uložená kópia
 * sa vtedy nemení. `cleared` = server kľúč nemá, uložená kópia sa zmazala.
 */
export async function refreshOfflinePinKey(
  fetchKey: OfflineKeyFetcher = defaultFetch,
  now: Date = new Date(),
): Promise<OfflineKeyRefresh> {
  let fetched: FetchedOfflineKey;
  try {
    fetched = await fetchKey();
  } catch {
    return "failed";
  }
  try {
    if (fetched.publicKey === null || fetched.keyId === null) {
      const had = (await metaGet<StoredKey>(META_KEY)) !== null;
      if (had) await metaDelete(META_KEY);
      return had ? "cleared" : "unchanged";
    }
    if (!canSealOfflinePin()) return "failed";
    await importOfflinePublicKey(fetched.publicKey);
    if ((await keyIdOfSpki(base64ToBytes(fetched.publicKey))) !== fetched.keyId) return "failed";
    const stored = await metaGet<StoredKey>(META_KEY);
    if (stored && stored.spki === fetched.publicKey && stored.keyId === fetched.keyId)
      return "unchanged";
    await metaPut(META_KEY, {
      spki: fetched.publicKey,
      keyId: fetched.keyId,
      fetchedAt: now.toISOString(),
    } satisfies StoredKey);
    return "updated";
  } catch {
    return "failed";
  }
}

/** Zabudne uložený kľúč (pri vymazaní zariadenia). */
export const clearOfflinePinKey = () => metaDelete(META_KEY);
