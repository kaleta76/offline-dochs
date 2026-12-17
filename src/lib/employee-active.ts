// Deaktivácia a aktivácia účtu zamestnanca (migrácia 0030, docs/migracie/0030_deaktivacia_uctu.sql).
//
// O tom, či sa zmena smie urobiť, rozhoduje databáza (`employee_set_active` kontroluje oprávnenie, organizáciu aj dôvody a zmenu urobí
// v jednej transakcii). Tu je len opis dôvodov pre správcu, tvar odpovedí a dopyty. Deaktivácia nič nemaže a dá sa kedykoľvek vrátiť, a
// opakované volanie nič nemení, preto sa po chybe spojenia dá bezpečne zopakovať, ale samo sa neopakuje: správca si stav obnoví.
// Do chýb a logov sa nikdy nedáva osobné číslo ani identifikátor účtu.
import { isMissingFunction } from "./rpc-helpers";
import {
  defaultKioskRpc,
  kioskCall,
  type KioskCall,
  type KioskCallError,
  type KioskRpc,
} from "./kiosk-api";

export const ACTIVE_REASONS = ["self", "admin_role", "transfer_active"] as const;
export type ActiveReason = (typeof ACTIVE_REASONS)[number] | "other";

export interface ActiveCounts {
  /** Zamestnanci, ktorým je tento zamestnanec vedúcim. */
  team: number;
  /** Čakajúce opravy zamestnanca. */
  pendingCorrections: number;
  cards: number;
}

export interface ActiveSummary {
  /** Aktuálny stav: true = aktívny. */
  active: boolean;
  /** Dá sa zmeniť na opačný stav (deaktivovať, ak je aktívny; aktivovať, ak je neaktívny). */
  allowed: boolean;
  reasons: ActiveReason[];
  counts: ActiveCounts;
}

const isRecord = (v: unknown): v is Record<string, unknown> =>
  typeof v === "object" && v !== null && !Array.isArray(v);
const count = (v: unknown): number =>
  typeof v === "number" && Number.isFinite(v) && v >= 0 ? Math.floor(v) : 0;
const KNOWN = new Set<string>(ACTIVE_REASONS);

/** Odpoveď `employee_active_summary` na bezpečný tvar. Neznámy dôvod sa berie ako „other“ (zmena sa vtedy nikdy nepovolí). */
export function parseActiveSummary(data: unknown): ActiveSummary | null {
  if (
    !isRecord(data) ||
    typeof data["active"] !== "boolean" ||
    typeof data["allowed"] !== "boolean" ||
    !Array.isArray(data["reasons"])
  )
    return null;
  const reasons = (data["reasons"] as unknown[]).map((r): ActiveReason =>
    typeof r === "string" && KNOWN.has(r) ? (r as ActiveReason) : "other",
  );
  const c = isRecord(data["counts"]) ? data["counts"] : {};
  return {
    active: data["active"],
    allowed: data["allowed"] && reasons.length === 0,
    reasons,
    counts: {
      team: count(c["team"]),
      pendingCorrections: count(c["pending_corrections"]),
      cards: count(c["cards"]),
    },
  };
}

/** Odpoveď `employee_set_active`: nový stav a či sa niečo zmenilo (opakovaná zmena vráti changed = false). */
export interface ActiveChange {
  active: boolean;
  changed: boolean;
}

export function parseActiveChange(data: unknown): ActiveChange | null {
  if (
    !isRecord(data) ||
    typeof data["active"] !== "boolean" ||
    typeof data["changed"] !== "boolean"
  )
    return null;
  return { active: data["active"], changed: data["changed"] };
}

/** Odpoveď `employee_inactive_list` na mapu identifikátor → okamih deaktivácie (ISO). Chybný záznam celú odpoveď zneplatní. */
export function parseInactiveList(data: unknown): Map<string, string> | null {
  if (!Array.isArray(data)) return null;
  const out = new Map<string, string>();
  for (const row of data) {
    if (!isRecord(row)) return null;
    const id = row["id"];
    const since = row["since"];
    if (
      typeof id !== "string" ||
      id === "" ||
      typeof since !== "string" ||
      Number.isNaN(Date.parse(since))
    )
      return null;
    out.set(id, since);
  }
  return out;
}

const REASON_TEXT: Record<ActiveReason, string> = {
  self: "Je to váš vlastný účet.",
  admin_role: "Má rolu správcu. Najprv mu rolu správcu odoberte.",
  transfer_active:
    "Organizácia sa práve prenáša na iný server. Prenos najprv dokončite alebo zrušte.",
  other: "Server vrátil dôvod, ktorý táto verzia aplikácie nepozná.",
};

export const describeActiveReason = (reason: ActiveReason): string => REASON_TEXT[reason];

