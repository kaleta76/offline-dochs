import { describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn() } }));

import type { KioskRpc } from "./kiosk-api";
import {
  confirmationMatches,
  deleteEmployee,
  describeDeleteError,
  describeDeletion,
  describeReason,
  loadDeleteSummary,
  parseDeleteSummary,
  reasonsFromMessage,
} from "./employee-delete";

// Všetky hodnoty sú vymyslené (osobné čísla v rade 9000001 až 9000099).
const UID = "00000000-0000-4000-8000-0000000000a6";
const COUNTS = {
  punches: 0,
  void_requests: 0,
  closures: 0,
  approved_corrections: 0,
  other_corrections: 2,
  team: 0,
  cards: 1,
  devices: 1,
  requests: 1,
};
const summary = (over: Record<string, unknown> = {}) => ({
  allowed: true,
  reasons: [],
  counts: COUNTS,
  confirm_with: "9000006",
  ...over,
});

describe("parseDeleteSummary", () => {
  it("prečíta povolené zmazanie a počty", () => {
    expect(parseDeleteSummary(summary())).toEqual({
      allowed: true,
      reasons: [],
      confirmWith: "9000006",
      counts: { punches: 0, cards: 1, devices: 1, otherCorrections: 2, requests: 1 },
    });
  });

  it("neznámy dôvod sa berie ako „other“ a zmazanie sa nepovolí", () => {
    const parsed = parseDeleteSummary(
      summary({ allowed: true, reasons: ["has_punches", "nieco_nove"] }),
    );
    expect(parsed?.reasons).toEqual(["has_punches", "other"]);
    expect(parsed?.allowed).toBe(false);
  });

  it("zamietnutie s dôvodom nikdy nedá allowed", () => {
    expect(parseDeleteSummary(summary({ allowed: true, reasons: ["self"] }))?.allowed).toBe(false);
    expect(parseDeleteSummary(summary({ allowed: false, reasons: [] }))?.allowed).toBe(false);
  });

  it("odmietne neúplné alebo pokazené odpovede", () => {
    for (const bad of [
      null,
      "x",
      [],
      {},
      summary({ allowed: "áno" }),
      summary({ reasons: "self" }),
      summary({ confirm_with: "" }),
      summary({ confirm_with: 5 }),
    ]) {
      expect(parseDeleteSummary(bad)).toBeNull();
    }
  });

  it("záporné a nečíselné počty sa berú ako nula", () => {
    const parsed = parseDeleteSummary(
      summary({ counts: { cards: -3, devices: "7", other_corrections: Number.NaN } }),
    );
    expect(parsed?.counts).toEqual({
      punches: 0,
      cards: 0,
      devices: 0,
      otherCorrections: 0,
      requests: 0,
    });
  });
});

describe("texty", () => {
  it("každý dôvod má vlastný text", () => {
    const texts = (
      [
        "self",
        "admin_role",
        "has_team",
        "has_punches",
        "has_void_requests",
        "has_closures",
        "has_approved_corrections",
        "transfer_active",
        "other",
      ] as const
    ).map(describeReason);
    expect(new Set(texts).size).toBe(9);
    expect(texts.every((t) => t.length > 10)).toBe(true);
  });

  it("opis zmazania skloňuje počty a vynechá nulové", () => {
    expect(
      describeDeletion({ punches: 0, cards: 1, devices: 1, otherCorrections: 2, requests: 1 }),
    ).toBe(
      "1 karta, 1 zariadenie, 2 čakajúce alebo zamietnuté opravy, 1 žiadosť o zmenu osobného čísla",
    );
    expect(
      describeDeletion({ punches: 0, cards: 5, devices: 0, otherCorrections: 0, requests: 3 }),
    ).toBe("5 kariet, 3 žiadosti o zmenu osobného čísla");
    expect(
      describeDeletion({ punches: 0, cards: 0, devices: 0, otherCorrections: 0, requests: 0 }),
    ).toBe("");
  });
});

describe("confirmationMatches", () => {
  it("vyžaduje presné číslo, okrajové medzery nevadia", () => {
    expect(confirmationMatches("9000006", "9000006")).toBe(true);
    expect(confirmationMatches("9000006", " 9000006 ")).toBe(true);
    expect(confirmationMatches("9000006", "900000")).toBe(false);
    expect(confirmationMatches("9000006", "9000007")).toBe(false);
    expect(confirmationMatches("9000006", "")).toBe(false);
    expect(confirmationMatches("", "")).toBe(false);
    expect(confirmationMatches("af000000", "AF000000")).toBe(false);
  });
});

