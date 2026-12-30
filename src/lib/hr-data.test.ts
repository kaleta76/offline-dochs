import { describe, expect, it, vi } from "vitest";
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn(), from: vi.fn() } }));
import { forMonthResponse } from "./__fixtures__/settings-fixtures";
import { hrItemNames, importHrData, parseHrFile } from "./hr-data";
import { canVoidOnKiosk, kioskMonthView } from "./kiosk-month";
import { buildMonth, ordersInfo, type RawPunch } from "./month";
import { monthResult, parseSettingsForMonth } from "./settings-model";

// November 2026, vymyslené razenia; streda 4. 11. až piatok 6. 11.
const at = (d: number, h: number, m = 0) => new Date(2026, 10, d, h, m).toISOString();
const punch = (
  id: number,
  code: string,
  direction: "IN" | "OUT",
  t: string,
  over = {},
): RawPunch => ({
  id,
  code,
  direction,
  clientTime: t,
  driftMinutes: 0,
  source: "terminal",
  voided: false,
  deviceVerification: "verified",
  ...over,
});
const sick = (id: number, d: number) =>
  punch(id, "SICK", "OUT", at(d, 8), { source: "correction", absence: true });
const work = (id: number, d: number, to = 16) => [
  punch(id, "WORK", "IN", at(d, 8)),
  punch(id + 1, "WORK", "OUT", at(d, to)),
];
const month = (hr: unknown, punches: RawPunch[], now = new Date(2026, 10, 30, 23)) =>
  buildMonth({
    year: 2026,
    month: 11,
    punches,
    settings: parseSettingsForMonth({ ...forMonthResponse("terminal"), hr }),
    plan: null,
    pendingVoid: new Set<number>(),
    profileFund: 7.5,
    profile: null,
    now,
  });
const absence = (day: number, items: [number, number][]) => ({
  closure: null,
  absences: [
    {
      day: `2026-11-0${day}`,
      items: items.map(([interruption, minutes]) => ({ interruption, minutes })),
    },
  ],
});
const day = (m: ReturnType<typeof month>, d: number) => m.days[d - 1]!;
const names = hrItemNames(forMonthResponse("terminal").config);
/** číslo prerušenia, ktoré má v predvolenom modeli kód PN */
const SICK = [...Array(40).keys()].find((n) => names(n).code === "SICK")!;

