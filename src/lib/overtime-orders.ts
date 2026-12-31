// Príkazy na nadčas, ktoré zadáva správca v aplikácii (migrácia 0048). Platia len v mesiacoch, o ktorých nerozhoduje HR; rozhoduje a stráži to databáza.
import { z } from "zod";
import { supabase } from "@/integrations/supabase/client";
import { isMissingFunction } from "./rpc-helpers";

export interface OrdersClient {
  rpc(
    fn: string,
    args?: Record<string, unknown>,
  ): PromiseLike<{ data: unknown; error: { message: string; code?: string | null } | null }>;
}
const db = supabase as unknown as OrdersClient;

const day = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
const listSchema = z.object({
  month: z.string(),
  /** false = o príkazoch v tomto mesiaci rozhoduje HR */
  allowed: z.boolean(),
  /** nastavenia mesiaca majú tlačidlo Nadčas */
  button: z.boolean(),
  orders: z.array(
    z.object({
      id: z.string(),
      user_id: z.string(),
      from: day,
      to: day,
      number: z.string().nullable(),
      cancelled_at: z.string().nullable(),
    }),
  ),
});
export type OvertimeOrderList = z.infer<typeof listSchema>;

/** Databáza ešte nemá migráciu 0048. */
export class OrdersUnavailable extends Error {}

async function call(client: OrdersClient, fn: string, args: Record<string, unknown>) {
  const { data, error } = await client.rpc(fn, args);
  if (!error) return data;
  if (isMissingFunction(error))
    throw new OrdersUnavailable(
      "Databáza ešte príkazy na nadčas nepozná. Najprv treba spustiť migráciu 0048.",
    );
  throw new Error(error.message);
}

/** `month` je prvý deň mesiaca, RRRR-MM-DD. */
export async function loadOvertimeOrders(month: string, client = db): Promise<OvertimeOrderList> {
  const r = listSchema.safeParse(await call(client, "overtime_orders_list", { _month: month }));
  if (!r.success) throw new Error("Neočakávaná odpoveď databázy.");
  return r.data;
}
export async function createOvertimeOrder(
  o: { userId: string; from: string; to: string; number: string },
  client = db,
): Promise<void> {
  await call(client, "overtime_order_create", {
    _user: o.userId,
    _from: o.from,
    _to: o.to,
    _number: o.number.trim() || null,
  });
}
/** true = príkaz sa len skrátil, lebo časť dní je v uzavretom mesiaci. */
export async function cancelOvertimeOrder(id: string, client = db): Promise<boolean> {
  return (await call(client, "overtime_order_cancel", { _id: id })) === "shortened";
}
export async function addOvertimeButton(month: string, client = db): Promise<void> {
  await call(client, "overtime_button_add", { _valid_from: month });
}
