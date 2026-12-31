// Klient funkcií kiosku (migrácie 0024, 0027 a 0028): kiosk_register, kiosk_sync, kiosk_tap, kiosk_punch, kiosk_pin_set, prihlásenie
// PIN-om (kiosk_pin_login, kiosk_login_punch, kiosk_pin_enroll) a nepotvrdené razenia a zabudnuté razenie (kiosk_unverified_list,
// kiosk_unverified_act, kiosk_forgot_request) a Môj mesiac so žiadosťami z kiosku (migrácia 0031: kiosk_month,
// kiosk_correction_request, kiosk_void_request) a prihlásenie mobilom (migrácia 0038: kiosk_phone_start, kiosk_phone_poll).
//
// Kiosk nemá účet ani reláciu: v každom volaní posiela kľúč zariadenia (64 hexadecimálnych znakov, uložený len na kiosku;
// server pozná len jeho odtlačok). Funkcie volá neprihlásený klient (rola anon).
//
// Dohoda s databázou:
//  - obchodné odmietnutie razenia (`closed_month`, `card_not_valid`, `unknown_card`, `bad_*`) je VÝSLEDOK, nie chyba: kiosk ho
//    nesmie opakovať do nekonečna (fronta ho zaparkuje), a
//  - výnimka (zlý kľúč, zámok počas prenosu organizácie, výpadok, chyba spojenia) znamená „skús neskôr“.
// Každé volanie preto vráti buď {ok:true,value}, alebo {ok:false,error} (skús neskôr). Tvar odpovede sa overuje: čo nepozná,
// to je chyba (kind "bad_response"), nie ticho prijatá hodnota.
//
// Číslo karty (UID) sem nikdy nechodí, len odtlačok (pozri kiosk-card.ts). Kľúč zariadenia sa nikdy nezapisuje do hlásení o chybe.
import { supabase } from "@/integrations/supabase/client";
import { classifySyncError, type SyncErrorKind } from "./sync-error";
import { isCardKey } from "./kiosk-card";
import { withKioskTimeout } from "./kiosk-timeout";
import { parseSettingsForMonth, type MonthSettings } from "./settings-model";
import { parseMonthPlan, type MonthPlan } from "./month-plan";
import type { RawPunch } from "./month";
import {
  parseAbsenceItems,
  parseAbsencePreview,
  parseAbsenceResult,
  parseAbsenceTypes,
  type AbsenceItem,
  type AbsenceType,
} from "./absence";

export const KIOSK_PUNCH_FINAL_RESULTS = [
  "bad_request",
  "bad_code",
  "bad_time",
  "unknown_card",
  "card_not_valid",
  "closed_month",
] as const;
export type KioskPunchRejection = (typeof KIOSK_PUNCH_FINAL_RESULTS)[number];
export type KioskPunchResult = "ok" | "duplicate" | KioskPunchRejection;

export type KioskStatus = "pending" | "active" | "revoked";

export interface KioskRegistration {
  kioskId: string;
  status: KioskStatus;
  pairingCode: string | null;
  pairingExpiresAt: string | null;
}

export interface KioskCard {
  fp: string;
  sapId: string;
}

export interface KioskSync {
  serverTime: string;
  kioskId: string;
  label: string | null;
  cardKey: string | null;
  cards: KioskCard[];
  /** Organizácia zapla prihlásenie PIN-om (migrácia 0027). Starší server pole nevracia: vtedy false. */
  pinLogin: boolean;
  /** Organizácia zapla prihlásenie mobilom (migrácia 0038). Starší server pole nevracia: vtedy false. */
  phoneLogin: boolean;
}

export interface KioskLastPunch {
  direction: "IN" | "OUT";
  code: string;
  clientTime: string;
}

export type KioskTap =
  | {
      known: true;
      sapId: string;
      lastPunch: KioskLastPunch | null;
      /** Má držiteľ karty kiosk PIN? null = server to nepovedal (starší server, migrácia 0027 chýba). */
      hasPin: boolean | null;
      /** Účet neeviduje dochádzku (migrácia 0050), na kiosku len schvaľuje. */
      noAttendance?: true;
    }
  | { known: false; claimCode: string; expiresAt: string };

export interface KioskPunchOutcome {
  result: KioskPunchResult;
  sapId: string | null;
}

export interface KioskPunchInput {
  fp: string;
  code: string;
  direction: "IN" | "OUT";
  clientUuid: string;
  clientTime: string;
}

export type KioskPinSetResult = "ok" | "already_set" | "bad_pin" | "bad_request" | "unknown_card";

/** Prihlásenie PIN-om: každý neúspech (číslo, PIN, zámok, zamestnanec bez PIN-u) má zámerne tú istú odpoveď `bad_login`. */
export type KioskPinLogin =
  | {
      result: "ok";
      loginId: string;
      sapId: string;
      lastPunch: KioskLastPunch | null;
      expiresAt: string | null;
    }
  | { result: "bad_login" | "disabled" | "bad_request" };

/** Nový kód na prihlásenie mobilom (migrácia 0038): kiosk ho ukáže, zamestnanec ho potvrdí vo svojej aplikácii. */
export type KioskPhoneStart =
  { result: "ok"; id: string; code: string; ttl: number } | { result: "disabled" | "too_many" };

