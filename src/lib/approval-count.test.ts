import { describe, expect, it } from "vitest";
import { approvalCountText, loadApprovalCount } from "./approval-count";

const client = (data: unknown, error: { code?: string; message?: string } | null = null) => ({
  rpc: async (fn: string) => {
    expect(fn).toBe("my_approval_count");
    return { data, error };
  },
});

describe("počet žiadostí čakajúcich na vedúceho", () => {
  it("vráti číslo z databázy", async () => {
    expect(await loadApprovalCount(client(3))).toBe(3);
    expect(await loadApprovalCount(client(0))).toBe(0);
  });
  it("bez migrácie 0043 alebo pri zlej odpovedi značka nie je", async () => {
    expect(await loadApprovalCount(client(null, { code: "PGRST202" }))).toBeNull();
    for (const zle of ["3", -1, 1.5, true, null, {}])
      expect(await loadApprovalCount(client(zle))).toBeNull();
  });
  it("iná chyba sa neskryje ako nula", async () => {
    await expect(loadApprovalCount(client(null, { message: "spojenie" }))).rejects.toThrow(
      "spojenie",
    );
  });
  it("slovenské tvary", () => {
    expect([1, 2, 4, 5, 12].map(approvalCountText)).toEqual([
      "1 žiadosť čaká na vás",
      "2 žiadosti čakajú na vás",
      "4 žiadosti čakajú na vás",
      "5 žiadostí čaká na vás",
      "12 žiadostí čaká na vás",
    ]);
  });
});
