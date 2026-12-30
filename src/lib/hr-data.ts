// Údaje z HR Accessu v mesiaci zamestnanca a prijatie súboru dochs_closures.json (kontrakt 1.12.0, migrácie 0040, 0045, 0046 a 0052).
//  * Mesiac uzavretý v HR má čísla z HR; aplikácia ich neprepočítava, len zobrazí.
//  * Razenia z klienta v Accesse (`punches`) aplikácia sama nemá: ukážu sa so značkou a zarátajú do orientačného výpočtu.
//  * Za deň, ku ktorému HR poslalo neprítomnosť, platí HR a celodenné razenia z aplikácie sa v ten deň nepočítajú.
//  * Deň, ktorý HR ručne upravila (`hr_days`), sa ukáže a počíta presne tak, ako platí v HR, bez ohľadu na pôvod razení.
//  * Príkazy na nadčas (`overtime_orders`): s príkazom sa nadčas neorezáva oknom práce, bez neho je to bežná práca. `orders_at` je čas súboru z HR.
// Súbor kontroluje a zapisuje len databáza (import_hr_data); tu je iba čítanie jej odpovedí.
import { z } from "zod";
import { supabase } from "@/integrations/supabase/client";
import { moveOvertime, recognisedOvertime, type DayResult } from "./engine";
import { isMissingFunction } from "./rpc-helpers";

const min = z.number().int();
const daySchema = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
/** Kľúč `hr` v odpovedi `settings_for_month` a `kiosk_month_settings`; starší server ho neposiela. */
export const hrMonthSchema = z.object({
  closure: z
    .object({
      changed_at: z.string(),
      report_code: z.string().nullable(),
      worked_min: min,
      expected_min: min,
      balance_min: min,
      days: z
        .array(z.object({ day: min, worked_min: min, expected_min: min, balance_min: min }))
        .nullable(),
      outside: z.array(z.number()),
    })
    .nullable(),
  /** Server bez migrácie 0045 kľúč neposiela. */
  punches: z
    .array(
      z.object({
        at: z.string(),
        code: z.string(),
        direction: z.enum(["IN", "OUT"]),
        /** Žiadosť o zneplatnenie; null = nie je. Server bez migrácie 0052 kľúč neposiela a žiadosť neprijme. */
        void: z.enum(["pending", "approved"]).nullish(),
      }),
    )
    .optional(),
  /** Dni s platným príkazom na nadčas a čas súboru, ktorý ich niesol (null = HR ich za tento mesiac ešte neposlalo). Server bez 0046 kľúče neposiela. */
  overtime_orders: z.array(daySchema).optional(),
  orders_at: z
    .string()
    .regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/)
    .nullish(),
  /** Dni ručne upravené v HR. Server bez migrácie 0052 kľúč neposiela. */
  hr_days: z
    .array(
      z.object({
        day: daySchema,
        worked_min: min,
        expected_min: min,
        balance_min: min,
        overtime_min: min,
        punches: z.array(
          z.object({
            time: z.string().regex(/^\d{2}:\d{2}$/),
            interruption: min,
            phase: z.enum(["START", "END"]),
            origin: z.enum(["TERMINAL", "CLIENT", "HR"]),
            /** Razenie aplikácie alebo kiosku, z ktorého pochádza; null = aplikácia ho nemá. */
            punch_id: min.nullable(),
          }),
        ),
        /** Razenia aplikácie a kiosku, ktoré HR v tento deň zrušila alebo opravila. */
        rejected: z.array(min),
      }),
    )
    .optional(),
  absences: z.array(
    z.object({
      day: daySchema,
      items: z.array(z.object({ interruption: min, minutes: min })),
    }),
  ),
});
export type HrEditedDay = NonNullable<z.infer<typeof hrMonthSchema>["hr_days"]>[number];
export type HrMonth = z.infer<typeof hrMonthSchema>;

/** Neprítomnosť z HR v riadku dňa; prázdny zoznam = HR neprítomnosť z aplikácie neuznalo. */
export interface HrDayItem {
  /** kód terminálu (LEAVE, SICK, …), alebo `#číslo`, keď ho druh nemá */
  code: string;
  label: string;
  minutes: number;
}