/** Stav kódu; `ok` nesie rovnakú jednorazovú vstupenku ako prihlásenie PIN-om. */
export type KioskPhonePoll =
  | Extract<KioskPinLogin, { result: "ok" }>
  | { result: "waiting" | "expired" | "not_valid" | "disabled" | "bad_request" };

export const KIOSK_LOGIN_PUNCH_RESULTS = [
  "ok",
  "duplicate",
  "bad_request",
  "bad_code",
  "closed_month",
  "expired",
  "not_valid",
] as const;
export type KioskLoginPunchResult = (typeof KIOSK_LOGIN_PUNCH_RESULTS)[number];

export interface KioskLoginPunchOutcome {
  result: KioskLoginPunchResult;
  sapId: string | null;
}

export interface KioskLoginPunchInput {
  loginId: string;
  code: string;
  direction: "IN" | "OUT";
  clientUuid: string;
}

export type KioskPinEnrollResult = "ok" | "bad_pin" | "bad_login" | "disabled" | "bad_request";

/** Osobné číslo, ktoré server pri prihlásení PIN-om prijme (7 až 8 číslic), a PIN (6 až 8 číslic). */
export const KIOSK_SAP_RE = /^[0-9]{7,8}$/;
export const KIOSK_PIN_RE = /^[0-9]{6,8}$/;
export const KIOSK_INVITE_CODE_RE = /^[0-9]{8}$/;

export interface KioskCallError {
  /** certificate/transport/other podľa classifySyncError, alebo bad_response, keď odpoveď nemá očakávaný tvar. */
  kind: SyncErrorKind | "bad_response";
  message: string;
  code: string | null;
}

export type KioskCall<T> = { ok: true; value: T } | { ok: false; error: KioskCallError };

export type KioskRpc = (
  fn: string,
  args: Record<string, unknown>,
) => PromiseLike<{
  data: unknown;
  error: { message?: string | null; code?: string | null } | null;
  status?: number | null;
}>;

// Funkcie kiosku zatiaľ nie sú v generovanom src/integrations/supabase/types.ts (generuje ho Lovable z databázy),
// preto sa volajú cez neutrálny tvar. Po pregenerovaní typov to ostane funkčné.
export const defaultKioskRpc: KioskRpc = (fn, args) =>
  (supabase as unknown as { rpc: KioskRpc }).rpc(fn, args);

type AbortableRpc = (
  fn: string,
  args: Record<string, unknown>,
) => { abortSignal: (signal: AbortSignal) => PromiseLike<Awaited<ReturnType<KioskRpc>>> };

/**
 * Volanie funkcie kiosku s časovým limitom (kiosk-timeout.ts): server, ktorý neodpovie, je pre kiosk rovnako nedostupný ako server,
 * ktorý vráti chybu spojenia. Používajú ho len funkcie kiosku v tomto súbore; správcovské volania (zmazanie a deaktivácia účtu)
 * ostávajú na `defaultKioskRpc` bez limitu: po limite by sa nevedelo, či server zmazanie už vykonal.
 */
export const timedKioskRpc: KioskRpc = (fn, args) =>
  withKioskTimeout((signal) =>
    (supabase as unknown as { rpc: AbortableRpc }).rpc(fn, args).abortSignal(signal),
  );

const DEVICE_KEY_RE = /^[0-9a-f]{64}$/;
export const isDeviceKey = (value: unknown): value is string =>
  typeof value === "string" && DEVICE_KEY_RE.test(value);

/** Nový náhodný kľúč zariadenia kiosku (256 bitov). Ukladá ho volajúci, nikdy ho nezapisuj do logov. */
export function generateDeviceKey(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return Array.from(bytes, (b) => b.toString(16).padStart(2, "0")).join("");
}

const isRecord = (v: unknown): v is Record<string, unknown> =>
  typeof v === "object" && v !== null && !Array.isArray(v);
const str = (v: unknown): string | null => (typeof v === "string" && v !== "" ? v : null);
const FP_RE = /^[0-9a-f]{64}$/;

export function parseRegistration(data: unknown): KioskRegistration | null {
  if (!isRecord(data)) return null;
  const kioskId = str(data["kiosk_id"]);
  const status = data["status"];
  if (kioskId === null) return null;
  if (status !== "pending" && status !== "active" && status !== "revoked") return null;
  return {
    kioskId,
    status,
    pairingCode: str(data["pairing_code"]),
    pairingExpiresAt: str(data["pairing_expires_at"]),
  };
}

export function parseSync(data: unknown): KioskSync | null {
  if (!isRecord(data)) return null;
  const serverTime = str(data["server_time"]);
  const kioskId = str(data["kiosk_id"]);
  if (serverTime === null || kioskId === null || Number.isNaN(Date.parse(serverTime))) return null;
  const rawKey = data["card_key"];
  if (rawKey !== null && rawKey !== undefined && !isCardKey(rawKey)) return null;
  if (!Array.isArray(data["cards"])) return null;
  const rawPinLogin = data["pin_login"];
  if (rawPinLogin !== undefined && rawPinLogin !== null && typeof rawPinLogin !== "boolean")
    return null;
  const rawPhoneLogin = data["phone_login"];
  if (rawPhoneLogin !== undefined && rawPhoneLogin !== null && typeof rawPhoneLogin !== "boolean")
    return null;
  const cards: KioskCard[] = [];
  for (const c of data["cards"]) {
    if (!isRecord(c)) return null;
    const sapId = str(c["sap_id"]);
    if (typeof c["fp"] !== "string" || !FP_RE.test(c["fp"]) || sapId === null) return null;
    cards.push({ fp: c["fp"], sapId });
  }
  return {
    serverTime,
    kioskId,
    label: str(data["label"]),
    cardKey: (rawKey as string | null | undefined) ?? null,
    cards,
    pinLogin: rawPinLogin === true,
    phoneLogin: rawPhoneLogin === true,
  };
}

