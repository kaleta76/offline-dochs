// Upozornenie mailom na zlyhanú zálohu servera (migrácia 0051). Mail posiela skript servera tools/server/upozornenia.sh, nie aplikácia;
// tu sa len nastaví adresa správcu a ukáže posledná kontrola. Bez migrácie (napr. na Lovable) sa sekcia neukáže.
import { z } from "zod";
import { defaultKioskRpc, type KioskRpc } from "./kiosk-api";
import { isMissingFunction } from "./rpc-helpers";

const schema = z.object({
  email: z.string().nullable(),
  test_waiting: z.boolean(),
  sent_at: z.string().nullable(),
  failed_at: z.string().nullable(),
  checked_at: z.string().nullable(),
  backup_at: z.string().nullable(),
  problem: z.string().nullable(),
});
export type ServerAlert = z.infer<typeof schema>;

export async function loadServerAlert(
  rpc: KioskRpc = defaultKioskRpc,
): Promise<ServerAlert | null> {
  const res = await rpc("server_alert_get", {});
  if (res.error) {
    if (isMissingFunction(res.error)) return null;
    throw new Error("Stav záloh sa nepodarilo načítať.");
  }
  const parsed = schema.safeParse(res.data);
  if (!parsed.success) throw new Error("Stav záloh sa nepodarilo načítať.");
  return parsed.data;
}

export async function changeServerAlert(
  email: string | "test",
  rpc: KioskRpc = defaultKioskRpc,
): Promise<void> {
  const res =
    email === "test"
      ? await rpc("server_alert_test", {})
      : await rpc("server_alert_set", { _email: email });
  if (res.error)
    throw new Error(
      res.error.code === "P0001" && res.error.message
        ? res.error.message
        : "Spojenie so serverom zlyhalo. Skúste to znova.",
    );
}

const PROBLEMS: Record<string, string> = {
  zlyhala: "Posledná záloha zlyhala.",
  stara: "Najnovšia záloha je staršia ako 26 hodín.",
  ziadna: "Na serveri nie je žiadna záloha.",
  nezapnuta: "Denná záloha na serveri nie je zapnutá.",
  disk: "Na disku so zálohami je menej ako 10 % voľného miesta.",
};

/** Server kontroluje každých 5 minút; po pol hodine ticha sa stav nedá brať ako platný. */
const SILENT_MS = 30 * 60_000;

export function backupStatus(
  a: ServerAlert,
  now: Date = new Date(),
): { ok: boolean; text: string } {
  if (!a.checked_at || now.getTime() - Date.parse(a.checked_at) > SILENT_MS)
    return { ok: false, text: "Server stav záloh nehlási. Kontrola na serveri nie je zapnutá." };
  if (a.problem)
    return { ok: false, text: PROBLEMS[a.problem] ?? "Server hlási problém so zálohou." };
  return { ok: true, text: "Zálohy sú v poriadku." };
}
