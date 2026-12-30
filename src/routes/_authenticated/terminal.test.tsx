import { readFileSync } from "node:fs";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { ReactNode } from "react";
import { PUNCH_COOLDOWN_MS, Route } from "./terminal";
import { terminalCacheKey } from "@/lib/terminal-actions";
import { appPunchCacheKey, resetAppPunchStateForTests } from "@/lib/app-punch";

const mocks = vi.hoisted(() => ({
  from: vi.fn(),
  rpc: vi.fn(),
  enqueue: vi.fn(),
  online: true,
  /** Odpoveď RPC my_app_punch: áno/nie, chyba spojenia alebo databáza bez migrácie 0027. */
  appPunch: true as boolean | "error" | "missing",
  queueItems: [] as { client_uuid: string; code: string; direction: string; client_time: string }[],
  /** Odpoveď RPC my_kiosk_phone_login (migrácia 0038). */
  phoneLogin: false,
  userId: "owner",
  organizationId: "company",
  today: [] as {
    client_uuid: string;
    code: string;
    direction: string;
    client_time: string;
    drift_minutes: number;
    voided_at: null;
  }[],
}));
vi.mock("@tanstack/react-router", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@tanstack/react-router")>()),
  Link: ({ to, children }: { to: string; children?: ReactNode }) => <a href={to}>{children}</a>,
}));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: { from: mocks.from, rpc: mocks.rpc },
}));
vi.mock("@/lib/auth", () => ({
  useAuth: () => ({
    session: { user: { id: mocks.userId } },
    profile: { sap_id: "9000001", organization_id: mocks.organizationId },
  }),
}));
vi.mock("@/lib/offline-queue", () => ({
  useQueue: () => ({ items: mocks.queueItems, online: mocks.online }),
  enqueue: mocks.enqueue,
}));
vi.mock("@/components/DeviceRegistration", () => ({
  DeviceRegistration: () => <div data-testid="device-registration" />,
}));

function mount() {
  const Component = Route.options.component;
  if (!Component) throw new Error("Terminal component missing");
  return render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <Component />
    </QueryClientProvider>,
  );
}

