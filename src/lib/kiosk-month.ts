// Pomocné hodnoty obrazoviek „Môj mesiac“ a žiadostí zamestnanca na kiosku (migrácia 0031).
// Výpočet mesiaca je ten istý ako v aplikácii (`buildMonth` v month.ts nad `computeDay` z engine.ts); tu je len skladanie vstupov
// z odpovede servera, súhrn pre obrazovku a texty.
import type { KioskMonthData, KioskCorrectionResult, KioskVoidResult } from "./kiosk-api";
import { buildMonth, dayKey, type DayRow } from "./month";
import { punchLabeler } from "./punch-labels";
import { DEFAULT_TERMINAL_ACTIONS, type TerminalConfig } from "./terminal-actions";

/** Po akej dobe bez dotyku sa obrazovka „Môj mesiac“ a žiadosti samy zatvoria. */
export const KIOSK_MONTH_IDLE_MS = 60_000;
/** Ako dlho ostane hlásenie o výsledku žiadosti, kým sa obrazovka sama zatvorí. */
export const KIOSK_REQUEST_RESULT_MS = 12_000;

/** Najstaršie razenie, ktoré sa dá z kiosku zneplatniť, a najstarší čas opravy (server drží to isté: 14 dní). */
export const KIOSK_REQUEST_MAX_DAYS = 14;

/**
 * Názov razenia na obrazovke kiosku: ako v aplikácii, potom názov kódu z konfigurácie z Accessu, potom názov tlačidla z pevného menu
 * (ERRAND), inak surový kód. Bez konfigurácie (`null`) sa správa ako doteraz.
 */
export function kioskPunchLabeler(
  config: Parameters<typeof punchLabeler>[0],
): (code: string, direction: string) => string {
  const byConfig = punchLabeler(config);
  return (code, direction) => {
    const label = byConfig(code, direction);
    if (label !== `${code} ${direction}`) return label;
    const own = DEFAULT_TERMINAL_ACTIONS.find((a) => a.code === code && a.dir === direction);
    return own ? own.label : label;
  };
}

/** Názov razenia bez konfigurácie z Accessu (pevné názvy). */
export const punchLabel = kioskPunchLabeler(null);

/** Dôvody zo zoznamu (zamestnanec na kiosku nepíše text). Server berie 3 až 500 znakov a text ukáže vedúcemu pri rozhodovaní. */
export const CORRECTION_REASONS = [
  "Zabudol som raziť",
  "Čítačka alebo kiosk nefungoval",
  "Bol som mimo pracoviska",
  "Dohodnuté s vedúcim",
  "Iný dôvod, vysvetlím vedúcemu",
] as const;

export const VOID_REASONS = [
  "Razil som omylom",
  "Dvojité razenie",
  "Vybral som zlé tlačidlo",
  "Iný dôvod, vysvetlím vedúcemu",
] as const;

/** Súhrn mesiaca pre obrazovku (minúty). */
export interface KioskMonthSummary {
  /** Fond celého mesiaca (aj dní, ktoré ešte nenastali). */
  fundMin: number;
  /** Odpracované a započítané (práca a započítané prerušenia). */
  workedMin: number;
  /** Saldo ako v aplikácii (dnešný deň sa počíta s plným fondom, kým nie je odpracovaný). */
  balanceMin: number;
  /** Koľko do fondu mesiaca ešte chýba (nikdy záporné). */
  leftMin: number;
}

export type KioskMonthView = ReturnType<typeof kioskMonthView>;

export function kioskMonthView(raw: KioskMonthData, now: Date) {
  const month = buildMonth({
    year: raw.year,
    month: raw.monthNumber,
    punches: raw.punches,
    settings: raw.settings,
    plan: raw.plan,
    pendingVoid: new Set(raw.pendingVoids),
    profileFund: raw.dailyFund,
    profile: null,
    now,
  });
  const fundMin = month.totals.expected + month.remainingMin;
  const summary: KioskMonthSummary = {
    fundMin,
    workedMin: month.totals.total,
    balanceMin: month.totals.balance,
    leftMin: Math.max(0, fundMin - month.totals.total - month.plannedMin),
  };
  return { ...month, summary, closed: month.closedAt !== null || month.hrClosed !== null };
}

