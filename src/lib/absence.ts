// Neprítomnosti na celé dni alebo pol dňa (migrácia 0039): spoločné typy, texty a volania pre aplikáciu aj kiosk.
// Pravidlá (kto smie, prekrytie, uzavretý mesiac, pracovné dni) rozhoduje databáza; klient len ukáže jej odpoveď.
import { supabase } from "@/integrations/supabase/client";
import { isMissingFunction } from "./rpc-helpers";

export interface AbsenceType {
  code: string;
  label: string;
  /** false = platí hneď a vedúci ho len berie na vedomie (PN) */
  needsApproval: boolean;
}
export interface AbsenceItem {
  id: string;
  code: string;
  /** RRRR-MM-DD */
  from: string;
  to: string;
  halfStartMin: number | null;
  halfMin: number | null;
  needsApproval: boolean;
  status: "pending" | "approved" | "rejected" | "cancelled";
  /** Zamestnanec žiada zrušiť dni od tohto dňa; čaká na vedúceho. */
  cancelFrom: string | null;
}
export interface AbsencePreview {
  days: number;
  fundMin: number;
  withPunches: number;
}
export const ABSENCE_RESULTS = [
  "ok",
  "waiting",
  "not_valid",
  "bad_request",
  "bad_code",
  "bad_range",
  "no_workdays",
  "overlap",
  "closed_month",
  "too_old",
  "too_many",
  "transfer",
  "gone",
] as const;
export type AbsenceResult = (typeof ABSENCE_RESULTS)[number];

export const MSG_ABSENCE: Record<Exclude<AbsenceResult, "ok">, string> = {
  waiting: "Žiadosť o zrušenie je odoslaná. Kým ju vedúci neschváli, neprítomnosť platí.",
  not_valid: "Prihlásenie vypršalo. Priložte kartu alebo sa prihláste znova.",
  bad_request: "Údaje žiadosti nie sú správne. Skontrolujte dni a čas.",
  bad_code: "Tento druh neprítomnosti sa tu zadať nedá.",
  bad_range: "Zadať sa dá najviac rok dopredu.",
  no_workdays: "V týchto dňoch nemáte žiadny pracovný deň.",
  overlap: "V týchto dňoch už neprítomnosť máte.",
  closed_month: "Mesiac je uzavretý. Obráťte sa na HR.",
  too_old: "Tieto dni sú už príliš dávno. Obráťte sa na HR.",
  too_many: "Čaká už priveľa žiadostí. Počkajte, kým ich vedúci vybaví.",
  transfer: "Organizácia sa práve presúva na iný server. Skúste neskôr.",
  gone: "Táto žiadosť už neplatí. Obnovte zoznam.",
};
export const sentText = (needsApproval: boolean) =>
  needsApproval
    ? "Žiadosť je odoslaná. Schváli ju vedúci."
    : "Neprítomnosť je zapísaná. Vedúci ju uvidí.";

export const STATUS_ABSENCE = (i: Pick<AbsenceItem, "status" | "cancelFrom" | "needsApproval">) =>
  i.cancelFrom
    ? "čaká na zrušenie"
    : i.status === "pending"
      ? "čaká na vedúceho"
      : i.status === "approved"
        ? i.needsApproval
          ? "schválená"
          : "zapísaná"
        : i.status === "rejected"
          ? "zamietnutá"
          : "zrušená";

const isRecord = (v: unknown): v is Record<string, unknown> =>
  typeof v === "object" && v !== null && !Array.isArray(v);
const DAY = /^\d{4}-\d{2}-\d{2}$/;
const isDay = (v: unknown): v is string => typeof v === "string" && DAY.test(v);
const intOrNull = (v: unknown): number | null | undefined =>
  v === null || v === undefined ? null : Number.isInteger(v) ? (v as number) : undefined;

export function parseAbsenceTypes(data: unknown): AbsenceType[] | null {
  if (!Array.isArray(data)) return null;
  const out: AbsenceType[] = [];
  for (const t of data) {
    if (
      !isRecord(t) ||
      typeof t["code"] !== "string" ||
      typeof t["label"] !== "string" ||
      typeof t["needs_approval"] !== "boolean"
    )
      return null;
    out.push({ code: t["code"], label: t["label"], needsApproval: t["needs_approval"] });
  }
  return out;
}

