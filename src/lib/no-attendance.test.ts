import { describe, expect, it, vi } from "vitest";
import { isNoAttendance, loadNoAttendance, setNoAttendance } from "./no-attendance";

const P = [
  { id: "a", from: "2026-12-01", to: null },
  { id: "b", from: "2026-10-01", to: "2027-01-01" },
];
const reply = (data: unknown, error: { code?: string; message?: string } | null = null) =>
  vi.fn(async () => ({ data, error }));

describe("účet, ktorý neeviduje dochádzku", () => {
  it("platí od 1. dňa mesiaca po koniec obdobia", () => {
    expect(isNoAttendance(P, "a", { y: 2026, m: 11 })).toBe(false);
    expect(isNoAttendance(P, "a", { y: 2026, m: 12 })).toBe(true);
    expect(isNoAttendance(P, "a", { y: 2030, m: 1 })).toBe(true);
    expect(isNoAttendance(P, "b", { y: 2026, m: 12 })).toBe(true);
    expect(isNoAttendance(P, "b", { y: 2027, m: 1 })).toBe(false);
    expect(isNoAttendance(P, "c", { y: 2026, m: 12 })).toBe(false);
    expect(isNoAttendance(undefined, "a", { y: 2026, m: 12 })).toBe(false);
  });

  it("server bez migrácie = nikto; chyba ani zlý tvar sa za prázdny zoznam nevydáva", async () => {
    expect(await loadNoAttendance(reply(P))).toEqual(P);
    expect(await loadNoAttendance(reply(null, { code: "PGRST202" }))).toEqual([]);
    await expect(loadNoAttendance(reply(null, { message: "Failed to fetch" }))).rejects.toThrow(
      /Skúste to znova/,
    );
    await expect(
      loadNoAttendance(reply([{ id: "a", from: "2026-12-05", to: null }])),
    ).rejects.toThrow();
  });

  it("zmena pošle mesiac a ukáže dôvod z databázy", async () => {
    const rpc = reply({ changed: true });
    await setNoAttendance("a", true, "2026-12-01", rpc);
    expect(rpc).toHaveBeenCalledWith("employee_no_attendance_set", {
      _user: "a",
      _on: true,
      _month: "2026-12-01",
    });
    await expect(
      setNoAttendance(
        "a",
        true,
        "2026-12-01",
        reply(null, { code: "P0001", message: "Zvoľte neskorší mesiac." }),
      ),
    ).rejects.toThrow("Zvoľte neskorší mesiac.");
    await expect(
      setNoAttendance(
        "a",
        true,
        "2026-12-01",
        reply(null, { code: "", message: "Failed to fetch" }),
      ),
    ).rejects.toThrow(/Spojenie so serverom zlyhalo/);
  });
});