describe("údaje z HR: príkazy na nadčas", () => {
  const base = forMonthResponse("terminal");
  const cfg = structuredClone(base.config) as unknown as {
    rules: Record<string, unknown>;
    interruptions: Record<string, unknown>[];
    terminal_code_map: Record<string, unknown>[];
  };
  Object.assign(cfg.rules, { work_window_start_min: 390, work_window_end_min: 1020 });
  cfg.interruptions = [
    ...cfg.interruptions.filter((i) => i["code"] !== 3),
    { ...cfg.interruptions.find((i) => i["code"] === SICK), code: 3, name: "Nadčas" },
  ].map((i) => (i["code"] === 3 ? { ...i, calc: "COUNTED", full_day_only: false } : i));
  cfg.terminal_code_map = [...cfg.terminal_code_map, { code: "PRER3", interruption: 3 }];
  // streda 4. 11.: práca 6:30–14:30, nadčas do 20:00
  const late = [
    punch(1, "WORK", "IN", at(4, 6, 30)),
    punch(2, "PRER3", "OUT", at(4, 14, 30)),
    punch(3, "WORK", "OUT", at(4, 20)),
  ];
  const view = (
    hr: unknown,
    punches = late,
    version: unknown = base.version,
    app_orders?: string[] | null,
  ) =>
    buildMonth({
      year: 2026,
      month: 11,
      punches,
      settings: parseSettingsForMonth({ ...base, version, config: cfg, hr, app_orders }),
      plan: null,
      pendingVoid: new Set<number>(),
      profileFund: 7.5,
      profile: null,
      now: new Date(2026, 10, 30, 23),
    });
  const hr = (days: string[], over = {}) => ({
    closure: null,
    absences: [],
    punches: [],
    overtime_orders: days,
    orders_at: "2026-11-05T09:15",
    ...over,
  });
  it("s príkazom sa neoreže a je mimo salda", () => {
    const m = view(hr(["2026-11-04"]));
    expect(day(m, 4)).toMatchObject({
      totalMin: 450,
      balanceMin: 0,
      overtimeMin: 330,
      overtimeNote: "nadčas s príkazom 5:30",
      windowNote: null,
    });
    expect(m.byCode["PRER3"]).toBe(330);
    expect(ordersInfo(m.ordersAt)).toContain("z 5. 11. 2026 09:15");
  });
  it("príkaz na iný deň nestačí; zamestnanec vidí, že chýba", () => {
    expect(day(view(hr(["2026-11-05"])), 4)).toMatchObject({
      totalMin: 600,
      balanceMin: 150,
      overtimeNote: "chýba príkaz na nadčas, počíta sa ako bežná práca",
      windowNote: "práca sa počíta od 6:30 do 17:00",
    });
  });
  it("HR príkazy ešte neposlalo alebo server nemá 0046: bežná práca a iný text", () => {
    for (const x of [{ closure: null, absences: [] }, hr([], { orders_at: null })]) {
      const m = view(x);
      expect(day(m, 4)).toMatchObject({ totalMin: 600, overtimeMin: 0 });
      expect(day(m, 4).overtimeNote).toContain("HR ešte neposlalo");
      expect(ordersInfo(m.ordersAt)).toContain("ešte neposlalo");
    }
  });
  it("mesiac bez HR Accessu o HR nepíše; mesiac, ktorý patrí HR, áno aj bez údajov", () => {
    const own = view(null);
    expect(own.usesHr).toBe(false);
    expect(day(own, 4)).toMatchObject({
      totalMin: 600,
      overtimeNote: "nadčas sa počíta ako bežná práca",
    });
    expect(ordersInfo(own.ordersAt)).toBeNull();
    const access = view(null, late, forMonthResponse("access").version);
    expect(access.usesHr).toBe(true);
    expect(day(access, 4).overtimeNote).toContain("HR ešte neposlalo");
    expect(ordersInfo(access.ordersAt)).toContain("ešte neposlalo");
  });
  it("príkaz zadaný v aplikácii platí ako z HR a o HR sa nepíše", () => {
    const m = view(null, late, base.version, ["2026-11-04"]);
    expect(day(m, 4)).toMatchObject({
      totalMin: 450,
      overtimeMin: 330,
      overtimeNote: "nadčas s príkazom 5:30",
    });
    expect(m).toMatchObject({ overtimeMin: 330, usesHr: false });
    expect(ordersInfo(m.ordersAt)).toBeNull();
    const none = view(null, late, base.version, []);
    expect(day(none, 4)).toMatchObject({
      totalMin: 600,
      overtimeNote: "chýba príkaz na nadčas, počíta sa ako bežná práca",
    });
    expect(none.overtimeMin).toBe(0);
    // null = rozhoduje HR
    expect(view(hr(["2026-11-04"]), late, base.version, null).overtimeMin).toBe(330);
  });
  it("príchod a nadčas v tej istej minúte rozhoduje číslo razenia, nie poradie z databázy", () => {
    // sobota 7. 11., nález 30. 12. 2026: výkaz 8:00 nadčas, súbor s hodinami 6:30 bežnej práce
    const sat = [
      punch(1, "WORK", "IN", at(7, 5)),
      punch(2, "PRER3", "OUT", at(7, 5)),
      punch(3, "WORK", "OUT", at(7, 13)),
    ];
    for (const order of [
      [0, 1, 2],
      [1, 0, 2],
      [2, 1, 0],
    ]) {
      const m = view(
        null,
        order.map((n) => sat[n]!),
        base.version,
        ["2026-11-07"],
      );
      expect(m.byCode).toEqual({ PRER3: 480 });
      expect(m.overtimeMin).toBe(480);
    }
  });
  it("mesiac bez nadčasu o príkazoch nič nepíše", () => {
    const m = view(hr(["2026-11-04"]), work(1, 4));
    expect(day(m, 4).overtimeNote).toBeNull();
    expect(ordersInfo(m.ordersAt)).toBeNull();
  });
  it("pol dňa neprítomnosti z HR dopĺňa fond, uzná sa viac nadčasu", () => {
    const half = [
      punch(1, "WORK", "IN", at(4, 12)),
      punch(2, "PRER3", "OUT", at(4, 15)),
      punch(3, "WORK", "OUT", at(4, 17, 30)),
    ];
    // 12:00–17:30 = 330, neprítomnosť 225, spolu 555, nad fond 105
    const d = day(view(hr(["2026-11-04"], absence(4, [[SICK, 225]])), half), 4);
    expect(d).toMatchObject({
      totalMin: 450,
      balanceMin: 0,
      overtimeMin: 105,
      workMin: 225,
      overtimeNote: "nadčas s príkazom 1:45",
      byCode: { WORK: 225, PRER3: 105, SICK: 225 },
    });
  });
  it("mesiac uzavretý v HR má čísla z HR a text o príkaze nemá", () => {
    const closure = {
      changed_at: "2026-12-02T08:00:00",
      report_code: null,
      worked_min: 450,
      expected_min: 450,
      balance_min: 0,
      days: [{ day: 4, worked_min: 450, expected_min: 450, balance_min: 0 }],
      outside: [],
    };
    const m = view(hr([], { closure }));
    expect(day(m, 4)).toMatchObject({ totalMin: 450, overtimeNote: null, windowNote: null });
    expect(m.ordersAt).toBeUndefined();
  });
});

