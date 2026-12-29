import { describe, expect, it } from "vitest";
import { computeDay, DEFAULT_INTERRUPTIONS, type EngineSettings, type PunchLike } from "./engine";

const CODE = "PRER3";
const settings: EngineSettings = {
  roundInMin: 0,
  roundOutMin: 0,
  breakMin: 30,
  breakAfterHours: 6,
  windowStartMin: 390,
  windowEndMin: 1020,
  fullDayObstacleMin: 360,
  autoRepairMode: 1,
  interruptions: new Map([
    ...DEFAULT_INTERRUPTIONS,
    [CODE, { number: 3, calc: "COUNTED" }],
    ["OTHER", { number: 24, calc: "COUNTED" }],
  ]),
};
const p = (code: string, direction: "IN" | "OUT", t: string): PunchLike => ({
  code,
  direction,
  time: new Date(`2026-12-19T${t}:00`),
});
const day = (fundHours: number, ...punches: PunchLike[]) =>
  computeDay({ punches, fundHours, isWorkday: fundHours > 0 }, settings);

describe("engine: nadčas (prerušenie č. 3)", () => {
  it("nadčas po práci ukončený odchodom sa pripočíta a nie je anomália", () => {
    const d = day(
      7.5,
      p("WORK", "IN", "06:30"),
      p(CODE, "OUT", "14:30"),
      p("WORK", "OUT", "17:15"),
    );
    expect(d).toMatchObject({ workMin: 450, creditMin: 165, balanceMin: 165, open: false });
    expect(d.anomalies).toEqual([]);
  });

  it("príchod a nadčas v tej istej minúte: čas sa nestratí a deň nie je otvorený", () => {
    const d = day(0, p("WORK", "IN", "08:00"), p(CODE, "OUT", "08:00"), p("WORK", "OUT", "13:00"));
    expect(d).toMatchObject({ workMin: 0, creditMin: 300, balanceMin: 300, open: false });
    expect(d.anomalies).toEqual([]);
  });

  it("nadčas nad hranicou celodennej prekážky ostáva skutočným časom (voľný aj pracovný deň)", () => {
    expect(day(0, p(CODE, "OUT", "08:00"), p("WORK", "OUT", "15:00")).creditMin).toBe(420);
    expect(day(7.5, p(CODE, "OUT", "08:00"), p("WORK", "OUT", "15:00")).creditMin).toBe(420);
  });

  it("deň s nadčasom je označený (aj neukončeným), deň bez neho nie", () => {
    expect(day(0, p(CODE, "OUT", "08:00"), p("WORK", "OUT", "12:00")).overtime).toBe(true);
    expect(day(7.5, p("WORK", "IN", "07:00"), p(CODE, "OUT", "15:00")).overtime).toBe(true);
    expect(day(7.5, p("WORK", "IN", "07:00"), p("WORK", "OUT", "15:00")).overtime).toBe(false);
  });

  it("okno práce nadčas neoreže ani po 17:00 a pred 6:30, bežnú prácu áno a povie to", () => {
    const over = day(
      7.5,
      p("WORK", "IN", "06:30"),
      p(CODE, "OUT", "14:30"),
      p("WORK", "OUT", "20:00"),
    );
    expect(over).toMatchObject({ workMin: 450, creditMin: 330, windowNote: null });
    expect(day(0, p(CODE, "OUT", "04:00"), p("WORK", "OUT", "06:00"))).toMatchObject({
      creditMin: 120,
      windowNote: null,
    });
    const work = day(7.5, p("WORK", "IN", "06:00"), p("WORK", "OUT", "20:00"));
    expect(work).toMatchObject({
      workMin: 600,
      windowNote: "práca sa počíta od 6:30 do 17:00",
    });
  });

  it("deň celý v okne a výpočet bez okna poznámku nemajú; jednostranné okno píše len svoju hranicu", () => {
    const punches = [p("WORK", "IN", "06:00"), p("WORK", "OUT", "18:00")];
    const calc = (windowStartMin: number, windowEndMin: number) =>
      computeDay(
        { punches, fundHours: 7.5, isWorkday: true },
        { ...settings, windowStartMin, windowEndMin },
      ).windowNote;
    expect(calc(360, 1080)).toBeNull();
    expect(calc(0, 1440)).toBeNull();
    expect(calc(390, 1440)).toBe("práca sa počíta od 6:30");
    expect(calc(0, 1020)).toBe("práca sa počíta do 17:00");
  });

  it("iné prerušenia sa nemenia", () => {
    expect(day(7.5, p("OTHER", "OUT", "08:00"), p("WORK", "OUT", "15:00"))).toMatchObject({
      creditMin: 450,
      anomalies: ["DEPARTURE_DURING_INTERRUPTION"],
    });
    expect(
      day(0, p("WORK", "IN", "08:00"), p("OTHER", "OUT", "08:00"), p("WORK", "OUT", "13:00")),
    ).toMatchObject({ creditMin: 0, open: true });
  });
});
