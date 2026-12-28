import { isPinItem, type KioskQueueItem } from "@/lib/kiosk-queue";

// Razenia, ktoré server trvalo odmietol a kiosk si ich odložil (`parked` vo fronte). Samy sa nikdy nezahodia ani neposielajú znova.

const REASONS: Record<NonNullable<KioskQueueItem["result"]>, string> = {
  closed_month: "mesiac je uzavretý",
  card_not_valid: "karta v tom čase neplatila",
  unknown_card: "karta nebola priradená",
  bad_time: "čas razenia je príliš starý alebo v budúcnosti",
  bad_code: "server tento druh razenia nepozná",
  bad_request: "údaje razenia sú chybné",
  disabled: "prihlásenie PIN-om je vypnuté",
  bad_seal: "PIN sa nepodarilo overiť",
};
export const rejectionReason = (item: KioskQueueItem): string =>
  item.result ? REASONS[item.result] : "neznámy dôvod";

/** Žiadosť o doplnenie server prijme najviac 14 dní dozadu (migrácia 0031). */
const REQUEST_DAYS = 14;
export const canRequestRejected = (item: KioskQueueItem, now: Date = new Date()): boolean =>
  Date.parse(item.client_time) > now.getTime() - REQUEST_DAYS * 86_400_000;

/**
 * Patrí odmietnuté razenie prihlásenému zamestnancovi? Rozhoduje osobné číslo z času razenia (karta mohla medzitým dostať iného
 * držiteľa); staršie položky ho nemajú, tam rozhodne odtlačok karty. PIN bez siete osobu nenesie, patrí len správcovi.
 */
export function isMyRejected(
  item: KioskQueueItem,
  me: { sapId: string; fp: string | null },
): boolean {
  if (item.state !== "parked" || isPinItem(item)) return false;
  return item.sap_id !== undefined ? item.sap_id === me.sapId : item.fp === me.fp;
}

/** Čo si zamestnanec sám nevybaví: razenie bez známej osoby alebo staršie, než sa dá doplniť. Vidí to len schvaľovateľ. */
export const isUnattendedRejected = (item: KioskQueueItem, now: Date = new Date()): boolean =>
  item.state === "parked" &&
  (isPinItem(item) || item.sap_id === undefined || !canRequestRejected(item, now));
