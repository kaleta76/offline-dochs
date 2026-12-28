// Môj mesiac na kiosku (migrácia 0031): odpoveď servera sa premení na vstupy výpočtu a výpočet je ten istý ako v aplikácii.
import { describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn(), from: vi.fn() } }));

import { parseKioskMonth } from "./kiosk-api";
import {
  canVoidOnKiosk,
  CORRECTION_REASONS,
  daysToShow,
  kioskMonthView,
  kioskPunchLabeler,
  MSG_CORRECTION,
  MSG_VOID,
  punchLabel,
  VOID_REASONS,
} from "./kiosk-month";
import { KIOSK_CORRECTION_RESULTS, KIOSK_VOID_RESULTS } from "./kiosk-api";
import { accessVersion, forMonthResponse } from "./__fixtures__/settings-fixtures";

const iso = (d: number, h: number, m: number) => new Date(2026, 10, d, h, m).toISOString();
const punch = (
  id: number,
  d: number,
  h: number,
  m: number,
  direction: "IN" | "OUT",
  over = {},
) => ({
  id,
  code: "WORK",
  direction,
  client_time: iso(d, h, m),
  drift_minutes: 0,
  source: "terminal",
  voided: false,
  device_verification: "verified",
  ...over,
});

/** Plán z Accessu pre november 2026: 225 minút v pracovné dni (spolu 20 dní = 4500 minút), víkendy a sviatky 0. */
function plan() {
  const dayTypes: string[] = [];
  const expected: number[] = [];
  for (let d = 1; d <= 30; d++) {
    const wd = new Date(2026, 10, d).getDay();
    const holiday = d === 1 || d === 17;
    dayTypes.push(holiday ? (wd === 0 ? "SN" : "SP") : wd === 0 ? "VN" : wd === 6 ? "VV" : "PP");
    expected.push(!holiday && wd !== 0 && wd !== 6 ? 225 : 0);
  }
  return {
    month: "2026-11",
    version_id: accessVersion.id,
    employment_pct: 50,
    fund_id: 1,
    day_types: dayTypes,
    expected_min: expected,
    regime_ids: null,
    window_start_min: null,
    window_end_min: null,
  };
}

/** Odpoveď `kiosk_month` v tvare, aký vracia migrácia 0031. */
function serverMonth(over: Record<string, unknown> = {}) {
  return {
    result: "ok",
    month: "2026-11",
    daily_fund: 7.5,
    settings: forMonthResponse("access"),
    plan: plan(),
    punches: [
      punch(1, 2, 8, 0, "IN"),
      punch(2, 2, 11, 45, "OUT"),
      punch(3, 3, 8, 0, "IN"),
      punch(4, 3, 12, 0, "OUT"),
      punch(5, 4, 8, 0, "IN"),
    ],
    pending_voids: [],
    pending_corrections: [],
    ...over,
  };
}

const parsed = (over: Record<string, unknown> = {}) => {
  const r = parseKioskMonth(serverMonth(over));
  if (!r || r.result !== "ok") throw new Error("odpoveď sa nepodarilo prečítať");
  return r.data;
};

// 4. 11. 2026 (streda) 14:00: 2. a 3. 11. sú hotové, dnes je príchod bez odchodu
const NOW = new Date(2026, 10, 4, 14, 0);

