// Žiadosti o zneplatnenie razenia z klienta v Accesse pre vedúceho (migrácia 0052). Kto ich vidí a smie rozhodnúť, určuje databáza;
// schválené idú v dávke do HR a razenie zruší až HR.
import { z } from "zod";
import { supabase } from "@/integrations/supabase/client";
import { personnelLabel } from "./personnel";

const rowSchema = z.array(
  z.object({
    id: z.string(),
    user_id: z.string(),
    at: z.string().regex(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}/),
    code: z.string(),
    direction: z.enum(["IN", "OUT"]),
    reason: z.string(),
  }),
);

/** Databáza bez migrácie 0052: tabuľka nie je, žiadosti teda tiež nie. */
const missingTable = (e: { code?: string | null; message: string }) =>
  e.code === "42P01" || e.code === "PGRST205" || /could not find the table/i.test(e.message);

export async function loadClientVoidRequests(uid: string, withOwn: boolean) {
  const { data, error } = await supabase
    .from("client_punch_voids" as never)
    .select("id, user_id, at, code, direction, reason")
    .eq("status", "pending")
    .order("created_at");
  if (error) {
    if (missingTable(error)) return [];
    throw error;
  }
  const rows = rowSchema.parse(data).filter((r) => withOwn || r.user_id !== uid);
  const ids = [...new Set(rows.map((r) => r.user_id))];
  const { data: people } = ids.length
    ? await supabase.from("profiles").select("id, sap_id").in("id", ids)
    : { data: [] };
  const names = new Map((people ?? []).map((p) => [p.id, personnelLabel(p)]));
  return rows.map((r) => ({ ...r, name: names.get(r.user_id) ?? "?" }));
}

export async function decideClientVoidRequest(id: string, approve: boolean): Promise<void> {
  const { error } = await supabase.rpc(
    "decide_client_punch_void" as never,
    { _id: id, _approve: approve } as never,
  );
  if (error) throw error;
}

/** Miestny čas z databázy (bez pásma) ako „2. 12. 07:00:30“; pásmo zariadenia ho nesmie posunúť. */
export function localTimeLabel(at: string): string {
  const [, m, d] = at.slice(0, 10).split("-").map(Number);
  return `${d}. ${m}. ${at.slice(11, 19)}`;
}
