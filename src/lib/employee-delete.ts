// Zmazanie účtu zamestnanca, ktorý nemá razenia (migrácia 0029, docs/migracie/0029_zmazanie_uctu_zamestnanca.sql).
//
// O tom, či sa účet zmazať smie, rozhoduje databáza (`employee_delete` kontroluje oprávnenie, organizáciu, dôvody aj potvrdenie
// a mazanie prebehne v jednej transakcii). Tu je len opis dôvodov pre správcu, kontrola potvrdenia a dopyty. Mazanie sa po chybe
// spojenia NIKDY neopakuje samo: odpoveď mohla zaniknúť, hoci sa účet zmazal; správca si zoznam obnoví a skontroluje.
// Do chýb a logov sa nikdy nedáva osobné číslo ani identifikátor účtu.
import { isMissingFunction } from "./rpc-helpers";
import {
  defaultKioskRpc,
  kioskCall,
  type KioskCall,
  type KioskCallError,
  type KioskRpc,
} from "./kiosk-api";

export const DELETE_REASONS = [
  "self",
  "admin_role",
  "has_team",
  "has_punches",
  "has_void_requests",
  "has_closures",
  "has_approved_corrections",
  "transfer_active",
] as const;
export type DeleteReason = (typeof DELETE_REASONS)[number] | "other";

export interface DeleteCounts {
  punches: number;
  cards: number;
  devices: number;
  /** Čakajúce a zamietnuté opravy (schválená oprava zmazanie blokuje). */
  otherCorrections: number;
  requests: number;
}

export interface DeleteSummary {
  allowed: boolean;
  reasons: DeleteReason[];
  counts: DeleteCounts;
  /** Čo má správca napísať na potvrdenie: osobné číslo, alebo prvých 8 znakov identifikátora, ak ho účet nemá. */
  confirmWith: string;
}

const isRecord = (v: unknown): v is Record<string, unknown> =>
  typeof v === "object" && v !== null && !Array.isArray(v);
const count = (v: unknown): number =>
  typeof v === "number" && Number.isFinite(v) && v >= 0 ? Math.floor(v) : 0;
const KNOWN = new Set<string>(DELETE_REASONS);

/** Odpoveď `employee_delete_summary` na bezpečný tvar. Neznámy dôvod sa berie ako „other“ (účet sa vtedy nikdy nepovolí zmazať). */
export function parseDeleteSummary(data: unknown): DeleteSummary | null {
  if (!isRecord(data) || typeof data["allowed"] !== "boolean" || !Array.isArray(data["reasons"]))
    return null;
  const confirmWith = data["confirm_with"];
  if (typeof confirmWith !== "string" || confirmWith.trim() === "") return null;
  const reasons = (data["reasons"] as unknown[]).map((r): DeleteReason =>
    typeof r === "string" && KNOWN.has(r) ? (r as DeleteReason) : "other",
  );
  const c = isRecord(data["counts"]) ? data["counts"] : {};
  return {
    allowed: data["allowed"] && reasons.length === 0,
    reasons,
    confirmWith: confirmWith.trim(),
    counts: {
      punches: count(c["punches"]),
      cards: count(c["cards"]),
      devices: count(c["devices"]),
      otherCorrections: count(c["other_corrections"]),
      requests: count(c["requests"]),
    },
  };
}

const REASON_TEXT: Record<DeleteReason, string> = {
  self: "Je to váš vlastný účet.",
  admin_role: "Má rolu správcu. Najprv mu rolu správcu odoberte.",
  has_team: "Je vedúcim iných zamestnancov. Najprv im nastavte iného vedúceho.",
  has_punches: "Má razenia. Účet s razeniami sa nemaže, aby ostali záznamy dochádzky.",
  has_void_requests: "Má žiadosť o zneplatnenie razenia.",
  has_closures: "Má uzavretý mesiac.",
  has_approved_corrections: "Má schválenú opravu.",
  transfer_active:
    "Organizácia sa práve prenáša na iný server. Prenos najprv dokončite alebo zrušte.",
  other: "Server vrátil dôvod, ktorý táto verzia aplikácie nepozná.",
};

export const describeReason = (reason: DeleteReason): string => REASON_TEXT[reason];

function plural(n: number, one: string, few: string, many: string): string {
  if (n === 1) return one;
  if (n >= 2 && n <= 4) return few;
  return many;
}

