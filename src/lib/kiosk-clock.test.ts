import { beforeEach, describe, expect, it } from "vitest";
import { CLOCK_MAX_AGE_MS, markServerTime, resetServerTime, trustedNow } from "./kiosk-clock";

const T = "2026-12-29T06:00:00.000Z";
const at = (min: number) => new Date(Date.parse(T) + min * 60_000);

describe("čas razenia pri zlých hodinách kiosku", () => {
  beforeEach(resetServerTime);

  it("bez údaja zo servera platia hodiny kiosku", () => {
    expect(trustedNow(at(-60), 0)).toEqual(at(-60));
  });
  it("malý rozdiel sa neopravuje", () => {
    markServerTime(T, 1000);
    expect(trustedNow(at(4), 1000)).toEqual(at(4));
  });
  it("hodiny o hodinu pozadu alebo dopredu: razenie dostane čas servera", () => {
    markServerTime(T, 1000);
    expect(trustedNow(at(-60), 1000 + 120_000)).toEqual(at(2));
    expect(trustedNow(at(60), 1000 + 120_000)).toEqual(at(2));
  });
  it("hodiny opravené po synchronizácii sa neposunú druhýkrát", () => {
    markServerTime(T, 0);
    expect(trustedNow(at(3), 180_000)).toEqual(at(3));
  });
  it("starý údaj zo servera sa nepoužije", () => {
    markServerTime(T, 0);
    expect(trustedNow(at(-60), CLOCK_MAX_AGE_MS + 1)).toEqual(at(-60));
  });
  it("neplatný čas servera sa ignoruje", () => {
    markServerTime("nezmysel", 0);
    expect(trustedNow(at(-60), 0)).toEqual(at(-60));
  });
});