/**
 * Odpoveď `kiosk_terminal_config` (migrácia 0035): projekcia konfigurácie platnej pre aktuálny mesiac organizácie kiosku. `doc` je null,
 * keď organizácia nemá verziu nastavení (kiosk ostane pri pevnom menu). Tvar tlačidiel vyhodnocuje `parseTerminalConfig`, nie táto funkcia.
 */
export interface KioskTerminalConfigReply {
  configVersion: string;
  ord: number;
  doc: unknown | null;
}

export function parseTerminalConfigReply(data: unknown): KioskTerminalConfigReply | null {
  if (!isRecord(data)) return null;
  const doc = data["doc"];
  if (doc === null || doc === undefined) return { configVersion: "", ord: 0, doc: null };
  if (!isRecord(doc)) return null;
  const ord = data["ord"];
  if (typeof ord !== "number" || !Number.isInteger(ord) || ord < 1) return null;
  const version = data["config_version"];
  if (version !== null && version !== undefined && typeof version !== "string") return null;
  return { configVersion: version ?? "", ord, doc };
}

/** Posledné razenie dňa v odpovedi servera (`null`/chýba = žiadne); neplatný tvar je `undefined`. */
function parseLastPunch(lp: unknown): KioskLastPunch | null | undefined {
  if (lp === null || lp === undefined) return null;
  if (!isRecord(lp)) return undefined;
  const code = str(lp["code"]);
  const clientTime = str(lp["client_time"]);
  if (
    (lp["direction"] !== "IN" && lp["direction"] !== "OUT") ||
    code === null ||
    clientTime === null
  )
    return undefined;
  return { direction: lp["direction"], code, clientTime };
}

export function parseTap(data: unknown): KioskTap | null {
  if (!isRecord(data)) return null;
  if (data["known"] === true) {
    const sapId = str(data["sap_id"]);
    if (sapId === null) return null;
    const lastPunch = parseLastPunch(data["last_punch"]);
    if (lastPunch === undefined) return null;
    const rawHasPin = data["has_pin"];
    if (rawHasPin !== undefined && rawHasPin !== null && typeof rawHasPin !== "boolean")
      return null;
    return {
      known: true,
      sapId,
      lastPunch,
      ...(data["attendance"] === false ? { noAttendance: true as const } : {}),
      hasPin: typeof rawHasPin === "boolean" ? rawHasPin : null,
    };
  }
  if (data["known"] === false) {
    const claimCode = str(data["claim_code"]);
    const expiresAt = str(data["expires_at"]);
    if (claimCode === null || expiresAt === null) return null;
    return { known: false, claimCode, expiresAt };
  }
  return null;
}

export function parsePunch(data: unknown): KioskPunchOutcome | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  const r = data["result"];
  const known =
    r === "ok" || r === "duplicate" || (KIOSK_PUNCH_FINAL_RESULTS as readonly string[]).includes(r);
  if (!known) return null;
  return { result: r as KioskPunchResult, sapId: str(data["sap_id"]) };
}

export function parsePinSet(data: unknown): KioskPinSetResult | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  const r = data["result"];
  return r === "ok" ||
    r === "already_set" ||
    r === "bad_pin" ||
    r === "bad_request" ||
    r === "unknown_card"
    ? r
    : null;
}

export function parsePinLogin(data: unknown): KioskPinLogin | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  const r = data["result"];
  if (r === "bad_login" || r === "disabled" || r === "bad_request") return { result: r };
  if (r !== "ok") return null;
  const loginId = str(data["login_id"]);
  const sapId = str(data["sap_id"]);
  if (loginId === null || sapId === null) return null;
  const lastPunch = parseLastPunch(data["last_punch"]);
  if (lastPunch === undefined) return null;
  return { result: "ok", loginId, sapId, lastPunch, expiresAt: str(data["expires_at"]) };
}

export function parsePhoneStart(data: unknown): KioskPhoneStart | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  const r = data["result"];
  if (r === "disabled" || r === "too_many") return { result: r };
  if (r !== "ok") return null;
  const id = str(data["id"]);
  const code = str(data["code"]);
  const ttl = data["ttl"];
  if (id === null || code === null || !/^[0-9]{6}$/.test(code)) return null;
  if (typeof ttl !== "number" || !Number.isInteger(ttl) || ttl <= 0) return null;
  return { result: "ok", id, code, ttl };
}

export function parsePhonePoll(data: unknown): KioskPhonePoll | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  const r = data["result"];
  if (
    r === "waiting" ||
    r === "expired" ||
    r === "not_valid" ||
    r === "disabled" ||
    r === "bad_request"
  )
    return { result: r };
  const login = parsePinLogin(data);
  return login !== null && login.result === "ok" ? login : null;
}

export function parseLoginPunch(data: unknown): KioskLoginPunchOutcome | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  const r = data["result"];
  if (!(KIOSK_LOGIN_PUNCH_RESULTS as readonly string[]).includes(r)) return null;
  return { result: r as KioskLoginPunchResult, sapId: str(data["sap_id"]) };
}

