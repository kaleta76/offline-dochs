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