/** Čo sa so zamestnancom zmaže (na zobrazenie pred potvrdením). Prázdne počty sa vynechajú. */
export function describeDeletion(counts: DeleteCounts): string {
  const parts: string[] = [];
  if (counts.cards > 0)
    parts.push(`${counts.cards} ${plural(counts.cards, "karta", "karty", "kariet")}`);
  if (counts.devices > 0)
    parts.push(
      `${counts.devices} ${plural(counts.devices, "zariadenie", "zariadenia", "zariadení")}`,
    );
  if (counts.otherCorrections > 0) {
    parts.push(
      `${counts.otherCorrections} ${plural(counts.otherCorrections, "čakajúca alebo zamietnutá oprava", "čakajúce alebo zamietnuté opravy", "čakajúcich alebo zamietnutých opráv")}`,
    );
  }
  if (counts.requests > 0)
    parts.push(
      `${counts.requests} ${plural(counts.requests, "žiadosť o zmenu osobného čísla", "žiadosti o zmenu osobného čísla", "žiadostí o zmenu osobného čísla")}`,
    );
  return parts.join(", ");
}

/** Potvrdenie musí byť presne osobné číslo (alebo kód z ponuky); okrajové medzery sa ignorujú. */
export function confirmationMatches(confirmWith: string, typed: string): boolean {
  const expected = confirmWith.trim();
  return expected !== "" && typed.trim() === expected;
}

/** Dôvody z chyby „Účet sa nedá zmazať (dôvody: a, b)“, keď sa stav medzitým zmenil (súbeh). */
export function reasonsFromMessage(message: string): DeleteReason[] {
  const m = /dôvody:\s*([^)]*)\)/.exec(message);
  if (!m || m[1] === undefined) return [];
  return m[1]
    .split(",")
    .map((s) => s.trim())
    .filter((s) => s !== "")
    .map((s): DeleteReason => (KNOWN.has(s) ? (s as DeleteReason) : "other"));
}

/** Text chyby pre správcu. `deleting`: ide o samotné mazanie (po chybe spojenia nie je isté, či sa účet zmazal). */
export function describeDeleteError(error: KioskCallError, deleting: boolean): string {
  if (isMissingFunction({ code: error.code, message: error.message })) {
    return "Na tomto serveri ešte nebola spustená migrácia 0029 (zmazanie účtu). Účet sa nedá zmazať.";
  }
  if (error.kind === "certificate" || error.kind === "transport") {
    return deleting
      ? "Spojenie so serverom zlyhalo. Nie je isté, či sa účet zmazal: obnovte zoznam zamestnancov a skontrolujte ho. Mazanie sa samo nezopakuje."
      : "Spojenie so serverom zlyhalo. Skúste to znova.";
  }
  const reasons = reasonsFromMessage(error.message);
  if (reasons.length > 0) return `Účet sa nedá zmazať. ${reasons.map(describeReason).join(" ")}`;
  if (/^Potvrdenie sa nezhoduje/.test(error.message))
    return "Napísané číslo nesedí s osobným číslom zamestnanca. Nič sa nezmazalo.";
  if (/^Nemáte oprávnenie/.test(error.message)) return "Nemáte oprávnenie zmazať účet.";
  if (/^Zamestnanec neexistuje/.test(error.message))
    return "Zamestnanec už neexistuje (možno ho už zmazal niekto iný). Obnovte zoznam.";
  if (/^Prihlásenie je potrebné/.test(error.message))
    return "Prihlásenie vypršalo. Prihláste sa znova.";
  return "Server účet nezmazal. Nič sa nezmenilo.";
}

export const loadDeleteSummary = (
  userId: string,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<DeleteSummary>> =>
  kioskCall(rpc, "employee_delete_summary", { _user: userId }, parseDeleteSummary);

const parseDeleted = (data: unknown): true | null =>
  isRecord(data) && data["deleted"] === true ? true : null;

/** Zmaže účet. Volá sa len po potvrdení v okne; po chybe sa nikdy neopakuje (pozri začiatok súboru). */
export const deleteEmployee = (
  userId: string,
  confirm: string,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<true>> =>
  kioskCall(rpc, "employee_delete", { _user: userId, _confirm: confirm }, parseDeleted);
