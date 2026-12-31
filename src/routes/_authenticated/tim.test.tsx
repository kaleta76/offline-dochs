import { render, screen, waitFor, within } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { Route } from "./tim";

// Všetky hodnoty sú vymyslené (osobné čísla v rade 9000001 až 9000099).
const ME = "00000000-0000-4000-8000-0000000000e1";
const OTHER_MANAGER = "00000000-0000-4000-8000-0000000000e2";
const MINE = "00000000-0000-4000-8000-0000000000e3";
const COVERED = "00000000-0000-4000-8000-0000000000e4";

const mocks = vi.hoisted(() => ({
  roles: ["manager"] as string[],
  profileCalls: [] as string[],
  profiles: [] as unknown[],
  exempt: [] as unknown[],
}));

function chain(table: string) {
  const query: Record<string, unknown> = {};
  for (const m of ["select", "order", "eq", "in", "limit", "gte"]) query[m] = () => query;
  query["neq"] = (column: string, value: string) => {
    if (table === "profiles") mocks.profileCalls.push(`neq(${column},${value})`);
    return query;
  };
  const result = { data: table === "profiles" ? mocks.profiles : [], error: null };
  query["then"] = (resolve: (v: typeof result) => unknown, reject?: (e: unknown) => unknown) =>
    Promise.resolve(result).then(resolve, reject);
  return query;
}
vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    from: (table: string) => chain(table),
    rpc: async (fn: string) => ({
      data: fn === "no_attendance_list" ? mocks.exempt : null,
      error: null,
    }),
  },
}));
vi.mock("@/lib/auth", () => ({
  useAuth: () => ({ roles: mocks.roles, session: { user: { id: ME } } }),
}));
vi.mock("@tanstack/react-router", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@tanstack/react-router")>()),
  Link: ({ children }: { children?: React.ReactNode }) => <a href="#vykaz">{children}</a>,
}));
vi.mock("@/lib/month", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/month")>()),
  loadMonth: () =>
    Promise.resolve({
      totals: { total: 0, balance: 0 },
      unconfirmedDays: 0,
      openDays: 0,
      driftCount: 0,
      unverifiedCount: 0,
      closedAt: null,
      snapshot: null,
    }),
}));
vi.mock("@/components/MonthTable", () => ({ MonthPicker: () => <div>výber mesiaca</div> }));
vi.mock("@/components/DevicesPanel", () => ({ DevicesPanel: () => null }));
vi.mock("@/components/AutoApprovalPanel", () => ({ AutoApprovalPanel: () => null }));

function mount() {
  const Component = Route.options.component;
  if (!Component) throw new Error("Team component missing");
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(
    <QueryClientProvider client={client}>
      <Component />
    </QueryClientProvider>,
  );
}

describe("Môj tím: zástupca vedúceho", () => {
  beforeEach(() => {
    mocks.roles = ["manager"];
    mocks.profileCalls = [];
    mocks.exempt = [];
    mocks.profiles = [
      { id: MINE, sap_id: "9000031", department: "A", manager_id: ME },
      { id: COVERED, sap_id: "9000032", department: "B", manager_id: OTHER_MANAGER },
    ];
  });

  it("zoznam tímu je to, čo ukáže databáza (bez seba); člen cudzieho tímu je označený", async () => {
    mount();
    const own = (await screen.findByText("9000031")).closest("tr") as HTMLElement;
    const covered = (await screen.findByText("9000032")).closest("tr") as HTMLElement;
    expect(within(covered).getByText("zastupujete vedúceho")).toBeTruthy();
    expect(within(own).queryByText("zastupujete vedúceho")).toBeNull();
    expect(mocks.profileCalls).toContain(`neq(id,${ME})`);
  });

  it("správca vidí celú organizáciu a nič nie je označené ako zastupovanie", async () => {
    mocks.roles = ["admin"];
    mount();
    await screen.findByText("9000032");
    expect(screen.queryByText("zastupujete vedúceho")).toBeNull();
    await waitFor(() => expect(screen.getByText("9000031")).toBeTruthy());
    expect(mocks.profileCalls.filter((c) => c === `neq(id,${ME})`)).toHaveLength(0);
  });

  it("kto neeviduje dochádzku, v prehľade mesiaca nie je", async () => {
    mocks.exempt = [{ id: MINE, from: "2020-01-01", to: null }];
    mount();
    await screen.findByText("9000032");
    expect(screen.queryByText("9000031")).toBeNull();
  });

  it("bez tímu je správa o tom, že nikto nie je priradený", async () => {
    mocks.profiles = [];
    mount();
    expect(await screen.findByText(/Nemáte priradených zamestnancov/)).toBeTruthy();
  });
});
