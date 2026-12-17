// PIN na kiosku bez siete (migrácia 0028): zapečatenie PIN-u na kiosku. Spoločné pre kiosk (pečatí) a server (rozpečatí,
// pozri kiosk-offline-pin.server.ts). Postup a pravidlá sú v AGENTS.md a v návrhu v projekte.
//
//   * Kiosk dostane VEREJNÝ kľúč servera (RSA 2048, SPKI) cez serverovú funkciu `kioskOfflinePublicKey` a uloží si ho, kým je online.
//   * PIN sa zapečatí hneď po zadaní, ešte pred výberom Príchod/Odchod: RSA-OAEP (SHA-256) so štítkom `OFFLINE_PIN_LABEL`
//     nad JSON-om {p: PIN, s: osobné číslo, u: client_uuid razenia}. Zviazanie s `client_uuid` zabráni vymeniť zapečatený PIN
//     medzi razeniami; štítok zabráni použiť tú istú dávku inde. Vo fronte kiosku je len zapečatená dávka, nikdy čitateľný PIN.
//   * Súkromný kľúč (KIOSK_PIN_PRIVATE_KEY) má len server; kiosk offline PIN sám neoverí (6 až 8 číslic by sa dalo uhádnuť).
//
// PIN, osobné číslo ani zapečatená dávka sa nikdy nezapisujú do logov.

/** Štítok RSA-OAEP; zmena štítku znehodnotí všetky zapečatené dávky vo frontách, preto ho nemeň bez prechodu. */
export const OFFLINE_PIN_LABEL = "dochs-kiosk-pin-v1";
/** Najviac toľko PIN-ov čaká vo fronte kiosku na overenie serverom. */
export const OFFLINE_PIN_MAX_QUEUE = 30;

const SAP_RE = /^[0-9]{7,8}$/;
const PIN_RE = /^[0-9]{6,8}$/;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
export const SEALED_RE = /^[A-Za-z0-9+/]{300,400}={0,2}$/;

export interface SealedPayload {
  /** PIN (6 až 8 číslic). */
  p: string;
  /** Osobné číslo (7 až 8 číslic). */
  s: string;
  /** client_uuid razenia, ku ktorému PIN patrí. */
  u: string;
}

export const isSealedPayload = (v: unknown): v is SealedPayload => {
  if (typeof v !== "object" || v === null) return false;
  const o = v as Record<string, unknown>;
  return (
    Object.keys(o).length === 3 &&
    typeof o["p"] === "string" &&
    PIN_RE.test(o["p"]) &&
    typeof o["s"] === "string" &&
    SAP_RE.test(o["s"]) &&
    typeof o["u"] === "string" &&
    UUID_RE.test(o["u"])
  );
};

export function bytesToBase64(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
}

export function base64ToBytes(b64: string): Uint8Array {
  const s = atob(b64);
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out;
}

const hex = (bytes: Uint8Array): string =>
  Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");

/** Odtlačok verejného kľúča: prvých 16 hexadecimálnych znakov SHA-256 z formátu SPKI (rovnaký ako vypisuje kluc-offline-pin.sh bez medzier). */
export async function keyIdOfSpki(spki: Uint8Array): Promise<string> {
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", spki as BufferSource));
  return hex(digest).slice(0, 16);
}

/** Verejný kľúč servera zo SPKI v base64. Neplatný kľúč vyhodí výnimku. */
export function importOfflinePublicKey(spkiB64: string): Promise<CryptoKey> {
  return crypto.subtle.importKey(
    "spki",
    base64ToBytes(spkiB64) as BufferSource,
    { name: "RSA-OAEP", hash: "SHA-256" },
    false,
    ["encrypt"],
  );
}

/**
 * Zapečatí PIN pre dané razenie. Vráti dávku v base64 (RSA 2048 dáva 256 bajtov, teda 344 znakov).
 * Chybný vstup je chyba programu; obrazovka ho overuje skôr.
 */
export async function sealOfflinePin(
  publicKey: CryptoKey,
  payload: SealedPayload,
): Promise<string> {
  if (!isSealedPayload(payload)) throw new Error("Neplatné údaje na zapečatenie.");
  const message = new TextEncoder().encode(
    JSON.stringify({ p: payload.p, s: payload.s, u: payload.u }),
  );
  const sealed = await crypto.subtle.encrypt(
    { name: "RSA-OAEP", label: new TextEncoder().encode(OFFLINE_PIN_LABEL) as BufferSource },
    publicKey,
    message as BufferSource,
  );
  return bytesToBase64(new Uint8Array(sealed));
}

export type OfflinePinOutcome =
  | "accepted"
  | "bad_request"
  | "bad_code"
  | "bad_time"
  | "disabled"
  | "throttled"
  | "bad_seal"
  | "unavailable";

export const OFFLINE_PIN_OUTCOMES: readonly OfflinePinOutcome[] = [
  "accepted",
  "bad_request",
  "bad_code",
  "bad_time",
  "disabled",
  "throttled",
  "bad_seal",
  "unavailable",
];
