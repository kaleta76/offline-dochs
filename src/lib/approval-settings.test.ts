import { describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn() } }));

import type { KioskRpc } from "./kiosk-api";
import {
  MISSING_MIGRATION_TEXT,
  describeApprovalError,
  describeBasis,
  describeExceptionKind,
  exceptionRange,
  isMissingApproval,
  loadApprovalExceptions,
  loadApprovalSummary,
  loadDeputies,
  parseApprovalExceptions,
  parseApprovalSummary,
  parseDeputyChange,
  parseStrictChange,
  setDeputy,
  setStrictApproval,
} from "./approval-settings";

// Všetky hodnoty sú vymyslené (identifikátory a čas).
const MGR = "00000000-0000-4000-8000-0000000000b1";
const DEP = "00000000-0000-4000-8000-0000000000b2";
const EMP = "00000000-0000-4000-8000-0000000000b3";
const row = (over: Record<string, unknown> = {}) => ({
  at_time: "2026-12-17T10:00:00Z",
  kind: "correction_approved",
  actor_id: MGR,
  employee_id: EMP,
  basis: "admin_fallback",
  ...over,
});
const summary = (over: Record<string, unknown> = {}) => ({
  strict: false,
  employees: 6,
  without_manager: 1,
  managers: 2,
  managers_without_deputy: 1,
  pending_corrections: 3,
  pending_voids: 0,
  ...over,
});

describe("parseApprovalSummary", () => {
  it("prečíta stav prepínača a počty", () => {
    expect(parseApprovalSummary(summary())).toEqual({
      strict: false,
      employees: 6,
      withoutManager: 1,
      managers: 2,
      managersWithoutDeputy: 1,
      pendingCorrections: 3,
      pendingVoids: 0,
    });
  });

  it("bez stavu prepínača je odpoveď chybná; zlé počty sa berú ako 0", () => {
    expect(parseApprovalSummary(null)).toBeNull();
    expect(parseApprovalSummary([])).toBeNull();
    expect(parseApprovalSummary({ employees: 1 })).toBeNull();
    expect(parseApprovalSummary(summary({ strict: "áno" }))).toBeNull();
    const s = parseApprovalSummary(summary({ employees: -3, managers: "x", pending_voids: 2.9 }));
    expect(s?.employees).toBe(0);
    expect(s?.managers).toBe(0);
    expect(s?.pendingVoids).toBe(2);
  });
});

describe("parseStrictChange a parseDeputyChange", () => {
  it("vyžadujú svoje polia", () => {
    expect(parseStrictChange({ strict: true, changed: false })).toEqual({
      strict: true,
      changed: false,
    });
    expect(parseStrictChange({ strict: true })).toBeNull();
    expect(parseStrictChange({ changed: true })).toBeNull();
    expect(parseStrictChange("ok")).toBeNull();
    expect(parseDeputyChange({ changed: true })).toEqual({ changed: true });
    expect(parseDeputyChange({})).toBeNull();
    expect(parseDeputyChange(true)).toBeNull();
  });
});

describe("parseApprovalExceptions", () => {
  it("prečíta riadky a neznámy druh berie ako other", () => {
    const list = parseApprovalExceptions([row(), row({ kind: "nieco_nove", basis: "deputy" })]);
    expect(list).toHaveLength(2);
    expect(list?.[0]).toEqual({
      at: "2026-12-17T10:00:00Z",
      kind: "correction_approved",
      actorId: MGR,
      employeeId: EMP,
      basis: "admin_fallback",
    });
    expect(list?.[1]?.kind).toBe("other");
  });

  it("prázdny zoznam je platný, chybný riadok zneplatní celú odpoveď", () => {
    expect(parseApprovalExceptions([])).toEqual([]);
    expect(parseApprovalExceptions(null)).toBeNull();
    expect(parseApprovalExceptions({})).toBeNull();
    expect(parseApprovalExceptions(["x"])).toBeNull();
    expect(parseApprovalExceptions([row({ at_time: "včera" })])).toBeNull();
    expect(parseApprovalExceptions([row({ actor_id: "" })])).toBeNull();
    expect(parseApprovalExceptions([row({ employee_id: null })])).toBeNull();
    expect(parseApprovalExceptions([row({ basis: 5 })])).toBeNull();
    expect(parseApprovalExceptions([row(), row({ kind: 7 })])).toBeNull();
  });
});