describe("chyby", () => {
  const err = (
    message: string,
    kind: "other" | "transport" | "certificate" | "bad_response" = "other",
    code: string | null = null,
  ) => ({ kind, message, code });

  it("dôvody sa vytiahnu zo správy databázy (súbeh)", () => {
    expect(reasonsFromMessage("Účet sa nedá zmazať (dôvody: has_punches, admin_role)")).toEqual([
      "has_punches",
      "admin_role",
    ]);
    expect(reasonsFromMessage("Účet sa nedá zmazať (dôvody: nieco)")).toEqual(["other"]);
    expect(reasonsFromMessage("iná chyba")).toEqual([]);
  });

  it("chýbajúca funkcia znamená nespustenú migráciu", () => {
    expect(
      describeDeleteError(
        err("Could not find the function public.employee_delete", "other", "PGRST202"),
        true,
      ),
    ).toMatch(/migrácia 0029/);
  });

  it("po chybe spojenia pri mazaní nie je isté, či sa účet zmazal", () => {
    expect(describeDeleteError(err("Failed to fetch", "transport"), true)).toMatch(/Nie je isté/);
    expect(describeDeleteError(err("Failed to fetch", "transport"), true)).toMatch(/nezopakuje/);
    expect(describeDeleteError(err("Failed to fetch", "certificate"), false)).toMatch(
      /Skúste to znova/,
    );
  });

  it("databázové správy dostanú zrozumiteľný text a neprezradia osobné údaje", () => {
    expect(
      describeDeleteError(err("Potvrdenie sa nezhoduje s osobným číslom zamestnanca"), true),
    ).toMatch(/Nič sa nezmazalo/);
    expect(describeDeleteError(err("Nemáte oprávnenie"), true)).toMatch(/oprávnenie/);
    expect(describeDeleteError(err("Zamestnanec neexistuje"), true)).toMatch(/už neexistuje/);
    expect(describeDeleteError(err("Prihlásenie je potrebné"), true)).toMatch(
      /Prihlásenie vypršalo/,
    );
    expect(describeDeleteError(err("Účet sa nedá zmazať (dôvody: has_punches)"), true)).toMatch(
      /Má razenia/,
    );
    expect(describeDeleteError(err("niečo neznáme 9000006"), true)).toBe(
      "Server účet nezmazal. Nič sa nezmenilo.",
    );
  });
});

describe("dopyty", () => {
  it("zhrnutie volá employee_delete_summary s identifikátorom", async () => {
    const rpc = vi.fn(async () => ({ data: summary(), error: null, status: 200 }));
    const res = await loadDeleteSummary(UID, rpc as unknown as KioskRpc);
    expect(res.ok && res.value.confirmWith).toBe("9000006");
    expect(rpc).toHaveBeenCalledWith("employee_delete_summary", { _user: UID });
  });

  it("zmazanie volá employee_delete s potvrdením a vyžaduje deleted = true", async () => {
    const rpc = vi.fn(async () => ({
      data: { deleted: true, counts: COUNTS },
      error: null,
      status: 200,
    }));
    expect((await deleteEmployee(UID, "9000006", rpc as unknown as KioskRpc)).ok).toBe(true);
    expect(rpc).toHaveBeenCalledWith("employee_delete", { _user: UID, _confirm: "9000006" });
    const bad = vi.fn(async () => ({ data: { deleted: false }, error: null, status: 200 }));
    const res = await deleteEmployee(UID, "9000006", bad as unknown as KioskRpc);
    expect(!res.ok && res.error.kind).toBe("bad_response");
  });

  it("chyba servera sa vráti ako chyba, bez opakovania", async () => {
    const rpc = vi.fn(async () => ({
      data: null,
      error: { message: "Potvrdenie sa nezhoduje s osobným číslom zamestnanca", code: "P0001" },
      status: 400,
    }));
    const res = await deleteEmployee(UID, "9000007", rpc as unknown as KioskRpc);
    expect(res.ok).toBe(false);
    expect(rpc).toHaveBeenCalledTimes(1);
  });
});