const namesSchema = z.array(z.looseObject({ code: z.number(), name: z.string() })).catch([]);
const mapSchema = z.array(z.looseObject({ code: z.string(), interruption: z.number() })).catch([]);

/** Číslo prerušenia z HR -> kód a názov podľa konfigurácie platnej pre mesiac. */
export function hrItemNames(
  config: Record<string, unknown>,
): (n: number) => { code: string; label: string } {
  const names = new Map(namesSchema.parse(config["interruptions"]).map((i) => [i.code, i.name]));
  const codes = new Map(
    mapSchema.parse(config["terminal_code_map"]).map((m) => [m.interruption, m.code]),
  );
  return (n) => ({ code: codes.get(n) ?? `#${n}`, label: names.get(n) ?? `Prerušenie č. ${n}` });
}

/**
 * Deň s neprítomnosťou z HR. `rest` je deň vypočítaný bez celodenných razení z aplikácie. Neprítomnosť na celý fond je celý deň
 * (rovnako ako celodenné razenie), kratšia sa pripočíta k ostatnému.
 */
export function applyHrAbsence(rest: DayResult, items: readonly HrDayItem[]): DayResult {
  const sum = items.reduce((a, i) => a + i.minutes, 0);
  if (sum === 0) return rest;
  const whole = sum >= rest.expectedMin;
  const byCode: Record<string, number> = whole ? {} : { ...rest.byCode };
  for (const i of items) if (i.minutes > 0) byCode[i.code] = (byCode[i.code] ?? 0) + i.minutes;
  if (whole)
    return {
      ...rest,
      workMin: 0,
      privMin: 0,
      breakMin: 0,
      creditMin: sum,
      totalMin: sum,
      balanceMin: sum - rest.expectedMin,
      byCode,
      open: false,
      anomalies: [],
      windowNote: null,
      overtime: false,
      overtimeOrderedMin: 0,
      overtimeMin: 0,
    };
  // Neprítomnosť dopĺňa fond, preto sa z nariadeného času uzná o to viac nadčasu (rovnako ako v HR).
  const before = rest.overtimeMin ?? 0;
  const overtimeMin = recognisedOvertime(
    rest.totalMin + before + sum,
    rest.expectedMin,
    rest.overtimeOrderedMin ?? 0,
  );
  const more = overtimeMin - before;
  moveOvertime(byCode, rest.overtimeCode ?? "", more);
  return {
    ...rest,
    workMin: rest.workMin - more,
    creditMin: rest.creditMin + sum,
    totalMin: rest.totalMin + sum - more,
    balanceMin: rest.balanceMin + sum - more,
    byCode,
    overtimeMin,
  };
}

/** Deň upravený v HR: čísla sú z HR, z výpočtu aplikácie neostane nič. Rozdelenie na prácu a dopočet je podľa neprítomnosti z HR. */
export function applyHrDay(
  r: DayResult,
  d: HrEditedDay,
  items: readonly HrDayItem[],
  overtimeCode: string,
): DayResult {
  const credit = Math.min(
    d.worked_min,
    items.reduce((a, i) => a + i.minutes, 0),
  );
  const byCode: Record<string, number> = {};
  for (const i of items) if (i.minutes > 0) byCode[i.code] = (byCode[i.code] ?? 0) + i.minutes;
  if (d.overtime_min > 0) byCode[overtimeCode] = d.overtime_min;
  return {
    ...r,
    workMin: d.worked_min - credit,
    creditMin: credit,
    privMin: 0,
    breakMin: 0,
    totalMin: d.worked_min,
    expectedMin: d.expected_min,
    balanceMin: d.balance_min,
    byCode,
    open: false,
    anomalies: [],
    unconfirmed: null,
    windowNote: null,
    overtime: d.overtime_min > 0,
    overtimeOrderedMin: d.overtime_min,
    overtimeMin: d.overtime_min,
  };
}

interface MonthNumbers {
  days: (DayResult & { date: Date })[];
  totals: { work: number; credit: number; total: number; expected: number; balance: number };
}
/**
 * Mesiac uzavretý v HR: čísla dní a súčty z HR. Rozdelenie na prácu a dopočet HR neposiela, preto ho obrazovky v takom mesiaci
 * neukazujú. Súbor bez čísel po dňoch (kontrakt 1.6.0) zmení len súčty.
 */
