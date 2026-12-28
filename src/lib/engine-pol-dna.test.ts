import { describe, expect, it } from "vitest";
import { computeDay, DEFAULT_INTERRUPTIONS, type EngineSettings, type PunchLike } from "./engine";

const settings: EngineSettings = {
  roundInMin: 0,
  roundOutMin: 0,
  breakMin: 30,
  breakAfterHours: 6,
  windowStartMin: 390,
  windowEndMin: 1020,
  fullDayObstacleMin: 360,
  autoRepairMode: 1,
  interruptions: new Map(DEFAULT_INTERRUPTIONS),
};
const p = (code: string, direction: "IN" | "OUT", t: string): PunchLike => ({
  code,
  direction,
  time: new Date(`2026-12-29T${t}:00`),
});
const half = (from: string, to: string) => [p("LEAVE", "OUT", from), p("LEAVE", "IN", to)];
const work = (from: string, to: string) => [p("WORK", "IN", from), p("WORK", "OUT", to)];
const day = (fundHours: number, ...punches: PunchLike[]) =>
  computeDay({ punches, fundHours, isWorkday: fundHours > 0 }, settings);

describe("engine: neprítomnosť na pol dňa (dvojica OUT a IN)", () => {
  it("celý deň (jedno razenie) dá ako doteraz celý fond", () => {
    expect(day(7.5, p("LEAVE", "OUT", "08:00"))).toMatchObject({ creditMin: 450, balanceMin: 0 });
  });
  it("dopoludnie alebo popoludnie dovolenky a zvyšok práca: presne fond", () => {
    for (const d of [
      day(7.5, ...half("08:00", "11:45"), ...work("11:45", "15:30")),
      day(7.5, ...work("08:00", "11:45"), ...half("11:45", "15:30")),
    ]) {
      expect(d).toMatchObject({ workMin: 225, creditMin: 225, totalMin: 450, balanceMin: 0 });
      expect(d.byCode).toEqual({ WORK: 225, LEAVE: 225 });
      expect(d.anomalies).toEqual([]);
      expect(d.open).toBe(false);
    }
  });
  it("bez práce chýba druhá polovica fondu", () => {
    expect(day(7.5, ...half("08:00", "11:45"))).toMatchObject({ totalMin: 225, balanceMin: -225 });
  });
  it("práca, ktorá presahuje do pol dňa dovolenky, sa neráta dvakrát", () => {
    expect(day(7.5, ...work("08:00", "12:00"), ...half("11:45", "15:30"))).toMatchObject({
      workMin: 225,
      creditMin: 225,
      balanceMin: 0,
    });
  });
  it("dve polovice rovnakého druhu sú celý deň", () => {
    expect(day(7.5, ...half("08:00", "11:45"), ...half("11:45", "15:30"))).toMatchObject({
      creditMin: 450,
      balanceMin: 0,
    });
  });
  it("vo voľný deň sa nič nepripíše", () => {
    expect(day(0, ...half("08:00", "11:45"))).toMatchObject({ creditMin: 0, balanceMin: 0 });
  });
});
