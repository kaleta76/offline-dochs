import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const m = vi.hoisted(() => ({
  calls: [] as { fn: string; args: Record<string, unknown> }[],
  reply: {} as Record<string, unknown>,
}));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    rpc: async (fn: string, args: Record<string, unknown>) => {
      m.calls.push({ fn, args });
      const r = m.reply[fn];
      return r instanceof Error
        ? { data: null, error: { message: r.message } }
        : { data: r ?? null, error: null };
    },
  },
}));
import { OvertimeOrders } from "./OvertimeOrders";

const U = "a3000000-0000-4000-8000-000000000003";
const O = "0d000000-0000-4000-8000-000000000001";
const order = { id: O, user_id: U, from: "2026-12-05", to: "2026-12-06", number: "12/2026" };
const list = (over = {}) => ({
  month: "2026-12",
  allowed: true,
  button: true,
  orders: [{ ...order, cancelled_at: null }],
  ...over,
});
const show = () =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <OvertimeOrders people={[{ id: U, sap_id: "9000003" }]} />
    </QueryClientProvider>,
  );
const sent = (fn: string) => m.calls.filter((c) => c.fn === fn).map((c) => c.args);

beforeEach(() => {
  m.calls = [];
  m.reply = { overtime_orders_list: list() };
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe("Príkazy na nadčas v Správe", () => {
  it("zadá príkaz na jeden deň bez čísla", async () => {
    show();
    fireEvent.change(await screen.findByLabelText("Zamestnanec"), { target: { value: U } });
    fireEvent.change(screen.getByLabelText("Od"), { target: { value: "2026-12-10" } });
    fireEvent.click(screen.getByRole("button", { name: "Zadať príkaz" }));
    expect((await screen.findByRole("status")).textContent).toContain("9000003 na 10. 12. 2026");
    expect(sent("overtime_order_create")).toEqual([
      { _user: U, _from: "2026-12-10", _to: "2026-12-10", _number: null },
    ]);
  });
  it("odmietnutie databázy ukáže a formulár nechá vyplnený", async () => {
    m.reply["overtime_order_create"] = new Error("Mesiac 12/2026 je uzavretý.");
    show();
    fireEvent.change(await screen.findByLabelText("Zamestnanec"), { target: { value: U } });
    fireEvent.change(screen.getByLabelText("Od"), { target: { value: "2026-12-10" } });
    fireEvent.click(screen.getByRole("button", { name: "Zadať príkaz" }));
    expect((await screen.findByRole("alert")).textContent).toContain("je uzavretý");
    expect((screen.getByLabelText("Od") as HTMLInputElement).value).toBe("2026-12-10");
  });
  it("zruší príkaz až po potvrdení a povie, keď sa len skrátil", async () => {
    m.reply["overtime_order_cancel"] = "shortened";
    const ask = vi.spyOn(window, "confirm").mockReturnValueOnce(false).mockReturnValue(true);
    show();
    const btn = await screen.findByRole("button", { name: /Zrušiť príkaz 9000003 5\. 12/ });
    fireEvent.click(btn);
    expect(sent("overtime_order_cancel")).toEqual([]);
    fireEvent.click(btn);
    expect((await screen.findByRole("status")).textContent).toContain("skrátený");
    expect(sent("overtime_order_cancel")).toEqual([{ _id: O }]);
    expect(ask).toHaveBeenCalledTimes(2);
  });
  it("mesiac, o ktorom rozhoduje HR, je len na čítanie", async () => {
    m.reply["overtime_orders_list"] = list({ allowed: false, button: false });
    show();
    expect(await screen.findByText(/rozhoduje HR\. Zadajte/)).toBeTruthy();
    expect(screen.getByText("neplatí, rozhoduje HR")).toBeTruthy();
    expect(screen.queryByRole("button", { name: /Zadať|Zrušiť|Pridať/ })).toBeNull();
  });
  it("chýbajúce tlačidlo Nadčas ponúkne pridať od zvoleného mesiaca", async () => {
    m.reply["overtime_orders_list"] = list({ button: false });
    show();
    fireEvent.click(await screen.findByRole("button", { name: /Pridať tlačidlo od/ }));
    await waitFor(() => expect(sent("overtime_button_add")).toHaveLength(1));
    expect(sent("overtime_button_add")[0]!["_valid_from"]).toMatch(/^\d{4}-\d{2}-01$/);
  });
  it("zrušený príkaz ostáva v zozname; databáza bez 0048 to povie", async () => {
    m.reply["overtime_orders_list"] = list({
      orders: [{ ...order, cancelled_at: "2026-12-01T08:00:00Z" }],
    });
    show();
    expect(await screen.findByText("zrušený")).toBeTruthy();
    expect(screen.queryByRole("button", { name: /Zrušiť/ })).toBeNull();
    cleanup();
    m.reply["overtime_orders_list"] = new Error("Could not find the function");
    show();
    expect((await screen.findByRole("alert")).textContent).toContain("migráciu 0048");
  });
});
