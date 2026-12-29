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
const run = (overtimeOrder: boolean, fundHours: number, punches: PunchLike[]) =>
  computeDay({ punches, fundHours, isWorkday: fundHours > 0, overtimeOrder }, settings);
/** Deň s príkazom na nadčas. */
const ordered = (fundHours: number, ...punches: PunchLike[]) => run(true, fundHours, punches);
/** Deň bez príkazu. */
const day = (fundHours: number, ...punches: PunchLike[]) => run(false, fundHours, punches);

// Očakávané čísla sú z pravidiel HR Accessu (mod_08 SumarDna a TrvanieIntervalu, mod_24 RozdelDen): okno 6:30–17:00, fond 7:30, obed 30 min od 6:00.
describe("engine: nadčas (prerušenie č. 3)", () => {
  const late = [p("WORK", "IN", "06:30"), p(CODE, "OUT", "14:30"), p("WORK", "OUT", "20:00")];
  it("s príkazom sa neoreže a čas nad fond je uznaný nadčas mimo salda", () => {
    const d = ordered(7.5, ...late);
    expect(d).toMatchObject({
      workMin: 450,
      creditMin: 0,
      totalMin: 450,
      balanceMin: 0,
      overtimeMin: 330,
      windowNote: null,
      overtime: true,
      open: false,
      byCode: { WORK: 450, [CODE]: 330 },
    });
    expect(d.anomalies).toEqual([]);
  });

  it("bez príkazu je to bežná práca a oreže sa oknom", () => {
    expect(day(7.5, ...late)).toMatchObject({
      workMin: 600,
      totalMin: 600,
      balanceMin: 150,
      overtimeMin: 0,
      overtime: true,
      windowNote: "práca sa počíta od 6:30 do 17:00",
      byCode: { WORK: 600 },
    });
    expect(day(7.5, ...late).byCode[CODE]).toBeUndefined();
    const { overtimeOrder: _, ...bez } = {
      punches: late,
      fundHours: 7.5,
      isWorkday: true,
      overtimeOrder: false,
    };
    expect(computeDay(bez, settings).workMin).toBe(600);
  });

  it("bez príkazu rovnaké čísla ako práca bez označenia", () => {
    const { workMin, balanceMin, breakMin } = day(
      7.5,
      p("WORK", "IN", "06:30"),
      p("WORK", "OUT", "20:00"),
    );
    expect(day(7.5, ...late)).toMatchObject({ workMin, balanceMin, breakMin });
  });

  it("nariadený čas najprv dopĺňa fond, uzná sa len zvyšok", () => {
    // práca 7:00–12:00 (300), nadčas 12:00–18:00 (360), obed 30: spolu 630, nad fond 180
    expect(
      ordered(7.5, p("WORK", "IN", "07:00"), p(CODE, "OUT", "12:00"), p("WORK", "OUT", "18:00")),
    ).toMatchObject({ totalMin: 450, balanceMin: 0, overtimeMin: 180, breakMin: 30 });
    // deň, ktorý fond nenaplní, nadčas nemá
    expect(
      ordered(7.5, p("WORK", "IN", "07:00"), p(CODE, "OUT", "10:00"), p("WORK", "OUT", "12:00")),
    ).toMatchObject({ totalMin: 300, balanceMin: -150, overtimeMin: 0 });
  });

  it("voľný deň: s príkazom všetko nadčas, bez príkazu len čas v okne", () => {
    const sat = [p("WORK", "IN", "05:00"), p(CODE, "OUT", "05:00"), p("WORK", "OUT", "13:00")];
    expect(ordered(0, ...sat)).toMatchObject({
      totalMin: 0,
      balanceMin: 0,
      overtimeMin: 480,
      open: false,
      byCode: { [CODE]: 480 },
    });
    expect(day(0, ...sat)).toMatchObject({ totalMin: 390, balanceMin: 390, overtimeMin: 0 });
    expect(day(0, ...sat).anomalies).toEqual([]);
  });

  it("príkaz bez označeného nadčasu nič nemení, práca sa oreže", () => {
    const punches = [p("WORK", "IN", "06:30"), p("WORK", "OUT", "20:00")];
    expect(ordered(7.5, ...punches)).toEqual(day(7.5, ...punches));
  });

  it("neukončený nadčas: deň je otvorený a označený, čas sa nepočíta", () => {
    expect(ordered(7.5, p("WORK", "IN", "07:00"), p(CODE, "OUT", "15:00"))).toMatchObject({
      overtime: true,
      open: true,
      overtimeMin: 0,
      totalMin: 450,
    });
    expect(day(7.5, p("WORK", "IN", "07:00"), p("WORK", "OUT", "15:00")).overtime).toBe(false);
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
