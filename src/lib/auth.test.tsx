import { act, render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { AuthProvider, useAuth } from "./auth";

const { loadMe, getSession, onAuthStateChange } = vi.hoisted(() => ({
  loadMe: vi.fn(),
  getSession: vi.fn(),
  onAuthStateChange: vi.fn(),
}));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: { auth: { onAuthStateChange, getSession } },
}));
vi.mock("./me-profile", () => ({ loadMe }));

const me = {
  roles: ["employee"],
  profile: { id: "u1", sap_id: "9000001", department: null, daily_fund: 8, organization_id: null },
  organization: null,
};

function Probe() {
  const { meError, roles } = useAuth();
  return <p>{`chyba: ${meError ?? "žiadna"}, roly: ${roles.join(",") || "žiadne"}`}</p>;
}

/**
 * Advances the fake clock. React processes the updates caused by timers and promises only when an `act` scope ends,
 * so after the main step a few short passes let the chain (session, query, error, render) settle.
 */
async function advance(ms: number) {
  await act(async () => {
    await vi.advanceTimersByTimeAsync(ms);
  });
  for (let i = 0; i < 4; i++) {
    await act(async () => {
      await vi.advanceTimersByTimeAsync(10);
    });
  }
}

async function renderProvider() {
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <AuthProvider>
        <Probe />
      </AuthProvider>
    </QueryClientProvider>,
  );
  await advance(0);
}

describe("AuthProvider reloads the account after a connection failure", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.clearAllMocks();
    localStorage.clear();
    onAuthStateChange.mockReturnValue({ data: { subscription: { unsubscribe: vi.fn() } } });
    getSession.mockResolvedValue({ data: { session: { user: { id: "u1" } } } });
  });
  afterEach(() => vi.useRealTimers());

  it("retries by itself after a network error and clears the error once the server answers", async () => {
    loadMe.mockRejectedValueOnce(new Error("Failed to fetch")).mockResolvedValue(me);
    await renderProvider();
    expect(screen.getByText(/chyba: Failed to fetch/)).toBeTruthy();
    expect(loadMe).toHaveBeenCalledTimes(1);

    await advance(3000);
    expect(loadMe).toHaveBeenCalledTimes(2);
    expect(screen.getByText(/chyba: žiadna, roly: employee/)).toBeTruthy();

    // after success nothing is requested any more
    await advance(120_000);
    expect(loadMe).toHaveBeenCalledTimes(2);
  });

  it("keeps retrying with a growing delay while the network stays unusable", async () => {
    loadMe.mockRejectedValue(new Error("Failed to fetch"));
    await renderProvider();
    expect(loadMe).toHaveBeenCalledTimes(1);
    await advance(3000);
    expect(loadMe).toHaveBeenCalledTimes(2);
    // the second delay is 6 s: nothing after 5 s, the next attempt within another 2 s
    await advance(5000);
    expect(loadMe).toHaveBeenCalledTimes(2);
    await advance(2000);
    expect(loadMe).toHaveBeenCalledTimes(3);
  });

  it("does not retry errors that are not connection failures", async () => {
    loadMe.mockRejectedValue(new Error("permission denied for function get_my_profile"));
    await renderProvider();
    expect(screen.getByText(/chyba: permission denied/)).toBeTruthy();
    await advance(300_000);
    expect(loadMe).toHaveBeenCalledTimes(1);
  });
});
