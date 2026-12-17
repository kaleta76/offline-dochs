import type { ProvisionRow } from "./accounts-core";
import { describeAdminError, inviteKioskPin, type KioskPinInvite } from "./kiosk-admin";

// Vydanie účtov + voliteľný jednorazový kód na prvý kiosk PIN (docs/REGISTRACIA.md). Kód vráti databáza jediný raz, preto
// žije len v pamäti stránky: nezapisuje sa do logov, úložiska ani dopytovej pamäte a po „Skryť“ sa zahodí.

export interface IssuedRow extends ProvisionRow {
  /** Kód na kiosk PIN (osem číslic). Len pre nové účty a len ak ho správca pýtal. */
  kioskCode?: string;
  /** Do kedy kód platí (ISO čas). */
  kioskExpiresAt?: string;
  /** Prečo sa kód nepodarilo vydať. Účet aj PWA PIN ostávajú platné; kód sa dá vydať neskôr v Správe. */
  kioskError?: string;
}

type Invite = (userId: string) => Promise<Awaited<ReturnType<typeof inviteKioskPin>>>;

/**
 * Kód na kiosk PIN dostanú len nové účty (`created`). Účty, ktoré už existovali, môžu mať kartu alebo PIN, preto sa ich nedotýkame:
 * správca im kód vydá v Správe → Zamestnanci. Chyba jedného riadku nezastaví ostatné.
 */
export async function attachKioskCodes(
  rows: ProvisionRow[],
  invite: Invite = (userId) => inviteKioskPin(userId),
): Promise<IssuedRow[]> {
  const out: IssuedRow[] = [];
  for (const row of rows) {
    if (row.status !== "created" || !row.userId) {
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

const cell = (value: string | undefined) => value ?? "";

/** CSV na odovzdanie zamestnancom. Stĺpec s kódom na kiosk pribudne, len ak sa kódy pýtali. */
export function provisionCsv(rows: IssuedRow[], withKiosk: boolean): string {
  const lines = rows
    .filter((r) => r.pin || r.kioskCode)
    .map((r) => {
      const base = `${r.number};${cell(r.pin)};${r.expiresAt ? new Date(r.expiresAt).toLocaleString("sk-SK") : ""}`;
      return withKiosk ? `${base};${cell(r.kioskCode)}` : base;
    });
  const head = withKiosk ? "osobne_cislo;pin;platne_do;kod_kiosk" : "osobne_cislo;pin;platne_do";
  return "\uFEFF" + head + "\r\n" + lines.join("\r\n") + "\r\n";
}
