import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import type { AdminRpc } from "./hr-envelope.server";

// Šifrovanie dávok s HR (kontrakt 1.11.0): časť, na ktorú treba súkromný kľúč servera. Kto je správca, rozhodne databáza (hr_transfer_overview).
// Logika je v hr-envelope.server.ts; `*.functions.ts` ide aj do klienta, preto sa serverový súbor načítava až vo vnútri funkcie.

type Caller = {
  rpc(
    fn: string,
    args?: Record<string, unknown>,
  ): PromiseLike<{ data: unknown; error: { message: string } | null }>;
};
const adminRpc =
  (client: unknown): AdminRpc =>
  async (fn, args = {}) => {
    const { data, error } = await (client as Caller).rpc(fn, args);
    if (error) throw new Error(error.message);
    return data;
  };

/** Verejný kľúč aplikácie (súbor .dochsk v base64 a odtlačok); null, keď server kľúče nemá. */
export const hrServerKey = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }) => {
    const m = await import("./hr-envelope.server");
    return m.publicKeyCore(adminRpc(context.supabase), await m.loadServerKeys());
  });

/** Zašifrovaná dávka na stiahnutie (`batch` = číslo uloženej dávky, null = len potvrdenia). */
export const hrSealBatch = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((v: unknown) => z.object({ batch: z.uuid().nullable() }).parse(v))
  .handler(async ({ data, context }) => {
    const m = await import("./hr-envelope.server");
    return m.sealCore(adminRpc(context.supabase), await m.loadServerKeys(), data.batch);
  });

const unwrapSchema = z.object({
  recipients: z
    .array(
      z.object({
        enc_id: z.string().regex(/^[0-9a-f]{64}$/),
        wrapped: z.string().regex(/^[A-Za-z0-9+/]{512}$/),
      }),
    )
    .min(1)
    .max(5),
});
/** Jednorazový kľúč obsahu dávky z HR. */
export const hrUnwrapKey = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((v: unknown) => unwrapSchema.parse(v))
  .handler(async ({ data, context }) => {
    const m = await import("./hr-envelope.server");
    return m.unwrapCore(adminRpc(context.supabase), await m.loadServerKeys(), data.recipients);
  });
