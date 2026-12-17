// Pomocné hodnoty obrazovky „Zabudnuté razenie“ na kiosku (migrácia 0028).

/** Po akej dobe bez dotyku sa obrazovka sama zatvorí. */
export const FORGOT_IDLE_MS = 45_000;
/** Ako dlho ostane hlásenie o výsledku, kým sa obrazovka sama zatvorí. */
export const FORGOT_RESULT_MS = 12_000;

/** Z číslic „HHMM“ vyrobí čas, alebo null, keď to nie je platný čas dňa. */
export function parseHhmm(digits: string): { hh: number; mm: number } | null {
  if (!/^[0-9]{3,4}$/.test(digits)) return null;
  const hh = Number(digits.slice(0, -2));
  const mm = Number(digits.slice(-2));
  return hh <= 23 && mm <= 59 ? { hh, mm } : null;
}

/** Miestny čas kiosku (deň o `back` dní dozadu, hodina, minúta) ako okamih. */
export function momentOf(now: Date, back: number, hh: number, mm: number): Date {
  return new Date(now.getFullYear(), now.getMonth(), now.getDate() - back, hh, mm, 0, 0);
}