describe("údaje z HR: neprítomnosti", () => {
  it("starší server bez údajov z HR: výpočet ako doteraz", () => {
    const { hr: _hr, ...old } = { ...forMonthResponse("terminal"), hr: null };
    expect(parseSettingsForMonth(old).hr).toBeNull();
    expect(day(month(undefined, [sick(1, 4)]), 4)).toMatchObject({ creditMin: 450, hr: null });
  });
  it("PN zadaná v HR je celý deň aj bez razenia", () => {
    const d = day(month(absence(4, [[SICK, 450]]), []), 4);
    expect(d).toMatchObject({
      creditMin: 450,
      totalMin: 450,
      balanceMin: 0,
      byCode: { SICK: 450 },
    });
    expect(d.hr).toEqual([expect.objectContaining({ code: "SICK", minutes: 450 })]);
  });
  it("PN z aplikácie aj z HR sa nezapočíta dvakrát", () => {
    const d = day(month(absence(4, [[SICK, 450]]), [sick(1, 4)]), 4);
    expect(d.totalMin).toBe(450);
    expect(d.punches[0]!.replaced).toBe(true);
  });
  it("HR neprítomnosť z aplikácie neuznalo: deň je bez nej", () => {
    const d = day(month(absence(4, []), [sick(1, 4)]), 4);
    expect(d).toMatchObject({ totalMin: 0, balanceMin: -450, hr: [] });
  });
  it("pol dňa z HR a pol dňa práce dajú fond", () => {
    const d = day(
      month(absence(4, [[SICK, 225]]), [
        punch(1, "WORK", "IN", at(4, 8)),
        punch(2, "WORK", "OUT", at(4, 11, 45)),
      ]),
      4,
    );
    expect(d).toMatchObject({ workMin: 225, creditMin: 225, totalMin: 450, balanceMin: 0 });
  });
  it("celý deň z HR má prednosť pred zabudnutým odchodom", () => {
    const d = day(month(absence(4, [[SICK, 450]]), [punch(1, "WORK", "IN", at(4, 8))]), 4);
    expect(d).toMatchObject({ totalMin: 450, open: false });
  });
  it("druh, ktorý nemá kód v aplikácii, má číslo a názov", () => {
    expect(names(4321)).toEqual({ code: "#4321", label: "Prerušenie č. 4321" });
  });
  it("budúca neprítomnosť z HR zníži, čo na kiosku ešte zostáva", () => {
    const view = (hr: unknown) =>
      kioskMonthView(
        {
          year: 2026,
          monthNumber: 11,
          punches: [],
          settings: parseSettingsForMonth({ ...forMonthResponse("terminal"), hr }),
          plan: null,
          pendingVoids: [],
          pendingCorrections: [],
          dailyFund: 7.5,
        } as never,
        new Date(2026, 10, 3, 12),
      ).summary.leftMin;
    expect(view(absence(4, [[SICK, 450]]))).toBe(view(null) - 450);
  });
});

