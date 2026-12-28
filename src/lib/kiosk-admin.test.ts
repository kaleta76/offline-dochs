import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: {} }));

import type { KioskCallError, KioskRpc } from "./kiosk-api";
import {
  CODE_RE,
  INVALID_KIOSK_ADMIN_MESSAGE,
  approveKiosk,
  assignCard,
  APP_PUNCH_MANY_MAX,
  describeAdminError,
  enableAppPunchAll,
  inviteKioskPin,
  kioskAdminQueryKey,
  kioskStatusOf,
  loadKioskAdmin,
  normalizeCode,
  resetKioskAdminStateForTests,
  resetKioskPin,
  revokeCard,
  revokeKiosk,
  setAppPunch,
  setAppPunchMany,
  setKioskOrgOptions,
  type AdminReader,
  type KioskAdminData,
} from "./kiosk-admin";

const ID = "3f2c1a9e-5b7d-4e21-9a40-0c6d8f1b2a77";
const rpcReturning = (data: unknown, error: { message?: string; code?: string } | null = null) =>
  vi.fn<KioskRpc>(async () => ({ data, error, status: error ? 400 : 200 }));

describe("normalizeCode", () => {
  it("zahodí medzery a pomlčky, platný kód má šesť číslic", () => {
    expect(normalizeCode(" 482 913 ")).toBe("482913");
    expect(normalizeCode("482-913")).toBe("482913");
    expect(CODE_RE.test(normalizeCode("482 913"))).toBe(true);
    expect(CODE_RE.test("48291")).toBe(false);
    expect(CODE_RE.test("48291a")).toBe(false);
  });
});

describe("zápisy správcu", () => {
  it("kiosk_approve pošle kód a názov a vráti identifikátor kiosku", async () => {
    const rpc = rpcReturning(ID);
    const res = await approveKiosk("482913", "Vchod A", rpc);
    expect(rpc).toHaveBeenCalledWith("kiosk_approve", { _code: "482913", _label: "Vchod A" });
    expect(res).toEqual({ ok: true, value: { id: ID } });
  });

  it("neplatný kód (NULL z databázy) nie je chyba spojenia, ale `id: null`", async () => {
    const res = await approveKiosk("111111", "Vchod A", rpcReturning(null));
    expect(res).toEqual({ ok: true, value: { id: null } });
  });

  it("odpoveď, ktorá nie je identifikátor, sa nepovažuje za úspech", async () => {
    const res = await approveKiosk("482913", "Vchod A", rpcReturning({ x: 1 }));
    expect(res).toMatchObject({ ok: false, error: { kind: "bad_response" } });
  });

  it("card_assign a ostatné funkcie volajú pevné názvy s pevnými parametrami", async () => {
    const rpc = rpcReturning(ID);
    await assignCard("123456", ID, rpc);
    expect(rpc).toHaveBeenLastCalledWith("card_assign", { _code: "123456", _user: ID });
    const none = rpcReturning(null);
    expect(await revokeCard(ID, none)).toEqual({ ok: true, value: true });
    expect(none).toHaveBeenLastCalledWith("card_revoke", { _card_id: ID });
    expect(await revokeKiosk(ID, none)).toEqual({ ok: true, value: true });
    expect(none).toHaveBeenLastCalledWith("kiosk_revoke", { _id: ID, _reason: null });
    expect(await resetKioskPin(ID, none)).toEqual({ ok: true, value: true });
    expect(none).toHaveBeenLastCalledWith("kiosk_pin_reset", { _user: ID });
  });

  it("chyba databázy sa vráti ako výsledok s kódom a správou", async () => {
    const res = await assignCard(
      "123456",
      ID,
      rpcReturning(null, { message: "Táto karta je už priradená.", code: "P0001" }),
    );
    expect(res).toMatchObject({
      ok: false,
      error: { code: "P0001", message: "Táto karta je už priradená." },
    });
  });
});

