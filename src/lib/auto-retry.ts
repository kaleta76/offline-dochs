import { useEffect, useRef } from "react";

/**
 * Opakuje `run`, kým platí `active`, s rastúcim odstupom: najprv `minMs`, potom vždy dvojnásobok až po `maxMs`.
 * Pokus sa naplánuje po každom neúspešnom pokuse: `attempt` je hodnota, ktorá sa po každom neúspechu zmení
 * (napríklad počet chýb dopytu). Pokusy sa tak neprekrývajú a nezávisia od toho, či sa medzistav „načítava sa“ stihol
 * vykresliť (zlyhanie môže prísť v priebehu milisekúnd). Keď `active` prestane platiť, odstup sa vráti na začiatok.
 *
 * Použitie: po návrate siete býva spojenie chvíľu nepoužiteľné (Wi-Fi je pripojené, ale chýba ešte trasa alebo DNS),
 * takže obnovenie pri udalosti "online" zlyhá aj so svojimi opakovaniami a ďalšie by už nenastalo.
 */
export function useAutoRetry(
  active: boolean,
  attempt: number,
  run: () => void,
  minMs = 3000,
  maxMs = 60000,
): void {
  const delay = useRef(minMs);
  const runRef = useRef(run);
  useEffect(() => {
    runRef.current = run;
  }, [run]);
  useEffect(() => {
    if (!active) {
      delay.current = minMs;
      return;
    }
    const timer = setTimeout(() => {
      delay.current = Math.min(delay.current * 2, maxMs);
      runRef.current();
    }, delay.current);
    return () => clearTimeout(timer);
  }, [active, attempt, minMs, maxMs]);
}
