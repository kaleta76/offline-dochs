import { labelOf } from "./month";
import type { TerminalConfig } from "./terminal-actions";

/**
 * Názov razenia pre zobrazenie: najprv pevné názvy aplikácie (Príchod, Lekár, …), potom názov kódu z konfigurácie
 * z Accessu (kódy, ktoré aplikácia nepozná, napr. Školenie), inak surový kód ako doteraz. Názvy sú len pre odchod s dôvodom
 * (OUT); návrat z prerušenia je vždy Príchod.
 */
export function punchLabeler(
  config: Pick<TerminalConfig, "names"> | null | undefined,
): (code: string, direction: string) => string {
  const names = new Map((config?.names ?? []).map((n) => [n.code, n.label]));
  return (code, direction) => {
    const known = labelOf(code, direction);
    if (known !== `${code} ${direction}`) return known;
    return (direction === "OUT" ? names.get(code) : undefined) ?? known;
  };
}