describe("describeAdminError", () => {
  const err = (over: Partial<KioskCallError>): KioskCallError => ({
    kind: "other",
    message: "x",
    code: null,
    ...over,
  });
  it("hlásenie napísané v databáze (P0001) sa ukáže", () => {
    expect(
      describeAdminError(err({ code: "P0001", message: " Kód neplatí alebo vypršal. " })),
    ).toBe("Kód neplatí alebo vypršal.");
  });
  it("chyba spojenia má vlastný text, technický výpis sa neukáže", () => {
    expect(describeAdminError(err({ kind: "transport", message: "Failed to fetch" }))).toBe(
      "Spojenie so serverom zlyhalo. Skúste to znova.",
    );
    expect(describeAdminError(err({ kind: "certificate", message: "TLS" }))).toMatch(/Spojenie/);
  });
  it("chýbajúca funkcia (migrácia 0027 nie je v databáze) má zrozumiteľný text", () => {
    expect(
      describeAdminError(err({ code: "PGRST202", message: "Could not find the function" })),
    ).toMatch(/migrácia 0027/);
  });
  it("oprávnenie, prihlásenie a neznáma chyba", () => {
    expect(describeAdminError(err({ code: "42501" }))).toMatch(/oprávnenie/);
    expect(describeAdminError(err({ code: "28000" }))).toMatch(/Prihlásenie/);
    expect(describeAdminError(err({ code: "XX000", message: "relation does not exist" }))).toBe(
      "Akcia sa nepodarila. Skúste to znova.",
    );
  });
});

type RpcReply = { data: unknown; error: { message?: string; code?: string } | null };

/** Falošné čítanie: RPC vráti `overview`, záloha každá tabuľka svoje riadky; zapamätá si, čo sa volalo. */
function reader(opts: {
  overview?: RpcReply;
  tables?: Record<string, unknown>;
  selectError?: { message: string } | null;
}) {
  const calls: Array<{ table: string; columns: string; filters: string[] }> = [];
  const rpcCalls: string[] = [];
  const impl: AdminReader = {
    rpc(fn) {
      rpcCalls.push(fn);
      return Promise.resolve(
        opts.overview ?? { data: null, error: { code: "PGRST202", message: "x" } },
      );
    },
    from(table) {
      return {
        select(columns) {
          const call = { table, columns, filters: [] as string[] };
          calls.push(call);
          const q = {
            eq: (c: string, v: string) => (call.filters.push(`${c}=${v}`), q),
            order: () => q,
            limit: () => q,
            then: (ok: (v: unknown) => unknown, bad: (e: unknown) => unknown) =>
              Promise.resolve({
                data: opts.selectError ? null : (opts.tables?.[table] ?? []),
                error: opts.selectError ?? null,
              }).then(ok, bad),
          };
          return q as never;
        },
      };
    },
  };
  return { impl, calls, rpcCalls };
}

