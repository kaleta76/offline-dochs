// Odtlačok karty pre kiosk (migrácia 0024, docs/navrh-model-kiosku): card_fp = HMAC-SHA256(card_key, UID).
//
// Počíta ho kiosk v prehliadači, takže na server nejde číslo karty (UID) a odtlačky fungujú aj bez siete. UID nie je tajný a sám
// nikdy nedokazuje totožnosť; odtlačok slúži na to, aby sa UID nedostalo do databázy, záloh ani logov. Táto knižnica číslo karty
// nikam neukladá ani nelogujeme.
//
// POZOR: tvar odtlačku (verzia 1) je zmrazený. Každý uložený odtlačok v databáze je výsledok presne tohto výpočtu, takže jeho
// zmena (iná normalizácia UID, iný kľúč, iná správa) by znehodnotila všetky priradené karty. Zmena = nová verzia a prechod kariet.
//   kľúč   = 32 bajtov z 64 hexadecimálnych znakov `card_key` (kiosk_sync)
//   správa = UTF-8 text UID veľkými písmenami bez oddeľovačov, napr. "04A1B2C3"
//   výsledok = 64 malých hexadecimálnych znakov (to požaduje databáza: ^[0-9a-f]{64}$)

export const CARD_FP_VERSION = 1;

const KEY_RE = /^[0-9a-f]{64}$/;
// UID kariet ISO 14443: 4, 7 alebo 10 bajtov (8, 14 alebo 20 hexadecimálnych znakov)
const UID_LENGTHS = new Set([8, 14, 20]);

/** Číslo karty v kanonickom tvare (veľké hexadecimálne znaky bez oddeľovačov), alebo null, ak nevyzerá ako UID. */
export function normalizeUid(raw: unknown): string | null {
  if (typeof raw !== "string") return null;
  const compact = raw.trim().replace(/[\s:.-]/g, "");
  if (!/^[0-9a-fA-F]+$/.test(compact)) return null;
  if (!UID_LENGTHS.has(compact.length)) return null;
  return compact.toUpperCase();
}

function hexToBytes(hex: string): Uint8Array {
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  return out;
}

function bytesToHex(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += b.toString(16).padStart(2, "0");
  return s;
}

/** Je to platný kľúč organizácie na odtlačky (64 malých hexadecimálnych znakov)? */
export const isCardKey = (value: unknown): value is string =>
  typeof value === "string" && KEY_RE.test(value);

/**
 * Odtlačok karty. Vráti null, ak číslo karty nevyzerá ako UID (kiosk ho potom ignoruje, nič neposiela).
 * Neplatný kľúč je chyba programu alebo servera, nie vstup od používateľa, preto vyhodí výnimku.
 */
export async function cardFingerprint(cardKeyHex: string, rawUid: unknown): Promise<string | null> {
  if (!isCardKey(cardKeyHex)) throw new Error("Neplatný kľúč organizácie na odtlačky kariet.");
  const uid = normalizeUid(rawUid);
  if (uid === null) return null;
  const key = await crypto.subtle.importKey(
    "raw",
    hexToBytes(cardKeyHex) as BufferSource,
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(uid) as BufferSource);
  return bytesToHex(new Uint8Array(mac));
}

/** Skrátený tvar UID do výpisov (`…1390`), aby sa celé číslo nedostalo do záznamov. */
export function shortUid(rawUid: unknown): string {
  const uid = normalizeUid(rawUid);
  return uid === null ? "…" : `…${uid.slice(-4)}`;
}
