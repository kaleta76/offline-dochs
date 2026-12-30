// Schvaľovanie: zástupca vedúceho, prepínač prísneho schvaľovania a výpis záložných rozhodnutí správcu
// (migrácia 0032, docs/migracie/0032_schvalovanie_zastupca.sql).
//
// O tom, kto smie rozhodnúť, rozhoduje len databáza (`approval_basis`, `can_approve_for`); klient to nikdy nerieši sám. Tu sú len tvary
// odpovedí, opisy pre správcu a volania. Všetky funkcie sú len pre správcu. Na serveri bez migrácie 0032 chýbajú (PGRST202) alebo chýba
// stĺpec `deputy_id`: sekcia to povie a nič nerobí. Nastavenie je idempotentné (opakované volanie nič nezmení), preto sa po chybe spojenia
// dá bezpečne zopakovať, ale samo sa neopakuje. Do hlásení o chybe sa nikdy nedáva osobné číslo ani identifikátor účtu.
import type { supabase } from "@/integrations/supabase/client";
import { isMissingFunction } from "./rpc-helpers";
import {
  defaultKioskRpc,
  kioskCall,
  type KioskCall,
  type KioskCallError,
  type KioskRpc,
} from "./kiosk-api";

type Client = typeof supabase;

const isRecord = (v: unknown): v is Record<string, unknown> =>
  typeof v === "object" && v !== null && !Array.isArray(v);
const count = (v: unknown): number =>
  typeof v === "number" && Number.isFinite(v) && v >= 0 ? Math.floor(v) : 0;

/** Odpoveď `approval_setup_summary`: stav prepínača a počty, ktoré má správca vidieť pred jeho zapnutím. */
export interface ApprovalSummary {
  strict: boolean;
  employees: number;
  withoutManager: number;
  managers: number;
  managersWithoutDeputy: number;
  pendingCorrections: number;
  pendingVoids: number;
}

export function parseApprovalSummary(data: unknown): ApprovalSummary | null {
  if (!isRecord(data) || typeof data["strict"] !== "boolean") return null;
  return {
    strict: data["strict"],
    employees: count(data["employees"]),
    withoutManager: count(data["without_manager"]),
    managers: count(data["managers"]),
    managersWithoutDeputy: count(data["managers_without_deputy"]),
    pendingCorrections: count(data["pending_corrections"]),
    pendingVoids: count(data["pending_voids"]),
  };
}

/** Odpoveď `set_strict_approval`: nový stav a či sa niečo zmenilo (opakovaná zmena vráti changed = false). */
export interface StrictChange {
  strict: boolean;
  changed: boolean;
}

export function parseStrictChange(data: unknown): StrictChange | null {
  if (
    !isRecord(data) ||
    typeof data["strict"] !== "boolean" ||
    typeof data["changed"] !== "boolean"
  )
    return null;
  return { strict: data["strict"], changed: data["changed"] };
}

/** Odpoveď `set_deputy`. */
export interface DeputyChange {
  changed: boolean;
}

export function parseDeputyChange(data: unknown): DeputyChange | null {
  if (!isRecord(data) || typeof data["changed"] !== "boolean") return null;
  return { changed: data["changed"] };
}

export const EXCEPTION_KINDS = [
  "correction_approved",
  "correction_rejected",
  "void_approved",
  "void_rejected",
  "punch.device_confirmed",
  "absence.approved",
  "absence.rejected",
  "absence.cancel_approved",
  "absence.cancel_rejected",
  "absence.acknowledged",
] as const;
export type ExceptionKind = (typeof EXCEPTION_KINDS)[number] | "other";

/** Jedno rozhodnutie správcu ako záloha (identifikátory, žiadne osobné čísla ani dôvody). */
export interface ApprovalException {
  at: string;
  kind: ExceptionKind;
  actorId: string;
  employeeId: string;
  basis: string;
}

const KNOWN_KINDS = new Set<string>(EXCEPTION_KINDS);