export function parsePinEnroll(data: unknown): KioskPinEnrollResult | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  const r = data["result"];
  return r === "ok" ||
    r === "bad_pin" ||
    r === "bad_login" ||
    r === "disabled" ||
    r === "bad_request"
    ? r
    : null;
}

/** Odmietnutie, ktoré sa neopakuje (fronta razenie zaparkuje), na rozdiel od ok/duplicate (hotovo) a chyby (skús neskôr). */
export const isFinalRejection = (r: KioskPunchResult): r is KioskPunchRejection =>
  r !== "ok" && r !== "duplicate";

export async function kioskCall<T>(
  rpc: KioskRpc,
  fn: string,
  args: Record<string, unknown>,
  parse: (data: unknown) => T | null,
): Promise<KioskCall<T>> {
  let res: Awaited<ReturnType<KioskRpc>>;
  try {
    res = await rpc(fn, args);
  } catch (e) {
    const message = e instanceof Error ? e.message : String(e);
    return { ok: false, error: { kind: classifySyncError(e), message, code: null } };
  }
  if (res.error) {
    const message = res.error.message ?? "Chyba spojenia";
    return {
      ok: false,
      error: {
        kind: classifySyncError(res.error, res.status),
        message,
        code: res.error.code ?? null,
      },
    };
  }
  const value = parse(res.data);
  if (value === null) {
    return {
      ok: false,
      error: { kind: "bad_response", message: `Neočakávaná odpoveď funkcie ${fn}.`, code: null },
    };
  }
  return { ok: true, value };
}

export const kioskRegister = (
  key: string,
  nameHint: string | null,
  rpc: KioskRpc = timedKioskRpc,
) => kioskCall(rpc, "kiosk_register", { _key: key, _name_hint: nameHint }, parseRegistration);

export const kioskSync = (key: string, rpc: KioskRpc = timedKioskRpc) =>
  kioskCall(rpc, "kiosk_sync", { _key: key }, parseSync);

/** Koľko razení kiosk ešte neodoslal (migrácia 0047). Funkcia nič nevracia; pri chybe alebo staršom serveri sa nič nedeje. */
export const kioskQueueReport = (key: string, waiting: number, rpc: KioskRpc = timedKioskRpc) =>
  kioskCall(rpc, "kiosk_queue_report", { _key: key, _waiting: waiting }, () => true as const);

/** Tlačidlá a názvy kódov z konfigurácie z Accessu (migrácia 0035). Pri chybe alebo chýbajúcej funkcii kiosk ostane pri doterajšej kópii. */
export const kioskTerminalConfig = (key: string, rpc: KioskRpc = timedKioskRpc) =>
  kioskCall(rpc, "kiosk_terminal_config", { _key: key }, parseTerminalConfigReply);

export const kioskTap = (key: string, fp: string, rpc: KioskRpc = timedKioskRpc) =>
  kioskCall(rpc, "kiosk_tap", { _key: key, _fp: fp }, parseTap);

export const kioskPunch = (key: string, p: KioskPunchInput, rpc: KioskRpc = timedKioskRpc) =>
  kioskCall(
    rpc,
    "kiosk_punch",
    {
      _key: key,
      _fp: p.fp,
      _code: p.code,
      _direction: p.direction,
      _client_uuid: p.clientUuid,
      _client_time: p.clientTime,
    },
    parsePunch,
  );

export const kioskPinSet = (key: string, fp: string, pin: string, rpc: KioskRpc = timedKioskRpc) =>
  kioskCall(rpc, "kiosk_pin_set", { _key: key, _fp: fp, _pin: pin }, parsePinSet);

/** Prihlásenie osobným číslom a PIN-om. PIN sa nikde nezapisuje ani neloguje; volajúci ho po odpovedi zahodí. */
export const kioskPinLogin = (
  key: string,
  sapId: string,
  pin: string,
  rpc: KioskRpc = timedKioskRpc,
) => kioskCall(rpc, "kiosk_pin_login", { _key: key, _sap: sapId, _pin: pin }, parsePinLogin);

/** Kód na prihlásenie mobilom. Nový kód nahradí predchádzajúci kód toho istého kiosku. */
export const kioskPhoneStart = (key: string, rpc: KioskRpc = timedKioskRpc) =>
  kioskCall(rpc, "kiosk_phone_start", { _key: key }, parsePhoneStart);

export const kioskPhonePoll = (key: string, id: string, rpc: KioskRpc = timedKioskRpc) =>
  kioskCall(rpc, "kiosk_phone_poll", { _key: key, _id: id }, parsePhonePoll);

/** Razenie po prihlásení PIN-om (vstupenka platí 90 s a jedno razenie). Čas razenia určí server; opakovanie s tým istým `clientUuid` je bezpečné. */
export const kioskLoginPunch = (
  key: string,
  p: KioskLoginPunchInput,
  rpc: KioskRpc = timedKioskRpc,
) =>
  kioskCall(
    rpc,
    "kiosk_login_punch",
    {
      _key: key,
      _login_id: p.loginId,
      _code: p.code,
      _direction: p.direction,
      _client_uuid: p.clientUuid,
    },
    parseLoginPunch,
  );

/** Prvý PIN pre človeka bez karty podľa jednorazového kódu od správcu. */
export const kioskPinEnroll = (
  key: string,
  sapId: string,
  code: string,
  pin: string,
  rpc: KioskRpc = timedKioskRpc,
) =>
  kioskCall(
    rpc,
    "kiosk_pin_enroll",
    { _key: key, _sap: sapId, _code: code, _pin: pin },
    parsePinEnroll,
  );

