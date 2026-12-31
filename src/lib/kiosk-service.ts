// Servis kiosku: volanie miestnej služby (tools/kiosk/servis/servis_kiosku.py) na 127.0.0.1. Funguje bez siete aj bez servera dochádzky.
// Servisný PIN overuje len táto služba; stránka si ho pamätá, kým je servisná obrazovka otvorená, a nikam ho neukladá.

export const SERVICE_URL = "http://127.0.0.1:8766/prikaz";
export const SERVICE_PIN_RE = /^[0-9]{6,12}$/;

export type ServiceAction = "stav" | "okno" | "pocitac";

export interface KioskServiceStatus {
  networks: string[];
  defaultVia: string | null;
  diskFreePct: number | null;
  uptimeMin: number | null;
  clockSynced: boolean | null;
}

export type ServiceReply =
  | { kind: "ok"; status: KioskServiceStatus | null }
  | { kind: "bad_pin" }
  | { kind: "locked"; minutes: number }
  /** Služba na kiosku nie je alebo neodpovedá. */
  | { kind: "unavailable" }
  /** Služba beží, ale PIN sa nedá overiť alebo odpoveď nie je známa. */
  | { kind: "error" };

const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);

function parseStatus(v: unknown): KioskServiceStatus | null {
  if (typeof v !== "object" || v === null) return null;
  const o = v as Record<string, unknown>;
  return {
    networks: Array.isArray(o["siete"])
      ? o["siete"].filter((s): s is string => typeof s === "string")
      : [],
    defaultVia: typeof o["internet_cez"] === "string" ? o["internet_cez"] : null,
    diskFreePct: num(o["volny_disk_pct"]),
    uptimeMin: num(o["bezi_minut"]),
    clockSynced: typeof o["cas_zosuladeny"] === "boolean" ? o["cas_zosuladeny"] : null,
  };
}

export function parseServiceReply(v: unknown): ServiceReply {
  const o = (typeof v === "object" && v !== null ? v : {}) as Record<string, unknown>;
  if (o["vysledok"] === "ok") return { kind: "ok", status: parseStatus(o["stav"]) };
  if (o["vysledok"] === "zly_pin") return { kind: "bad_pin" };
  if (o["vysledok"] === "zamknute")
    return { kind: "locked", minutes: Math.max(1, Math.ceil((num(o["sekund"]) ?? 900) / 60)) };
  return { kind: "error" };
}

export async function callKioskService(
  pin: string,
  action: ServiceAction,
  fetchImpl: typeof fetch = fetch,
): Promise<ServiceReply> {
  let response: Response;
  try {
    response = await fetchImpl(SERVICE_URL, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ pin, akcia: action }),
      cache: "no-store",
      credentials: "omit",
      signal: AbortSignal.timeout(15_000),
    });
  } catch {
    return { kind: "unavailable" };
  }
  try {
    return parseServiceReply(await response.json());
  } catch {
    return { kind: "error" };
  }
}
