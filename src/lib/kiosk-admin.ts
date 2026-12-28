// Správa kioskov a kariet pre správcu (karta Prevádzka v Správe, migrácie 0024, 0025, 0026 a 0027).
//
// Zápisy sú funkcie `kiosk_approve`, `kiosk_revoke`, `card_assign`, `card_revoke`, `kiosk_pin_reset` a od migrácie 0027 `app_punch_set`,
// `app_punch_set_many`, `app_punch_enable_all`, `kiosk_org_options_set`, `kiosk_pin_invite`: všetky sú POST dopyty
// (prejdú aj firemným proxy) a o oprávnení a limitoch rozhoduje databáza. Zoznamy kioskov, aktívnych kariet a PIN-ov sú len pohodlie
// pre zrušenie a prehľad. Čítajú sa jedným POST dopytom (RPC `kiosk_admin_overview`, migrácia 0025). Ak funkcia v databáze ešte nie je
// (PGRST202), použije sa záloha: čítanie vybraných stĺpcov z tabuliek, ktoré správcovi sprístupnila migrácia 0024 (`select=`; tieto GET
// dopyty môže firemný proxy zatvárať). Pri chybe spojenia sa záloha zámerne NEPOUŽIJE: zlyhala by rovnako.
// Zrušené karty (migrácia 0026, pole `revoked_cards`) vracia len RPC; so staršou funkciou alebo zálohou je zoznam prázdny a sekcia sa skryje.
// Voľby razenia a PIN-u (migrácia 0027, polia `options`, `punch_options`, `pin_locked`, `pin_invites`) vracia tiež len RPC; bez nich je
// `options` null a Správa panel „Razenie a kiosk PIN“ nezobrazí.
// Karta ani PIN sa tu nikdy neukazujú, len osobné číslo a čas priradenia; nikdy sa nečíta `card_fp`, kľúč zariadenia ani párovací kód.
// Kód na prvý PIN (`kiosk_pin_invite`) vráti databáza jediný raz: nikdy sa nedáva do vyrovnávacej pamäte dopytov, logov ani úložiska.
//
// Funkcie kiosku zatiaľ nie sú v generovanom src/integrations/supabase/types.ts, preto sa volajú cez neutrálny tvar.
import { z } from "zod";
import { supabase } from "@/integrations/supabase/client";
import { isMissingFunction } from "./rpc-helpers";
import {
  KIOSK_INVITE_CODE_RE,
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

// ----------------------------------------------------------------------------------------------- zápisy z migrácie 0027

const countOf = (data: unknown): number | null =>
  typeof data === "number" && Number.isInteger(data) && data >= 0 ? data : null;

/** Najviac zamestnancov v jednom volaní `app_punch_set_many` (limit databázy). */
export const APP_PUNCH_MANY_MAX = 500;

/** Voľba „razenie z aplikácie“ pre jedného zamestnanca. */
export const setAppPunch = (userId: string, allowed: boolean, rpc: KioskRpc = defaultKioskRpc) =>
  kioskCall(rpc, "app_punch_set", { _user: userId, _allowed: allowed }, done);

/** Voľba pre zoznam zamestnancov jedným krokom (všetko alebo nič). Vráti počet zmenených. */
export const setAppPunchMany = (
  userIds: string[],
  allowed: boolean,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<number>> =>
  kioskCall(rpc, "app_punch_set_many", { _users: userIds, _allowed: allowed }, countOf);

/** Núdzovo: razenie z aplikácie sa zapne všetkým v organizácii. Vráti počet zamestnancov. */
export const enableAppPunchAll = (rpc: KioskRpc = defaultKioskRpc): Promise<KioskCall<number>> =>
  kioskCall(rpc, "app_punch_enable_all", {}, countOf);

/** Prihlásenie mobilom na kioskoch (migrácia 0038). */
export const setKioskPhoneLogin = (on: boolean, rpc: KioskRpc = defaultKioskRpc) =>
  kioskCall(rpc, "kiosk_phone_login_set", { _on: on }, done);

/** Voľby organizácie; vynechaná hodnota sa nemení. */
export const setKioskOrgOptions = (
  options: { appPunchDefault?: boolean; pinLogin?: boolean },
  rpc: KioskRpc = defaultKioskRpc,
) =>
  kioskCall(
    rpc,
    "kiosk_org_options_set",
    { _app_punch_default: options.appPunchDefault ?? null, _pin_login: options.pinLogin ?? null },
    done,
  );

export interface KioskPinInvite {
  /** Osemmiestny kód. Databáza ho vráti jediný raz. */
  code: string;
  expiresAt: string;
}

function parseInvite(data: unknown): KioskPinInvite | null {
  if (typeof data !== "object" || data === null || Array.isArray(data)) return null;
  const { code, expires_at: expiresAt } = data as Record<string, unknown>;
  if (typeof code !== "string" || !KIOSK_INVITE_CODE_RE.test(code)) return null;
  if (typeof expiresAt !== "string" || Number.isNaN(Date.parse(expiresAt))) return null;
  return { code, expiresAt };
}

/** Vydá jednorazový kód na prvý PIN zamestnanca (platí 24 hodín). Správca ho odovzdá osobne. */
export const inviteKioskPin = (
  userId: string,
  rpc: KioskRpc = defaultKioskRpc,
): Promise<KioskCall<KioskPinInvite>> =>
  kioskCall(rpc, "kiosk_pin_invite", { _user: userId }, parseInvite);

/**
 * Text chyby pre správcu. Hlásenia, ktoré písala databáza (RAISE EXCEPTION, kód P0001), sú zrozumiteľné slovenské vety
 * („Kód neplatí alebo vypršal…“, „Zamestnanec má už dve aktívne karty…“), preto sa ukážu; ostatné chyby majú vlastný text,
 * aby sa správcovi neukázal technický výpis.
 */
export function describeAdminError(error: KioskCallError): string {
  if (error.kind === "transport" || error.kind === "certificate")
    return "Spojenie so serverom zlyhalo. Skúste to znova.";
  if (error.code === "P0001" && error.message.trim()) return error.message.trim().slice(0, 300);
  if (error.code === "PGRST202")
    return "Táto funkcia ešte nie je v databáze (chýba migrácia 0027). Obráťte sa na správcu servera.";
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

/** Voľby organizácie z migrácie 0027. */
export interface KioskOrgOptions {
  /** Predvolená hodnota „razenie z aplikácie“ pre zamestnancov bez vlastnej voľby. */
  appPunchDefault: boolean;
  /** Prihlásenie osobným číslom a PIN-om na kioskoch. */
  pinLogin: boolean;
  /** Prihlásenie mobilom (migrácia 0038); `null` = databáza ho ešte nemá (voľba sa neukáže). */
  phoneLogin: boolean | null;
}

/** Vlastná voľba „razenie z aplikácie“ zamestnanca (chýbajúci riadok = predvolená hodnota organizácie). */
export interface AdminPunchOption {
  userId: string;
  appPunch: boolean;
}

/** Zamestnanec so zámkom PIN-u; `untilReset` = zámok trvá, kým PIN nezruší správca (15 chýb za sebou). */
export interface AdminPinLock {
  userId: string;
  untilReset: boolean;
}

/** Otvorený kód na prvý PIN (kód sa nikdy nevracia, len že existuje a dokedy platí). */
export interface AdminPinInvite {
  userId: string;
  expiresAt: string;
}

export interface KioskAdminData {
  kiosks: AdminKiosk[];
  /** Len aktívne karty. */
  cards: AdminCard[];
  /** Zrušené karty (migrácia 0026), najnovšie zrušené prvé, najviac 100; so staršou databázou prázdne. */
  revokedCards: AdminRevokedCard[];
  /** Zamestnanci, ktorí majú nastavený kiosk PIN. */
  pinUsers: string[];
  /** Migrácia 0027: voľby organizácie; `null` = databáza ešte nemá 0027 (panel razenia a PIN-u sa skryje). */
  options: KioskOrgOptions | null;
  /** Vlastné voľby „razenie z aplikácie“; so staršou databázou prázdne. */
  punchOptions: AdminPunchOption[];
  pinLocked: AdminPinLock[];
  pinInvites: AdminPinInvite[];
}

/** Kľúč dopytu so zoznamami; zdieľajú ho `KioskAdmin` aj panel razenia, aby sa zoznamy načítali raz a obnovili spolu. */
export const kioskAdminQueryKey = (
  organizationId: string | undefined,
  userId: string | undefined,
) => ["kiosk-admin", organizationId, userId] as const;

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
// Polia z migrácie 0027; databáza len s 0026 ich nevracia.
const optionsRow = z.object({
  app_punch_default: z.boolean(),
  pin_login: z.boolean(),
  phone_login: z.boolean().optional(),
});
const punchOptionRows = z.array(z.object({ user_id: z.string(), app_punch: z.boolean() }));
const pinLockedRows = z.array(z.object({ user_id: z.string(), until_reset: z.boolean() }));
const pinInviteRows = z.array(z.object({ user_id: z.string(), expires_at: z.string() }));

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
  options: optionsRow.optional(),
  punch_options: punchOptionRows.optional(),
  pin_locked: pinLockedRows.optional(),
  pin_invites: pinInviteRows.optional(),
});
type Overview = z.infer<typeof overviewSchema>;

function shape(
  kiosks: z.infer<typeof kioskRows>,
  cards: z.infer<typeof cardRows>,
  pins: string[],
  revoked: z.infer<typeof revokedCardRows> = [],
  extra: Pick<Overview, "options" | "punch_options" | "pin_locked" | "pin_invites"> = {},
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
    options: extra.options
      ? {
          appPunchDefault: extra.options.app_punch_default,
          pinLogin: extra.options.pin_login,
          phoneLogin: extra.options.phone_login ?? null,
        }
      : null,
    punchOptions: (extra.punch_options ?? []).map((o) => ({
      userId: o.user_id,
      appPunch: o.app_punch,
    })),
    pinLocked: (extra.pin_locked ?? []).map((l) => ({
      userId: l.user_id,
      untilReset: l.until_reset,
    })),
    pinInvites: (extra.pin_invites ?? []).map((i) => ({
      userId: i.user_id,
      expiresAt: i.expires_at,
    })),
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
        parsed.data,
      );
    }
    // Chyba spojenia, 401, oprávnenie, 500…: bez zálohy, chybu spracuje volajúci.
    if (!isMissingFunction(res.error))
      throw new Error(res.error.message ?? "Zoznam sa nepodarilo načítať.");
    rpcMissing = true;
  }
  return loadViaSelect(reader);
}

