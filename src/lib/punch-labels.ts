import { labelOf } from "./month";
import type { TerminalConfig } from "./terminal-actions";

/**
 * Názov razenia pre zobrazenie: najprv pevné názvy aplikácie (Príchod, Lekár, …), potom názov kódu z konfigurácie
 * z Accessu (kódy, ktoré aplikácia nepozná, napr. Školenie), inak surový kód ako doteraz. Názvy sú len pre odchod s dôvodom
 * (OUT); návrat z prerušenia je vždy Príchod.
 */
export function punchLabeler(
  config:
    (Pick<TerminalConfig, "names"> & Partial<Pick<TerminalConfig, "requests">>) | null | undefined,
): (code: string, direction: string) => string {
  const names = new Map((config?.names ?? []).map((n) => [n.code, n.label]));
  const wholeDay = new Set([
    "LEAVE",
    "SICK",
    ...(config?.requests ?? []).filter((q) => q.fullDayOnly).map((q) => q.code),
  ]);
  return (code, direction) => {
    const known = labelOf(code, direction);
    if (known !== `${code} ${direction}`) return known;
    // Koniec neprítomnosti na pol dňa (0039): razenie toho istého kódu smerom IN.
    if (direction === "IN" && wholeDay.has(code)) {
      const start = labelOf(code, "OUT");
      const name = start !== `${code} OUT` ? start : names.get(code);
      return name ? `${name} – koniec` : known;
    }
    return (direction === "OUT" ? names.get(code) : undefined) ?? known;
  };
}
