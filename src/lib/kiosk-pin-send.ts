// Odoslanie PIN-u z fronty kiosku na dodatočné overenie (migrácia 0028): zavolá serverovú funkciu aplikácie, ktorá dávku
// rozpečatí a zavolá databázu. Výsledok `accepted` znamená len „spracované“: z neho sa nedá poznať, či PIN sedel.
// Chyba spojenia (výnimka) je „skús neskôr“, nikdy nie trvalé odmietnutie. Hlásenie o chybe nenesie kľúč ani zapečatenú dávku.
import type { KioskCall } from "./kiosk-api";
import { OFFLINE_PIN_OUTCOMES, type OfflinePinOutcome } from "./kiosk-offline-pin";
import { withKioskTimeout } from "./kiosk-timeout";
import { classifySyncError } from "./sync-error";

export interface KioskPinSendInput {
  sealed: string;
  code: string;
  direction: "IN" | "OUT";
  clientUuid: string;
  clientTime: string;
}

export type KioskPinSender = (
  key: string,
  input: KioskPinSendInput,
) => Promise<KioskCall<OfflinePinOutcome>>;

export const sendKioskPin: KioskPinSender = async (key, input) => {
  try {
    // Načítanie až pri odosielaní: kým kiosk nemá spojenie, serverová funkcia sa nepotrebuje.
    const { kioskOfflinePinPunch } = await import("./kiosk-offline-pin.functions");
    // Bez limitu by jedno visiace spojenie zastavilo celú frontu; po limite sa položka zopakuje (server je voči opakovaniu bezpečný).
    const res = await withKioskTimeout(() => kioskOfflinePinPunch({ data: { key, ...input } }));
    const result: unknown = res?.result;
    if (
      typeof result !== "string" ||
      !(OFFLINE_PIN_OUTCOMES as readonly string[]).includes(result)
    ) {
      return {
        ok: false,
        error: { kind: "bad_response", message: "Neočakávaná odpoveď servera.", code: null },
      };
    }
    return { ok: true, value: result as OfflinePinOutcome };
  } catch (e) {
    // Text chyby môže pochádzať od servera alebo siete; zo zámerne všeobecných správ sa nič nevynecháva, ale kľúč sa nikdy nepridáva.
    const message = e instanceof Error ? e.message : "Spojenie so serverom zlyhalo.";
    return { ok: false, error: { kind: classifySyncError(e), message, code: null } };
  }
};