// ---------------------------------------------------------------------------------------------
// Nepotvrdené razenia a zabudnuté razenie (migrácia 0028)
// ---------------------------------------------------------------------------------------------

/** Ako sa zamestnanec na kiosku preukazuje: priloženou kartou (odtlačok), alebo vstupenkou z prihlásenia PIN-om. */
export type KioskIdentity = { fp: string } | { loginId: string };

const identityArgs = (id: KioskIdentity): Record<string, unknown> =>
  "fp" in id ? { _fp: id.fp, _login_id: null } : { _fp: null, _login_id: id.loginId };

export interface KioskUnverifiedItem {
  id: string;
  direction: "IN" | "OUT";
  code: string;
  clientTime: string;
  /** Dá sa požiadať o doplnenie (nie je starší ako 14 dní a mesiac nie je uzavretý). */
  canRequest: boolean;
}

export type KioskUnverifiedList =
  { result: "ok"; items: KioskUnverifiedItem[] } | { result: "not_valid" };

export const KIOSK_UNVERIFIED_ACT_RESULTS = [
  "ok",
  "duplicate",
  "not_valid",
  "not_found",
  "bad_request",
  "closed_month",
  "bad_time",
  "too_many",
] as const;
export type KioskUnverifiedActResult = (typeof KIOSK_UNVERIFIED_ACT_RESULTS)[number];

export const KIOSK_FORGOT_RESULTS = [
  "ok",
  "duplicate",
  "not_valid",
  "bad_request",
  "bad_code",
  "bad_time",
  "closed_month",
  "too_many",
] as const;
export type KioskForgotResult = (typeof KIOSK_FORGOT_RESULTS)[number];

export function parseUnverifiedList(data: unknown): KioskUnverifiedList | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  if (data["result"] === "not_valid") return { result: "not_valid" };
  if (data["result"] !== "ok" || !Array.isArray(data["items"])) return null;
  const items: KioskUnverifiedItem[] = [];
  for (const raw of data["items"]) {
    if (!isRecord(raw)) return null;
    const id = str(raw["id"]);
    const code = str(raw["code"]);
    const clientTime = str(raw["client_time"]);
    const direction = raw["direction"];
    if (
      id === null ||
      code === null ||
      clientTime === null ||
      Number.isNaN(Date.parse(clientTime)) ||
      (direction !== "IN" && direction !== "OUT") ||
      typeof raw["can_request"] !== "boolean"
    )
      return null;
    items.push({ id, direction, code, clientTime, canRequest: raw["can_request"] });
  }
  return { result: "ok", items };
}

export function parseUnverifiedAct(data: unknown): KioskUnverifiedActResult | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  return (KIOSK_UNVERIFIED_ACT_RESULTS as readonly string[]).includes(data["result"])
    ? (data["result"] as KioskUnverifiedActResult)
    : null;
}

export function parseForgot(data: unknown): KioskForgotResult | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  return (KIOSK_FORGOT_RESULTS as readonly string[]).includes(data["result"])
    ? (data["result"] as KioskForgotResult)
    : null;
}

/** Nepotvrdené razenia zamestnanca (PIN z offline fronty, ktorý server neprijal). Odpoveď nehovorí, prečo sa neprijali. */
export const kioskUnverifiedList = (
  key: string,
  id: KioskIdentity,
  rpc: KioskRpc = timedKioskRpc,
) =>
  kioskCall(rpc, "kiosk_unverified_list", { _key: key, ...identityArgs(id) }, parseUnverifiedList);

/** Žiadosť o doplnenie nepotvrdeného razenia (`request`, rozhodne vedúci) alebo jeho zahodenie (`dismiss`, „nebolo moje“). */
export const kioskUnverifiedAct = (
  key: string,
  id: KioskIdentity,
  rejectId: string,
  action: "request" | "dismiss",
  rpc: KioskRpc = timedKioskRpc,
) =>
  kioskCall(
    rpc,
    "kiosk_unverified_act",
    { _key: key, ...identityArgs(id), _reject_id: rejectId, _action: action },
    parseUnverifiedAct,
  );

export interface KioskForgotInput {
  code: string;
  direction: "IN" | "OUT";
  /** Čas zabudnutého razenia (ISO 8601). */
  atTime: string;
}

/** Zabudnuté razenie zadané na kiosku: vznikne len žiadosť o opravu, ktorú schváli vedúci. */
export const kioskForgotRequest = (
  key: string,
  id: KioskIdentity,
  p: KioskForgotInput,
  rpc: KioskRpc = timedKioskRpc,
) =>
  kioskCall(
    rpc,
    "kiosk_forgot_request",
    {
      _key: key,
      ...identityArgs(id),
      _code: p.code,
      _direction: p.direction,
      _at_time: p.atTime,
    },
    parseForgot,
  );

// ---------------------------------------------------------------------------------------------
// Môj mesiac a žiadosti zamestnanca z kiosku (migrácia 0031)
// ---------------------------------------------------------------------------------------------

export const KIOSK_CORRECTION_RESULTS = [
  "ok",
  "duplicate",
  "not_valid",
  "bad_request",
  "bad_code",
  "bad_time",
  "closed_month",
  "too_many",
] as const;
export type KioskCorrectionResult = (typeof KIOSK_CORRECTION_RESULTS)[number];

