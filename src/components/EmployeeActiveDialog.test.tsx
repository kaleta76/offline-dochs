import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn() } }));

import type { KioskRpc } from "@/lib/kiosk-api";
import { EmployeeActiveDialog } from "./EmployeeActiveDialog";

// Všetky hodnoty sú vymyslené (osobné čísla v rade 9000001 až 9000099).
const UID = "00000000-0000-4000-8000-0000000000a6";
const summary = (over: Record<string, unknown> = {}) => ({
  active: true,
  allowed: true,
  reasons: [],
  counts: { team: 0, pending_corrections: 0, cards: 1 },
  ...over,
});
type Reply = { data: unknown; error: { message: string; code?: string } | null; status?: number };
const ok = (data: unknown): Reply => ({ data, error: null, status: 200 });
const bad = (message: string, status = 400): Reply => ({
  data: null,
  error: { message, code: "P0001" },
  status,
});

function rpcBy(
  handlers: Record<string, (args: Record<string, unknown>) => Reply | Promise<Reply>>,
) {
  return vi.fn(async (fn: string, args: Record<string, unknown>) => {
    const h = handlers[fn];
    if (!h) throw new Error(`neočakávané volanie ${fn}`);
    return h(args);
  }) as unknown as KioskRpc & ReturnType<typeof vi.fn>;
}

function setup(rpc: KioskRpc) {
  const onClose = vi.fn();
  const onChanged = vi.fn();
  render(
    <EmployeeActiveDialog
      target={{ id: UID, label: "9000006" }}
      onClose={onClose}
      onChanged={onChanged}
      rpc={rpc}
    />,
  );
  return { onClose, onChanged };
}

afterEach(cleanup);

describe("EmployeeActiveDialog", () => {
  it("zatvorené okno nič nevolá", () => {
    const rpc = rpcBy({});
    render(<EmployeeActiveDialog target={null} onClose={vi.fn()} onChanged={vi.fn()} rpc={rpc} />);
    expect(rpc).not.toHaveBeenCalled();
    expect(screen.queryByText(/Deaktivovať účet/)).toBeNull();
  });

  it("aktívneho zamestnanca deaktivuje jedným potvrdením a nič nemaže", async () => {
    const rpc = rpcBy({
      employee_active_summary: () => ok(summary()),
      employee_set_active: () => ok({ active: false, changed: true }),
    });
    const { onChanged, onClose } = setup(rpc);
    expect(
      await screen.findByText(/Razenia, opravy, uzávierky a výkazy ostávajú nezmenené/),
    ).toBeTruthy();
    expect(screen.getByText("Deaktivovať účet 9000006?")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Deaktivovať" }));
    await waitFor(() => expect(onChanged).toHaveBeenCalledTimes(1));
    expect(onClose).toHaveBeenCalledTimes(1);
    expect(rpc).toHaveBeenCalledWith("employee_set_active", { _user: UID, _active: false });
  });

  it("neaktívneho zamestnanca aktivuje", async () => {
    const rpc = rpcBy({
      employee_active_summary: () => ok(summary({ active: false })),
      employee_set_active: () => ok({ active: true, changed: true }),
    });
    const { onChanged } = setup(rpc);
    expect(await screen.findByText(/Zamestnanec sa bude môcť znova prihlásiť/)).toBeTruthy();
    expect(screen.getByText("Aktivovať účet 9000006?")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Aktivovať" }));
    await waitFor(() => expect(onChanged).toHaveBeenCalledTimes(1));
    expect(rpc).toHaveBeenCalledWith("employee_set_active", { _user: UID, _active: true });
  });

  it("pred deaktiváciou upozorní na vedúceho tímu a čakajúce opravy", async () => {
    setup(
      rpcBy({
        employee_active_summary: () =>
          ok(summary({ counts: { team: 2, pending_corrections: 1, cards: 1 } })),
      }),
    );
    expect(await screen.findByText(/Je vedúcim 2 zamestnancov/)).toBeTruthy();
    expect(screen.getByText(/Má 1 čakajúcu opravu/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Deaktivovať" })).toBeTruthy();
  });

  it("keď sa zmena nedá, vysvetlí prečo a tlačidlo zmeny nie je", async () => {
    setup(
      rpcBy({
        employee_active_summary: () =>
          ok(summary({ allowed: false, reasons: ["admin_role", "transfer_active"] })),
      }),
    );
    expect(await screen.findByText(/Stav tohto účtu sa teraz zmeniť nedá/)).toBeTruthy();
    expect(screen.getByText(/Má rolu správcu/)).toBeTruthy();
    expect(screen.getByText(/Organizácia sa práve prenáša/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Deaktivovať" })).toBeNull();
    expect(screen.getByRole("button", { name: "Zavrieť" })).toBeTruthy();
  });

  it("chyba pri načítaní zhrnutia sa ukáže a zmena sa nedá spustiť", async () => {
    setup(rpcBy({ employee_active_summary: () => bad("Nemáte oprávnenie") }));
    expect(await screen.findByText(/Nemáte oprávnenie meniť stav účtu/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Deaktivovať" })).toBeNull();
  });

  it("server bez migrácie 0030 to povie", async () => {
    setup(
      rpcBy({
        employee_active_summary: () => ({
          data: null,
          error: {
            message: "Could not find the function public.employee_active_summary",
            code: "PGRST202",
          },
          status: 404,
        }),
      }),
    );
    expect(await screen.findByText(/migrácia 0030/)).toBeTruthy();
  });

  it("po chybe pri zmene okno ostane otvorené, povie to a dá sa zopakovať", async () => {
    let calls = 0;
    const rpc = rpcBy({
      employee_active_summary: () => ok(summary()),
      employee_set_active: () => {
        calls += 1;
        return calls === 1
          ? bad("Zmena sa nedá urobiť (dôvody: transfer_active)")
          : ok({ active: false, changed: true });
      },
    });
    const { onChanged, onClose } = setup(rpc);
    await screen.findByText(/Razenia, opravy/);
    fireEvent.click(screen.getByRole("button", { name: "Deaktivovať" }));
    expect(await screen.findByText(/Organizácia sa práve prenáša/)).toBeTruthy();
    expect(onChanged).not.toHaveBeenCalled();
    expect(onClose).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Skúsiť znova: Deaktivovať" }));
    await waitFor(() => expect(onChanged).toHaveBeenCalledTimes(1));
    expect(calls).toBe(2);
  });

  it("počas zmeny sa tlačidlo zamkne a druhé kliknutie nič nezdvojí", async () => {
    let release: (r: Reply) => void = () => {};
    const rpc = rpcBy({
      employee_active_summary: () => ok(summary()),
      employee_set_active: () =>
        new Promise<Reply>((resolve) => {
          release = resolve;
        }),
    });
    const { onChanged } = setup(rpc);
    await screen.findByText(/Razenia, opravy/);
    const button = screen.getByRole("button", { name: "Deaktivovať" }) as HTMLButtonElement;
    fireEvent.click(button);
    await waitFor(() => expect(button.disabled).toBe(true));
    fireEvent.click(button);
    release(ok({ active: false, changed: true }));
    await waitFor(() => expect(onChanged).toHaveBeenCalledTimes(1));
    expect(rpc.mock.calls.filter((c) => c[0] === "employee_set_active")).toHaveLength(1);
  });
});