describe("údaje z HR: razenia z klienta", () => {
  const client = (...p: [string, "IN" | "OUT", string][]) => ({
    closure: null,
    absences: [],
    punches: p.map(([code, direction, t]) => ({ code, direction, at: t })),
  });
  it("deň len z klienta sa počíta a má značku", () => {
    const m = month(client(["WORK", "IN", at(4, 8)], ["WORK", "OUT", at(4, 16)]), []);
    const bez = month(null, work(1, 4));
    expect(day(m, 4).totalMin).toBe(day(bez, 4).totalMin);
    expect(day(m, 4).punches.map((p) => p.client)).toEqual([true, true]);
    expect(m.unverifiedCount + m.driftCount).toBe(0);
  });
  it("kiosk a klient v jeden deň: razenia sú podľa času a druhý príchod sa ohlási", () => {
    const kiosk = [
      punch(1, "WORK", "IN", at(4, 7)),
      punch(2, "WORK", "OUT", at(4, 11, 30)),
      punch(3, "WORK", "IN", at(4, 12)),
      punch(4, "WORK", "OUT", at(4, 15, 30)),
    ];
    const d = day(month(client(["WORK", "IN", at(4, 13)]), kiosk), 4);
    expect(d.totalMin).toBe(day(month(null, kiosk), 4).totalMin);
    expect(d.anomalies).toContain("DOUBLE_ARRIVAL");
    expect(d.punches.map((p) => p.id)).toEqual([1, 2, 3, -1, 4]);
  });
  it("razenie z klienta sa na kiosku nedá zneplatniť a do počtu pri uzávierke nepatrí", () => {
    const m = month(client(["WORK", "OUT", at(4, 16)]), [punch(1, "WORK", "IN", at(4, 8))]);
    const [own, other] = day(m, 4).punches;
    const now = new Date(2026, 10, 5);
    expect(canVoidOnKiosk(own!, false, now)).toBe(true);
    expect(canVoidOnKiosk(other!, false, now)).toBe(false);
    expect(monthResult(m).punches).toBe(1);
  });
  it("starší server bez kľúča punches", () => {
    expect(day(month({ closure: null, absences: [] }, work(1, 4)), 4).punches).toHaveLength(2);
  });
});