/** Odpoveď `approval_exceptions` (tabuľka riadkov). Chybný riadok celú odpoveď zneplatní; neznámy druh sa berie ako „other“. */
export function parseApprovalExceptions(data: unknown): ApprovalException[] | null {
  if (!Array.isArray(data)) return null;
  const out: ApprovalException[] = [];
  for (const row of data) {
    if (!isRecord(row)) return null;
    const at = row["at_time"];
    const kind = row["kind"];
    const actor = row["actor_id"];
    const emp = row["employee_id"];
    const basis = row["basis"];
    if (
      typeof at !== "string" ||
      Number.isNaN(Date.parse(at)) ||
      typeof kind !== "string" ||
      typeof actor !== "string" ||
      actor === "" ||
      typeof emp !== "string" ||
      emp === "" ||
      typeof basis !== "string"
    )
      return null;
    out.push({
      at,
      kind: KNOWN_KINDS.has(kind) ? (kind as ExceptionKind) : "other",
      actorId: actor,
      employeeId: emp,
      basis,
    });
  }
  return out;
}

const KIND_TEXT: Record<ExceptionKind, string> = {
  correction_approved: "Oprava schválená",
  correction_rejected: "Oprava zamietnutá",
  void_approved: "Zneplatnenie schválené",
  void_rejected: "Zneplatnenie zamietnuté",
  "punch.device_confirmed": "Neoverené razenie potvrdené",
  "absence.approved": "Neprítomnosť schválená",
  "absence.rejected": "Neprítomnosť zamietnutá",
  "absence.cancel_approved": "Zrušenie neprítomnosti schválené",
  "absence.cancel_rejected": "Zrušenie neprítomnosti zamietnuté",
  "absence.acknowledged": "Neprítomnosť vzatá na vedomie",
  other: "Iné rozhodnutie",
};

export const describeExceptionKind = (kind: ExceptionKind): string => KIND_TEXT[kind];

/** Kto smie rozhodnúť, ako ho opisuje databáza v poli `as` (audit rozhodnutí). */
const BASIS_TEXT: Record<string, string> = {
  manager: "vedúci",
  deputy: "zástupca",
  admin: "správca",
  admin_fallback: "správca ako záloha",
  self: "schválil sám sebe",
};

export const describeBasis = (basis: string): string => BASIS_TEXT[basis] ?? "iný základ";

/** Chyba chýbajúcej migrácie: funkcia nie je (PGRST202) alebo chýba stĺpec `deputy_id` (42703). */
export function isMissingApproval(error: {
  code?: string | null;
  message?: string | null;
}): boolean {
  const message = error.message ?? "";
  return (
    isMissingFunction(error) ||
    error.code === "42703" ||
    (/deputy_id|strict_approval/.test(message) && /does not exist|neexistuje/i.test(message))
  );
}

export const MISSING_MIGRATION_TEXT =
  "Na tomto serveri ešte nebola spustená migrácia 0032 (schvaľovanie). Nastavenia schvaľovania sa nedajú zobraziť ani zmeniť.";

/** Text chyby pre správcu. `changing`: ide o zmenu (po chybe spojenia nie je isté, či sa vykonala; opakovanie je bezpečné). */
export function describeApprovalError(error: KioskCallError, changing: boolean): string {
  if (isMissingApproval({ code: error.code, message: error.message }))
    return MISSING_MIGRATION_TEXT;
  if (error.kind === "certificate" || error.kind === "transport") {
    return changing
      ? "Spojenie so serverom zlyhalo. Nie je isté, či sa zmena vykonala: obnovte stav. Zmenu môžete bezpečne zopakovať."
      : "Spojenie so serverom zlyhalo. Skúste to znova.";
  }
  const m = error.message;
  if (/^Nemáte oprávnenie/.test(m)) return "Nemáte oprávnenie: schvaľovanie nastavuje len správca.";
  if (/^Prebieha prenos organizácie/.test(m))
    return "Organizácia sa práve prenáša na iný server. Prenos najprv dokončite alebo zrušte.";
  if (/^Zamestnanec nie je vedúci/.test(m))
    return "Zamestnanec už nemá rolu manažér. Obnovte zoznam.";
  if (/^Vedúci neexistuje/.test(m)) return "Vedúci už neexistuje. Obnovte zoznam.";
  if (/^Vedúci nemôže byť svojím zástupcom/.test(m)) return "Vedúci nemôže byť svojím zástupcom.";
  if (/^Zástupca neexistuje alebo je neaktívny/.test(m))
    return "Zástupca už neexistuje alebo je neaktívny. Obnovte zoznam.";
  if (/^Prihlásenie je potrebné/.test(m)) return "Prihlásenie vypršalo. Prihláste sa znova.";
  return changing
    ? "Zmenu sa nepodarilo vykonať. Obnovte stav a skúste to znova."
    : "Údaje o schvaľovaní sa nepodarilo načítať.";
}

