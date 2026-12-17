import type { ProvisionRow } from "./accounts-core";
import {
  describeAdminError,
  inviteKioskPin,
  setAppPunchMany,
  type KioskPinInvite,
} from "./kiosk-admin";

// Vydanie účtov + voliteľný jednorazový kód na prvý PIN na kiosku (docs/REGISTRACIA.md). Kód vráti databáza jediný raz, preto
// žije len v pamäti stránky: nezapisuje sa do logov, úložiska ani dopytovej pamäte a po „Skryť“ sa zahodí.

/** Ako bude zamestnanec raziť: len v aplikácii (PIN do aplikácie), v aplikácii aj na kiosku, alebo len na kiosku. */
export type AccessMode = "app" | "both" | "kiosk";

export interface IssuedRow extends ProvisionRow {
  /** Kód na kiosk PIN (osem číslic). Len pre nové účty a len ak ho správca pýtal. */
  kioskCode?: string;
  /** Do kedy kód platí (ISO čas). */
  kioskExpiresAt?: string;
  /** Prečo sa kód nepodarilo vydať. Účet aj PIN do aplikácie ostávajú platné; kód sa dá vydať neskôr v Správe. */
  kioskError?: string;
  /** Prečo sa nepodarilo vypnúť razenie z aplikácie (režim „len kiosk“). Na kiosku sa PIN-om nedá prihlásiť, kým sa nevypne. */
  appPunchError?: string;
}

type Invite = (userId: string) => Promise<Awaited<ReturnType<typeof inviteKioskPin>>>;
type SetMany = (userIds: string[]) => Promise<Awaited<ReturnType<typeof setAppPunchMany>>>;

const isNew = (row: ProvisionRow): row is ProvisionRow & { userId: string } =>
  row.status === "created" && Boolean(row.userId);

/**
 * Kód na kiosk PIN dostanú len nové účty (`created`). Účty, ktoré už existovali, môžu mať kartu alebo PIN, preto sa ich nedotýkame:
 * správca im kód vydá v Správe → Zamestnanci. Chyba jedného riadku nezastaví ostatné.
 */
export async function attachKioskCodes(
  rows: IssuedRow[],
  invite: Invite = (userId) => inviteKioskPin(userId),
): Promise<IssuedRow[]> {
  const out: IssuedRow[] = [];
  for (const row of rows) {
    if (!isNew(row)) {
      out.push(row);
      continue;
    }
    try {
      const r = await invite(row.userId);
      if (r.ok) {
        const v: KioskPinInvite = r.value;
        out.push({ ...row, kioskCode: v.code, kioskExpiresAt: v.expiresAt });
      } else {
        out.push({ ...row, kioskError: describeAdminError(r.error) });
      }
    } catch {
      out.push({ ...row, kioskError: "Kód sa nepodarilo vydať. Skúste to v Správe." });
    }
  }
  return out;
}

/**
 * Režim „len kiosk“: novým účtom sa vypne razenie z aplikácie (inak by sa PIN-om na kiosku neprihlásili). Jedno volanie pre celú
 * dávku (všetko alebo nič); pri chybe dostane každý nový riadok text chyby.
 */
export async function disableAppPunchForNew(
  rows: IssuedRow[],
  setMany: SetMany = (ids) => setAppPunchMany(ids, false),
): Promise<IssuedRow[]> {
  const ids = rows.filter(isNew).map((r) => r.userId);
  if (ids.length === 0) return rows;
  let error: string | null = null;
  try {
    const r = await setMany(ids);
    if (!r.ok) error = describeAdminError(r.error);
  } catch {
    error = "Razenie z aplikácie sa nepodarilo vypnúť.";
  }
  if (error === null) return rows;
  const text = `Razenie z aplikácie sa nepodarilo vypnúť. Vypnite ho v tabuľke Razenie a kiosk PIN. (${error})`;
  return rows.map((r) => (isNew(r) ? { ...r, appPunchError: text } : r));
}

const cell = (value: string | undefined) => value ?? "";
const when = (value: number | string | undefined) =>
  value === undefined ? "" : new Date(value).toLocaleString("sk-SK");

/** CSV na odovzdanie zamestnancom. Stĺpce závisia od režimu; riadok bez tajomstva sa nezapíše. */
export function provisionCsv(rows: IssuedRow[], mode: AccessMode): string {
  if (mode === "kiosk") {
    const lines = rows
      .filter((r) => r.kioskCode)
      .map((r) => `${r.number};${cell(r.kioskCode)};${when(r.kioskExpiresAt)}`);
    return "\uFEFFosobne_cislo;kod_kiosk;platne_do\r\n" + lines.join("\r\n") + "\r\n";
  }
  const withKiosk = mode === "both";
  const lines = rows
    .filter((r) => r.pin || r.kioskCode)
    .map((r) => {
      const base = `${r.number};${cell(r.pin)};${when(r.expiresAt)}`;
      return withKiosk ? `${base};${cell(r.kioskCode)}` : base;
    });
  const head = withKiosk ? "osobne_cislo;pin;platne_do;kod_kiosk" : "osobne_cislo;pin;platne_do";
  return "\uFEFF" + head + "\r\n" + lines.join("\r\n") + "\r\n";
}