/** Razenie, ktoré sa dá z kiosku zneplatniť: nie je zneplatnené, nečaká na zneplatnenie, mesiac nie je uzavretý a nie je staré. */
export function canVoidOnKiosk(
  p: DayRow["punches"][number],
  closed: boolean,
  now: Date,
  /** Dni od polnoci dňa razenia; 14 dní dozadu ako server. */
  maxDays = KIOSK_REQUEST_MAX_DAYS,
): boolean {
  if (closed || p.voided || p.voidPending || p.client || p.hr || p.replaced) return false;
  return now.getTime() - p.time.getTime() <= maxDays * 24 * 60 * 60 * 1000;
}

/** Dni mesiaca, ktoré majú čo ukázať: s razením, nepotvrdené alebo nedokončené, a dnešok. Ostatné (voľné dni) sa v zozname vynechajú. */
export function daysToShow(days: readonly DayRow[], now: Date): DayRow[] {
  const today = dayKey(now);
  return days.filter((d) => !d.future && (d.punches.length > 0 || !!d.hr || d.key === today));
}

export const MSG_MONTH_MISSING =
  "Táto časť ešte nie je na serveri sprístupnená. Razenie funguje ako doteraz.";
export const MSG_NET = "Spojenie so serverom zlyhalo. Skúste znova.";
export const MSG_BAD_RESPONSE =
  "Server vrátil odpoveď, ktorej kiosk nerozumie. Obráťte sa na správcu.";
export const MSG_EXPIRED = "Prihlásenie vypršalo. Priložte kartu alebo sa prihláste znova.";

export const MSG_CORRECTION: Record<KioskCorrectionResult, string> = {
  ok: "Žiadosť je odoslaná. Opravu schváli vedúci.",
  duplicate: "Takúto žiadosť už máte odoslanú. Čaká na vedúceho.",
  not_valid: MSG_EXPIRED,
  bad_request: "Žiadosť sa nepodarilo spracovať. Obráťte sa na správcu.",
  bad_code: "Tento druh prerušenia sa takto doplniť nedá. Obráťte sa na správcu.",
  bad_time:
    "Tento čas sa takto doplniť nedá (je v budúcnosti, príliš dávno alebo nie je v jeden deň). Obráťte sa na správcu.",
  closed_month: "Mesiac je uzavretý. Obráťte sa na správcu.",
  too_many: "Príliš veľa žiadostí naraz. Skúste neskôr alebo sa obráťte na správcu.",
};

export const MSG_VOID: Record<KioskVoidResult, string> = {
  ok: "Žiadosť je odoslaná. Zneplatnenie schváli vedúci, dovtedy sa razenie počíta.",
  duplicate: "Na toto razenie už žiadosť máte. Čaká na vedúceho.",
  not_valid: MSG_EXPIRED,
  not_found: "Razenie sa nenašlo. Obnovte mesiac a skúste znova.",
  already_voided: "Toto razenie je už zneplatnené.",
  closed_month: "Mesiac je uzavretý. Obráťte sa na správcu.",
  too_old: "Razenie je staršie ako 14 dní. Obráťte sa na vedúceho.",
  bad_request: "Žiadosť sa nepodarilo spracovať. Obráťte sa na správcu.",
  too_many: "Príliš veľa žiadostí naraz. Skúste neskôr alebo sa obráťte na správcu.",
};

export const CORRECTION_SUCCESS = new Set<KioskCorrectionResult>(["ok", "duplicate"]);
export const VOID_SUCCESS = new Set<KioskVoidResult>(["ok", "duplicate", "already_voided"]);
