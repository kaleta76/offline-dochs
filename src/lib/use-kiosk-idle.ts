// Samozatvorenie obrazoviek kiosku, ktoré si držia vlastný stav (Môj mesiac a žiadosti): bez dotyku po `idleMs` (alebo po `resultMs`,
// keď je na obrazovke výsledok) zavolá `onExit`, aby ďalší človek nezačal pod cudzím číslom. Počas volania servera neodpočítava.
import { useCallback, useEffect, useRef, useState } from "react";

export function useKioskIdle(opts: {
  onExit: () => void;
  idleMs: number;
  resultMs: number;
  /** Počas volania servera sa odpočet zastaví. */
  busy: boolean;
  /** Na obrazovke je výsledok: použije sa kratší `resultMs`. */
  showingResult: boolean;
  /** Vypnutý odpočet (obrazovku práve prevzala vnorená obrazovka s vlastným odpočtom). */
  enabled?: boolean;
}): { touch: () => void } {
  const { idleMs, resultMs, busy, showingResult, enabled = true } = opts;
  const exitRef = useRef(opts.onExit);
  useEffect(() => {
    exitRef.current = opts.onExit;
  }, [opts.onExit]);
  const [touched, setTouched] = useState(0);
  useEffect(() => {
    if (busy || !enabled) return;
    const t = setTimeout(() => exitRef.current(), showingResult ? resultMs : idleMs);
    return () => clearTimeout(t);
  }, [touched, busy, enabled, showingResult, idleMs, resultMs]);
  const touch = useCallback(() => setTouched((n) => n + 1), []);
  // Dotyk kdekoľvek na obrazovke je činnosť, nielen ťuknutie na tlačidlo: kto číta dlhý zoznam, nesmie o obrazovku prísť.
  useEffect(() => {
    if (!enabled) return;
    window.addEventListener("pointerdown", touch, true);
    return () => window.removeEventListener("pointerdown", touch, true);
  }, [enabled, touch]);
  return { touch };
}