export const loadApprovalSummary = (
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<ApprovalSummary>> =>
  kioskCall(rpc, "approval_setup_summary", {}, parseApprovalSummary);

/** Zapne (`on = true`) alebo vypne prísne schvaľovanie. Volá sa len po potvrdení v okne. */
export const setStrictApproval = (
  on: boolean,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<StrictChange>> =>
  kioskCall(rpc, "set_strict_approval", { _on: on }, parseStrictChange);

/** Nastaví zástupcu vedúceho (`deputyId = null` ho zruší). */
export const setDeputy = (
  managerId: string,
  deputyId: string | null,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<DeputyChange>> =>
  kioskCall(rpc, "set_deputy", { _manager: managerId, _deputy: deputyId }, parseDeputyChange);

/** Záložné rozhodnutia správcu v období [from, to). Najviac 500 riadkov, najnovšie prvé. */
export const loadApprovalExceptions = (
  from: Date,
  to: Date,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<ApprovalException[]>> =>
  kioskCall(
    rpc,
    "approval_exceptions",
    { _from: from.toISOString(), _to: to.toISOString() },
    parseApprovalExceptions,
  );

export type ExceptionPeriod = "this" | "previous";

/** Hranice kalendárneho mesiaca podľa času prehliadača: [prvý deň, prvý deň nasledujúceho mesiaca). */
export function exceptionRange(
  period: ExceptionPeriod,
  now: Date = new Date(),
): { from: Date; to: Date } {
  const first = new Date(now.getFullYear(), now.getMonth() - (period === "previous" ? 1 : 0), 1);
  return { from: first, to: new Date(first.getFullYear(), first.getMonth() + 1, 1) };
}

export type DeputyMap = Map<string, string>;

/**
 * Zástupcovia vedúcich (vedúci → zástupca) z `profiles.deputy_id`. Stĺpec je len na čítanie (zapisuje ho `set_deputy`) a správca vidí
 * celú organizáciu. Na serveri bez migrácie 0032 stĺpec chýba: vtedy vráti null (nie prázdnu mapu), aby sekcia nepredstierala,
 * že nikto zástupcu nemá. Pri chybe spojenia vyhodí chybu.
 *
 * Výnimka z pravidla „nové čítania ako malé RPC“ (AGENTS.md, admin-overview.ts): čítanie ide ako GET so `select=`, lebo `get_admin_overview`
 * (súkromný balík 0011) stĺpec `deputy_id` nenesie a samostatná RPC by znamenala ďalšiu migráciu. Číta ho len správca v skrytej karte
 * Servis (nie zamestnanci pri prihlásení), takže firemný proxy tu nehrá rolu; ak by ho blokoval, sekcia ukáže chybu a ostatné veci Správy
 * fungujú. Ak to bude prekážať, doplní sa RPC s pevnými stĺpcami.
 */
export async function loadDeputies(client: Pick<Client, "from">): Promise<DeputyMap | null> {
  const { data, error } = await client.from("profiles").select("id, deputy_id");
  if (error) {
    if (isMissingApproval(error)) return null;
    throw new Error("Zástupcov sa nepodarilo načítať.");
  }
  const map: DeputyMap = new Map();
  for (const row of (data ?? []) as unknown as { id: string; deputy_id?: string | null }[]) {
    if (typeof row.deputy_id === "string" && row.deputy_id !== "") map.set(row.id, row.deputy_id);
  }
  return map;
}
