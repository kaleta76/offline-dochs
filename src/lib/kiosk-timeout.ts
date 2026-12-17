// Časový limit na volania kiosku na server.
//
// Prečo: ak Wi-Fi drží, ale za ňou nič nejde (napríklad ALIX stratí uplink alebo tunel k serveru nebeží a pakety sa len zahadzujú),
// požiadavka nevráti ani chybu, ani odpoveď, kým ju neukončí prehliadač (to môžu byť minúty). Počas toho kiosk nezobrazí pruh „Server je
// nedostupný“, obrazovka PIN-u čaká a fronta razení stojí na jednej visiacej položke. S limitom sa takéto volanie skončí ako bežná
// chyba spojenia: kiosk prejde na prácu z lokálnej kópie, PIN sa zapečatí a fronta ide ďalej.
//
// Opakovanie je bezpečné: razenia, PIN-y aj žiadosti majú `client_uuid`, takže server po opakovaní nič nezdvojí ani znova nespočíta
// (pozri migrácie 0024, 0027 a 0028). Volanie, ktoré server stihol spracovať tesne pred limitom, sa preto len zopakuje.

/** Limit jedného volania kiosku. Posielajú sa len malé dávky údajov (odtlačok, kód, čas), nie súbory. */
export const KIOSK_CALL_TIMEOUT_MS = 15_000;

/** Server neodpovedal v limite. Text je zámerne zhodný so vzorom „časový limit“ v `classifySyncError` (chyba prenosu). */
export class KioskTimeoutError extends Error {
  constructor(ms: number) {
    super(`Server neodpovedal do ${Math.round(ms / 1000)} s (časový limit).`);
    this.name = "KioskTimeoutError";
  }
}

/**
 * Spustí `run` s limitom. Po uplynutí limitu sa signál zruší (ak ho `run` vie použiť na prerušenie dopytu) a výsledok je chyba
 * `KioskTimeoutError`, aj keby `run` signál ignoroval. Neskorý výsledok sa zahodí a nespôsobí nespracovanú výnimku.
 */
export function withKioskTimeout<T>(
  run: (signal: AbortSignal) => PromiseLike<T>,
  ms: number = KIOSK_CALL_TIMEOUT_MS,
): Promise<T> {
  return new Promise<T>((resolve, reject) => {
    const controller = new AbortController();
    const timer = setTimeout(() => {
      controller.abort();
      reject(new KioskTimeoutError(ms));
    }, ms);
    let started: PromiseLike<T>;
    try {
      started = run(controller.signal);
    } catch (e) {
      clearTimeout(timer);
      reject(e);
      return;
    }
    Promise.resolve(started).then(
      (value) => {
        clearTimeout(timer);
        resolve(value);
      },
      (error) => {
        clearTimeout(timer);
        reject(error);
      },
    );
  });
}
