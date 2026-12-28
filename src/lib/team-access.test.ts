import { describe, expect, it, vi } from "vitest";
import { isCoveredMember, loadHasTeam, loadTeamProfiles } from "./team-access";

// Všetky hodnoty sú vymyslené.
const ME = "00000000-0000-4000-8000-0000000000d1";
const OTHER = "00000000-0000-4000-8000-0000000000d2";
const MINE = "00000000-0000-4000-8000-0000000000d3";
const COVERED = "00000000-0000-4000-8000-0000000000d4";

function clientOf(reply: { data: unknown; error: { message: string } | null }) {
  const calls: string[] = [];
  const builder: Record<string, unknown> = {};
  const chain = (name: string) =>
    vi.fn((...args: unknown[]) => {
      calls.push(`${name}(${args.join(",")})`);
      return builder;
    });
  builder["select"] = chain("select");
  builder["order"] = chain("order");
  builder["neq"] = chain("neq");
  builder["limit"] = chain("limit");
  builder["then"] = (resolve: (v: unknown) => unknown) => resolve(reply);
  const from = vi.fn(() => builder);
  return { client: { from } as never, calls, from };
}

describe("loadTeamProfiles", () => {
  it("nesprávca nevidí seba: dopyt vynechá vlastný riadok a o zvyšku rozhoduje databáza", async () => {
    const rows = [{ id: MINE, sap_id: "9000021", department: "A", manager_id: ME }];
    const { client, calls, from } = clientOf({ data: rows, error: null });
    expect(await loadTeamProfiles(client, ME, false)).toEqual(rows);
    expect(from).toHaveBeenCalledWith("profiles");
    expect(calls).toContain(`neq(id,${ME})`);
    expect(calls).toContain("select(id, sap_id, department, manager_id)");
  });

  it("správca dostane celú organizáciu bez filtra", async () => {
    const { client, calls } = clientOf({ data: [], error: null });
    await loadTeamProfiles(client, ME, true);
    expect(calls.some((c) => c.startsWith("neq("))).toBe(false);
  });

  it("chyba databázy sa vyhodí, prázdna odpoveď je prázdny zoznam", async () => {
    await expect(
      loadTeamProfiles(clientOf({ data: null, error: { message: "x" } }).client, ME, false),
    ).rejects.toBeTruthy();
    expect(await loadTeamProfiles(clientOf({ data: null, error: null }).client, ME, false)).toEqual(
      [],
    );
  });
});

describe("isCoveredMember", () => {
  it("člen pod iným vedúcim patrí do zastupovaného tímu, vlastný podriadený nie", () => {
    expect(isCoveredMember({ manager_id: ME }, ME)).toBe(false);
    expect(isCoveredMember({ manager_id: OTHER }, ME)).toBe(true);
    expect(isCoveredMember({ manager_id: null }, ME)).toBe(true);
    expect(isCoveredMember({ manager_id: COVERED }, ME)).toBe(true);
  });
});

describe("loadHasTeam", () => {
  it("zástupca vidí aspoň jedného ďalšieho, obyčajný zamestnanec nikoho", async () => {
    const yes = clientOf({ data: [{ id: COVERED }], error: null });
    expect(await loadHasTeam(yes.client, ME)).toBe(true);
    expect(yes.calls).toEqual(["select(id)", `neq(id,${ME})`, "limit(1)"]);
    expect(await loadHasTeam(clientOf({ data: [], error: null }).client, ME)).toBe(false);
    expect(await loadHasTeam(clientOf({ data: null, error: null }).client, ME)).toBe(false);
  });

  it("chyba sa vyhodí (ponuka sa potom neukáže, nepredstiera sa, že tím nie je)", async () => {
    await expect(
      loadHasTeam(clientOf({ data: null, error: { message: "offline" } }).client, ME),
    ).rejects.toBeTruthy();
  });
});
