// Údaje zariadenia kiosku v IndexedDB `dochadzka-kiosk` (obchod `meta`): kľúč zariadenia a lokálna kópia
// synchronizácie (zoznam kariet). Kiosk nemá účet: k serveru sa preukazuje len kľúčom zariadenia v každom volaní,
// server pozná jeho SHA-256 odtlačok. Kľúč ani kópia sa nikdy nezapisujú do logov ani nezobrazujú.
//
// Kópia obsahuje `card_key` (kľúč organizácie na výpočet odtlačkov kariet) a zoznam `odtlačok → osobné číslo SAP`.
// Bez nej by kiosk offline nevedel, čia je karta. Neobsahuje čísla kariet ani mená. Kiosk preto patrí na chránené miesto;
// zrušenie kiosku v Správe (`kiosk_revoke`) mu pri ďalšej synchronizácii kľúč aj zoznam odoberie.

import { ensurePersistent } from "./device";
import { generateDeviceKey, isDeviceKey, type KioskCard, type KioskSync } from "./kiosk-api";
import { isCardKey } from "./kiosk-card";
import { metaDelete, metaGet, metaPut } from "./kiosk-db";
import { parseStoredTerminalConfig, type TerminalConfig } from "./terminal-actions";

const KEY_META = "device_key";
const SYNC_META = "sync";
const CONFIG_META = "terminal_config";

/** Kľúč zariadenia, ak už existuje a má správny tvar. */
export async function getKioskDeviceKey(): Promise<string | null> {
  const value = await metaGet<string>(KEY_META);
  return isDeviceKey(value) ? value : null;
}

/**
 * Vráti kľúč zariadenia; ak ešte nie je, vytvorí ho a uloží. Zároveň požiada prehliadač o trvalé úložisko
 * (bez neho by mohol údaje pri nedostatku miesta zmazať; výsledok je len informácia, kiosk funguje aj bez neho).
 */
export async function getOrCreateKioskDeviceKey(): Promise<{
  key: string;
  created: boolean;
  persisted: boolean;
}> {
  const existing = await getKioskDeviceKey();
  if (existing) return { key: existing, created: false, persisted: await ensurePersistent() };
  const key = generateDeviceKey();
  await metaPut(KEY_META, key);
  return { key, created: true, persisted: await ensurePersistent() };
}

export interface KioskSnapshot {
  kioskId: string;
  label: string | null;
  /** Kľúč organizácie na výpočet odtlačkov kariet (64 hex znakov). */
  cardKey: string;
  cards: KioskCard[];
  /** Organizácia zapla prihlásenie PIN-om. Staršia uložená kópia pole nemá: berie sa ako false. */
  pinLogin: boolean;
  /** Organizácia zapla prihlásenie mobilom (migrácia 0038). Staršia uložená kópia pole nemá: berie sa ako false. */
  phoneLogin: boolean;
  /** Kedy kiosk kópiu stiahol (hodiny zariadenia, ISO 8601). */
  fetchedAt: string;
  /** Čas servera − čas zariadenia v čase stiahnutia (ms). Slúži len na upozornenie na chybné hodiny. */
  clockOffsetMs: number;
}

/**
 * Z odpovede `kiosk_sync` urobí kópiu na uloženie. Odpoveď bez `card_key` (kiosk ešte nie je schválený alebo ho
 * správca zrušil) kópiu nevytvorí: `null` znamená „nemá čo ukladať“ a volajúci starú kópiu zmaže alebo ponechá podľa stavu.
 */
export function snapshotFromSync(sync: KioskSync, now: Date = new Date()): KioskSnapshot | null {
  if (!isCardKey(sync.cardKey)) return null;
  const server = Date.parse(sync.serverTime);
  return {
    kioskId: sync.kioskId,
    label: sync.label,
    cardKey: sync.cardKey,
    cards: sync.cards,
    pinLogin: sync.pinLogin,
    phoneLogin: sync.phoneLogin,
    fetchedAt: now.toISOString(),
    clockOffsetMs: Number.isFinite(server) ? server - now.getTime() : 0,
  };
}