describe("údaje z HR: deň upravený v HR", () => {
  const hrDay = (over = {}) => ({
    day: "2026-11-04",
    worked_min: 440,
    expected_min: 450,
    balance_min: -10,
    overtime_min: 0,
    punches: [
      { time: "07:55", interruption: 1, phase: "START", origin: "HR", punch_id: null },
      { time: "16:00", interruption: 1, phase: "END", origin: "TERMINAL", punch_id: 2 },
    ],
    rejected: [1],
    ...over,
  });
  const hr = (d: object, over = {}) => ({
    closure: null,
    absences: [],
    punches: [],
    hr_days: [d],
    ...over,
  });
  it("razenia a čísla sú z HR; zrušené razenie ostane preškrtnuté, neznáme čaká", () => {
    const m = month(hr(hrDay()), [...work(1, 4), punch(3, "WORK", "IN", at(4, 17)), ...work(4, 5)]);
    const d = day(m, 4);
    expect(d).toMatchObject({
      totalMin: 440,
      expectedMin: 450,
      balanceMin: -10,
      hrEdited: true,
      open: false,
    });
    expect(d.anomalies).toEqual([]);
    expect(
      d.punches.map((p) => [p.id, p.label ?? p.code, !!p.replaced, !!p.waiting, !!p.hr]),
    ).toEqual([
      [-1, "Príchod", false, false, true],
      [1, "WORK", true, false, false],
      [2, "WORK", false, false, false],
      [3, "WORK", false, true, false],
    ]);
    // iný deň sa počíta ako doteraz a súčet mesiaca drží
    expect(day(m, 5).hrEdited).toBe(false);
    expect(m.totals.total).toBe(440 + day(m, 5).totalMin);
    expect(d.punches.every((p) => p.id === 2 || !canVoidOnKiosk(p, true, new Date()))).toBe(true);
    expect(monthResult(m).punches).toBe(5);
  });
  it("razenia z klienta v takom dni sú len z HR, raz, a názov prerušenia je z nastavení", () => {
    const m = month(
      hr(
        hrDay({
          punches: [
            { time: "08:00", interruption: 1, phase: "START", origin: "CLIENT", punch_id: null },
            { time: "10:00", interruption: SICK, phase: "START", origin: "HR", punch_id: null },
            { time: "11:00", interruption: SICK, phase: "END", origin: "HR", punch_id: null },
            { time: "12:00", interruption: 999, phase: "START", origin: "HR", punch_id: null },
          ],
          rejected: [],
        }),
        {
          punches: [
            { at: at(4, 8), code: "WORK", direction: "IN" },
            { at: at(5, 8), code: "WORK", direction: "IN" },
          ],
        },
      ),
      [],
    );
    expect(day(m, 4).punches.map((p) => p.label)).toEqual([
      "Príchod",
      names(SICK).label,
      `Návrat (${names(SICK).label})`,
      "Prerušenie č. 999",
    ]);
    expect(day(m, 4).punches[0]!.client).toBe(true);
    expect(new Set(m.days.flatMap((d) => d.punches.map((p) => p.id))).size).toBe(5);
    expect(day(m, 5).punches).toHaveLength(1);
  });
  it("neprítomnosť z HR sa v upravenom dni neukáže dvakrát a je v dopočte", () => {
    const d = day(
      month(
        hr(
          hrDay({
            worked_min: 450,
            balance_min: 0,
            punches: [
              { time: "08:00", interruption: SICK, phase: "START", origin: "HR", punch_id: null },
            ],
          }),
          { absences: absence(4, [[SICK, 450]]).absences },
        ),
        [sick(1, 4)],
      ),
      4,
    );
    expect(d.punches.map((p) => [p.id, p.replaced])).toEqual([[1, true]]);
    expect(d).toMatchObject({ totalMin: 450, creditMin: 450, workMin: 0, byCode: { SICK: 450 } });
  });
  it("uznaný nadčas z HR je mimo salda", () => {
    const m = month(hr(hrDay({ worked_min: 450, balance_min: 0, overtime_min: 30 })), work(1, 4));
    expect(day(m, 4)).toMatchObject({ balanceMin: 0, overtimeNote: "nadčas s príkazom 0:30" });
  });
  it("budúci deň sa do súčtov nezapočíta", () => {
    const m = month(hr(hrDay()), [], new Date(2026, 10, 2, 12));
    expect(day(m, 4)).toMatchObject({ totalMin: 0, balanceMin: 0, hrEdited: true });
  });
  it("uzavretý mesiac má čísla z uzávierky; zrušené razenie nie je mimo nej", () => {
    const closure = {
      changed_at: "2026-12-01T07:30:00",
      report_code: null,
      worked_min: 440,
      expected_min: 450,
      balance_min: -10,
      days: [{ day: 4, worked_min: 440, expected_min: 450, balance_min: -10 }],
      outside: [1, 3],
    };
    const m = month(hr(hrDay(), { closure }), [...work(1, 4), punch(3, "WORK", "IN", at(4, 17))]);
    expect(m.hrClosed?.outsideCount).toBe(1);
    expect(day(m, 4).punches.map((p) => p.outside)).toEqual([false, false, false, true]);
    expect(m.totals.total).toBe(440);
  });
  it("žiadosť o zneplatnenie razenia z klienta: stav a podpora servera", () => {
    const m = month(
      {
        closure: null,
        absences: [],
        punches: [
          { at: at(4, 8), code: "WORK", direction: "IN", void: null },
          { at: at(4, 9), code: "WORK", direction: "IN", void: "pending" },
          { at: at(4, 10), code: "WORK", direction: "IN", void: "approved" },
          { at: at(4, 11), code: "WORK", direction: "IN" },
        ],
      },
      [],
    );
    expect(day(m, 4).punches.map((p) => [!!p.clientAt, p.voidPending, !!p.voidApproved])).toEqual([
      [true, false, false],
      [true, true, false],
      [true, false, true],
      [false, false, false],
    ]);
  });
});