describe("terminal configured punching", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    mocks.online = true;
    mocks.userId = "owner";
    mocks.organizationId = "company";
    mocks.today = [];
    mocks.appPunch = true;
    mocks.queueItems = [];
    mocks.phoneLogin = false;
    resetAppPunchStateForTests();
    const config = JSON.parse(readFileSync("contract/examples/config_example.json", "utf8"));
    mocks.from.mockImplementation((table: string) => {
      const query = {
        select: () => query,
        eq: () => query,
        gte: () => query,
        order: () => ({ order: () => Promise.resolve({ data: mocks.today, error: null }) }),
        maybeSingle: () => Promise.resolve({ data: null, error: null }),
      };
      void table;
      return query;
    });
    // Tlačidlá prídu z verzie nastavení platnej pre aktuálny mesiac (RPC settings_for_month), nie z tabuľky access_config.
    const { employees: _employees, ...model } = config;
    mocks.rpc.mockImplementation((fn: string) =>
      Promise.resolve(
        fn === "my_app_punch"
          ? mocks.appPunch === "error"
            ? { data: null, error: { message: "Network unavailable" } }
            : mocks.appPunch === "missing"
              ? {
                  data: null,
                  error: {
                    code: "PGRST202",
                    message: "Could not find the function public.my_app_punch",
                  },
                }
              : { data: mocks.appPunch, error: null }
          : fn === "my_kiosk_phone_login"
            ? { data: mocks.phoneLogin, error: null }
            : fn === "settings_for_month"
              ? {
                  data: {
                    month: "2026-11",
                    version: {
                      id: "22222222-2222-4222-8222-222222222222",
                      ord: 2,
                      origin: "access",
                      valid_from: "2026-11",
                      reason: "import",
                      config_version: "2026.11.04.1200",
                      created_at: "2026-11-13T09:00:00Z",
                    },
                    config: model,
                    max_drift_min: 10,
                    closure: null,
                  },
                  error: null,
                }
              : { data: null, error: { message: "mock" } },
      ),
    );
    mocks.enqueue.mockResolvedValue({ client_time: "2026-11-05T10:00:00Z" });
  });

  it("sends the configured interruption code through the existing queue", async () => {
    mount();
    await waitFor(() =>
      expect(localStorage.getItem(terminalCacheKey("owner", "company"))).not.toBeNull(),
    );
    fireEvent.click(screen.getByRole("button", { name: "Služobné vzdialenie" }));
    await waitFor(() =>
      expect(mocks.enqueue).toHaveBeenCalledWith({
        user_id: "owner",
        code: "ERRAND",
        direction: "OUT",
      }),
    );
  });

  it("keeps every punch button enabled with a full-day punch today and enqueues arrival", async () => {
    mocks.today = [
      {
        client_uuid: "full-day-today",
        code: "LEAVE",
        direction: "OUT",
        client_time: new Date().toISOString(),
        drift_minutes: 0,
        voided_at: null,
      },
    ];
    mount();
    await screen.findByRole("alert");
    const buttons = screen.getAllByRole("button");
    expect(buttons).toHaveLength(6);
    for (const button of buttons) expect(button).toBeEnabled();
    fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
    await waitFor(() =>
      expect(mocks.enqueue).toHaveBeenCalledWith({
        user_id: "owner",
        code: "WORK",
        direction: "IN",
      }),
    );
  });

  it("uses persisted buttons after offline reopening without a configuration request", async () => {
    const mounted = mount();
    await waitFor(() =>
      expect(localStorage.getItem(terminalCacheKey("owner", "company"))).not.toBeNull(),
    );
    mounted.unmount();
    mocks.from.mockClear();
    mocks.rpc.mockClear();
    mocks.online = false;
    mount();
    await waitFor(() => expect(screen.queryByRole("button", { name: "Súkromne" })).toBeNull());
    fireEvent.click(screen.getByRole("button", { name: "Služobná cesta" }));
    await waitFor(() =>
      expect(mocks.enqueue).toHaveBeenCalledWith({
        user_id: "owner",
        code: "TRIP",
        direction: "OUT",
      }),
    );
    expect(mocks.from).not.toHaveBeenCalled();
    expect(mocks.rpc).not.toHaveBeenCalled();
  });

  it("falls back without blocking punching when configuration cannot be read", async () => {
    mocks.from.mockImplementation(() => {
      const query = {
        select: () => query,
        eq: () => query,
        gte: () => query,
        order: () => ({ order: () => Promise.resolve({ data: [], error: null }) }),
        maybeSingle: () =>
          Promise.resolve({ data: null, error: { message: "Network unavailable" } }),
      };
      return query;
    });
    mocks.rpc.mockResolvedValue({ data: null, error: { message: "Network unavailable" } });
    mount();
    fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
    await waitFor(() =>
      expect(mocks.enqueue).toHaveBeenCalledWith({
        user_id: "owner",
        code: "WORK",
        direction: "IN",
      }),
    );
  });

  it("ignores a double click: one punch is queued at once and buttons lock for 1.5 s", async () => {
    let finish: (v: { client_time: string }) => void = () => undefined;
    mocks.enqueue.mockImplementation(() => new Promise((resolve) => (finish = resolve)));
    mount();
    const arrival = await screen.findByRole("button", { name: "Príchod" });
    fireEvent.click(arrival);
    fireEvent.click(arrival);
    expect(mocks.enqueue).toHaveBeenCalledTimes(1);
    expect(mocks.enqueue).toHaveBeenCalledWith({ user_id: "owner", code: "WORK", direction: "IN" });
    expect(screen.getByRole("status")).toHaveTextContent("Zaevidované");
    for (const button of screen.getAllByRole("button")) expect(button).toBeDisabled();
    expect(PUNCH_COOLDOWN_MS).toBe(1500);
    await act(async () => finish({ client_time: "2026-11-05T10:00:00Z" }));
  });

  it("re-enables the buttons after 1.5 s when saving fails, and shows the failure", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    try {
      mocks.enqueue.mockRejectedValueOnce(new Error("IndexedDB unavailable"));
      mount();
      const arrival = await screen.findByRole("button", { name: "Príchod" });
      fireEvent.click(arrival);
      await screen.findByText(/Záznam sa nepodarilo uložiť/);
      expect(screen.getByRole("button", { name: "Príchod" })).toBeDisabled();
      await act(async () => {
        vi.advanceTimersByTime(PUNCH_COOLDOWN_MS + 10);
      });
      expect(screen.getByRole("button", { name: "Príchod" })).toBeEnabled();
      fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
      expect(mocks.enqueue).toHaveBeenCalledTimes(2);
    } finally {
      vi.useRealTimers();
    }
  });
  describe("voľba „razenie z aplikácie“ (migrácia 0027)", () => {
    const punchButtons = () => screen.queryAllByRole("button");

    it("zapnutá: tlačidlá razenia aj registrácia zariadenia, odpoveď sa uloží do zariadenia podľa účtu", async () => {
      mount();
      expect(await screen.findByRole("button", { name: "Príchod" })).toBeEnabled();
      await waitFor(() => expect(screen.getByTestId("device-registration")).toBeTruthy());
      await waitFor(() => expect(localStorage.getItem(appPunchCacheKey("owner"))).toBe("1"));
      expect(mocks.rpc).toHaveBeenCalledWith("my_app_punch");
    });

    it("vypnutá: žiadne tlačidlá razenia, vysvetlenie, žiadna registrácia zariadenia, dnešné záznamy ostávajú", async () => {
      mocks.appPunch = false;
      mount();
      expect(await screen.findByText("Razenie z aplikácie je vypnuté")).toBeTruthy();
      expect(screen.getByText("Razte na kiosku alebo v klientovi na počítači.")).toBeTruthy();
      expect(punchButtons()).toHaveLength(0);
      expect(screen.queryByTestId("device-registration")).toBeNull();
      expect(screen.getByText("Dnešné záznamy")).toBeTruthy();
      await waitFor(() => expect(localStorage.getItem(appPunchCacheKey("owner"))).toBe("0"));
      expect(mocks.enqueue).not.toHaveBeenCalled();
    });

    it("vypnutá a prihlásenie mobilom zapnuté: odkaz na stránku s kódom z kiosku", async () => {
      mocks.appPunch = false;
      mocks.phoneLogin = true;
      mount();
      expect(
        await screen.findByRole("link", { name: "Prihlásiť sa na kiosku mobilom" }),
      ).toHaveAttribute("href", "/kiosk-telefon");
    });

    it("vypnutá: razenie, ktoré už čaká vo fronte zariadenia, ostáva v dnešných záznamoch (odošle sa ako doteraz)", async () => {
      mocks.appPunch = false;
      mocks.queueItems = [
        {
          client_uuid: "cakajuce",
          code: "WORK",
          direction: "IN",
          client_time: new Date(Date.now() - 60_000).toISOString(),
        },
      ];
      mount();
      await screen.findByText("Razenie z aplikácie je vypnuté");
      expect(screen.getByText("Príchod")).toBeTruthy();
      expect(screen.getByText("čaká")).toBeTruthy();
    });

    it("vypnutá: pri odchode z celodennej absencie sa nehlási „razenie sa prijme“", async () => {
      mocks.appPunch = false;
      mocks.today = [
        {
          client_uuid: "full-day-today",
          code: "LEAVE",
          direction: "OUT",
          client_time: new Date().toISOString(),
          drift_minutes: 0,
          voided_at: null,
        },
      ];
      mount();
      await screen.findByText("Razenie z aplikácie je vypnuté");
      expect(screen.queryByRole("alert")).toBeNull();
    });

    it("chyba spojenia s databázou razenie nezakáže (tlačidlá aj registrácia zariadenia ostanú)", async () => {
      mocks.appPunch = "error";
      mount();
      expect(await screen.findByRole("button", { name: "Príchod" })).toBeEnabled();
      await waitFor(() => expect(screen.getByTestId("device-registration")).toBeTruthy());
      expect(localStorage.getItem(appPunchCacheKey("owner"))).toBeNull();
    });

    it("databáza bez migrácie 0027 (chýbajúca funkcia) razenie nezakáže", async () => {
      mocks.appPunch = "missing";
      mount();
      expect(await screen.findByRole("button", { name: "Príchod" })).toBeEnabled();
      await waitFor(() => expect(screen.getByTestId("device-registration")).toBeTruthy());
    });

    it("chyba spojenia ponechá poslednú známu hodnotu: uložené „vypnuté“ ostane vypnuté", async () => {
      localStorage.setItem(appPunchCacheKey("owner"), "0");
      mocks.appPunch = "error";
      mount();
      expect(await screen.findByText("Razenie z aplikácie je vypnuté")).toBeTruthy();
      await waitFor(() => expect(mocks.rpc).toHaveBeenCalledWith("my_app_punch"));
      expect(screen.getByText("Razenie z aplikácie je vypnuté")).toBeTruthy();
      expect(punchButtons()).toHaveLength(0);
    });

    it("bez spojenia platí uložená hodnota a server sa nepýta: vypnuté ostane vypnuté", async () => {
      localStorage.setItem(appPunchCacheKey("owner"), "0");
      mocks.online = false;
      mount();
      expect(await screen.findByText("Razenie z aplikácie je vypnuté")).toBeTruthy();
      expect(punchButtons()).toHaveLength(0);
      expect(mocks.rpc).not.toHaveBeenCalled();
    });

    it("bez spojenia a bez uloženej hodnoty sa razenie nezakazuje a server sa nepýta", async () => {
      mocks.online = false;
      mocks.appPunch = false;
      mount();
      expect(await screen.findByRole("button", { name: "Príchod" })).toBeEnabled();
      expect(mocks.rpc).not.toHaveBeenCalled();
    });

    it("uložená hodnota iného účtu na tom istom zariadení neplatí", async () => {
      localStorage.setItem(appPunchCacheKey("niekto-iny"), "0");
      mocks.online = false;
      mount();
      expect(await screen.findByRole("button", { name: "Príchod" })).toBeEnabled();
    });

    it("po zapnutí zo servera sa tlačidlá vrátia a uložená hodnota sa prepíše", async () => {
      localStorage.setItem(appPunchCacheKey("owner"), "0");
      mocks.appPunch = true;
      mount();
      expect(await screen.findByRole("button", { name: "Príchod" })).toBeEnabled();
      await waitFor(() => expect(localStorage.getItem(appPunchCacheKey("owner"))).toBe("1"));
      expect(screen.queryByText("Razenie z aplikácie je vypnuté")).toBeNull();
    });
  });
});