// ----------------------------------------------------------------------------------------------- stav zamestnanca na kiosku (migrácia 0027)

export interface EmployeeKioskStatus {
  /** Smie raziť v aplikácii (vlastná voľba, inak predvolená hodnota organizácie). */
  appPunch: boolean;
  /** Má vlastnú voľbu (inak platí predvolená hodnota organizácie). */
  ownChoice: boolean;
  hasCard: boolean;
  hasPin: boolean;
  /** `false` = bez zámku, `"temporary"` = dočasný zámok (15 minút), `"reset"` = zámok do zrušenia PIN-u správcom. */
  pinLock: false | "temporary" | "reset";
  /** Dokedy platí otvorený kód na prvý PIN (kód sa nikdy nevracia). */
  inviteUntil: string | null;
  /** PIN sa dá použiť: existuje, prihlásenie PIN-om je v organizácii zapnuté a zamestnanec nie je zamknutý do zrušenia. */
  pinUsable: boolean;
  /** Má aktívnu kartu alebo použiteľný PIN, teda sa dá vypnúť razenie z aplikácie bez straty možnosti raziť. */
  ready: boolean;
  /** Nemá žiadnu možnosť raziť: razenie z aplikácie vypnuté, bez aktívnej karty a bez použiteľného PIN-u. */
  noWay: boolean;
}

/** Stav jedného zamestnanca podľa zoznamov zo Správy. Bez migrácie 0027 (`options` null) platí razenie z aplikácie a PIN sa nepoužíva. */
export function kioskStatusOf(data: KioskAdminData, userId: string): EmployeeKioskStatus {
  const own = data.punchOptions.find((o) => o.userId === userId);
  const appPunch = own ? own.appPunch : (data.options?.appPunchDefault ?? true);
  const hasCard = data.cards.some((c) => c.userId === userId);
  const hasPin = data.pinUsers.includes(userId);
  const lock = data.pinLocked.find((l) => l.userId === userId);
  const pinLock = lock ? (lock.untilReset ? "reset" : "temporary") : false;
  const invite = data.pinInvites.find((i) => i.userId === userId);
  const pinUsable = hasPin && data.options?.pinLogin === true && pinLock !== "reset";
  const ready = hasCard || pinUsable;
  return {
    appPunch,
    ownChoice: own !== undefined,
    hasCard,
    hasPin,
    pinLock,
    inviteUntil: invite?.expiresAt ?? null,
    pinUsable,
    ready,
    noWay: !appPunch && !ready,
  };
}
