import { describe, expect, it, vi } from "vitest";
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn(), from: vi.fn() } }));
import {
  addDays,
  canCancel,
  canExtend,
  daysText,
  decideAbsence,
  loadAbsencesToDecide,
  loadAbsenceTypes,
  parseAbsenceItem,
  rangeText,
  STATUS_ABSENCE,
  type AbsenceClient,
  type AbsenceItem,
} from "./absence";
import { parseApprovalList, parseKioskAbsenceInfo } from "./kiosk-api";
import { punchLabeler } from "./punch-labels";
import { presenceOf } from "./presence";

const item = (over: Partial<AbsenceItem> = {}): AbsenceItem => ({
  id: "a1",
  code: "LEAVE",
  from: "2026-12-28",
  to: "2027-01-05",
  halfStartMin: null,
  halfMin: null,
  needsApproval: true,
  status: "approved",
  cancelFrom: null,
  ...over,
});
const row = (over: Record<string, unknown> = {}) => ({
  id: "a1",
  user_id: "u1",
  code: "SICK",
  date_from: "2026-12-28",
  date_to: "2026-12-30",
  half_start_min: null,
  half_min: null,
  needs_approval: false,
  status: "approved",
  cancel_from: null,
  ack_at: null,
  ...over,
});
const client = (reply: { data: unknown; error: unknown }) => {
  const calls: unknown[][] = [];
  const q: Record<string, unknown> = {
    then: (ok: (v: unknown) => unknown) => Promise.resolve(reply).then(ok),
  };
  for (const m of ["select", "eq", "neq", "or", "gte", "order", "limit"])
    q[m] = (...a: unknown[]) => (calls.push([m, ...a]), q);
  const c = {
    from: () => q,
    rpc: async (fn: string, args: unknown) => (calls.push([fn, args]), reply),
  } as unknown as AbsenceClient;
  return { c, calls };
};

describe("neprítomnosti: dni a texty", () => {
  it("posun dní prejde koncom roka aj zmenou času", () => {
    expect(addDays("2026-12-31", 1)).toBe("2027-01-01");
    expect(addDays("2027-03-28", 1)).toBe("2027-03-29");
    expect(addDays("2027-03-01", -1)).toBe("2027-02-28");
  });
  it("rozsah, jeden deň a pol dňa", () => {
    expect(rangeText(item())).toMatch(/28\..*–.*5\./);
    expect(rangeText(item({ to: "2026-12-28" }))).not.toContain("–");
    expect(rangeText(item({ to: "2026-12-28", halfStartMin: 480, halfMin: 225 }))).toContain(
      "8:00 – 11:45",
    );
  });
  it("skloňovanie dní", () => {
    expect([1, 3, 5].map(daysText)).toEqual([
      "1 pracovný deň",
      "3 pracovné dni",
      "5 pracovných dní",
    ]);
  });
  it("čo sa dá zmeniť", () => {
    expect(canCancel(item())).toBe(true);
    expect(canCancel(item({ cancelFrom: "2027-01-02" }))).toBe(false);
    expect(canCancel(item({ status: "rejected" }))).toBe(false);
    expect(canExtend(item())).toBe(false);
    expect(canExtend(item({ needsApproval: false }))).toBe(true);
    expect(canExtend(item({ needsApproval: false, halfMin: 225 }))).toBe(false);
    expect(STATUS_ABSENCE(item({ cancelFrom: "2027-01-02" }))).toBe("čaká na zrušenie");
  });
});