export const KIOSK_VOID_RESULTS = [
  "ok",
  "duplicate",
  "not_valid",
  "not_found",
  "already_voided",
  "closed_month",
  "too_old",
  "bad_request",
  "too_many",
] as const;
export type KioskVoidResult = (typeof KIOSK_VOID_RESULTS)[number];

/** Čakajúca žiadosť o opravu (čo zamestnanec už poslal a vedúci ešte nerozhodol). */
export interface KioskPendingCorrection {
  code: string;
  direction: "IN" | "OUT";
  atTime: string;
}

/** Mesiac zamestnanca tak, ako ho vráti server: vstupy pre `buildMonth` (month.ts) a čakajúce žiadosti. */
export interface KioskMonthData {
  /** rrrr-mm */
  month: string;
  year: number;
  monthNumber: number;
  dailyFund: number | null;
  settings: MonthSettings;
  plan: MonthPlan | null;
  punches: RawPunch[];
  pendingVoids: number[];
  pendingCorrections: KioskPendingCorrection[];
}

export type KioskMonthResponse =
  { result: "ok"; data: KioskMonthData } | { result: "not_valid" | "bad_month" };

const MONTH_RE = /^([0-9]{4})-(0[1-9]|1[0-2])$/;

/**
 * Odpoveď `kiosk_month`. Čo nesedí (iný tvar razenia, nastavenia, mesiac nezhodný s nastaveniami), je chyba odpovede: radšej
 * žiadne číslo než číslo, ktorému sa nedá veriť. Plán, ktorý nesedí, je „plán nie je“ (dni sú potom nepotvrdené), ako v aplikácii.
 */
export function parseKioskMonth(data: unknown): KioskMonthResponse | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  if (data["result"] === "not_valid" || data["result"] === "bad_month")
    return { result: data["result"] };
  if (data["result"] !== "ok") return null;
  const month = str(data["month"]);
  const parts = month === null ? null : MONTH_RE.exec(month);
  if (month === null || parts === null) return null;
  const year = Number(parts[1]);
  const monthNumber = Number(parts[2]);
  const fund = data["daily_fund"];
  if (fund !== null && fund !== undefined && (typeof fund !== "number" || !Number.isFinite(fund)))
    return null;
  let settings: MonthSettings;
  try {
    settings = parseSettingsForMonth(data["settings"]);
  } catch {
    return null;
  }
  if (settings.month !== month) return null;
  if (!Array.isArray(data["punches"]) || !Array.isArray(data["pending_voids"])) return null;
  if (!Array.isArray(data["pending_corrections"])) return null;
  const punches: RawPunch[] = [];
  for (const raw of data["punches"]) {
    if (!isRecord(raw)) return null;
    const id = raw["id"];
    const code = str(raw["code"]);
    const clientTime = str(raw["client_time"]);
    const drift = raw["drift_minutes"];
    const source = str(raw["source"]);
    const verification = raw["device_verification"];
    if (
      typeof id !== "number" ||
      !Number.isSafeInteger(id) ||
      code === null ||
      clientTime === null ||
      Number.isNaN(Date.parse(clientTime)) ||
      (raw["direction"] !== "IN" && raw["direction"] !== "OUT") ||
      (drift !== null && drift !== undefined && typeof drift !== "number") ||
      source === null ||
      typeof raw["voided"] !== "boolean" ||
      (verification !== null && verification !== undefined && typeof verification !== "string")
    )
      return null;
    punches.push({
      id,
      code,
      direction: raw["direction"],
      clientTime,
      driftMinutes: drift ?? 0,
      source,
      voided: raw["voided"],
      deviceVerification: verification ?? null,
    });
  }
  const pendingVoids: number[] = [];
  for (const id of data["pending_voids"]) {
    if (typeof id !== "number" || !Number.isSafeInteger(id)) return null;
    pendingVoids.push(id);
  }
  const pendingCorrections: KioskPendingCorrection[] = [];
  for (const raw of data["pending_corrections"]) {
    if (!isRecord(raw)) return null;
    const code = str(raw["code"]);
    const atTime = str(raw["at_time"]);
    if (
      code === null ||
      atTime === null ||
      Number.isNaN(Date.parse(atTime)) ||
      (raw["direction"] !== "IN" && raw["direction"] !== "OUT")
    )
      return null;
    pendingCorrections.push({ code, direction: raw["direction"], atTime });
  }
  return {
    result: "ok",
    data: {
      month,
      year,
      monthNumber,
      dailyFund: typeof fund === "number" ? fund : null,
      settings,
      plan: parseMonthPlan(data["plan"], { y: year, m: monthNumber }),
      punches,
      pendingVoids,
      pendingCorrections,
    },
  };
}

export function parseCorrectionResult(data: unknown): KioskCorrectionResult | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  return (KIOSK_CORRECTION_RESULTS as readonly string[]).includes(data["result"])
    ? (data["result"] as KioskCorrectionResult)
    : null;
}

export function parseVoidResult(data: unknown): KioskVoidResult | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  return (KIOSK_VOID_RESULTS as readonly string[]).includes(data["result"])
    ? (data["result"] as KioskVoidResult)
    : null;
}

/**
 * Server ešte nemá migráciu 0031 (funkcia `kiosk_month` a spol. neexistuje). Kiosk vtedy ukáže „zatiaľ nedostupné“,
 * všetko ostatné (razenie, zabudnuté razenie, PIN) funguje ďalej.
 */
