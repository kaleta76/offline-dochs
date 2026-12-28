// Smie zamestnancovi platiť razenie z aplikácie (PWA)? Voľba „razenie z aplikácie“ po zamestnancoch (migrácia 0027, návrh
// claude/kiosk-pin-a-prepinac-navrh-16-12-2026.md v projekte). Spravuje ju správca v Správe (karta Prevádzka).
//
// Číta sa jedným POST dopytom (RPC `my_app_punch`, bez parametrov; prihlásený zamestnanec dostane len odpoveď pre seba). Odpoveď slúži len
// na zobrazenie: terminál pri vypnutej voľbe neukáže tlačidlá razenia a nezaregistruje zariadenie. Od migrácie 0036 voľbu vynucuje aj server
// (spúšťač `c_punches_app_guard`: nové razenie odmietne, razenie spred vypnutia prijme), preto smie byť každá neistota v prospech razenia:
//   * funkcia v databáze ešte nie je (PGRST202): razenie je povolené;
//   * chyba spojenia alebo neplatná odpoveď: ostáva posledná známa hodnota, a ak nijaká nie je, razenie je povolené.
// Do úložiska zariadenia sa ukladá len áno/nie pre daný účet (kľúč `app-punch:<id účtu>`), nič iné; hodnota z úložiska je len nápoveda a pri
// ďalšom spojení ju nahradí odpoveď servera. Razenia, ktoré už sú vo fronte zariadenia, sa touto voľbou nijako nedotknú.
import { supabase } from "@/integrations/supabase/client";
import { isMissingFunction } from "./rpc-helpers";

type Reply = PromiseLike<{
  data: unknown;
  error: { code?: string | null; message?: string | null } | null;
}>;
/** Neutrálny tvar klienta: funkcia z migrácie 0027 zatiaľ nie je v generovanom `types.ts`. */
export interface AppPunchRpc {
  rpc(fn: "my_app_punch"): Reply;
}
const defaultClient = supabase as unknown as AppPunchRpc;

export const INVALID_APP_PUNCH_MESSAGE = "Server vrátil neplatnú odpoveď o razení z aplikácie.";

// Ak funkcia chýba, zapamätáme si to len v pamäti stránky, aby sa dopyt zbytočne neopakoval pri každom obnovení.
let rpcMissing = false;

/** Len pre testy. */
export function resetAppPunchStateForTests(): void {
  rpcMissing = false;
}

/** `true` = razenie z aplikácie je povolené (aj keď databáza funkciu ešte nemá). Chyba spojenia alebo neplatná odpoveď je výnimka. */
export async function loadAppPunch(client: AppPunchRpc = defaultClient): Promise<boolean> {
  if (rpcMissing) return true;
  const res = await client.rpc("my_app_punch");
  if (res.error) {
    if (isMissingFunction(res.error)) {
      rpcMissing = true;
      return true;
    }
    throw res.error;
  }
  if (typeof res.data !== "boolean") throw new Error(INVALID_APP_PUNCH_MESSAGE);
  return res.data;
}

export const appPunchCacheKey = (userId: string): string => `app-punch:${userId}`;

/** Posledná známa odpoveď servera pre účet; `null`, keď nie je (alebo je poškodená). */
export function readAppPunchCache(
  storage: Pick<Storage, "getItem">,
  userId: string,
): boolean | null {
  try {
    const raw = storage.getItem(appPunchCacheKey(userId));
    return raw === "1" ? true : raw === "0" ? false : null;
  } catch {
    return null;
  }
}

export function writeAppPunchCache(
  storage: Pick<Storage, "setItem">,
  userId: string,
  allowed: boolean,
): void {
  try {
    storage.setItem(appPunchCacheKey(userId), allowed ? "1" : "0");
  } catch {
    /* razenie nesmie závisieť od úložiska */
  }
}

/** Čo ukáže terminál: `unknown` = server ani úložisko zatiaľ nepovedali nič (razenie sa nezakazuje). */
export type AppPunchState = "allowed" | "denied" | "unknown";

export const appPunchState = (value: boolean | null | undefined): AppPunchState =>
  value === true ? "allowed" : value === false ? "denied" : "unknown";
