// Správa kioskov a kariet pre správcu (karta Prevádzka v Správe, migrácie 0024, 0025 a 0026).
//
// Zápisy sú funkcie `kiosk_approve`, `kiosk_revoke`, `card_assign`, `card_revoke`, `kiosk_pin_reset`: všetky sú POST dopyty
// (prejdú aj firemným proxy) a o oprávnení a limitoch rozhoduje databáza. Zoznamy kioskov, aktívnych kariet a PIN-ov sú len pohodlie
// pre zrušenie a prehľad. Čítajú sa jedným POST dopytom (RPC `kiosk_admin_overview`, migrácia 0025). Ak funkcia v databáze ešte nie je
// (PGRST202), použije sa záloha: čítanie vybraných stĺpcov z tabuliek, ktoré správcovi sprístupnila migrácia 0024 (`select=`; tieto GET
// dopyty môže firemný proxy zatvárať). Pri chybe spojenia sa záloha zámerne NEPOUŽIJE: zlyhala by rovnako.
// Zrušené karty (migrácia 0026, pole `revoked_cards`) vracia len RPC; so staršou funkciou alebo zálohou je zoznam prázdny a sekcia sa skryje.
// Karta ani PIN sa tu nikdy neukazujú, len osobné číslo a čas priradenia; nikdy sa nečíta `card_fp`, kľúč zariadenia ani párovací kód.
//
// Funkcie kiosku zatiaľ nie sú v generovanom src/integrations/supabase/types.ts, preto sa volajú cez neutrálny tvar.
import { z } from "zod";
import { supabase } from "@/integrations/supabase/client";
import { isMissingFunction } from "./rpc-helpers";
import {
  defaultKioskRpc,
  kioskCall,
  type KioskCall,
  type KioskCallError,
  type KioskRpc,
} from "./kiosk-api";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Šesťčíslicový kód z obrazovky kiosku (párovací alebo na priradenie karty). */
export const CODE_RE = /^[0-9]{6}$/;

/** Kód v takom tvare, ako ho správca napíše: medzery a pomlčky sa zahodia (napr. „482 913“). */
export const normalizeCode = (raw: string): string => raw.replace(/[\s-]/g, "");

export const KIOSK_LABEL_MAX = 60;

// ----------------------------------------------------------------------------------------------- zápisy

const uuidOrNull = (data: unknown): { id: string | null } | null => {
  if (data === null) return { id: null };
  return typeof data === "string" && UUID.test(data) ? { id: data } : null;
};
// Funkcie bez návratovej hodnoty vrátia v odpovedi null; tvar odpovede sa neskúma.
const done = (): true => true;