/** Riadok tabuľky `absence_requests` (date_from, date_to) aj položka z kiosku (from, to). */
export function parseAbsenceItem(raw: unknown): AbsenceItem | null {
  if (!isRecord(raw)) return null;
  const from = raw["from"] ?? raw["date_from"];
  const to = raw["to"] ?? raw["date_to"];
  const { id, code, status } = raw;
  const halfStartMin = intOrNull(raw["half_start_min"]);
  const halfMin = intOrNull(raw["half_min"]);
  const cancelFrom = raw["cancel_from"] ?? null;
  if (
    typeof id !== "string" ||
    typeof code !== "string" ||
    !isDay(from) ||
    !isDay(to) ||
    halfStartMin === undefined ||
    halfMin === undefined ||
    typeof raw["needs_approval"] !== "boolean" ||
    (cancelFrom !== null && !isDay(cancelFrom)) ||
    (status !== "pending" &&
      status !== "approved" &&
      status !== "rejected" &&
      status !== "cancelled")
  )
    return null;
  return {
    id,
    code,
    from,
    to,
    halfStartMin,
    halfMin,
    needsApproval: raw["needs_approval"],
    status,
    cancelFrom,
  };
}
export function parseAbsenceItems(data: unknown): AbsenceItem[] | null {
  if (!Array.isArray(data)) return null;
  const items = data.map(parseAbsenceItem);
  return items.every((i) => i !== null) ? items : null;
}
export function parseAbsencePreview(data: unknown): AbsencePreview | null {
  if (!isRecord(data) || data["result"] !== "ok") return null;
  const { days, fund_min: fundMin, with_punches: withPunches } = data;
  return typeof days === "number" && typeof fundMin === "number" && typeof withPunches === "number"
    ? { days, fundMin, withPunches }
    : null;
}
export function parseAbsenceResult(data: unknown): AbsenceResult | null {
  const r = isRecord(data) ? data["result"] : null;
  return typeof r === "string" && (ABSENCE_RESULTS as readonly string[]).includes(r)
    ? (r as AbsenceResult)
    : null;
}

// --- texty dní ---------------------------------------------------------------------------------
const pad = (n: number) => String(n).padStart(2, "0");
export const minText = (min: number) => `${Math.floor(min / 60)}:${pad(min % 60)}`;
/** Deň „RRRR-MM-DD“ ako miestny dátum (bez posunu cez UTC). */
export const dayOf = (iso: string) => {
  const [y = 0, m = 1, d = 1] = iso.split("-").map(Number);
  return new Date(y, m - 1, d);
};
export const isoOf = (d: Date) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
export const addDays = (iso: string, n: number) => {
  const d = dayOf(iso);
  d.setDate(d.getDate() + n);
  return isoOf(d);
};
export const dayText = (iso: string) =>
  dayOf(iso).toLocaleDateString("sk-SK", { weekday: "short", day: "numeric", month: "numeric" });
export function rangeText(
  i: Pick<AbsenceItem, "from" | "to" | "halfStartMin" | "halfMin">,
): string {
  if (i.halfStartMin !== null && i.halfMin !== null)
    return `${dayText(i.from)}, ${minText(i.halfStartMin)} – ${minText(i.halfStartMin + i.halfMin)} (pol dňa)`;
  return i.from === i.to ? dayText(i.from) : `${dayText(i.from)} – ${dayText(i.to)}`;
}
/** 1 deň, 2 dni, 5 dní */
export const daysText = (n: number) =>
  `${n} ${n === 1 ? "pracovný deň" : n >= 2 && n <= 4 ? "pracovné dni" : "pracovných dní"}`;

/** Dá sa ešte meniť? Zamietnutá a zrušená nie; ani tá, kde už čaká zrušenie. */
export const canCancel = (i: AbsenceItem) =>
  (i.status === "pending" || i.status === "approved") && i.cancelFrom === null;
export const canExtend = (i: AbsenceItem) =>
  i.status === "approved" && !i.needsApproval && i.halfMin === null;

// --- volania aplikácie --------------------------------------------------------------------------
interface Reply {
  data: unknown;
  error: { code?: string | null; message?: string | null } | null;
}
interface ListQuery extends PromiseLike<Reply> {
  eq(column: string, value: unknown): ListQuery;
  neq(column: string, value: unknown): ListQuery;
  or(filter: string): ListQuery;
  gte(column: string, value: unknown): ListQuery;
  order(column: string, options?: { ascending: boolean }): ListQuery;
  limit(n: number): ListQuery;
}
/** Neutrálny tvar klienta: funkcie a tabuľka z migrácie 0039 zatiaľ nie sú v generovanom `types.ts`. */
export interface AbsenceClient {
  rpc(fn: string, args?: Record<string, unknown>): PromiseLike<Reply>;
  from(table: string): { select(columns: string): ListQuery };
}
const defaultClient = supabase as unknown as AbsenceClient;
const COLUMNS =
  "id, user_id, code, date_from, date_to, half_start_min, half_min, needs_approval, status, cancel_from, ack_at";
const BAD = "Server vrátil odpoveď, ktorej aplikácia nerozumie.";