export function applyHrClosure<T extends MonthNumbers>(
  m: T,
  c: NonNullable<HrMonth["closure"]>,
): T {
  const byDay = c.days && new Map(c.days.map((d) => [d.day, d]));
  return {
    ...m,
    days: m.days.map((d) => {
      const quiet = {
        ...d,
        open: false,
        anomalies: [],
        unconfirmed: null,
        windowNote: null,
        overtime: false,
        overtimeMin: 0,
        overtimeNote: null,
      };
      if (!byDay) return quiet;
      const x = byDay.get(d.date.getDate());
      return {
        ...quiet,
        workMin: x?.worked_min ?? 0,
        creditMin: 0,
        privMin: 0,
        breakMin: 0,
        totalMin: x?.worked_min ?? 0,
        expectedMin: x?.expected_min ?? 0,
        balanceMin: x?.balance_min ?? 0,
      };
    }),
    totals: {
      work: c.worked_min,
      credit: 0,
      total: c.worked_min,
      expected: c.expected_min,
      balance: c.balance_min,
    },
  };
}

// --- prijatie súboru v Správe -------------------------------------------------------------------
export const HR_MAX_FILE_BYTES = 20_000_000;

export const hrImportSchema = z.object({
  status: z.enum(["preview", "imported"]),
  version: z.string(),
  closed: min,
  reopened: min,
  closures_unchanged: min,
  outside: min,
  absences: z
    .object({
      from: z.string(),
      to: z.string(),
      older: z.boolean(),
      new: min,
      changed: min,
      removed: min,
      total: min,
    })
    .nullable(),
  client_punches: z
    .object({
      from: z.string(),
      to: z.string(),
      older: z.boolean(),
      new: min,
      removed: min,
      total: min,
    })
    .nullish(),
  overtime_orders: z
    .object({
      from: z.string(),
      to: z.string(),
      older: z.boolean(),
      /** Novší súbor než posledný prijatý: prijatie obnoví čas údajov aj bez zmeny príkazov. */
      fresh: z.boolean(),
      new: min,
      removed: min,
      total: min,
    })
    .nullish(),
  hr_days: z
    .object({
      from: z.string(),
      to: z.string(),
      older: z.boolean(),
      new: min,
      changed: min,
      removed: min,
      total: min,
    })
    .nullish(),
  unknown_count: min,
  unknown: z.array(z.string()),
});
export type HrImportResult = z.infer<typeof hrImportSchema>;

export interface HrImportClient {
  rpc(
    fn: string,
    args: Record<string, unknown>,
  ): PromiseLike<{ data: unknown; error: { message: string; code?: string | null } | null }>;
}

/** Text súboru -> dokument; nič iné než tvar súboru sa tu neposudzuje. */
export function parseHrFile(text: string): { doc: Record<string, unknown> } | { error: string } {
  let doc: unknown;
  try {
    doc = JSON.parse(text.replace(/^\uFEFF/, ""));
  } catch {
    return { error: "Súbor sa nedá prečítať. Vyberte dochs_closures.json z HR Accessu." };
  }
  if (typeof doc !== "object" || doc === null || !("closures_version" in doc))
    return {
      error:
        "Toto nie je súbor údajov z HR. Vyberte dochs_closures.json (karta 7, Údaje pre aplikáciu).",
    };
  return { doc: doc as Record<string, unknown> };
}

export async function importHrData(
  doc: unknown,
  dryRun: boolean,
  client: HrImportClient = supabase as unknown as HrImportClient,
): Promise<HrImportResult> {
  const { data, error } = await client.rpc("import_hr_data", { _doc: doc, _dry_run: dryRun });
  if (error) {
    if (isMissingFunction(error))
      throw new Error("Databáza ešte nevie prijať údaje z HR. Najprv treba spustiť migráciu 0040.");
    throw new Error(error.message);
  }
  const parsed = hrImportSchema.safeParse(data);
  if (!parsed.success)
    throw new Error("Neočakávaná odpoveď databázy, nič sa nepovažuje za zapísané.");
  return parsed.data;
}
