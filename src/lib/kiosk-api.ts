// Klient funkcií kiosku (migrácia 0024): kiosk_register, kiosk_sync, kiosk_tap, kiosk_punch, kiosk_pin_set.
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
}

export type KioskTap =
  | {
      known: true;
      sapId: string;
      lastPunch: { direction: "IN" | "OUT"; code: string; clientTime: string } | null;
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
  };
}

export function parseTap(data: unknown): KioskTap | null {
  if (!isRecord(data)) return null;
  if (data["known"] === true) {
    const sapId = str(data["sap_id"]);
    if (sapId === null) return null;
    const lp = data["last_punch"];
    if (lp === null || lp === undefined) return { known: true, sapId, lastPunch: null };
    if (!isRecord(lp)) return null;
    const code = str(lp["code"]);
    const clientTime = str(lp["client_time"]);
    if (
      (lp["direction"] !== "IN" && lp["direction"] !== "OUT") ||
      code === null ||
      clientTime === null
    )
      return null;
    return { known: true, sapId, lastPunch: { direction: lp["direction"], code, clientTime } };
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
  rpc: KioskRpc = defaultKioskRpc,
) => kioskCall(rpc, "kiosk_register", { _key: key, _name_hint: nameHint }, parseRegistration);

export const kioskSync = (key: string, rpc: KioskRpc = defaultKioskRpc) =>
  kioskCall(rpc, "kiosk_sync", { _key: key }, parseSync);

export const kioskTap = (key: string, fp: string, rpc: KioskRpc = defaultKioskRpc) =>
  kioskCall(rpc, "kiosk_tap", { _key: key, _fp: fp }, parseTap);

export const kioskPunch = (key: string, p: KioskPunchInput, rpc: KioskRpc = defaultKioskRpc) =>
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

export const kioskPinSet = (
  key: string,
  fp: string,
  pin: string,
  rpc: KioskRpc = defaultKioskRpc,
) => kioskCall(rpc, "kiosk_pin_set", { _key: key, _fp: fp, _pin: pin }, parsePinSet);