async function call<T>(
  client: AbsenceClient,
  fn: string,
  args: Record<string, unknown>,
  parse: (data: unknown) => T | null,
): Promise<T> {
  const res = await client.rpc(fn, args);
  if (res.error) throw new Error(res.error.message ?? "Nepodarilo sa spojiť so serverom.");
  const value = parse(res.data);
  if (value === null) throw new Error(BAD);
  return value;
}

/** Ponuka druhov; null = databáza ešte nemá migráciu 0039 (formulár sa neukáže a ostane doterajšia korekcia). */
export async function loadAbsenceTypes(
  user: string | null,
  client: AbsenceClient = defaultClient,
): Promise<AbsenceType[] | null> {
  const res = await client.rpc("absence_options", { _user: user });
  if (res.error) {
    if (isMissingFunction(res.error)) return null;
    throw new Error(res.error.message ?? "Nepodarilo sa spojiť so serverom.");
  }
  const types = parseAbsenceTypes(res.data);
  if (types === null) throw new Error(BAD);
  return types;
}
export async function loadAbsences(
  user: string,
  now: Date = new Date(),
  client: AbsenceClient = defaultClient,
): Promise<AbsenceItem[]> {
  const res = await client
    .from("absence_requests")
    .select(COLUMNS)
    .eq("user_id", user)
    .neq("status", "cancelled")
    .gte("date_to", addDays(isoOf(now), -62))
    .order("date_from", { ascending: false })
    .limit(30);
  if (res.error) throw new Error(res.error.message ?? "Nepodarilo sa spojiť so serverom.");
  const items = parseAbsenceItems(res.data);
  if (items === null) throw new Error(BAD);
  return items;
}
export const previewAbsence = (
  from: string,
  to: string,
  user: string | null,
  client: AbsenceClient = defaultClient,
) => call(client, "absence_preview", { _from: from, _to: to, _user: user }, parseAbsencePreview);
export const requestAbsence = (
  r: { code: string; from: string; to: string; halfStart: number | null; user: string | null },
  client: AbsenceClient = defaultClient,
) =>
  call(
    client,
    "absence_request",
    { _code: r.code, _from: r.from, _to: r.to, _half_start: r.halfStart, _user: r.user },
    parseAbsenceResult,
  );
export const cancelAbsence = (
  id: string,
  from: string | null,
  client: AbsenceClient = defaultClient,
) => call(client, "absence_cancel", { _id: id, _from: from }, parseAbsenceResult);
export const extendAbsence = (id: string, to: string, client: AbsenceClient = defaultClient) =>
  call(client, "absence_extend", { _id: id, _to: to }, parseAbsenceResult);

/** Čo má vedúci so žiadosťou urobiť. */
export type AbsenceTask = "absence" | "absence_cancel" | "absence_ack";
export interface AbsenceToDecide extends AbsenceItem {
  userId: string;
  task: AbsenceTask;
}
export async function loadAbsencesToDecide(
  exceptUser: string | null,
  client: AbsenceClient = defaultClient,
): Promise<AbsenceToDecide[]> {
  let q = client
    .from("absence_requests")
    .select(COLUMNS)
    .or(
      "status.eq.pending,cancel_from.not.is.null,and(status.eq.approved,needs_approval.eq.false,ack_at.is.null)",
    );
  if (exceptUser) q = q.neq("user_id", exceptUser);
  const res = await q.order("date_from").limit(200);
  if (res.error) {
    // tabuľka ešte neexistuje (migrácia 0039 nie je nasadená)
    if (res.error.code === "PGRST205" || res.error.code === "42P01") return [];
    throw new Error(res.error.message ?? "Nepodarilo sa spojiť so serverom.");
  }
  const rows = Array.isArray(res.data) ? res.data : [];
  return rows.map((raw: unknown) => {
    const item = parseAbsenceItem(raw);
    const userId = isRecord(raw) ? raw["user_id"] : null;
    if (item === null || typeof userId !== "string") throw new Error(BAD);
    const task: AbsenceTask =
      item.status === "pending" ? "absence" : item.cancelFrom ? "absence_cancel" : "absence_ack";
    return { ...item, userId, task };
  });
}
export async function decideAbsence(
  task: AbsenceTask,
  id: string,
  approve: boolean,
  client: AbsenceClient = defaultClient,
): Promise<void> {
  const res =
    task === "absence_ack"
      ? await client.rpc("absence_ack", { _id: id })
      : await client.rpc(task === "absence" ? "decide_absence" : "decide_absence_cancel", {
          _id: id,
          _approve: approve,
        });
  if (res.error) throw new Error(res.error.message ?? "Nepodarilo sa spojiť so serverom.");
}
