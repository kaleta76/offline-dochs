import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import type { ServerAlert as Alert } from "@/lib/server-alert";

const m = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock("@/lib/kiosk-api", () => ({ defaultKioskRpc: m.rpc }));
import { ServerAlert } from "./ServerAlert";

const base = (): Alert => ({
  email: "a@test.invalid",
  test_waiting: false,
  sent_at: null,
  failed_at: null,
  checked_at: new Date().toISOString(),
  backup_at: new Date().toISOString(),
  problem: null,
});
let state: Alert;
const show = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <ServerAlert />
    </QueryClientProvider>,
  );

beforeEach(() => {
  state = base();
  m.rpc.mockReset();
  m.rpc.mockImplementation(async (fn: string) => ({
    data: fn === "server_alert_get" ? state : null,
    error: null,
  }));
});
afterEach(cleanup);

describe("Upozornenie na zálohu", () => {
  it("ukáže stav a uloží novú adresu", async () => {
    show();
    expect(await screen.findByText(/Zálohy sú v poriadku/)).toBeInTheDocument();
    const save = screen.getByRole("button", { name: "Uložiť" });
    expect(save).toBeDisabled();
    fireEvent.change(screen.getByLabelText("E-mail na upozornenia"), {
      target: { value: "b@test.invalid" },
    });
    expect(screen.getByRole("button", { name: /skúšobný/ })).toBeDisabled();
    fireEvent.click(save);
    await waitFor(() =>
      expect(m.rpc).toHaveBeenCalledWith("server_alert_set", { _email: "b@test.invalid" }),
    );
  });

  it("problém, ticho servera a neodoslaný mail sú vidno", async () => {
    state = { ...base(), problem: "zlyhala", failed_at: new Date().toISOString() };
    show();
    expect(await screen.findByText(/Posledná záloha zlyhala/)).toBeInTheDocument();
    expect(screen.getByText(/neodišiel/)).toBeInTheDocument();
    cleanup();
    state = { ...base(), checked_at: new Date(Date.now() - 3_600_000).toISOString() };
    show();
    expect(await screen.findByText(/stav záloh nehlási/)).toBeInTheDocument();
  });

  it("bez migrácie sa sekcia neukáže", async () => {
    m.rpc.mockResolvedValue({ data: null, error: { code: "PGRST202", message: "x" } });
    const { container } = show();
    await waitFor(() => expect(m.rpc).toHaveBeenCalled());
    await waitFor(() => expect(container).toBeEmptyDOMElement());
  });
});
