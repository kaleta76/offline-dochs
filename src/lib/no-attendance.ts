// Účty, ktoré neevidujú dochádzku (migrácia 0050), napr. riaditeľ, ktorý len schvaľuje.
//
// Voľba platí na celé mesiace. Nové záznamy odmieta databáza; tu sa len číta, kto a kedy, aby obrazovky taký mesiac vynechali.
// Server bez migrácie 0050 vráti prázdny zoznam a všetko ostáva ako predtým.
import { useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { defaultKioskRpc, type KioskRpc } from "./kiosk-api";
import { isMissingFunction } from "./rpc-helpers";

const day = z.string().regex(/^\d{4}-\d{2}-01$/);
const listSchema = z.array(z.object({ id: z.string(), from: day, to: day.nullable() }));
export type NoAttendancePeriod = z.infer<typeof listSchema>[number];

const CONNECTION = "Nepodarilo sa zistiť, kto neeviduje dochádzku. Skúste to znova.";

export async function loadNoAttendance(
  rpc: KioskRpc = defaultKioskRpc,
): Promise<NoAttendancePeriod[]> {
  const res = await rpc("no_attendance_list", {});
  if (res.error) {
    if (isMissingFunction(res.error)) return [];
    throw new Error(CONNECTION);
  }
  const parsed = listSchema.safeParse(res.data);
  if (!parsed.success) throw new Error(CONNECTION);
  return parsed.data;
}

export const monthStart = (y: number, m: number): string => `${y}-${String(m).padStart(2, "0")}-01`;

/** Neeviduje účet v danom mesiaci dochádzku? */
export const isNoAttendance = (
  periods: readonly NoAttendancePeriod[] | undefined,
  id: string | null | undefined,
  { y, m }: { y: number; m: number },
): boolean =>
  (periods ?? []).some(
    (p) => p.id === id && p.from <= monthStart(y, m) && (p.to === null || p.to > monthStart(y, m)),
  );

/** Zapne (`on`) alebo vypne voľbu od 1. dňa mesiaca. Hlásenia databázy sú určené správcovi, preto sa ukážu tak, ako sú. */
export async function setNoAttendance(
  userId: string,
  on: boolean,
  month: string,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<void> {
  const res = await rpc("employee_no_attendance_set", { _user: userId, _on: on, _month: month });
  if (!res.error) return;
  if (isMissingFunction(res.error))
    throw new Error("Na tomto serveri ešte nebola spustená migrácia 0050.");
  throw new Error(
    res.error.code === "P0001" && res.error.message
      ? res.error.message
      : "Spojenie so serverom zlyhalo. Obnovte stránku a skontrolujte stav.",
  );
}

export const NO_ATTENDANCE_QUERY_KEY = "no-attendance";

export const useNoAttendance = (userId: string | undefined, enabled = true) =>
  useQuery({
    queryKey: [NO_ATTENDANCE_QUERY_KEY, userId],
    enabled: !!userId && enabled,
    queryFn: () => loadNoAttendance(),
    retry: false,
    staleTime: 5 * 60_000,
  });