describe("loadKioskAdmin", () => {
  beforeEach(() => resetKioskAdminStateForTests());

  const kiosk = {
    id: ID,
    label: "Vchod A",
    status: "active",
    approved_at: "2026-12-15T10:00:00Z",
    last_seen_at: "2026-12-15T10:05:00Z",
    revoked_at: null,
  };
  const card = { id: "c1", user_id: "u1", assigned_at: "2026-12-15T11:00:00Z" };
  const expected = {
    kiosks: [
      {
        id: ID,
        label: "Vchod A",
        status: "active",
        approvedAt: "2026-12-15T10:00:00Z",
        lastSeenAt: "2026-12-15T10:05:00Z",
        revokedAt: null,
      },
    ],
    cards: [{ id: "c1", userId: "u1", assignedAt: "2026-12-15T11:00:00Z" }],
    revokedCards: [],
    pinUsers: ["u1"],
    // Bez migrácie 0027 databáza polia nevracia.
    options: null,
    punchOptions: [],
    pinLocked: [],
    pinInvites: [],
  };

  it("hlavná cesta so staršou funkciou z 0025 (bez revoked_cards): jeden POST, zrušené karty prázdne, tabuľky sa nečítajú", async () => {
    const r = reader({
      overview: {
        data: {
          kiosks: [kiosk, { ...kiosk, id: "x", status: "pending" }],
          cards: [card],
          pin_users: ["u1"],
        },
        error: null,
      },
    });
    expect(await loadKioskAdmin(r.impl)).toEqual(expected);
    expect(r.rpcCalls).toEqual(["kiosk_admin_overview"]);
    expect(r.calls).toHaveLength(0);
  });

  it("migrácia 0026: zrušené karty z poľa revoked_cards, v poradí od databázy", async () => {
    const r = reader({
      overview: {
        data: {
          kiosks: [kiosk],
          cards: [card],
          revoked_cards: [
            {
              id: "c3",
              user_id: "u2",
              assigned_at: "2026-12-10T08:00:00Z",
              revoked_at: "2026-12-15T19:00:00Z",
            },
            {
              id: "c2",
              user_id: "u1",
              assigned_at: "2026-12-12T08:00:00Z",
              revoked_at: "2026-12-14T09:00:00Z",
            },
          ],
          pin_users: ["u1"],
        },
        error: null,
      },
    });
    expect(await loadKioskAdmin(r.impl)).toEqual({
      ...expected,
      revokedCards: [
        {
          id: "c3",
          userId: "u2",
          assignedAt: "2026-12-10T08:00:00Z",
          revokedAt: "2026-12-15T19:00:00Z",
        },
        {
          id: "c2",
          userId: "u1",
          assignedAt: "2026-12-12T08:00:00Z",
          revokedAt: "2026-12-14T09:00:00Z",
        },
      ],
    });
    expect(r.calls).toHaveLength(0);
  });

  it("neplatná zrušená karta (chýba čas zrušenia) je chyba a nejde sa na zálohu", async () => {
    const r = reader({
      overview: {
        data: {
          kiosks: [],
          cards: [],
          revoked_cards: [{ id: "c2", user_id: "u1", assigned_at: "2026-12-12T08:00:00Z" }],
          pin_users: [],
        },
        error: null,
      },
    });
    await expect(loadKioskAdmin(r.impl)).rejects.toThrow(INVALID_KIOSK_ADMIN_MESSAGE);
    expect(r.calls).toHaveLength(0);
  });

  it("neplatný tvar odpovede RPC je chyba, nie ticho prázdny zoznam, a nejde sa na zálohu", async () => {
    const r = reader({
      overview: { data: { kiosks: [{ id: 1 }], cards: [], pin_users: [] }, error: null },
    });
    await expect(loadKioskAdmin(r.impl)).rejects.toThrow(INVALID_KIOSK_ADMIN_MESSAGE);
    const empty = reader({ overview: { data: null, error: null } });
    await expect(loadKioskAdmin(empty.impl)).rejects.toThrow(INVALID_KIOSK_ADMIN_MESSAGE);
    expect(r.calls).toHaveLength(0);
    expect(empty.calls).toHaveLength(0);
  });

  it("chyba spojenia alebo oprávnenia sa prenesie a záloha sa nepoužije", async () => {
    for (const error of [
      { message: "TypeError: Failed to fetch" },
      { code: "P0001", message: "Nemáte oprávnenie" },
      { code: "42501", message: "permission denied" },
    ]) {
      const r = reader({ overview: { data: null, error } });
      await expect(loadKioskAdmin(r.impl)).rejects.toThrow(error.message);
      expect(r.calls).toHaveLength(0);
    }
  });

  it("databáza bez migrácie 0025 (PGRST202): záloha cez select, len bezpečné stĺpce a len aktívne karty", async () => {
    const r = reader({
      overview: { data: null, error: { code: "PGRST202", message: "Could not find the function" } },
      tables: {
        kiosks: [kiosk, { ...kiosk, id: "x", status: "pending" }],
        employee_cards: [card],
        kiosk_pins: [{ user_id: "u1" }],
      },
    });
    expect(await loadKioskAdmin(r.impl)).toEqual(expected);
    for (const call of r.calls)
      expect(call.columns).not.toMatch(/card_fp|device_token|pairing_code|pin_hash|\*/);
    expect(r.calls.find((c) => c.table === "employee_cards")?.filters).toEqual(["status=active"]);
  });

  it("chýbajúcu funkciu si zapamätá: ďalšie načítania už RPC nevolajú", async () => {
    const r = reader({ tables: { kiosks: [kiosk], employee_cards: [card], kiosk_pins: [] } });
    await loadKioskAdmin(r.impl);
    await loadKioskAdmin(r.impl);
    expect(r.rpcCalls).toEqual(["kiosk_admin_overview"]);
    expect(r.calls.filter((c) => c.table === "kiosks")).toHaveLength(2);
  });

  it("záloha: neplatný tvar je chyba a chyba servera sa prenesie", async () => {
    await expect(loadKioskAdmin(reader({ tables: { kiosks: [{ id: 1 }] } }).impl)).rejects.toThrow(
      INVALID_KIOSK_ADMIN_MESSAGE,
    );
    resetKioskAdminStateForTests();
    await expect(loadKioskAdmin(reader({ selectError: { message: "boom" } }).impl)).rejects.toThrow(
      "boom",
    );
  });
});