describe("texty", () => {
  it("každý druh a základ rozhodnutia má text", () => {
    expect(describeExceptionKind("correction_approved")).toBe("Oprava schválená");
    expect(describeExceptionKind("void_rejected")).toBe("Zneplatnenie zamietnuté");
    expect(describeExceptionKind("punch.device_confirmed")).toMatch(/Neoverené razenie/);
    expect(describeExceptionKind("other")).toMatch(/Iné/);
    expect(describeBasis("admin_fallback")).toBe("správca ako záloha");
    expect(describeBasis("deputy")).toBe("zástupca");
    expect(describeBasis("niečo")).toBe("iný základ");
  });

  it("chýbajúca migrácia sa pozná podľa funkcie aj stĺpca", () => {
    expect(isMissingApproval({ code: "PGRST202", message: "x" })).toBe(true);
    expect(isMissingApproval({ message: "Could not find the function public.set_deputy" })).toBe(
      true,
    );
    expect(isMissingApproval({ code: "42703", message: "column does not exist" })).toBe(true);
    expect(isMissingApproval({ message: "column profiles.deputy_id does not exist" })).toBe(true);
    expect(isMissingApproval({ code: "P0001", message: "Nemáte oprávnenie" })).toBe(false);
    expect(isMissingApproval({ message: "deputy_id je v poriadku" })).toBe(false);
  });

  const err = (
    message: string,
    kind: "other" | "transport" | "certificate" | "bad_response" = "other",
    code: string | null = null,
  ) => ({ kind, message, code });

  it("chyby od databázy majú vlastný text a nikdy neprezradia identifikátor", () => {
    expect(describeApprovalError(err("x", "other", "PGRST202"), false)).toBe(
      MISSING_MIGRATION_TEXT,
    );
    expect(describeApprovalError(err("Nemáte oprávnenie"), true)).toMatch(/len správca/);
    expect(describeApprovalError(err("Prebieha prenos organizácie (export)"), true)).toMatch(
      /prenáša/,
    );
    expect(describeApprovalError(err("Zamestnanec nie je vedúci"), true)).toMatch(/rolu manažér/);
    expect(describeApprovalError(err("Vedúci neexistuje"), true)).toMatch(/Vedúci už neexistuje/);
    expect(describeApprovalError(err("Vedúci nemôže byť svojím zástupcom"), true)).toMatch(
      /svojím zástupcom/,
    );
    expect(describeApprovalError(err("Zástupca neexistuje alebo je neaktívny"), true)).toMatch(
      /neaktívny/,
    );
    expect(describeApprovalError(err("Prihlásenie je potrebné"), false)).toMatch(/Prihláste/);
    expect(describeApprovalError(err("niečo nečakané " + EMP), true)).not.toContain(EMP);
    expect(describeApprovalError(err("niečo nečakané"), true)).toMatch(/nepodarilo vykonať/);
    expect(describeApprovalError(err("niečo nečakané"), false)).toMatch(/nepodarilo načítať/);
  });

  it("po chybe spojenia pri zmene sa píše, že nie je isté, či sa zmena vykonala", () => {
    for (const kind of ["transport", "certificate"] as const) {
      expect(describeApprovalError(err("Failed to fetch", kind), true)).toMatch(/Nie je isté/);
      expect(describeApprovalError(err("Failed to fetch", kind), false)).not.toMatch(/Nie je isté/);
    }
  });
});

