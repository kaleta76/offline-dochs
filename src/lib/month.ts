import { supabase } from "@/integrations/supabase/client";
import {
  computeDay,
  DEFAULT_INTERRUPTIONS,
  fmtMin,
  OVERTIME_MISSING,
  OVERTIME_ORDERED,
  OVERTIME_UNKNOWN,
  OVERTIME_NO,
  OVERTIME_WITHOUT_HR,
  type DayResult,
  type PunchLike,
  type Unconfirmed,
} from "./engine";
import {
  applyHrAbsence,
  applyHrClosure,
  applyHrDay,
  hrItemNames,
  type HrDayItem,
  type HrEditedDay,
} from "./hr-data";
import {
  applyStoredResult,
  engineInputs,
  loadSettingsForMonth,
  type MonthSettings,
} from "./settings-model";
import { asVerification, countUnverified, type DeviceVerification } from "./device-trace";
import { dayPlanInput, loadMonthPlan, type MonthPlan } from "./month-plan";

export interface DayRow extends DayResult {
  date: Date;
  key: string;
  holiday: string | null;
  weekend: boolean;
  /** všetky razenia dňa vrátane zneplatnených (tie sa do výpočtu nezapočítavajú); `verification` je len príznak, výpočet ho nepoužíva */
  punches: (PunchLike & {
    id: number;
    drift: number;
    source: string;
    voided: boolean;
    voidPending: boolean;
    verification: DeviceVerification;
    /** razenie zo žiadosti o neprítomnosť (0039) */
    absence?: boolean;
    /** celodenné razenie, ktoré v tento deň nahradil údaj z HR */
    replaced?: boolean;
    /** HR razenie v uzavretom mesiaci nezarátalo */
    outside?: boolean;
    /** razenie z klienta v Accesse, prišlo z HR (0045); aplikácia ho len ukáže, zneplatniť ho môže len HR */
    client?: boolean;
    /** Razenie z klienta: čas presne z HR, ak server prijme žiadosť o zneplatnenie (0052). */
    clientAt?: string;
    /** Vedúci zneplatnenie razenia z klienta schválil, HR ho ešte neurobila. */
    voidApproved?: boolean;
    /** V dni upravenom v HR: razenie doplnila alebo opravila HR (0052). */
    hr?: boolean;
    /** Názov razenia z HR, ktoré nemá kód aplikácie. */
    label?: string;
    /** V dni upravenom v HR: razenie aplikácie, o ktorom HR ešte nevie; do dňa sa neráta. */
    waiting?: boolean;
  })[];
  /** Neprítomnosť z HR (0040); prázdny zoznam = HR neprítomnosť neuznalo; null = HR k dňu nič neposlalo. */
  hr?: HrDayItem[] | null;
  /** Deň ručne upravila HR (0052): razenia aj čísla sú z HR, žiadosti sa neprijímajú. */
  hrEdited?: boolean;
  future: boolean;
}

