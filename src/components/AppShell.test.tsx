import { cleanup, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { AppShell } from "./AppShell";

const mocks = vi.hoisted(() => ({
  queue: { items: [] as unknown[], online: true, syncFailed: false, parked: null as unknown },
  meError: null as string | null,
  roles: [] as string[],
  // Odpoveď databázy na dopyt „vidím niekoho okrem seba?“ (zástupca vedúceho vidí tím, obyčajný zamestnanec nie).
  team: { data: [] as unknown[], error: null as { message: string } | null },
  teamCalls: 0,
  // Odpoveď databázy na my_kiosk_phone_login (migrácia 0038).
  phoneLogin: false,
  // Odpoveď databázy na my_approval_count (migrácia 0043).
  toDecide: 0 as unknown,
  countCalls: 0,
}));

vi.mock("@tanstack/react-router", () => ({
  Link: ({ to, children, ...rest }: { to: string; children?: React.ReactNode }) => (
    <a href={to} {...rest}>
      {children}
    </a>
  ),
  Outlet: () => <div>obsah stránky</div>,
  useNavigate: () => () => undefined,
}));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    auth: { signOut: vi.fn() },
    rpc: async (fn: string) => {
      if (fn !== "my_approval_count") return { data: mocks.phoneLogin, error: null };
      mocks.countCalls += 1;
      return { data: mocks.toDecide, error: null };
    },
    from: () => {
      mocks.teamCalls += 1;
      const query: Record<string, unknown> = {};
      for (const m of ["select", "neq", "limit"]) query[m] = () => query;
      query["then"] = (resolve: (v: unknown) => unknown, reject?: (e: unknown) => unknown) =>
        Promise.resolve(mocks.team).then(resolve, reject);
      return query;
    },
  },
}));
vi.mock("@/lib/auth", () => ({
  useAuth: () => ({
    roles: mocks.roles,
    profile: { id: "u1", sap_id: "9000002" },
    session: { user: { id: "u1" } },
    organization: { name: "Firma", is_test: false },
    meError: mocks.meError,
    refetchMe: vi.fn(),
  }),
}));
vi.mock("@/lib/offline-queue", () => ({
  useQueue: () => mocks.queue,
  syncNow: vi.fn(),
  discardParked: vi.fn(),
  SYNC_FAILED_MESSAGE: "Odoslanie sa nepodarilo potvrdiť.",
}));
vi.mock("@/lib/idle-timeout", () => ({
  useIdleSignOut: () => undefined,
  signOutForInactivity: vi.fn(),
  signedInAtOf: () => 0,
}));

const mount = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <AppShell />
    </QueryClientProvider>,
  );
const cleanupMount = () => cleanup();
const link = () => screen.queryByRole("link", { name: "Diagnostika" });

describe("AppShell: odkaz na Diagnostiku", () => {
  beforeEach(() => {
    mocks.queue = { items: [], online: true, syncFailed: false, parked: null };
    mocks.meError = null;
    mocks.roles = [];
    mocks.team = { data: [], error: null };
    mocks.teamCalls = 0;
  });

  it("bez problému sa odkaz neukáže (diagnostika nie je v ponuke)", () => {
    mount();
    expect(screen.getByText("obsah stránky")).toBeTruthy();
    expect(link()).toBeNull();
  });

  it("pri zlyhanom odosielaní razení sa ukáže odkaz na /diagnostika", () => {
    mocks.queue = { items: [{}], online: true, syncFailed: true, parked: null };
    mount();
    expect(link()?.getAttribute("href")).toBe("/diagnostika");
  });

  it("pri razení, ktoré server odmietol, sa ukáže odkaz", () => {
    mocks.queue = {
      items: [{}],
      online: true,
      syncFailed: true,
      parked: {
        client_uuid: "x",
        client_time: "2026-11-11T12:33:00Z",
        code: "ERRAND",
        direction: "OUT",
        error: "chyba",
      },
    };
    mount();
    expect(link()).not.toBeNull();
  });

  it("pri zlyhaní načítania údajov o účte sa ukáže odkaz", () => {
    mocks.meError = "Failed to fetch";
    mount();
    expect(link()).not.toBeNull();
  });

  it("bez spojenia (offline) sa odkaz neukáže, test by nič nepovedal", () => {
    mocks.queue = { items: [{}], online: false, syncFailed: true, parked: null };
    mount();
    expect(link()).toBeNull();
  });
});