export const kioskFunctionMissing = (error: KioskCallError): boolean =>
  error.code === "PGRST202" || error.code === "42883";

/** Mesiac zamestnanca na kiosku (aktuálny alebo predchádzajúci; `month` = null je aktuálny). */
export function kioskMonth(
  key: string,
  id: KioskIdentity,
  month: { y: number; m: number } | null,
  rpc: KioskRpc = timedKioskRpc,
) {
  const arg = month ? `${month.y}-${String(month.m).padStart(2, "0")}` : null;
  return kioskCall(
    rpc,
    "kiosk_month",
    { _key: key, ...identityArgs(id), _month: arg ? `${arg}-01` : null },
    (data) => {
      const parsed = parseKioskMonth(data);
      // Odpoveď za iný mesiac, než sa pýtalo, sa neukáže: číslo by sa čítalo ako za mesiac na obrazovke.
      if (parsed && parsed.result === "ok" && arg !== null && parsed.data.month !== arg)
        return null;
      return parsed;
    },
  );
}

export interface KioskCorrectionItem {
  code: string;
  direction: "IN" | "OUT";
  /** ISO 8601 */
  atTime: string;
}

/**
 * Žiadosť o opravu z kiosku: jedna položka (chýbajúce razenie) alebo dve (prerušenie „od – do“: odchod s kódom prerušenia a návrat
 * do práce). Všetko alebo nič; rozhodne vedúci. `reason` je dôvod zo zoznamu na kiosku (3 až 500 znakov).
 */
export function kioskCorrectionRequest(
  key: string,
  id: KioskIdentity,
  items: readonly KioskCorrectionItem[],
  reason: string,
  rpc: KioskRpc = timedKioskRpc,
) {
  return kioskCall(
    rpc,
    "kiosk_correction_request",
    {
      _key: key,
      ...identityArgs(id),
      _items: items.map((i) => ({ code: i.code, direction: i.direction, at_time: i.atTime })),
      _reason: reason,
    },
    parseCorrectionResult,
  );
}

/** Žiadosť o zneplatnenie vlastného razenia (napr. dvojité razenie). Rozhodne vedúci. */
export const kioskVoidRequest = (
  key: string,
  id: KioskIdentity,
  punchId: number,
  reason: string,
  rpc: KioskRpc = timedKioskRpc,
) =>
  kioskCall(
    rpc,
    "kiosk_void_request",
    { _key: key, ...identityArgs(id), _punch_id: punchId, _reason: reason },
    parseVoidResult,
  );

// ---------------------------------------------------------------------------------------------
// Schvaľovanie vedúcim a zástupcom na kiosku (migrácia 0037): vždy karta + kiosk PIN
// ---------------------------------------------------------------------------------------------

export interface KioskApprovalInfo {
  approver: boolean;
  hasPin: boolean;
  pending: number;
}
export type KioskApprovalLogin =
  | { result: "ok"; session: string }
  | { result: "bad_pin" | "no_pin" | "not_valid" | "bad_request" };
/** Druhy žiadostí; `absence…` pozná server od migrácie 0039 (žiadosť, zrušenie schválenej, vzatie na vedomie). */
export const APPROVAL_KINDS = [
  "correction",
  "void",
  "absence",
  "absence_cancel",
  "absence_ack",
] as const;
export type KioskApprovalDays = Pick<AbsenceItem, "from" | "to" | "halfStartMin" | "halfMin">;
export interface KioskApprovalItem {
  kind: (typeof APPROVAL_KINDS)[number];
  id: string;
  sapId: string | null;
  code: string;
  direction: "IN" | "OUT";
  atTime: string;
  reason: string;
  /** Dni neprítomnosti (len druhy `absence…`). */
  days?: KioskApprovalDays;
}
export type KioskApprovalList =
  { result: "ok"; total: number; items: KioskApprovalItem[] } | { result: "expired" };
export const KIOSK_APPROVAL_RESULTS = [
  "ok",
  "expired",
  "gone",
  "not_allowed",
  "closed_month",
  "failed",
  "bad_request",
] as const;
export type KioskApprovalResult = (typeof KIOSK_APPROVAL_RESULTS)[number];

const isCount = (v: unknown): v is number =>
  typeof v === "number" && Number.isSafeInteger(v) && v >= 0;

/** Karta, ktorá neplatí, je „nie je schvaľovateľ“: tlačidlo sa neukáže. */
export function parseApprovalInfo(data: unknown): KioskApprovalInfo | null {
  if (!isRecord(data)) return null;
  if (data["result"] === "not_valid") return { approver: false, hasPin: false, pending: 0 };
  const { approver, has_pin: hasPin, pending } = data;
  if (
    data["result"] !== "ok" ||
    typeof approver !== "boolean" ||
    typeof hasPin !== "boolean" ||
    !isCount(pending)
  )
    return null;
  return { approver, hasPin, pending };
}

export function parseApprovalLogin(data: unknown): KioskApprovalLogin | null {
  if (!isRecord(data)) return null;
  const r = data["result"];
  if (r === "ok") {
    const session = str(data["session"]);
    return session === null ? null : { result: "ok", session };
  }
  return r === "bad_pin" || r === "no_pin" || r === "not_valid" || r === "bad_request"
    ? { result: r }
    : null;
}