describe("údaje z HR: uzavretý mesiac", () => {
  const closure = (over = {}) => ({
    absences: [],
    closure: {
      changed_at: "2026-12-01T07:30:00",
      report_code: "KOD-1",
      worked_min: 900,
      expected_min: 930,
      balance_min: -30,
      days: [
        { day: 4, worked_min: 450, expected_min: 450, balance_min: 0 },
        { day: 5, worked_min: 450, expected_min: 480, balance_min: -30 },
      ],
      outside: [21],
      ...over,
    },
  });
  it("čísla dní aj súčty sú z HR a orientačné varovania zmiznú", () => {
    const m = month(closure(), [punch(1, "WORK", "IN", at(4, 8)), ...work(20, 6)]);
    expect(day(m, 4)).toMatchObject({ totalMin: 450, balanceMin: 0, open: false });
    expect(day(m, 6)).toMatchObject({ totalMin: 0, expectedMin: 0, balanceMin: 0 });
    expect(m.totals).toMatchObject({ total: 900, expected: 930, balance: -30 });
    expect(m).toMatchObject({
      openDays: 0,
      closedAt: null,
      hrClosed: { reportCode: "KOD-1", outsideCount: 1 },
    });
    expect(day(m, 6).punches.map((p) => p.outside)).toEqual([false, true]);
  });
  it("bez čísel po dňoch (súbor 1.6.0) platia aspoň súčty", () => {
    const m = month(closure({ days: null }), work(1, 4));
    expect(m.totals.total).toBe(900);
    expect(day(m, 4).totalMin).toBeGreaterThan(0);
  });
});

describe("prijatie súboru", () => {
  it("rozpozná cudzí súbor a znesie BOM", () => {
    expect(parseHrFile("nie json")).toHaveProperty("error");
    expect(parseHrFile('{"config_version":"x"}')).toHaveProperty("error");
    expect(parseHrFile('\uFEFF{"closures_version":"x"}')).toHaveProperty("doc");
  });
  it("chýbajúca migrácia a neznáma odpoveď sú zrozumiteľné chyby", async () => {
    const client = (data: unknown, error: { code: string; message: string } | null) => ({
      rpc: async () => ({ data, error }),
    });
    await expect(
      importHrData({}, true, client(null, { code: "PGRST202", message: "x" })),
    ).rejects.toThrow("migráciu 0040");
    await expect(importHrData({}, true, client({ status: "?" }, null))).rejects.toThrow(
      "Neočakávaná odpoveď",
    );
  });
});
