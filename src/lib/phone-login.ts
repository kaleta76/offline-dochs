// Prihlásenie na kiosku mobilom, strana zamestnanca (migrácia 0038): dve malé volania cez POST RPC.
//
//  * `my_kiosk_phone_login`: má sa prihlásenému ponúknuť? (organizácia to zapla a zamestnanec nerazí z aplikácie),
//  * `phone_login_claim`: potvrdenie kódu, ktorý ukazuje kiosk. Najprv náhľad (názov kiosku), potom potvrdenie.
//
// Mobil nikdy nerazí; razí sa až ťuknutím na kiosku. Kód sa nikde neukladá. O nároku a limitoch rozhoduje len databáza.
import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { isMissingFunction } from "./rpc-helpers";

type Reply = PromiseLike<{
  data: unknown;
  error: { code?: string | null; message?: string | null } | null;
}>;
/** Neutrálny tvar klienta: funkcie z migrácie 0038 zatiaľ nie sú v generovanom `types.ts`. */
export interface PhoneLoginRpc {
  rpc(fn: string, args?: Record<string, unknown>): Reply;
}
const defaultClient = supabase as unknown as PhoneLoginRpc;

export const PHONE_CODE_RE = /^[0-9]{6}$/;

export type PhoneClaim =
  | { result: "preview" | "ok"; kiosk: string }
  | { result: "invalid" | "too_many" | "disabled" | "not_allowed" | "bad_request" };

export const PHONE_CLAIM_FAILED_MESSAGE = "Nepodarilo sa spojiť so serverom. Skúste to znova.";

export function parsePhoneClaim(data: unknown): PhoneClaim | null {
  if (typeof data !== "object" || data === null || Array.isArray(data)) return null;
  const { result, kiosk } = data as Record<string, unknown>;
  if (result === "preview" || result === "ok")
    return { result, kiosk: typeof kiosk === "string" ? kiosk : "" };
  return result === "invalid" ||
    result === "too_many" ||
    result === "disabled" ||
    result === "not_allowed" ||
    result === "bad_request"
    ? { result }
    : null;
}

/** `false` aj pre databázu bez migrácie 0038. Chyba spojenia je výnimka. */
export async function loadPhoneLoginOffered(
  client: PhoneLoginRpc = defaultClient,
): Promise<boolean> {
  const res = await client.rpc("my_kiosk_phone_login");
  if (res.error) {
    if (isMissingFunction(res.error)) return false;
    throw res.error;
  }
  return res.data === true;
}

export async function claimPhoneLogin(
  code: string,
  confirm: boolean,
  client: PhoneLoginRpc = defaultClient,
): Promise<PhoneClaim> {
  const res = await client.rpc("phone_login_claim", { _code: code, _confirm: confirm });
  if (res.error) throw new Error(PHONE_CLAIM_FAILED_MESSAGE);
  const claim = parsePhoneClaim(res.data);
  if (claim === null) throw new Error(PHONE_CLAIM_FAILED_MESSAGE);
  return claim;
}

export const PHONE_LOGIN_QUERY_KEY = "kiosk-phone-login";

/** Ponuka „Kiosk“ v mobile. Voľba sa mení zriedka, preto sa pýta najviac raz za 5 minút; neúspech ponuku len neukáže. */
export function usePhoneLoginOffered(
  userId: string | undefined,
  enabled: boolean,
  client?: PhoneLoginRpc,
) {
  return useQuery({
    queryKey: [PHONE_LOGIN_QUERY_KEY, userId],
    enabled: !!userId && enabled,
    queryFn: () => loadPhoneLoginOffered(client),
    retry: false,
    staleTime: 5 * 60 * 1000,
    refetchOnWindowFocus: false,
  });
}