describe("zápisy z migrácie 0027", () => {
  it("app_punch_set, app_punch_set_many, app_punch_enable_all a kiosk_org_options_set volajú pevné názvy s pevnými parametrami", async () => {
    const none = rpcReturning(null);
    expect(await setAppPunch(ID, false, none)).toEqual({ ok: true, value: true });
    expect(none).toHaveBeenLastCalledWith("app_punch_set", { _user: ID, _allowed: false });

    const count = rpcReturning(3);
    expect(await setAppPunchMany([ID, "b"], true, count)).toEqual({ ok: true, value: 3 });
    expect(count).toHaveBeenLastCalledWith("app_punch_set_many", {
      _users: [ID, "b"],
      _allowed: true,
    });

    expect(await enableAppPunchAll(count)).toEqual({ ok: true, value: 3 });
    expect(count).toHaveBeenLastCalledWith("app_punch_enable_all", {});

    await setKioskOrgOptions({ pinLogin: true }, none);
    expect(none).toHaveBeenLastCalledWith("kiosk_org_options_set", {
      _app_punch_default: null,
      _pin_login: true,
    });
    await setKioskOrgOptions({ appPunchDefault: false }, none);
    expect(none).toHaveBeenLastCalledWith("kiosk_org_options_set", {
      _app_punch_default: false,
      _pin_login: null,
    });
  });

  it("počet zmenených musí byť nezáporné celé číslo, inak je odpoveď neplatná", async () => {
    for (const bad of [null, "3", -1, 1.5, { n: 1 }]) {
      expect(await setAppPunchMany([ID], true, rpcReturning(bad))).toMatchObject({
        ok: false,
        error: { kind: "bad_response" },
      });
    }
    expect(APP_PUNCH_MANY_MAX).toBe(500);
  });

  it("kiosk_pin_invite vráti osemmiestny kód a platnosť, iný tvar je neplatná odpoveď", async () => {
    const rpc = rpcReturning({ code: "04817392", expires_at: "2026-12-17T21:00:00Z" });
    expect(await inviteKioskPin(ID, rpc)).toEqual({
      ok: true,
      value: { code: "04817392", expiresAt: "2026-12-17T21:00:00Z" },
    });
    expect(rpc).toHaveBeenLastCalledWith("kiosk_pin_invite", { _user: ID });
    for (const bad of [
      null,
      "04817392",
      { code: "4817392", expires_at: "2026-12-17T21:00:00Z" },
      { code: "048173920", expires_at: "2026-12-17T21:00:00Z" },
      { code: "0481739a", expires_at: "2026-12-17T21:00:00Z" },
      { code: "04817392" },
      { code: "04817392", expires_at: "zajtra" },
    ]) {
      expect(await inviteKioskPin(ID, rpcReturning(bad))).toMatchObject({
        ok: false,
        error: { kind: "bad_response" },
      });
    }
  });

  it("chyba pri vydaní kódu nenesie kód ani text s kódom", async () => {
    const res = await inviteKioskPin(
      ID,
      rpcReturning(null, {
        message: "Zamestnanec už má kiosk PIN. Najprv ho zrušte.",
        code: "P0001",
      }),
    );
    expect(res).toMatchObject({ ok: false, error: { code: "P0001" } });
    expect(JSON.stringify(res)).not.toMatch(/[0-9]{8}/);
  });
});