export const dayKey = (d: Date) =>
  `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;

/** Razenie tak, ako ho vráti databáza (tabuľka `punches` pre prihláseného, funkcia `kiosk_month` pre kiosk). */
export interface RawPunch {
  id: number;
  code: string;
  direction: "IN" | "OUT";
  /** ISO 8601 */
  clientTime: string;
  driftMinutes: number;
  source: string;
  voided: boolean;
  deviceVerification: string | null;
  /** Razenie vzniklo zo žiadosti o neprítomnosť (0039): ruší sa v nej, nie zneplatnením jedného razenia. */
  absence?: boolean;
}

/** Všetko, čo mesačný výpočet potrebuje z databázy: výpočet sám (`buildMonth`) už nesiaha na sieť, takže ho zdieľa aplikácia aj kiosk. */
export interface MonthInputs<P = null> {
  year: number;
  month: number;
  punches: readonly RawPunch[];
  settings: MonthSettings;
  /** Plán z Accessu; null = plán nie je (alebo mesiac patrí terminálu). */
  plan: MonthPlan | null;
  /** Id razení, na ktoré čaká žiadosť o zneplatnenie. */
  pendingVoid: ReadonlySet<number>;
  /** Denný fond zamestnanca z profilu (hodiny); null/undefined = nie je. */
  profileFund: number | string | null | undefined;
  /** Prenáša sa do výsledku bez zmeny (aplikácia ním drží riadok profilu). */
  profile: P;
  /** Okamih „teraz“ (budúce dni majú nulové saldo); v testoch pevný. */
  now: Date;
}

export async function loadMonth(userId: string, year: number, month: number) {
  const from = new Date(year, month - 1, 1);
  const to = new Date(year, month, 1);
  // Nastavenia výpočtu prídu jedinou cestou (settings-model.ts): verzia platná pre mesiac, pri uzavretom mesiaci zamestnanca verzia
  // pripnutá pri uzávierke a jej snímka. Sviatky, pravidlá aj uzávierka sú v tej istej odpovedi.
  const [punches, settings, profile] = await Promise.all([
    supabase
      .from("punches")
      .select(
        "id, code, direction, client_time, drift_minutes, source, voided_at, device_verification, device",
      )
      .eq("user_id", userId)
      .gte("client_time", from.toISOString())
      .lt("client_time", to.toISOString())
      .order("client_time")
      .order("id"),
    loadSettingsForMonth({ y: year, m: month }, userId),
    supabase
      .from("profiles")
      .select("id, department, sap_id, daily_fund")
      .eq("id", userId)
      .maybeSingle(),
  ]);
  const err = punches.error ?? profile.error;
  if (err) throw err;
  // Mesiac z Accessu sa počíta podľa plánu z Accessu (len čítanie, etapa 3); terminálový mesiac plán nepoužíva a nič sa nevolá.
  // Plán sa číta z tej istej verzie ako nastavenia (pri uzavretom mesiaci z pripnutej verzie). Bez plánu: dni „nepotvrdené“.
  const planPromise = settings.ownedByAccess
    ? loadMonthPlan({ y: year, m: month }, userId)
    : Promise.resolve(null);
  // čakajúce žiadosti o zneplatnenie (razenie sa ešte počíta, ale v zozname je označené)
  const pendingVoid = new Set<number>();
  const punchIds = (punches.data ?? []).filter((p) => !p.voided_at).map((p) => p.id);
  if (punchIds.length > 0) {
    const { data: pend, error: pendError } = await supabase
      .from("punch_void_requests")
      .select("punch_id")
      .eq("status", "pending")
      .in("punch_id", punchIds);
    if (pendError) throw pendError;
    for (const r of pend ?? []) pendingVoid.add(r.punch_id);
  }
  const plan = await planPromise;
  return buildMonth({
    year,
    month,
    punches: (punches.data ?? []).map((p) => ({
      id: p.id,
      code: p.code,
      direction: p.direction as "IN" | "OUT",
      clientTime: p.client_time,
      driftMinutes: p.drift_minutes,
      source: p.source,
      voided: !!p.voided_at,
      deviceVerification: p.device_verification,
      absence: p.device?.startsWith("neprítomnosť ") === true,
    })),
    settings,
    plan,
    pendingVoid,
    profileFund: profile.data?.daily_fund,
    profile: profile.data,
    now: new Date(),
  });
}

/**
 * Mesiac zamestnanca zo vstupov: jediné miesto, kde sa z razení, nastavení a plánu skladá výkaz (výpočet dňa robí `computeDay` v engine.ts).
 * Čistá funkcia bez siete: tú istú používa aplikácia (`loadMonth`) aj kiosk (`kiosk_month`), takže čísla sú na oboch miestach rovnaké.
 */
export function buildMonth<P>(i: MonthInputs<P>) {
  const { year, month, settings, plan, pendingVoid, now } = i;
  const from = new Date(year, month - 1, 1);
  const to = new Date(year, month, 1);
  const s = engineInputs(settings.config);
  const closure = settings.closure;
  // Uzavretý mesiac drží denný fond z uzávierky; neskoršia zmena fondu zamestnanca ho nezmení.
  const fund = Number(closure?.dailyFund ?? i.profileFund ?? s.fundHours);
  const hol = s.holidays;
  const days: DayRow[] = [];
  const nameOf = hrItemNames(settings.config);
  const hrDays = new Map(
    (settings.hr?.absences ?? []).map((a) => [
      a.day,
      a.items.map((x): HrDayItem => ({ ...nameOf(x.interruption), minutes: x.minutes })),
    ]),
  );
  const hrClosure = settings.hr?.closure ?? null;
  const clientPunches = (settings.hr?.punches ?? []).map((p, n): DayRow["punches"][number] => ({
    id: -1 - n, // v aplikácii číslo nemá; záporné sa nemôže zhodovať so skutočným razením
    code: p.code,
    direction: p.direction,
    time: new Date(p.at),
    drift: 0,
    source: "client",
    voided: false,
    voidPending: p.void === "pending",
    verification: "verified",
    absence: false,
    replaced: false,
    outside: false,
    client: true,
    ...(p.void !== undefined ? { clientAt: p.at } : {}),
    voidApproved: p.void === "approved",
  }));
  const hrEdited = new Map((settings.hr?.hr_days ?? []).map((d) => [d.day, d]));
  const rejectedByHr = new Set([...hrEdited.values()].flatMap((d) => d.rejected));
  let hrPunchId = -1 - clientPunches.length;
  // Razenie, ktoré HR zrušila pri úprave dňa, nie je „mimo uzávierky“: HR o ňom vie.
  const outside = new Set((hrClosure?.outside ?? []).filter((id) => !rejectedByHr.has(id)));
  const appOrders = settings.appOrders ?? null;
  const orders = new Set(appOrders ?? settings.hr?.overtime_orders ?? []);
  const ordersAt = settings.hr?.orders_at ?? null;
  /** Mesiac patrí HR, alebo HR k nemu niečo poslalo. Inak ho počíta a uzatvára len aplikácia a o HR sa nepíše. */
  const usesHr = settings.ownedByAccess || !!settings.hr;
  /** Fond dní, ktoré ešte len prídu (v riadkoch majú nulu): zamestnanec vidí, koľko mu v mesiaci ešte zostáva. */
  let remainingMin = 0;
  /** Čas budúcich dní, ktorý je už pokrytý schválenou neprítomnosťou (dovolenka, PN): netreba ho odpracovať, ale ani ešte nie je odpracovaný. */
  let plannedMin = 0;
  // Dve razenia v tej istej minúte (Príchod a Nadčas) rozhodujú poradím: vždy podľa čísla razenia, ako databáza, kiosk a HR Access.
  const punches = [...i.punches].sort(
    (a, b) => new Date(a.clientTime).getTime() - new Date(b.clientTime).getTime() || a.id - b.id,
  );
  for (let d = new Date(from); d < to; d.setDate(d.getDate() + 1)) {
    const date = new Date(d);
    const key = dayKey(date);
    const own: DayRow["punches"] = punches
      .filter((p) => dayKey(new Date(p.clientTime)) === key)
      .map((p) => ({
        id: p.id,
        code: p.code,
        direction: p.direction,
        time: new Date(p.clientTime),
        drift: p.driftMinutes,
        source: p.source,
        voided: p.voided,
        voidPending: pendingVoid.has(p.id),
        verification: asVerification(p.deviceVerification),
        absence: p.absence === true,
        replaced: false,
        outside: outside.has(p.id),
      }));
    const edited = hrEdited.get(key);
    const fromHr = hrDays.get(key);
    const interruptions = s.interruptions ?? DEFAULT_INTERRUPTIONS;
    let other = clientPunches.filter((p) => dayKey(p.time) === key);
    if (edited) {
      const kept = new Set(edited.punches.map((p) => p.punch_id));
      for (const p of own) {
        p.replaced = !p.voided && edited.rejected.includes(p.id);
        p.waiting = !p.voided && !p.replaced && !kept.has(p.id);
      }
      const ownIds = new Set(own.map((p) => p.id));
      other = edited.punches
        .filter((p) => p.punch_id === null || !ownIds.has(p.punch_id))
        // celodenný druh ukáže neprítomnosť z HR, nie razenie
        .filter((p) => !fromHr || !interruptions.get(nameOf(p.interruption).code)?.fullDayOnly)
        .map((p) => ({
          ...hrPunch(p, nameOf),
          id: hrPunchId--,
          time: new Date(
            date.getFullYear(),
            date.getMonth(),
            date.getDate(),
            Number(p.time.slice(0, 2)),
            Number(p.time.slice(3)),
          ),
        }));
    }
    const ps = other.length
      ? [...own, ...other].sort((a, b) => a.time.getTime() - b.time.getTime())
      : own;
    const weekend = date.getDay() === 0 || date.getDay() === 6;
    const holiday = hol.get(key) ?? null;
    const future = date > now;
    // Mesiac z Accessu: fond, okno a režim dňa z plánu. Bez plánu (alebo s režimom, ktorý model nepozná) je deň nepotvrdený, nie tichý odhad.
    const fromPlan = plan ? dayPlanInput(plan, date.getDate(), s.regimes) : null;
    if (fromHr)
      for (const p of ps)
        if (!p.voided && interruptions.get(p.code)?.fullDayOnly === true) {
          p.replaced = true;
          p.waiting = false;
        }
    const computed = computeDay(
      {
        punches: ps.filter((p) => !p.voided && !p.replaced),
        fundHours: fund,
        isWorkday: !weekend && !holiday,
        overtimeOrder: orders.has(key),
        ...(fromPlan
          ? { plan: fromPlan.plan, regime: fromPlan.regime }
          : { planMissing: settings.ownedByAccess }),
      },
      s,
    );
    const r = edited
      ? applyHrDay(computed, edited, fromHr ?? [], nameOf(OVERTIME_NO).code)
      : fromHr
        ? applyHrAbsence(computed, fromHr)
        : computed;
    if (future) {
      remainingMin += r.expectedMin;
      plannedMin += Math.min(r.totalMin, r.expectedMin);
    }
    days.push({
      ...r,
      ...(future
        ? {
            balanceMin: 0,
            expectedMin: 0,
            workMin: 0,
            creditMin: 0,
            totalMin: 0,
            byCode: {},
          }
        : {}),
      date,
      key,
      holiday,
      weekend,
      punches: ps,
      future,
      hr: fromHr ?? null,
      hrEdited: !!edited,
      overtimeNote:
        r.overtime && !future
          ? edited
            ? overtimeText(true, true, r.overtimeMin)
            : usesHr || appOrders
              ? overtimeText(orders.has(key), !!appOrders || ordersAt !== null, r.overtimeMin)
              : OVERTIME_WITHOUT_HR
          : null,
    });
  }
  const sum = (k: keyof DayResult) => days.reduce((a, d) => a + (d[k] as number), 0);
  const byCode: Record<string, number> = {};
  days.forEach((d) =>
    Object.entries(d.byCode).forEach(([c, m]) => (byCode[c] = (byCode[c] ?? 0) + m)),
  );
  // Uzavretý mesiac sa neprepočítava: čísla dní a súčty sú z uloženého výsledku (snímky). Prepočet slúži len na kontrolu zhody.
  const stored = applyStoredResult(
    {
      days,
      totals: {
        work: sum("workMin"),
        credit: sum("creditMin"),
        total: sum("totalMin"),
        expected: sum("expectedMin"),
        balance: sum("balanceMin"),
      },
      byCode,
    },
    closure?.result ?? null,
  );
  // Mesiac uzavretý v HR má čísla z HR, aj keby bol uzavretý aj v aplikácii.
  const month_ = hrClosure ? applyHrClosure(stored, hrClosure) : stored;
  const overtimeCode = [...(s.interruptions ?? DEFAULT_INTERRUPTIONS)].find(
    ([, p]) => p.number === OVERTIME_NO,
  )?.[0];
  const maxDrift = settings.maxDriftMin;
  return {
    profile: i.profile,
    closedAt: closure?.closedAt ?? null,
    /** Mesiac uzavrelo HR: čísla sú z HR, nové žiadosti sa neprijímajú, razenia áno (`outsideCount` = HR ich nezarátalo). */
    hrClosed: hrClosure
      ? {
          changedAt: hrClosure.changed_at,
          reportCode: hrClosure.report_code,
          outsideCount: outside.size,
        }
      : null,
    maxDrift,
    /** Mesiac má označený nadčas: čas súboru z HR, podľa ktorého sú príkazy (null = HR ich ešte neposlalo); undefined = nadčas nie je. */
    ordersAt:
      usesHr && !appOrders && month_.days.some((d) => d.overtimeNote) ? ordersAt : undefined,
    /** false = mesiac bez HR Accessu: obrazovky nepíšu o uzávierke, príkazoch a údajoch z HR. */
    usesHr,
    days: month_.days,
    totals: month_.totals,
    byCode: month_.byCode,
    /** Uznaný nadčas s príkazom za mesiac; je mimo súčtov aj salda. Pri mesiaci z HR sa neuvádza. */
    overtimeMin: hrClosure ? 0 : (month_.byCode[overtimeCode ?? ""] ?? 0),
    /** Fond dní, ktoré ešte nenastali (0, keď je mesiac celý za nami); do súčtov a riadkov dní sa nezapočítava. */
    remainingMin,
    plannedMin,
    /** Verzia nastavení, podľa ktorej sa mesiac počíta, a komu mesiac patrí (Access alebo terminál). */
    settings: { version: settings.version, ownedByAccess: settings.ownedByAccess },
    /** Uzavretý mesiac: čísla sú z uloženého výsledku (fromSnapshot) a či s ním sedí kontrolný prepočet (matches; null = nedá sa porovnať). */
    snapshot: closure
      ? {
          fromSnapshot: month_.fromSnapshot,
          matches: month_.matches,
          punchesCount: closure.punchesCount,
        }
      : null,
    openDays: month_.days.filter((d) => d.open && !d.future && d.key !== dayKey(now)).length,
    /** Dni (bez budúcich), ktorých saldo sa nedá potvrdiť: bez plánu z Accessu alebo s kódom či výpočtom, ktoré model nepozná. */
    unconfirmedDays: month_.days.filter((d) => d.unconfirmed && !d.future).length,
    /** razenia z neschválených zariadení (započítavajú sa, kým ich vedúci nepotvrdí) */
    unverifiedCount: days.reduce((a, d) => a + countUnverified(d.punches), 0),
    driftCount: days.reduce(
      (a, d) =>
        a +
        d.punches.filter(
          (p) => !p.voided && p.source === "terminal" && Math.abs(p.drift) > maxDrift,
        ).length,
      0,
    ),
  };
}
/** Razenie dňa upraveného v HR ako riadok mesiaca (bez čísla a času). */
function hrPunch(
  p: HrEditedDay["punches"][number],
  nameOf: (n: number) => { code: string; label: string },
): Omit<DayRow["punches"][number], "id" | "time"> {
  const start = p.phase === "START";
  const work = p.interruption === 1;
  const name = nameOf(p.interruption);
  return {
    code: work ? "WORK" : name.code,
    direction: start === work ? "IN" : "OUT",
    label: work ? (start ? "Príchod" : "Odchod") : start ? name.label : `Návrat (${name.label})`,
    drift: 0,
    source: "hr",
    voided: false,
    voidPending: false,
    verification: "verified",
    absence: false,
    replaced: false,
    outside: false,
    ...(p.origin === "CLIENT" ? { client: true } : { hr: true }),
  };
}

export type MonthData = Awaited<ReturnType<typeof loadMonth>>;

export const UNCONFIRMED_TEXT: Record<Unconfirmed, string> = {
  no_plan:
    "Mesiac patrí Accessu, ale plán z Accessu sa pre tento deň nenačítal, číslo je orientačné.",
  unknown_calc:
    "Prerušenie má spôsob výpočtu, ktorý terminál nepozná, a nepočíta sa; saldo overí správca.",
  unknown_code: "Razenie s kódom, ktorý model nastavení nepozná, sa nepočíta; saldo overí správca.",
};

/** Text pri dni s označeným nadčasom. */
const overtimeText = (ordered: boolean, known: boolean, min: number | undefined) =>
  ordered
    ? `${OVERTIME_ORDERED}${min ? ` ${fmtMin(min)}` : ""}`
    : known
      ? OVERTIME_MISSING
      : OVERTIME_UNKNOWN;

/** Odkiaľ aplikácia vie o príkazoch na nadčas; null = v mesiaci nadčas nie je. */
export function ordersInfo(ordersAt: string | null | undefined): string | null {
  if (ordersAt === undefined) return null;
  if (ordersAt === null) return "HR príkazy na nadčas za tento mesiac ešte neposlalo.";
  const [day = "", time = ""] = ordersAt.split("T");
  const [y, m, d] = day.split("-").map(Number);
  return `Príkazy na nadčas sú podľa údajov z HR z ${d}. ${m}. ${y} ${time}. Novší príkaz sa ukáže, až keď HR pošle údaje.`;
}

export const PUNCH_LABEL: Record<string, string> = {
  "WORK:IN": "Príchod",
  "WORK:OUT": "Odchod",
  "DOCTOR:OUT": "Lekár",
  "FAMILY:OUT": "Sprievod",
  "TRIP:OUT": "Služobná cesta",
  "PRIV:OUT": "Súkromne",
  "LEAVE:OUT": "Dovolenka",
  "SICK:OUT": "PN",
};
export const labelOf = (code: string, dir: string) =>
  PUNCH_LABEL[`${code}:${dir}`] ?? `${code} ${dir}`;
export const hm = (d: Date) =>
  d.toLocaleTimeString("sk-SK", { hour: "2-digit", minute: "2-digit" });
export const WEEKDAYS = ["Ne", "Po", "Ut", "St", "Št", "Pi", "So"];
export const MONTHS = [
  "Január",
  "Február",
  "Marec",
  "Apríl",
  "Máj",
  "Jún",
  "Júl",
  "August",
  "September",
  "Október",
  "November",
  "December",
];
