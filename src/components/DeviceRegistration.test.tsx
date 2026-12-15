import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: mocks.rpc } }));
vi.mock("@/lib/device", () => ({
  getOrCreateDeviceKey: () =>
    Promise.resolve({
      key: { user_id: "u", token: "t", hash: "h", created_at: "" },
      persisted: true,
    }),
  ensurePersistent: () => Promise.resolve(true),
  newDeviceKey: vi.fn(),
  saveDeviceKey: vi.fn(),
}));
vi.mock("@/lib/device-trace", () => ({ deviceLabel: () => "PC-1" }));

import { DeviceRegistration } from "./DeviceRegistration";

const registerCalls = () =>
  mocks.rpc.mock.calls.filter(([name]) => name === "register_device").length;

describe("DeviceRegistration pending status checks", () => {
  beforeEach(() => {
    mocks.rpc.mockReset();
    mocks.rpc.mockImplementation((name: string) =>
      Promise.resolve(
        name === "register_device"
          ? {
              data: [
                {
                  device_id: "d1",
                  status: "pending",
                  pairing_code: "123456",
                  pairing_expires_at: new Date(Date.now() + 10 * 60_000).toISOString(),
                },
              ],
              error: null,
            }
          : { data: null, error: null },
      ),
    );
  });

  it("does not poll every 15 seconds while waiting for approval", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    try {
      render(<DeviceRegistration userId="u" online />);
      await screen.findByText("123456");
      expect(registerCalls()).toBe(1);
      await act(async () => {
        vi.advanceTimersByTime(60_000);
      });
      expect(registerCalls()).toBe(1);
    } finally {
      vi.useRealTimers();
    }
  });

  it("re-checks when the user returns to the app (focus / visibilitychange), once per return", async () => {
    render(<DeviceRegistration userId="u" online />);
    await screen.findByText("123456");
    expect(registerCalls()).toBe(1);
    act(() => {
      document.dispatchEvent(new Event("visibilitychange"));
      window.dispatchEvent(new Event("focus"));
    });
    await waitFor(() => expect(registerCalls()).toBe(2));
  });

  it("re-checks on the manual button", async () => {
    render(<DeviceRegistration userId="u" online />);
    fireEvent.click(await screen.findByRole("button", { name: "Skontrolovať stav" }));
    await waitFor(() => expect(registerCalls()).toBe(2));
  });
});

describe("DeviceRegistration when the server is unreachable", () => {
  const active = {
    data: [{ device_id: "d1", status: "active", pairing_code: null, pairing_expires_at: null }],
    error: null,
  };
  const down = { data: null, error: { message: "TypeError: Failed to fetch" } };

  beforeEach(() => {
    mocks.rpc.mockReset();
    vi.useFakeTimers({ shouldAdvanceTime: true });
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("shows a plain sentence instead of the raw error, retries by itself and clears the message", async () => {
    let up = false;
    mocks.rpc.mockImplementation((name: string) =>
      Promise.resolve(
        name === "register_device" ? (up ? active : down) : { data: null, error: null },
      ),
    );
    render(<DeviceRegistration userId="u" online />);
    expect(await screen.findByText(/Server je zatiaľ nedostupný/)).toBeTruthy();
    expect(screen.queryByText(/Failed to fetch/)).toBeNull();
    expect(registerCalls()).toBe(1);
    up = true;
    await act(async () => {
      vi.advanceTimersByTime(3_500);
    });
    expect(await screen.findByText(/Overené zariadenie/)).toBeTruthy();
    expect(screen.queryByText(/Server je zatiaľ nedostupný/)).toBeNull();
    expect(registerCalls()).toBe(2);
    await act(async () => {
      vi.advanceTimersByTime(120_000);
    });
    expect(registerCalls()).toBe(2);
  });

  it("backs off between attempts while the server stays down", async () => {
    mocks.rpc.mockImplementation((name: string) =>
      Promise.resolve(name === "register_device" ? down : { data: null, error: null }),
    );
    render(<DeviceRegistration userId="u" online />);
    await screen.findByText(/Server je zatiaľ nedostupný/);
    await act(async () => {
      vi.advanceTimersByTime(3_500);
    });
    await waitFor(() => expect(registerCalls()).toBe(2));
    await act(async () => {
      vi.advanceTimersByTime(3_500); // druhý odstup je dlhší (6 s), tretí pokus ešte nenastal
    });
    expect(registerCalls()).toBe(2);
    await act(async () => {
      vi.advanceTimersByTime(3_000);
    });
    await waitFor(() => expect(registerCalls()).toBe(3));
  });

  it("shows other errors as they came and does not retry them", async () => {
    mocks.rpc.mockImplementation((name: string) =>
      Promise.resolve(
        name === "register_device"
          ? { data: null, error: { message: "permission denied", code: "42501" } }
          : { data: null, error: null },
      ),
    );
    render(<DeviceRegistration userId="u" online />);
    expect(await screen.findByText("permission denied")).toBeTruthy();
    await act(async () => {
      vi.advanceTimersByTime(120_000);
    });
    expect(registerCalls()).toBe(1);
  });
});