describe("loadKioskAdmin: polia z migrácie 0027", () => {
  beforeEach(() => resetKioskAdminStateForTests());
  const base = { kiosks: [], cards: [], revoked_cards: [], pin_users: ["u1"] };

  it("options, punch_options, pin_locked a pin_invites sa prevezmú a staré polia ostanú", async () => {
    const r = reader({
      overview: {
        data: {
          ...base,
          options: { app_punch_default: false, pin_login: true },
          punch_options: [{ user_id: "u2", app_punch: true, changed_at: "2026-12-16T20:00:00Z" }],
          pin_locked: [{ user_id: "u1", until_reset: true }],
          pin_invites: [{ user_id: "u3", expires_at: "2026-12-17T20:00:00Z" }],
        },
        error: null,
      },
    });
    expect(await loadKioskAdmin(r.impl)).toEqual({
      kiosks: [],
      cards: [],
      revokedCards: [],
      pinUsers: ["u1"],
      options: { appPunchDefault: false, pinLogin: true, phoneLogin: null },
      punchOptions: [{ userId: "u2", appPunch: true }],
      pinLocked: [{ userId: "u1", untilReset: true }],
      pinInvites: [{ userId: "u3", expiresAt: "2026-12-17T20:00:00Z" }],
    });
    expect(r.calls).toHaveLength(0);
  });

  it("samotné options bez ostatných polí: zoznamy sú prázdne", async () => {
    const r = reader({
      overview: {
        data: { ...base, options: { app_punch_default: true, pin_login: false } },
        error: null,
      },
    });
    expect(await loadKioskAdmin(r.impl)).toMatchObject({
      options: { appPunchDefault: true, pinLogin: false, phoneLogin: null },
      punchOptions: [],
      pinLocked: [],
      pinInvites: [],
    });
  });

  it("neplatné options (nie boolean) je chyba a nejde sa na zálohu", async () => {
    const r = reader({
      overview: {
        data: { ...base, options: { app_punch_default: "áno", pin_login: false } },
        error: null,
      },
    });
    await expect(loadKioskAdmin(r.impl)).rejects.toThrow(INVALID_KIOSK_ADMIN_MESSAGE);
    expect(r.calls).toHaveLength(0);
  });

  it("neplatný riadok vlastnej voľby alebo zámku je chyba", async () => {
    for (const extra of [
      { punch_options: [{ user_id: "u2" }] },
      { pin_locked: [{ user_id: "u1" }] },
      { pin_invites: [{ user_id: "u3" }] },
    ]) {
      const r = reader({ overview: { data: { ...base, ...extra }, error: null } });
      await expect(loadKioskAdmin(r.impl)).rejects.toThrow(INVALID_KIOSK_ADMIN_MESSAGE);
    }
  });

  it("odpoveď nikdy nenesie kód na PIN ani odtlačok", async () => {
    const r = reader({
      overview: {
        data: {
          ...base,
          options: { app_punch_default: true, pin_login: true },
          pin_invites: [{ user_id: "u3", expires_at: "2026-12-17T20:00:00Z", code: "12345678" }],
        },
        error: null,
      },
    });
    const loaded = await loadKioskAdmin(r.impl);
    expect(JSON.stringify(loaded)).not.toMatch(/12345678|code/);
  });
});

describe("kioskAdminQueryKey", () => {
  it("kľúč obsahuje organizáciu a správcu, aby sa zoznamy nemiešali medzi účtami", () => {
    expect(kioskAdminQueryKey("org-1", "admin-1")).toEqual(["kiosk-admin", "org-1", "admin-1"]);
  });
});