describe("kioskMonthView: ten istý výpočet ako v aplikácii", () => {
  const v = kioskMonthView(parsed(), NOW);
  const day = (d: number) => v.days.find((x) => x.key === `2026-11-${String(d).padStart(2, "0")}`)!;

  it("dni sa počítajú podľa plánu z Accessu", () => {
    expect([day(2).expectedMin, day(2).totalMin, day(2).balanceMin]).toEqual([225, 225, 0]);
    expect([day(3).totalMin, day(3).balanceMin]).toEqual([240, 15]);
    expect(v.unconfirmedDays).toBe(0);
  });

  it("fond mesiaca je súčet plánu celého mesiaca, aj dní, ktoré ešte nenastali", () => {
    expect(v.summary.fundMin).toBe(4500);
    expect(v.remainingMin).toBe(4500 - v.totals.expected);
  });

  it("zostáva do konca mesiaca = fond mínus odpracované, nikdy záporné", () => {
    expect(v.summary.workedMin).toBe(225 + 240);
    expect(v.summary.leftMin).toBe(4500 - (225 + 240));
    const over = kioskMonthView(
      parsed({ punches: [punch(1, 2, 0, 0, "IN"), punch(2, 2, 23, 0, "OUT")] }),
      new Date(2026, 10, 30, 12, 0),
    );
    expect(over.summary.leftMin).toBe(Math.max(0, over.summary.fundMin - over.summary.workedMin));
    expect(over.summary.leftMin).toBeGreaterThanOrEqual(0);
  });

  it("saldo je z `totals` aplikácie (rovnaké číslo, aké vidí zamestnanec v aplikácii)", () => {
    expect(v.summary.balanceMin).toBe(v.totals.balance);
  });

  it("dnešný nedokončený deň je označený a budúce dni sa nezapočítavajú do salda", () => {
    expect(day(4).open).toBe(true);
    expect(day(5).future).toBe(true);
    expect(day(5).balanceMin).toBe(0);
  });

  it("čakajúce žiadosti o zneplatnenie sa pri razení označia a razenie sa stále počíta", () => {
    const w = kioskMonthView(parsed({ pending_voids: [2] }), NOW);
    const p = w.days.find((x) => x.key === "2026-11-02")!.punches.find((x) => x.id === 2)!;
    expect(p.voidPending).toBe(true);
    expect(w.days.find((x) => x.key === "2026-11-02")!.totalMin).toBe(225);
  });

  it("zneplatnené razenie sa do výpočtu nezapočíta", () => {
    const w = kioskMonthView(
      parsed({
        punches: [
          punch(1, 2, 8, 0, "IN"),
          punch(2, 2, 11, 45, "OUT"),
          punch(3, 2, 11, 45, "OUT", { voided: true }),
        ],
      }),
      NOW,
    );
    expect(w.days.find((x) => x.key === "2026-11-02")!.totalMin).toBe(225);
  });

  it("mesiac z Accessu bez plánu: dni sú nepotvrdené a fond je z profilu, nič sa nehádže", () => {
    const w = kioskMonthView(parsed({ plan: null }), NOW);
    expect(w.unconfirmedDays).toBeGreaterThan(0);
    expect(w.days.find((x) => x.key === "2026-11-02")!.unconfirmed).toBe("no_plan");
    expect(w.days.find((x) => x.key === "2026-11-02")!.expectedMin).toBe(450);
  });

  it("uzavretý mesiac sa ukáže ako uzavretý", () => {
    const closure = {
      closed_at: "2026-12-02T08:00:00Z",
      pinned: true,
      daily_fund: 7.5,
      punches_count: 5,
      last_record_hash: null,
      result: null,
    };
    const w = kioskMonthView(parsed({ settings: forMonthResponse("access", closure) }), NOW);
    expect(w.closed).toBe(true);
    expect(w.closedAt).toBe("2026-12-02T08:00:00Z");
  });
});

