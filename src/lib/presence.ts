/**
 * Kto je práve v práci – stav zamestnanca podľa jeho posledného dnešného razenia.
 *
 * Nejde o výpočet času (ten je len v `engine.ts`), iba o určenie stavu v danom okamihu:
 *  - posledné razenie je príchod (IN)                        → „in“   (prítomný)
 *  - posledné razenie je odchod z práce (WORK, OUT)          → „out“  (odišiel; môže ísť o obed aj koniec zmeny)
 *  - posledné razenie je odchod z iného dôvodu (lekár, …)    → „away“ (mimo pracoviska, dôvod je v `code`)
 *  - posledné razenie je začiatok nadčasu (`overtimeCode`)  → „in“   (pracuje; `code` je kód nadčasu)
 *  - dnes nemá žiadne platné razenie                         → „none“
 * Zneplatnené razenia sa nepočítajú. Vstup nemusí byť zoradený.
 */
export type PresenceState = "in" | "away" | "out" | "none";

export interface PresencePunch {
  code: string;
  direction: "IN" | "OUT";
  time: Date;
  voided?: boolean;
}

export interface Presence {
  state: PresenceState;
  /** kód posledného razenia (napr. WORK, DOCTOR); pri stave „none“ null */
  code: string | null;
  direction: "IN" | "OUT" | null;
  /** čas posledného razenia; pri stave „none“ null */
  since: Date | null;
}

export const NO_PRESENCE: Presence = { state: "none", code: null, direction: null, since: null };

/**
 * Razenie s časom ďaleko v budúcnosti ešte nenastalo (napr. schválená plánovaná služobná cesta na zajtra, ktorú vedúci schválil dnes).
 * Tolerancia pokryje rozdiel hodín zariadení, aby sa razenie z iného zariadenia o pár minút „napred“ nestratilo.
 */
export const FUTURE_TOLERANCE_MS = 30 * 60_000;

export function notHappenedYet(time: Date, now: Date): boolean {
  return time.getTime() > now.getTime() + FUTURE_TOLERANCE_MS;
}

/** Má začiatok neprítomnosti svoj koniec, ktorý už nastal? */
const endedBefore = (all: readonly PresencePunch[], start: PresencePunch, now?: Date) =>
  all.some(
    (q) =>
      !q.voided &&
      q.code === start.code &&
      q.direction === "IN" &&
      q.time > start.time &&
      (!now || q.time <= now),
  );

/** `now` zadajte, keď vstup môže obsahovať plánované razenia v budúcnosti; bez neho sa neskoré razenia nevylučujú. */
export function presenceOf(
  punches: readonly PresencePunch[],
  now?: Date,
  overtimeCode?: string | null,
  /** Celodenné kódy (dovolenka, PN): pol dňa je dvojica OUT a IN; jej koniec nie je príchod do práce. */
  absenceCodes?: ReadonlySet<string>,
): Presence {
  let last: PresencePunch | null = null;
  for (const p of punches) {
    if (p.voided) continue;
    if (now && notHappenedYet(p.time, now)) continue;
    if (absenceCodes?.has(p.code) && (p.direction === "IN" || endedBefore(punches, p, now)))
      continue;
    if (!last || p.time.getTime() >= last.time.getTime()) last = p;
  }
  if (!last) return NO_PRESENCE;
  const overtime = !!overtimeCode && last.code === overtimeCode;
  const state: PresenceState = last.direction === "IN" || overtime ? "in" : last.code === "WORK" ? "out" : "away";
  return { state, code: last.code, direction: last.direction, since: last.time };
}

export interface PresenceSummary {
  in: number;
  away: number;
  out: number;
  none: number;
  total: number;
}

export function summarizePresence(list: readonly Presence[]): PresenceSummary {
  const s: PresenceSummary = { in: 0, away: 0, out: 0, none: 0, total: list.length };
  for (const p of list) s[p.state] += 1;
  return s;
}
