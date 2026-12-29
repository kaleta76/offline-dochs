// Čas razenia na kiosku pri zlých hodinách počítača. Kiosk pri každej synchronizácii (5 minút) dostane čas servera. Ak sa hodiny
// kiosku líšia o viac než CLOCK_LIMIT_MS, razenie dostane čas odvodený od servera, inak by celá budova razila so zlým časom.
//
// Od synchronizácie sa čas počíta neprerušovaným počítadlom prehliadača (performance.now), nie hodinami počítača: ak ich medzitým
// niekto opraví, oprava sa nepripočíta druhýkrát. Údaj zo servera starší než CLOCK_MAX_AGE_MS sa nepoužije (dlhšie bez siete,
// uspatý počítač) a platia hodiny kiosku ako doteraz; HR takú odchýlku vidí v exporte (drift_minutes).

export const CLOCK_LIMIT_MS = 5 * 60_000;
export const CLOCK_MAX_AGE_MS = 11 * 60_000;

let mark: { server: number; mono: number } | null = null;

/** Zapamätá čas servera z práve prijatej odpovede. Neplatný čas sa ignoruje. */
export function markServerTime(serverTime: string, mono: number = performance.now()): void {
  const server = Date.parse(serverTime);
  if (Number.isFinite(server)) mark = { server, mono };
}

export function resetServerTime(): void {
  mark = null;
}

/** Čas pre nové razenie: hodiny kiosku, alebo čas servera, ak sú hodiny zjavne zlé a údaj zo servera je čerstvý. */
export function trustedNow(local: Date = new Date(), mono: number = performance.now()): Date {
  if (!mark) return local;
  const age = mono - mark.mono;
  if (age < 0 || age > CLOCK_MAX_AGE_MS) return local;
  const server = mark.server + age;
  return Math.abs(server - local.getTime()) > CLOCK_LIMIT_MS ? new Date(server) : local;
}