describe("kioskStatusOf", () => {
  const data = (over: Partial<KioskAdminData> = {}): KioskAdminData => ({
    kiosks: [],
    cards: [],
    revokedCards: [],
    pinUsers: [],
    options: { appPunchDefault: true, pinLogin: true, phoneLogin: null },
    punchOptions: [],
    pinLocked: [],
    pinInvites: [],
    ...over,
  });
  const card = { id: "c1", userId: "u1", assignedAt: "2026-12-15T11:00:00Z" };

  it("bez vlastnej voľby platí predvolená hodnota organizácie", () => {
    expect(kioskStatusOf(data(), "u1")).toMatchObject({ appPunch: true, ownChoice: false });
    expect(
      kioskStatusOf(
        data({ options: { appPunchDefault: false, pinLogin: true, phoneLogin: null } }),
        "u1",
      ),
    ).toMatchObject({ appPunch: false, ownChoice: false });
  });

  it("vlastná voľba prebije predvolenú v oboch smeroch", () => {
    const off = data({ punchOptions: [{ userId: "u1", appPunch: false }] });
    expect(kioskStatusOf(off, "u1")).toMatchObject({ appPunch: false, ownChoice: true });
    const on = data({
      options: { appPunchDefault: false, pinLogin: true, phoneLogin: null },
      punchOptions: [{ userId: "u1", appPunch: true }],
    });
    expect(kioskStatusOf(on, "u1")).toMatchObject({ appPunch: true, ownChoice: true });
  });

  it("bez migrácie 0027 (options null) platí razenie z aplikácie a PIN sa nepoužíva", () => {
    const st = kioskStatusOf(data({ options: null, pinUsers: ["u1"] }), "u1");
    expect(st).toMatchObject({ appPunch: true, pinUsable: false, noWay: false });
  });

  it("karta alebo použiteľný PIN znamená „pripravený“", () => {
    expect(kioskStatusOf(data({ cards: [card] }), "u1")).toMatchObject({
      hasCard: true,
      ready: true,
    });
    expect(kioskStatusOf(data({ pinUsers: ["u1"] }), "u1")).toMatchObject({
      hasPin: true,
      pinUsable: true,
      ready: true,
    });
    expect(kioskStatusOf(data(), "u1")).toMatchObject({ ready: false });
  });

  it("PIN pri vypnutom prihlásení PIN-om nie je použiteľný", () => {
    const st = kioskStatusOf(
      data({
        pinUsers: ["u1"],
        options: { appPunchDefault: true, pinLogin: false, phoneLogin: null },
      }),
      "u1",
    );
    expect(st).toMatchObject({ hasPin: true, pinUsable: false, ready: false });
  });

  it("dočasný zámok PIN použiteľný ostáva, zámok do zrušenia nie", () => {
    const temp = kioskStatusOf(
      data({ pinUsers: ["u1"], pinLocked: [{ userId: "u1", untilReset: false }] }),
      "u1",
    );
    expect(temp).toMatchObject({ pinLock: "temporary", pinUsable: true });
    const reset = kioskStatusOf(
      data({ pinUsers: ["u1"], pinLocked: [{ userId: "u1", untilReset: true }] }),
      "u1",
    );
    expect(reset).toMatchObject({ pinLock: "reset", pinUsable: false, ready: false });
  });

  it("noWay: razenie z aplikácie vypnuté, bez karty a bez použiteľného PIN-u", () => {
    const off = [{ userId: "u1", appPunch: false }];
    expect(kioskStatusOf(data({ punchOptions: off }), "u1").noWay).toBe(true);
    expect(kioskStatusOf(data({ punchOptions: off, cards: [card] }), "u1").noWay).toBe(false);
    expect(kioskStatusOf(data({ punchOptions: off, pinUsers: ["u1"] }), "u1").noWay).toBe(false);
    expect(kioskStatusOf(data(), "u1").noWay).toBe(false);
    // zámok do zrušenia PIN-u bez karty: nemá ako raziť
    expect(
      kioskStatusOf(
        data({
          punchOptions: off,
          pinUsers: ["u1"],
          pinLocked: [{ userId: "u1", untilReset: true }],
        }),
        "u1",
      ).noWay,
    ).toBe(true);
  });

  it("otvorený kód na PIN sa prejaví len dátumom platnosti", () => {
    const st = kioskStatusOf(
      data({ pinInvites: [{ userId: "u1", expiresAt: "2026-12-17T20:00:00Z" }] }),
      "u1",
    );
    expect(st.inviteUntil).toBe("2026-12-17T20:00:00Z");
    expect(kioskStatusOf(data(), "u1").inviteUntil).toBeNull();
  });
});