function plural(n: number, one: string, few: string, many: string): string {
  if (n === 1) return one;
  if (n >= 2 && n <= 4) return few;
  return many;
}

/** Upozornenia pred deaktiváciou (zmena ich nerieši, len ich správca má vedieť). Prázdne počty sa vynechajú. */
export function describeSideEffects(counts: ActiveCounts): string[] {
  const out: string[] = [];
  if (counts.team > 0) {
    out.push(
      `Je vedúcim ${counts.team} ${plural(counts.team, "zamestnanca", "zamestnancov", "zamestnancov")}: ostanú mu priradení, ale on sa už neprihlási. Nastavte im iného vedúceho.`,
    );
  }
  if (counts.pendingCorrections > 0) {
    out.push(
      `Má ${counts.pendingCorrections} ${plural(counts.pendingCorrections, "čakajúcu opravu", "čakajúce opravy", "čakajúcich opráv")}: schváliť sa dá len oprava za čas pred deaktiváciou.`,
    );
  }
  return out;
}

/** Dôvody z chyby „Zmena sa nedá urobiť (dôvody: a, b)“, keď sa stav medzitým zmenil (súbeh). */
export function reasonsFromMessage(message: string): ActiveReason[] {
  const m = /dôvody:\s*([^)]*)\)/.exec(message);
  if (!m || m[1] === undefined) return [];
  return m[1]
    .split(",")
    .map((s) => s.trim())
    .filter((s) => s !== "")
    .map((s): ActiveReason => (KNOWN.has(s) ? (s as ActiveReason) : "other"));
}

/** Text chyby pre správcu. `changing`: ide o samotnú zmenu (po chybe spojenia nie je isté, či sa vykonala; opakovanie je bezpečné). */
export function describeActiveError(error: KioskCallError, changing: boolean): string {
  if (isMissingFunction({ code: error.code, message: error.message })) {
    return "Na tomto serveri ešte nebola spustená migrácia 0030 (deaktivácia účtu). Stav účtu sa nedá zmeniť.";
  }
  if (error.kind === "certificate" || error.kind === "transport") {
    return changing
      ? "Spojenie so serverom zlyhalo. Nie je isté, či sa zmena vykonala: obnovte zoznam zamestnancov. Zmenu môžete bezpečne zopakovať."
      : "Spojenie so serverom zlyhalo. Skúste to znova.";
  }
  const reasons = reasonsFromMessage(error.message);
  if (reasons.length > 0)
    return `Zmena sa nedá urobiť. ${reasons.map(describeActiveReason).join(" ")}`;
  if (/^Nemáte oprávnenie/.test(error.message)) return "Nemáte oprávnenie meniť stav účtu.";
  if (/^Zamestnanec neexistuje/.test(error.message))
    return "Zamestnanec už neexistuje (možno ho zmazal niekto iný). Obnovte zoznam.";
  if (/^Prihlásenie je potrebné/.test(error.message))
    return "Prihlásenie vypršalo. Prihláste sa znova.";
  if (/^Databáza nedovoľuje/.test(error.message))
    return "Databáza nedovoľuje meniť prihlasovacie účty. Nič sa nezmenilo.";
  return "Server stav účtu nezmenil. Nič sa nezmenilo.";
}

export const loadActiveSummary = (
  userId: string,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<ActiveSummary>> =>
  kioskCall(rpc, "employee_active_summary", { _user: userId }, parseActiveSummary);

/** Deaktivuje (`active = false`) alebo aktivuje (`active = true`) účet. Volá sa len po potvrdení v okne. */
export const setEmployeeActive = (
  userId: string,
  active: boolean,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<ActiveChange>> =>
  kioskCall(rpc, "employee_set_active", { _user: userId, _active: active }, parseActiveChange);

/**
 * Zoznam neaktívnych zamestnancov organizácie (identifikátor → okamih deaktivácie). Server bez migrácie 0030 funkciu nemá:
 * vtedy je zoznam prázdny (nikto nie je neaktívny) a tlačidlá ukážu, že migrácia chýba, až keď sa zmena skúsi.
 */
export async function loadInactiveList(
  rpc: KioskRpc = defaultKioskRpc,
): Promise<Map<string, string>> {
  const res = await kioskCall(rpc, "employee_inactive_list", {}, parseInactiveList);
  if (res.ok) return res.value;
  if (isMissingFunction({ code: res.error.code, message: res.error.message })) return new Map();
  throw new Error(describeActiveError(res.error, false));
}

/** Dátum deaktivácie pre správcu (deň. mesiac. rok), alebo prázdny text pri neplatnom čase. */
export function formatInactiveSince(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "";
  return `${d.getDate()}. ${d.getMonth() + 1}. ${d.getFullYear()}`;
}