export async function saveKioskSnapshot(snapshot: KioskSnapshot): Promise<void> {
  await metaPut(SYNC_META, snapshot);
}

const isSnapshot = (v: unknown): v is KioskSnapshot => {
  if (!v || typeof v !== "object") return false;
  const s = v as Record<string, unknown>;
  return (
    typeof s["kioskId"] === "string" &&
    isCardKey(s["cardKey"]) &&
    Array.isArray(s["cards"]) &&
    typeof s["fetchedAt"] === "string" &&
    typeof s["clockOffsetMs"] === "number"
  );
};

export async function loadKioskSnapshot(): Promise<KioskSnapshot | null> {
  const value = await metaGet<unknown>(SYNC_META);
  if (!isSnapshot(value)) return null;
  // Staršia uložená kópia nemá `pinLogin` alebo `phoneLogin`; kým sa nesynchronizuje, dané prihlásenie sa neponúka.
  const raw = value as { pinLogin?: unknown; phoneLogin?: unknown };
  return { ...value, pinLogin: raw.pinLogin === true, phoneLogin: raw.phoneLogin === true };
}

/**
 * Kópia konfigurácie tlačidiel a názvov kódov z Accessu (migrácia 0035), aby kiosk mal rovnaké menu aj bez siete po reštarte.
 * Neobsahuje osobné údaje ani kľúče. Neplatná alebo poškodená kópia sa berie ako žiadna (kiosk ostane pri pevnom menu).
 */
export async function loadKioskTerminalConfig(): Promise<TerminalConfig | null> {
  return parseStoredTerminalConfig(await metaGet<unknown>(CONFIG_META));
}
export const saveKioskTerminalConfig = (config: TerminalConfig) => metaPut(CONFIG_META, config);
export const clearKioskTerminalConfig = () => metaDelete(CONFIG_META);

/** Zmaže lokálnu kópiu kariet aj konfigurácie (kiosk bol zrušený alebo sa páruje znova). Kľúč zariadenia a fronta ostávajú. */
export const clearKioskSnapshot = async () => {
  await metaDelete(SYNC_META);
  await metaDelete(CONFIG_META);
};

/**
 * Znovu-spárovanie zrušeného kiosku. Server zrušený kľúč už nikdy nepovolí (`kiosk_register` ho vráti ako zrušený), preto
 * kiosk dostane nový kľúč: pre server je to nové zariadenie, ktoré správca schváli kódom. Kópia kariet sa zmaže skôr než
 * sa vymení kľúč, aby po prerušení nezostal nový neschválený kľúč so starou kópiou. Fronta razení sa nedotkne: razenia
 * sa po schválení odošlú novým kľúčom (server ich posudzuje podľa platnosti karty v čase razenia).
 */
export async function replaceKioskDeviceKey(): Promise<string> {
  await clearKioskSnapshot();
  const key = generateDeviceKey();
  await metaPut(KEY_META, key);
  return key;
}

/** Karta podľa odtlačku, alebo undefined, ak ju zoznam nepozná. */
export const findKioskCard = (snapshot: KioskSnapshot | null, fp: string): KioskCard | undefined =>
  snapshot?.cards.find((c) => c.fp === fp);

/** Rozdiel hodín zariadenia a servera v minútach (kladné = zariadenie ide pozadu), zaokrúhlený. */
export const clockSkewMinutes = (snapshot: KioskSnapshot): number =>
  Math.round(snapshot.clockOffsetMs / 60_000);

/** Hodiny sa líšia o viac než `limitMinutes` (predvolene 5): kiosk má ukázať upozornenie, razenia sa neblokujú. */
export const clockLooksWrong = (snapshot: KioskSnapshot, limitMinutes = 5): boolean =>
  Math.abs(clockSkewMinutes(snapshot)) > limitMinutes;
