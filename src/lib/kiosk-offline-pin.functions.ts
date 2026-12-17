import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { SEALED_RE } from "./kiosk-offline-pin";

// PIN na kiosku bez siete (migrácia 0028). Obe funkcie sú verejné (kiosk nemá účet); chránia ich kľúč zariadenia kiosku
// (databáza ho overí) a súkromný kľúč servera. Logika je v kiosk-offline-pin.server.ts; `*.functions.ts` ide aj do klienta,
// preto sa serverové súbory načítavajú až vo vnútri funkcie.

const sendSchema = z.object({
  key: z.string().regex(/^[0-9a-f]{64}$/),
  sealed: z.string().regex(SEALED_RE),
  code: z.string().min(1).max(20),
  direction: z.enum(["IN", "OUT"]),
  clientUuid: z.uuid(),
  clientTime: z
    .string()
    .max(40)
    .refine((v) => !Number.isNaN(Date.parse(v)), "Neplatný čas."),
});

/** Verejný kľúč servera pre kiosky (`null`, keď server súkromný kľúč nemá: offline PIN sa potom neponúka). */
export const kioskOfflinePublicKey = createServerFn({ method: "POST" }).handler(async () => {
  const { loadOfflinePinKey } = await import("./kiosk-offline-pin.server");
  const key = await loadOfflinePinKey();
  return { publicKey: key?.publicSpki ?? null, keyId: key?.keyId ?? null };
});

/**
 * Dodatočné overenie PIN-u z fronty kiosku: rozpečatí dávku a zavolá `kiosk_offline_pin_punch` so service role.
 * Odpoveď neprezradí, či PIN sedel (pozri migráciu 0028).
 */
export const kioskOfflinePinPunch = createServerFn({ method: "POST" })
  .inputValidator((v: unknown) => sendSchema.parse(v))
  .handler(async ({ data }) => {
    const { loadOfflinePinKey, offlinePinCore } = await import("./kiosk-offline-pin.server");
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const rpc = (fn: string, args: Record<string, unknown>) =>
      (supabaseAdmin as unknown as { rpc: Parameters<typeof offlinePinCore>[2] }).rpc(fn, args);
    return { result: await offlinePinCore(data, await loadOfflinePinKey(), rpc) };
  });