const isApprovalKind = (v: string): v is KioskApprovalItem["kind"] =>
  (APPROVAL_KINDS as readonly string[]).includes(v);

/** Dni neprítomnosti (len druhy `absence…`); `null` = položka ich nemá. */
function parseApprovalDays(raw: Record<string, unknown>): KioskApprovalDays | null {
  const from = str(raw["date_from"]);
  const to = str(raw["date_to"]);
  if (from === null || to === null) return null;
  const { half_start_min: start, half_min: len } = raw;
  return {
    from,
    to,
    halfStartMin: isCount(start) ? start : null,
    halfMin: isCount(len) ? len : null,
  };
}

export function parseApprovalList(data: unknown): KioskApprovalList | null {
  if (!isRecord(data)) return null;
  if (data["result"] === "expired") return { result: "expired" };
  if (data["result"] !== "ok" || !isCount(data["total"]) || !Array.isArray(data["items"]))
    return null;
  const items: KioskApprovalItem[] = [];
  for (const raw of data["items"]) {
    if (!isRecord(raw)) return null;
    const { kind, direction, reason } = raw;
    const id = str(raw["id"]);
    const code = str(raw["code"]);
    const atTime = str(raw["at_time"]);
    const days = parseApprovalDays(raw);
    if (
      typeof kind !== "string" ||
      !isApprovalKind(kind) ||
      (direction !== "IN" && direction !== "OUT") ||
      id === null ||
      code === null ||
      atTime === null ||
      Number.isNaN(Date.parse(atTime))
    )
      return null;
    items.push({
      kind,
      id,
      sapId: str(raw["sap_id"]),
      code,
      direction,
      atTime,
      reason: typeof reason === "string" ? reason : "",
      ...(days ? { days } : {}),
    });
  }
  return { result: "ok", total: data["total"], items };
}

export function parseApprovalResult(data: unknown): KioskApprovalResult | null {
  if (!isRecord(data) || typeof data["result"] !== "string") return null;
  return (KIOSK_APPROVAL_RESULTS as readonly string[]).includes(data["result"])
    ? (data["result"] as KioskApprovalResult)
    : null;
}

// ---------------------------------------------------------------------------------------------
// Neprítomnosť na celé dni alebo pol dňa (migrácia 0039)
// ---------------------------------------------------------------------------------------------

export type KioskAbsenceInfo =
  { result: "ok"; types: AbsenceType[]; items: AbsenceItem[] } | { result: "not_valid" };

export function parseKioskAbsenceInfo(data: unknown): KioskAbsenceInfo | null {
  if (!isRecord(data)) return null;
  if (data["result"] === "not_valid") return { result: "not_valid" };
  const types = parseAbsenceTypes(data["types"]);
  const items = parseAbsenceItems(data["items"]);
  return data["result"] === "ok" && types && items ? { result: "ok", types, items } : null;
}

export type KioskAbsenceAction =
  | { op: "request"; code: string; from: string; to: string; half_start: number | null }
  | { op: "cancel"; id: string; from: string | null }
  | { op: "extend"; id: string; to: string };

const absenceArgs = (key: string, id: KioskIdentity, op: string, p: Record<string, unknown>) => ({
  _key: key,
  ...identityArgs(id),
  _op: op,
  _p: p,
});

export const kioskAbsenceInfo = (key: string, id: KioskIdentity, rpc: KioskRpc = timedKioskRpc) =>
  kioskCall(rpc, "kiosk_absence", absenceArgs(key, id, "info", {}), parseKioskAbsenceInfo);

export const kioskAbsencePreview = (
  key: string,
  id: KioskIdentity,
  from: string,
  to: string,
  rpc: KioskRpc = timedKioskRpc,
) =>
  kioskCall(
    rpc,
    "kiosk_absence",
    absenceArgs(key, id, "preview", { from, to }),
    parseAbsencePreview,
  );

export const kioskAbsenceAct = (
  key: string,
  id: KioskIdentity,
  { op, ...p }: KioskAbsenceAction,
  rpc: KioskRpc = timedKioskRpc,
) => kioskCall(rpc, "kiosk_absence", absenceArgs(key, id, op, p), parseAbsenceResult);

export const kioskApprovalInfo = (key: string, fp: string, rpc: KioskRpc = timedKioskRpc) =>
  kioskCall(rpc, "kiosk_approval_info", { _key: key, _fp: fp }, parseApprovalInfo);

export const kioskApprovalLogin = (
  key: string,
  fp: string,
  pin: string,
  rpc: KioskRpc = timedKioskRpc,
) => kioskCall(rpc, "kiosk_approval_login", { _key: key, _fp: fp, _pin: pin }, parseApprovalLogin);

export const kioskApprovalList = (
  key: string,
  fp: string,
  session: string,
  rpc: KioskRpc = timedKioskRpc,
) =>
  kioskCall(
    rpc,
    "kiosk_approval_list",
    { _key: key, _fp: fp, _session: session },
    parseApprovalList,
  );

export const kioskApprovalDecide = (
  key: string,
  fp: string,
  session: string,
  item: Pick<KioskApprovalItem, "kind" | "id">,
  approve: boolean,
  rpc: KioskRpc = timedKioskRpc,
) =>
  kioskCall(
    rpc,
    "kiosk_approval_decide",
    {
      _key: key,
      _fp: fp,
      _session: session,
      _kind: item.kind,
      _id: item.id,
      _approve: approve,
    },
    parseApprovalResult,
  );