describe("canVoidOnKiosk a daysToShow", () => {
  const v = kioskMonthView(parsed(), NOW);
  const p2 = v.days.find((x) => x.key === "2026-11-02")!.punches[0]!;

  it("zneplatniť sa dá čerstvé razenie, nie uzavretý mesiac, zneplatnené, čakajúce a staré (14 dní)", () => {
    expect(canVoidOnKiosk(p2, false, NOW)).toBe(true);
    expect(canVoidOnKiosk(p2, true, NOW)).toBe(false);
    expect(canVoidOnKiosk({ ...p2, voided: true }, false, NOW)).toBe(false);
    expect(canVoidOnKiosk({ ...p2, voidPending: true }, false, NOW)).toBe(false);
    expect(canVoidOnKiosk(p2, false, new Date(2026, 10, 16, 8, 0))).toBe(true); // 13 dní 24 h
    expect(canVoidOnKiosk(p2, false, new Date(2026, 10, 16, 8, 1))).toBe(false); // o minútu viac ako 14 dní
  });

  it("v zozname sú len dni s razením a dnešok, nie budúce ani prázdne dni", () => {
    const keys = daysToShow(v.days, NOW).map((d) => d.key);
    expect(keys).toEqual(["2026-11-02", "2026-11-03", "2026-11-04"]);
    const idle = kioskMonthView(parsed({ punches: [] }), NOW);
    expect(daysToShow(idle.days, NOW).map((d) => d.key)).toEqual(["2026-11-04"]);
  });
});

describe("texty a zoznamy dôvodov", () => {
  it("každý výsledok servera má text a dôvody spĺňajú dĺžku, ktorú server prijme (3 až 500 znakov)", () => {
    for (const r of KIOSK_CORRECTION_RESULTS) expect(MSG_CORRECTION[r]).toBeTruthy();
    for (const r of KIOSK_VOID_RESULTS) expect(MSG_VOID[r]).toBeTruthy();
    for (const r of [...CORRECTION_REASONS, ...VOID_REASONS]) {
      expect(r.trim().length).toBeGreaterThanOrEqual(3);
      expect(r.length).toBeLessThanOrEqual(500);
    }
  });
});

describe("názov razenia na kiosku", () => {
  const config = { names: [{ code: "TRAINING", label: "Školenie" }] };

  it("bez konfigurácie: názvy aplikácie, názov tlačidla pre ERRAND, inak kód so smerom", () => {
    expect(punchLabel("WORK", "IN")).toBe("Príchod");
    expect(punchLabel("DOCTOR", "OUT")).toBe("Lekár");
    expect(punchLabel("ERRAND", "OUT")).toBe("Služobné vzdialenie");
    expect(punchLabel("TRAINING", "OUT")).toBe("TRAINING OUT");
  });

  it("s konfiguráciou: názov kódu z Accessu, pevné názvy aplikácie majú prednosť", () => {
    const label = kioskPunchLabeler(config);
    expect(label("TRAINING", "OUT")).toBe("Školenie");
    expect(label("WORK", "OUT")).toBe("Odchod");
    expect(label("DOCTOR", "OUT")).toBe("Lekár");
    // názov patrí odchodu s dôvodom, návrat z prerušenia je vždy Príchod
    expect(label("TRAINING", "IN")).toBe("TRAINING IN");
    // kód, ktorý konfigurácia nepozná, ostane ako doteraz
    expect(label("INÉ", "OUT")).toBe("INÉ OUT");
    expect(kioskPunchLabeler(null)("ERRAND", "OUT")).toBe("Služobné vzdialenie");
  });
});

describe("schválená budúca neprítomnosť", () => {
  it("zníži, čo ešte zostáva odpracovať, ale do odpracovaného ani salda nevstúpi", () => {
    const leave = (id: number, d: number) =>
      punch(id, d, 8, 0, "OUT", { code: "LEAVE", source: "correction" });
    const before = kioskMonthView(parsed(), NOW);
    const base = serverMonth();
    const after = kioskMonthView(
      parsed({ punches: [...base.punches, leave(91, 19), leave(92, 20)] }),
      NOW,
    );
    expect(after.summary.leftMin).toBe(before.summary.leftMin - 450);
    expect(after.summary.fundMin).toBe(before.summary.fundMin);
    expect(after.summary.workedMin).toBe(before.summary.workedMin);
    expect(after.summary.balanceMin).toBe(before.summary.balanceMin);
    expect(after.byCode).toEqual(before.byCode);
  });
});
