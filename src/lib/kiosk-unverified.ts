import type { KioskUnverifiedActResult } from "@/lib/kiosk-api";

// Texty a pomocné funkcie obrazovky „Nepotvrdené razenia“ na kiosku (migrácia 0028).

/** Po akej dobe bez dotyku sa obrazovka sama zatvorí. */
export const UNVERIFIED_IDLE_MS = 45_000;

export const MSG_UNVERIFIED: Record<KioskUnverifiedActResult, string> = {
  ok: "Hotovo.",
  duplicate: "Hotovo (takú žiadosť už máte odoslanú).",
  not_valid: "Prihlásenie vypršalo. Priložte kartu alebo sa prihláste znova.",
  not_found: "Toto razenie už nie je v zozname.",
  bad_request: "Požiadavku sa nepodarilo spracovať. Obráťte sa na správcu.",
  closed_month: "Mesiac je uzavretý. Obráťte sa na správcu.",
  bad_time: "Razenie je príliš staré. Obráťte sa na správcu.",
  too_many: "Príliš veľa žiadostí naraz. Skúste neskôr alebo sa obráťte na správcu.",
};

/** Čas razenia pre obrazovku (miestny čas kiosku): „17. 12. 06:45“. */
export const whenText = (iso: string): string => {
  const d = new Date(iso);
  return `${d.toLocaleDateString("sk-SK", { day: "numeric", month: "numeric" })} ${d.toLocaleTimeString(
    "sk-SK",
    { hour: "2-digit", minute: "2-digit" },
  )}`;
};