describe("exceptionRange", () => {
  it("tento a minulý mesiac, aj cez zmenu roka", () => {
    const now = new Date(2026, 0, 15, 10, 0);
    expect(exceptionRange("this", now)).toEqual({
      from: new Date(2026, 0, 1),
      to: new Date(2026, 1, 1),
    });
    expect(exceptionRange("previous", now)).toEqual({
      from: new Date(2025, 11, 1),
      to: new Date(2026, 0, 1),
    });
  });
});

describe("volania", () => {
  const rpcOf = (data: unknown) =>
    vi.fn(async () => ({ data, error: null, status: 200 })) as unknown as KioskRpc &
      ReturnType<typeof vi.fn>;

  it("loadApprovalSummary volá approval_setup_summary bez argumentov", async () => {
    const rpc = rpcOf(summary({ strict: true }));
    const res = await loadApprovalSummary(rpc);
    expect(rpc).toHaveBeenCalledWith("approval_setup_summary", {});
    expect(res.ok && res.value.strict).toBe(true);
  });

  it("setStrictApproval posiela len _on", async () => {
    const rpc = rpcOf({ strict: true, changed: true });
    const res = await setStrictApproval(true, rpc);
    expect(rpc).toHaveBeenCalledWith("set_strict_approval", { _on: true });
    expect(res.ok && res.value).toEqual({ strict: true, changed: true });
  });

  it("setDeputy posiela vedúceho a zástupcu, null zástupcu zruší", async () => {
    const rpc = rpcOf({ changed: true });
    await setDeputy(MGR, DEP, rpc);
    expect(rpc).toHaveBeenLastCalledWith("set_deputy", { _manager: MGR, _deputy: DEP });
    await setDeputy(MGR, null, rpc);
    expect(rpc).toHaveBeenLastCalledWith("set_deputy", { _manager: MGR, _deputy: null });
  });

  it("loadApprovalExceptions posiela hranice obdobia ako ISO čas", async () => {
    const rpc = rpcOf([row()]);
    const from = new Date("2026-12-01T00:00:00Z");
    const to = new Date("2027-01-01T00:00:00Z");
    const res = await loadApprovalExceptions(from, to, rpc);
    expect(rpc).toHaveBeenCalledWith("approval_exceptions", {
      _from: "2026-12-01T00:00:00.000Z",
      _to: "2027-01-01T00:00:00.000Z",
    });
    expect(res.ok && res.value).toHaveLength(1);
  });

  it("chybná odpoveď je bad_response, nie prázdny výsledok", async () => {
    const res = await loadApprovalSummary(rpcOf("nie je objekt"));
    expect(res.ok).toBe(false);
    if (!res.ok) expect(res.error.kind).toBe("bad_response");
  });
});

describe("loadDeputies", () => {
  const clientOf = (reply: {
    data: unknown;
    error: { code?: string; message?: string } | null;
  }) => {
    const select = vi.fn(async () => reply);
    const from = vi.fn(() => ({ select }));
    return { client: { from } as never, from, select };
  };

  it("načíta dvojice vedúci → zástupca a vynechá prázdnych", async () => {
    const { client, from, select } = clientOf({
      data: [{ id: MGR, deputy_id: DEP }, { id: EMP, deputy_id: null }, { id: DEP }],
      error: null,
    });
    const map = await loadDeputies(client);
    expect(from).toHaveBeenCalledWith("profiles");
    expect(select).toHaveBeenCalledWith("id, deputy_id");
    expect([...(map ?? [])]).toEqual([[MGR, DEP]]);
  });

  it("bez migrácie (chýba stĺpec) vráti null, nie prázdnu mapu", async () => {
    const { client } = clientOf({
      data: null,
      error: { code: "42703", message: "column profiles.deputy_id does not exist" },
    });
    expect(await loadDeputies(client)).toBeNull();
  });

  it("iná chyba vyhodí chybu bez podrobností zo servera", async () => {
    const { client } = clientOf({ data: null, error: { code: "57014", message: "tajné " + EMP } });
    await expect(loadDeputies(client)).rejects.toThrow("Zástupcov sa nepodarilo načítať.");
    await expect(loadDeputies(client)).rejects.not.toThrow(EMP);
  });
});