describe("neprítomnosti: odpovede servera", () => {
  it("riadok tabuľky aj položka z kiosku; neznámy tvar je null", () => {
    expect(parseAbsenceItem(row())?.to).toBe("2026-12-30");
    const { date_from: from, date_to: to, ...rest } = row();
    expect(parseAbsenceItem({ ...rest, from, to })?.from).toBe("2026-12-28");
    expect(parseAbsenceItem(row({ status: "iné" }))).toBeNull();
    expect(parseAbsenceItem(row({ date_from: "28.12.2026" }))).toBeNull();
  });
  it("kiosk: ponuka, zoznam a neplatná karta", () => {
    const types = [{ code: "SICK", label: "Nemoc", needs_approval: false }];
    expect(parseKioskAbsenceInfo({ result: "ok", types, items: [] })).toEqual({
      result: "ok",
      types: [{ code: "SICK", label: "Nemoc", needsApproval: false }],
      items: [],
    });
    expect(parseKioskAbsenceInfo({ result: "not_valid" })).toEqual({ result: "not_valid" });
    expect(parseKioskAbsenceInfo({ result: "ok", types })).toBeNull();
  });
  it("databáza bez migrácie 0039: žiadna ponuka a žiadne žiadosti, nie chyba", async () => {
    const fn = client({ data: null, error: { code: "PGRST202", message: "x" } });
    expect(await loadAbsenceTypes(null, fn.c)).toBeNull();
    const table = client({ data: null, error: { code: "PGRST205", message: "x" } });
    expect(await loadAbsencesToDecide("u9", table.c)).toEqual([]);
    const down = client({ data: null, error: { code: null, message: "Failed to fetch" } });
    await expect(loadAbsenceTypes(null, down.c)).rejects.toThrow("Failed to fetch");
    await expect(loadAbsencesToDecide("u9", down.c)).rejects.toThrow("Failed to fetch");
  });
  it("úloha vedúceho podľa stavu a správna funkcia", async () => {
    const { c, calls } = client({
      data: [
        row({ status: "pending", needs_approval: true }),
        row({ needs_approval: true, cancel_from: "2026-12-29" }),
        row(),
      ],
      error: null,
    });
    const rows = await loadAbsencesToDecide("u9", c);
    expect(rows.map((r) => r.task)).toEqual(["absence", "absence_cancel", "absence_ack"]);
    expect(calls).toContainEqual(["neq", "user_id", "u9"]);
    const d = client({ data: null, error: null });
    await decideAbsence("absence", "a", true, d.c);
    await decideAbsence("absence_cancel", "b", false, d.c);
    await decideAbsence("absence_ack", "c", true, d.c);
    expect(d.calls).toEqual([
      ["decide_absence", { _id: "a", _approve: true }],
      ["decide_absence_cancel", { _id: "b", _approve: false }],
      ["absence_ack", { _id: "c" }],
    ]);
  });
  it("schvaľovanie na kiosku pozná nové druhy a ich dni", () => {
    const base = {
      id: "a",
      sap_id: "9000001",
      code: "LEAVE",
      direction: "OUT",
      at_time: "2026-12-28T07:00:00Z",
      reason: "",
    };
    const list = (kind: string) =>
      parseApprovalList({
        result: "ok",
        total: 1,
        items: [
          {
            ...base,
            kind,
            date_from: "2026-12-28",
            date_to: "2026-12-30",
            half_start_min: null,
            half_min: null,
          },
        ],
      });
    for (const kind of ["absence", "absence_cancel", "absence_ack"])
      expect(list(kind)).toMatchObject({ items: [{ kind, days: { to: "2026-12-30" } }] });
    expect(list("iné")).toBeNull();
  });
});

describe("neprítomnosti: názvy a stav Teraz", () => {
  it("koniec pol dňa má názov len pri celodenných kódoch", () => {
    const label = punchLabeler({
      names: [
        { code: "NV", label: "Náhradné voľno" },
        { code: "SKOL", label: "Školenie" },
      ],
      requests: [
        {
          code: "NV",
          label: "Náhradné voľno",
          interruption: 20,
          needsApproval: true,
          fullDayOnly: true,
        },
        {
          code: "SKOL",
          label: "Školenie",
          interruption: 21,
          needsApproval: true,
          fullDayOnly: false,
        },
      ],
    });
    expect(label("LEAVE", "IN")).toBe("Dovolenka – koniec");
    expect(label("NV", "IN")).toBe("Náhradné voľno – koniec");
    expect(label("SKOL", "IN")).toBe("SKOL IN");
  });
  it("dopoludnie dovolenky nie je príchod do práce", () => {
    const at = (h: number, m = 0) => new Date(2026, 11, 28, h, m);
    const ps = [
      { code: "LEAVE", direction: "OUT" as const, time: at(8) },
      { code: "LEAVE", direction: "IN" as const, time: at(11, 45) },
    ];
    const codes = new Set(["LEAVE"]);
    expect(presenceOf(ps, at(9), null, codes).state).toBe("away");
    expect(presenceOf(ps, at(12), null, codes).state).toBe("none");
    const came = [...ps, { code: "WORK", direction: "IN" as const, time: at(12) }];
    expect(presenceOf(came, at(13), null, codes).state).toBe("in");
  });
});
