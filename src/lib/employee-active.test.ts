import { describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn() } }));

import type { KioskRpc } from "./kiosk-api";
import {
  describeActiveError,
  describeActiveReason,
  describeSideEffects,
  formatInactiveSince,
  loadActiveSummary,
  loadInactiveList,
  parseActiveChange,
  parseActiveSummary,
  parseInactiveList,
  reasonsFromMessage,
  setEmployeeActive,
} from "./employee-active";

// Všetky hodnoty sú vymyslené (osobné čísla v rade 9000001 až 9000099).
const UID = "00000000-0000-4000-8000-0000000000a6";
const UID2 = "00000000-0000-4000-8000-0000000000a7";
const summary = (over: Record<string, unknown> = {}) => ({
  active: true,
  allowed: true,
  reasons: [],
  counts: { team: 0, pending_corrections: 0, cards: 1 },
  ...over,
});

describe("parseActiveSummary", () => {
  it("prečíta stav, povolenie a počty", () => {
    expect(
      parseActiveSummary(summary({ counts: { team: 2, pending_corrections: 1, cards: 3 } })),
    ).toEqual({
      active: true,
      allowed: true,
      reasons: [],
      counts: { team: 2, pendingCorrections: 1, cards: 3 },
    });
  });

  it("dôvod zamietnutia vypne povolenie, aj keď server napísal allowed = true", () => {
    const s = parseActiveSummary(summary({ allowed: true, reasons: ["self"] }));
    expect(s?.allowed).toBe(false);
    expect(s?.reasons).toEqual(["self"]);
  });

  it("neznámy dôvod sa berie ako other a zmenu nepovolí", () => {
    const s = parseActiveSummary(summary({ allowed: false, reasons: ["nieco_nove"] }));
    expect(s?.reasons).toEqual(["other"]);
    expect(s?.allowed).toBe(false);
  });

  it("chybné odpovede dávajú null a zlé počty sa berú ako 0", () => {
    expect(parseActiveSummary(null)).toBeNull();
    expect(parseActiveSummary([])).toBeNull();
    expect(parseActiveSummary({ allowed: true, reasons: [] })).toBeNull();
    expect(parseActiveSummary(summary({ active: "áno" }))).toBeNull();
    expect(parseActiveSummary(summary({ reasons: "self" }))).toBeNull();
    expect(
      parseActiveSummary(summary({ counts: { team: -1, pending_corrections: "x", cards: 1.9 } }))
        ?.counts,
    ).toEqual({ team: 0, pendingCorrections: 0, cards: 1 });
    expect(parseActiveSummary(summary({ counts: null }))?.counts).toEqual({
      team: 0,
      pendingCorrections: 0,
      cards: 0,
    });
  });
});

describe("parseActiveChange", () => {
  it("vyžaduje active aj changed", () => {
    expect(parseActiveChange({ active: false, changed: true })).toEqual({
      active: false,
      changed: true,
    });
    expect(parseActiveChange({ active: false })).toBeNull();
    expect(parseActiveChange({ changed: true })).toBeNull();
    expect(parseActiveChange("ok")).toBeNull();
  });
});

describe("parseInactiveList", () => {
  it("prečíta zoznam do mapy", () => {
    const m = parseInactiveList([
      { id: UID, since: "2026-12-17T20:10:05Z" },
      { id: UID2, since: "2026-12-01T08:00:00Z" },
    ]);
    expect(m?.size).toBe(2);
    expect(m?.get(UID)).toBe("2026-12-17T20:10:05Z");
  });

  it("prázdny zoznam je platný, chybný záznam zneplatní celú odpoveď", () => {
    expect(parseInactiveList([])?.size).toBe(0);
    expect(parseInactiveList(null)).toBeNull();
    expect(parseInactiveList({})).toBeNull();
    expect(parseInactiveList([{ id: UID }])).toBeNull();
    expect(parseInactiveList([{ id: "", since: "2026-12-17T20:10:05Z" }])).toBeNull();
    expect(parseInactiveList([{ id: UID, since: "včera" }])).toBeNull();
    expect(parseInactiveList(["x"])).toBeNull();
  });
});

describe("texty", () => {
  it("každý dôvod má text", () => {
    expect(describeActiveReason("self")).toMatch(/vlastný účet/);
    expect(describeActiveReason("admin_role")).toMatch(/rolu správcu/);
    expect(describeActiveReason("transfer_active")).toMatch(/prenáša/);
    expect(describeActiveReason("other")).toMatch(/nepozná/);
  });

  it("upozornenia pred deaktiváciou: vedúci tímu a čakajúce opravy, prázdne sa vynechajú", () => {
    expect(describeSideEffects({ team: 0, pendingCorrections: 0, cards: 2 })).toEqual([]);
    const both = describeSideEffects({ team: 1, pendingCorrections: 3, cards: 0 });
    expect(both).toHaveLength(2);
    expect(both[0]).toMatch(/Je vedúcim 1 zamestnanca/);
    expect(both[1]).toMatch(/3 čakajúce opravy/);
    expect(describeSideEffects({ team: 5, pendingCorrections: 5, cards: 0 }).join(" ")).toMatch(
      /5 zamestnancov.*5 čakajúcich opráv/,
    );
  });

  it("dátum deaktivácie sa ukáže ako deň. mesiac. rok, neplatný čas dá prázdny text", () => {
    expect(formatInactiveSince("2026-12-17T12:00:00Z")).toBe("17. 12. 2026");
    expect(formatInactiveSince("nie je dátum")).toBe("");
  });
});