/** Schváli kiosk podľa kódu z jeho obrazovky. `id: null` = kód neplatí alebo vypršal (započíta sa do limitu pokusov). */
export const approveKiosk = (
  code: string,
  label: string,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<{ id: string | null }>> =>
  kioskCall(rpc, "kiosk_approve", { _code: code, _label: label }, uuidOrNull);

export const revokeKiosk = (id: string, rpc: KioskRpc = defaultKioskRpc) =>
  kioskCall(rpc, "kiosk_revoke", { _id: id, _reason: null }, done);

/** Priradí kartu, ktorú kiosk ukázal pod kódom, zamestnancovi. Vráti identifikátor karty (nie odtlačok). */
export const assignCard = (
  code: string,
  userId: string,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<{ id: string | null }>> =>
  kioskCall(rpc, "card_assign", { _code: code, _user: userId }, uuidOrNull);

export const revokeCard = (cardId: string, rpc: KioskRpc = defaultKioskRpc) =>
  kioskCall(rpc, "card_revoke", { _card_id: cardId }, done);

export const resetKioskPin = (userId: string, rpc: KioskRpc = defaultKioskRpc) =>
  kioskCall(rpc, "kiosk_pin_reset", { _user: userId }, done);

/**
 * Text chyby pre správcu. Hlásenia, ktoré písala databáza (RAISE EXCEPTION, kód P0001), sú zrozumiteľné slovenské vety
 * („Kód neplatí alebo vypršal…“, „Zamestnanec má už dve aktívne karty…“), preto sa ukážu; ostatné chyby majú vlastný text,
 * aby sa správcovi neukázal technický výpis.
 */
export function describeAdminError(error: KioskCallError): string {
  if (error.kind === "transport" || error.kind === "certificate")
    return "Spojenie so serverom zlyhalo. Skúste to znova.";
  if (error.code === "P0001" && error.message.trim()) return error.message.trim().slice(0, 300);
  if (error.code === "42501") return "Na túto akciu nemáte oprávnenie.";
  if (error.code === "28000") return "Prihlásenie vypršalo. Prihláste sa znova.";
  return "Akcia sa nepodarila. Skúste to znova.";
}

// ----------------------------------------------------------------------------------------------- zoznamy

export interface AdminKiosk {
  id: string;
  label: string | null;
  status: "active" | "revoked";
  approvedAt: string | null;
  lastSeenAt: string | null;
  revokedAt: string | null;
}

export interface AdminCard {
  id: string;
  userId: string;
  assignedAt: string;
}

/** Koľko zrušených kariet najviac vráti databáza (migrácia 0026); pri tomto počte sa v Správe ukáže poznámka, že zoznam je skrátený. */
export const REVOKED_CARDS_SHOWN_MAX = 100;

export interface AdminRevokedCard {
  id: string;
  userId: string;
  assignedAt: string;
  revokedAt: string;
}

export interface KioskAdminData {
  kiosks: AdminKiosk[];
  /** Len aktívne karty. */
  cards: AdminCard[];
  /** Zrušené karty (migrácia 0026), najnovšie zrušené prvé, najviac 100; so staršou databázou prázdne. */
  revokedCards: AdminRevokedCard[];
  /** Zamestnanci, ktorí majú nastavený kiosk PIN. */
  pinUsers: string[];
}

export const INVALID_KIOSK_ADMIN_MESSAGE =
  "Server vrátil neplatnú odpoveď pri načítaní kioskov a kariet.";

const kioskRows = z.array(
  z.object({
    id: z.string(),
    label: z.string().nullable(),
    status: z.enum(["pending", "active", "revoked"]),
    approved_at: z.string().nullable(),
    last_seen_at: z.string().nullable(),
    revoked_at: z.string().nullable(),
  }),
);
const cardRows = z.array(
  z.object({ id: z.string(), user_id: z.string(), assigned_at: z.string() }),
);
const revokedCardRows = z.array(
  z.object({
    id: z.string(),
    user_id: z.string(),
    assigned_at: z.string(),
    revoked_at: z.string(),
  }),
);
const pinRows = z.array(z.object({ user_id: z.string() }));

type Reply = PromiseLike<{
  data: unknown;
  error: { message?: string | null; code?: string | null } | null;
}>;
interface Query extends Reply {
  eq(column: string, value: string): Query;
  order(column: string, options: { ascending: boolean }): Query;
  limit(count: number): Query;
}
export interface AdminReader {
  rpc(fn: string): Reply;
  from(table: string): { select(columns: string): Query };
}
const defaultReader = supabase as unknown as AdminReader;

const overviewSchema = z.object({
  kiosks: kioskRows,
  cards: cardRows,
  // Pole pribudlo v migrácii 0026; databáza len s 0025 ho nevracia, vtedy sa zrušené karty nezobrazia.
  revoked_cards: revokedCardRows.optional(),
  pin_users: z.array(z.string()),
});

function shape(
  kiosks: z.infer<typeof kioskRows>,
  cards: z.infer<typeof cardRows>,
  pins: string[],
  revoked: z.infer<typeof revokedCardRows> = [],
): KioskAdminData {
  return {
    kiosks: kiosks.flatMap((k) =>
      k.status === "pending"
        ? []
        : [
            {
              id: k.id,
              label: k.label,
              status: k.status,
              approvedAt: k.approved_at,
              lastSeenAt: k.last_seen_at,
              revokedAt: k.revoked_at,
            },
          ],
    ),
    cards: cards.map((c) => ({ id: c.id, userId: c.user_id, assignedAt: c.assigned_at })),
    revokedCards: revoked.map((c) => ({
      id: c.id,
      userId: c.user_id,
      assignedAt: c.assigned_at,
      revokedAt: c.revoked_at,
    })),
    pinUsers: pins,
  };
}

async function rows<T>(query: Query, schema: z.ZodType<T>): Promise<T> {
  const { data, error } = await query;
  if (error) throw new Error(error.message ?? "Zoznam sa nepodarilo načítať.");
  const parsed = schema.safeParse(data ?? []);
  if (!parsed.success) throw new Error(INVALID_KIOSK_ADMIN_MESSAGE);
  return parsed.data;
}

// Záloha pre databázu bez migrácie 0025: tri čítania s `select=` len zo stĺpcov, ktoré správcovi sprístupňuje 0024.
async function loadViaSelect(reader: AdminReader): Promise<KioskAdminData> {
  const [kiosks, cards, pins] = await Promise.all([
    rows(
      reader
        .from("kiosks")
        .select("id,label,status,approved_at,last_seen_at,revoked_at")
        .order("approved_at", { ascending: false })
        .limit(50),
      kioskRows,
    ),
    rows(
      reader
        .from("employee_cards")
        .select("id,user_id,assigned_at")
        .eq("status", "active")
        .order("assigned_at", { ascending: false })
        .limit(1000),
      cardRows,
    ),
    rows(reader.from("kiosk_pins").select("user_id").limit(1000), pinRows),
  ]);
  return shape(
    kiosks,
    cards,
    pins.map((p) => p.user_id),
  );
}

// Ak funkcia v databáze chýba, zapamätáme si to len v pamäti stránky, aby sa pri každom obnovení neopakoval zbytočný dopyt.
let rpcMissing = false;

/** Len pre testy. */
export function resetKioskAdminStateForTests(): void {
  rpcMissing = false;
}

/** Načíta kiosky, aktívne a zrušené karty a zamestnancov s PIN-om: jedným POST dopytom, záloha len pri chýbajúcej funkcii. */
export async function loadKioskAdmin(reader: AdminReader = defaultReader): Promise<KioskAdminData> {
  if (!rpcMissing) {
    const res = await reader.rpc("kiosk_admin_overview");
    if (!res.error) {
      const parsed = overviewSchema.safeParse(res.data);
      if (!parsed.success) throw new Error(INVALID_KIOSK_ADMIN_MESSAGE);
      return shape(
        parsed.data.kiosks,
        parsed.data.cards,
        parsed.data.pin_users,
        parsed.data.revoked_cards,
      );
    }
    // Chyba spojenia, 401, oprávnenie, 500…: bez zálohy, chybu spracuje volajúci.
    if (!isMissingFunction(res.error))
      throw new Error(res.error.message ?? "Zoznam sa nepodarilo načítať.");
    rpcMissing = true;
  }
  return loadViaSelect(reader);
}
