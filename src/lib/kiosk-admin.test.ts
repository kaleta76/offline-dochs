import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: {} }));

import type { KioskCallError, KioskRpc } from "./kiosk-api";
import {
  CODE_RE,
  INVALID_KIOSK_ADMIN_MESSAGE,
  approveKiosk,
  assignCard,
  describeAdminError,
  loadKioskAdmin,
  normalizeCode,
  resetKioskAdminStateForTests,
  resetKioskPin,
  revokeCard,
  revokeKiosk,
  type AdminReader,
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