describe("AppShell: ponuka Môj tím", () => {
  const tim = () => screen.queryByRole("link", { name: /Môj tím/ });
  beforeEach(() => {
    mocks.queue = { items: [], online: true, syncFailed: false, parked: null };
    mocks.meError = null;
    mocks.roles = [];
    mocks.team = { data: [], error: null };
    mocks.teamCalls = 0;
  });

  it("obyčajný zamestnanec (databáza mu ukáže len jeho): ponuka nie je", async () => {
    mount();
    await waitFor(() => expect(mocks.teamCalls).toBe(1));
    await new Promise((r) => setTimeout(r, 20));
    expect(tim()).toBeNull();
  });

  it("zástupca vedúceho bez roly manažér: databáza mu ukáže cudzí tím, ponuka sa objaví", async () => {
    mocks.team = { data: [{ id: "x" }], error: null };
    mount();
    await waitFor(() => expect(tim()?.getAttribute("href")).toBe("/tim"));
  });

  it("vedúci aj správca majú ponuku hneď podľa roly a dopyt na tím sa nevolá", async () => {
    mocks.roles = ["manager"];
    mount();
    expect(tim()).not.toBeNull();
    cleanupMount();
    mocks.roles = ["admin"];
    mount();
    expect(tim()).not.toBeNull();
    expect(mocks.teamCalls).toBe(0);
  });

  it("chyba dopytu ponuku len neukáže (nič iné sa nepokazí)", async () => {
    mocks.team = { data: [], error: { message: "blokovaný dopyt" } };
    mount();
    await waitFor(() => expect(mocks.teamCalls).toBe(1));
    await new Promise((r) => setTimeout(r, 20));
    expect(tim()).toBeNull();
    expect(screen.getByText("obsah stránky")).toBeTruthy();
  });

  it("bez spojenia sa dopyt na tím nevolá", async () => {
    mocks.queue = { items: [], online: false, syncFailed: false, parked: null };
    mount();
    await new Promise((r) => setTimeout(r, 20));
    expect(mocks.teamCalls).toBe(0);
  });
});

describe("AppShell: ponuka Kiosk (prihlásenie mobilom)", () => {
  beforeEach(() => {
    mocks.queue = { items: [], online: true, syncFailed: false, parked: null };
    mocks.roles = [];
    mocks.phoneLogin = false;
  });

  it("ukáže sa len komu ju databáza ponúkne", async () => {
    mount();
    await new Promise((resolve) => setTimeout(resolve, 20));
    expect(screen.queryByRole("link", { name: "Kiosk" })).toBeNull();
    cleanupMount();

    mocks.phoneLogin = true;
    mount();
    expect(await screen.findByRole("link", { name: "Kiosk" })).toHaveAttribute(
      "href",
      "/kiosk-telefon",
    );
    cleanupMount();
  });
});

describe("AppShell: počet žiadostí pri Môj tím", () => {
  beforeEach(() => {
    mocks.queue = { items: [], online: true, syncFailed: false, parked: null };
    mocks.roles = ["manager"];
    mocks.toDecide = 0;
    mocks.countCalls = 0;
    mocks.team = { data: [], error: null };
  });

  it("vedúci vidí počet, po vybavení všetkého značka nie je", async () => {
    mocks.toDecide = 3;
    mount();
    expect(await screen.findByText("3")).toBeTruthy();
    expect(screen.getByRole("link", { name: /Môj tím.*3 žiadosti čakajú na vás/ })).toBeTruthy();
    cleanupMount();
    mocks.toDecide = 0;
    mount();
    await waitFor(() => expect(mocks.countCalls).toBe(2));
    expect(screen.getByRole("link", { name: "Môj tím" })).toBeTruthy();
    cleanupMount();
  });

  it("veľký počet sa skráti", async () => {
    mocks.toDecide = 150;
    mount();
    expect(await screen.findByText("99+")).toBeTruthy();
    cleanupMount();
  });

  it("bežný zamestnanec a zariadenie bez siete sa servera nepýtajú", async () => {
    mocks.roles = [];
    mount();
    await new Promise((resolve) => setTimeout(resolve, 20));
    cleanupMount();
    mocks.roles = ["manager"];
    mocks.queue = { items: [], online: false, syncFailed: false, parked: null };
    mount();
    await new Promise((resolve) => setTimeout(resolve, 20));
    expect(mocks.countCalls).toBe(0);
    cleanupMount();
  });
});
