import { describe, expect, it, vi } from "vitest";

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

/** Falošné čítanie: každá tabuľka vráti svoje riadky; zapamätá si, ktoré stĺpce sa žiadali. */
function reader(tables: Record<string, unknown>, error: { message: string } | null = null) {
  const calls: Array<{ table: string; columns: string; filters: string[] }> = [];
  const impl: AdminReader = {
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
              Promise.resolve({ data: error ? null : (tables[table] ?? []), error }).then(ok, bad),
          };
          return q as never;
        },
      };
    },
  };
  return { impl, calls };
}

describe("loadKioskAdmin", () => {
  const kiosk = {
    id: ID,
    label: "Vchod A",
    status: "active",
    approved_at: "2026-12-15T10:00:00Z",
    last_seen_at: "2026-12-15T10:05:00Z",
    revoked_at: null,
  };

  it("číta len bezpečné stĺpce (nikdy odtlačok karty, kľúč zariadenia ani párovací kód) a len aktívne karty", async () => {
    const r = reader({
      kiosks: [kiosk, { ...kiosk, id: "x", status: "pending" }],
      employee_cards: [{ id: "c1", user_id: "u1", assigned_at: "2026-12-15T11:00:00Z" }],
      kiosk_pins: [{ user_id: "u1" }],
    });
    const data = await loadKioskAdmin(r.impl);
    for (const call of r.calls)
      expect(call.columns).not.toMatch(/card_fp|device_token|pairing_code|pin_hash|\*/);
    expect(r.calls.find((c) => c.table === "employee_cards")?.filters).toEqual(["status=active"]);
    expect(data.kiosks).toEqual([
      {
        id: ID,
        label: "Vchod A",
        status: "active",
        approvedAt: "2026-12-15T10:00:00Z",
        lastSeenAt: "2026-12-15T10:05:00Z",
        revokedAt: null,
      },
    ]);
    expect(data.cards).toEqual([{ id: "c1", userId: "u1", assignedAt: "2026-12-15T11:00:00Z" }]);
    expect(data.pinUsers).toEqual(["u1"]);
  });

  it("neplatný tvar odpovede je chyba, nie ticho prázdny zoznam", async () => {
    await expect(loadKioskAdmin(reader({ kiosks: [{ id: 1 }] }).impl)).rejects.toThrow(
      INVALID_KIOSK_ADMIN_MESSAGE,
    );
  });

  it("chyba servera sa prenesie", async () => {
    await expect(loadKioskAdmin(reader({}, { message: "boom" }).impl)).rejects.toThrow("boom");
  });
});