describe("chyby", () => {
  const err = (
    message: string,
    kind: "other" | "transport" | "certificate" | "bad_response" = "other",
    code: string | null = null,
  ) => ({ kind, message, code });

  it("dôvody sa vytiahnu zo správy databázy (súbeh)", () => {
    expect(reasonsFromMessage("Zmena sa nedá urobiť (dôvody: self, admin_role)")).toEqual([
      "self",
      "admin_role",
    ]);
    expect(reasonsFromMessage("Zmena sa nedá urobiť (dôvody: nieco)")).toEqual(["other"]);
    expect(reasonsFromMessage("iná chyba")).toEqual([]);
  });

  it("chýbajúca funkcia znamená nespustenú migráciu", () => {
    expect(
      describeActiveError(
        err("Could not find the function public.employee_set_active", "other", "PGRST202"),
        true,
      ),
    ).toMatch(/migrácia 0030/);
  });

  it("po chybe spojenia pri zmene nie je isté, či prebehla, a opakovanie je bezpečné", () => {
    const t = describeActiveError(err("Failed to fetch", "transport"), true);
    expect(t).toMatch(/Nie je isté/);
    expect(t).toMatch(/bezpečne zopakovať/);
    expect(describeActiveError(err("Failed to fetch", "certificate"), false)).toMatch(
      /Skúste to znova/,
    );
  });

  it("databázové správy dostanú zrozumiteľný text a neprezradia osobné údaje", () => {
    expect(describeActiveError(err("Nemáte oprávnenie"), true)).toMatch(/oprávnenie/);
    expect(describeActiveError(err("Zamestnanec neexistuje"), true)).toMatch(/už neexistuje/);
    expect(describeActiveError(err("Prihlásenie je potrebné"), true)).toMatch(
      /Prihlásenie vypršalo/,
    );
    expect(describeActiveError(err("Zmena sa nedá urobiť (dôvody: admin_role)"), true)).toMatch(
      /rolu správcu/,
    );
    expect(
      describeActiveError(err("Databáza nedovoľuje meniť prihlasovacie účty (auth.users)."), true),
    ).toMatch(/Databáza nedovoľuje/);
    expect(describeActiveError(err("niečo neznáme 9000006"), true)).toBe(
      "Server stav účtu nezmenil. Nič sa nezmenilo.",
    );
  });
});

describe("dopyty", () => {
  const reply = (data: unknown) => vi.fn(async () => ({ data, error: null, status: 200 }));

  it("zhrnutie volá employee_active_summary s identifikátorom", async () => {
    const rpc = reply(summary());
    const res = await loadActiveSummary(UID, rpc as unknown as KioskRpc);
    expect(res.ok && res.value.active).toBe(true);
    expect(rpc).toHaveBeenCalledWith("employee_active_summary", { _user: UID });
  });

  it("zmena volá employee_set_active s požadovaným stavom a vyžaduje tvar odpovede", async () => {
    const rpc = reply({ active: false, changed: true });
    const res = await setEmployeeActive(UID, false, rpc as unknown as KioskRpc);
    expect(res.ok && res.value).toEqual({ active: false, changed: true });
    expect(rpc).toHaveBeenCalledWith("employee_set_active", { _user: UID, _active: false });
    const bad = await setEmployeeActive(UID, true, reply({ ok: true }) as unknown as KioskRpc);
    expect(bad.ok).toBe(false);
    expect(!bad.ok && bad.error.kind).toBe("bad_response");
  });

  it("zoznam neaktívnych volá employee_inactive_list", async () => {
    const rpc = reply([{ id: UID, since: "2026-12-17T20:10:05Z" }]);
    const m = await loadInactiveList(rpc as unknown as KioskRpc);
    expect([...m.keys()]).toEqual([UID]);
    expect(rpc).toHaveBeenCalledWith("employee_inactive_list", {});
  });

  it("server bez migrácie 0030 dá prázdny zoznam, iná chyba sa vyhodí", async () => {
    const missing = vi.fn(async () => ({
      data: null,
      error: {
        message: "Could not find the function public.employee_inactive_list",
        code: "PGRST202",
      },
      status: 404,
    }));
    expect((await loadInactiveList(missing as unknown as KioskRpc)).size).toBe(0);
    const down = vi.fn(async () => {
      throw new Error("Failed to fetch");
    });
    await expect(loadInactiveList(down as unknown as KioskRpc)).rejects.toThrow(
      /Spojenie so serverom zlyhalo/,
    );
    const forbidden = vi.fn(async () => ({
      data: null,
      error: { message: "Nemáte oprávnenie", code: "P0001" },
      status: 400,
    }));
    await expect(loadInactiveList(forbidden as unknown as KioskRpc)).rejects.toThrow(/oprávnenie/);
  });
});
