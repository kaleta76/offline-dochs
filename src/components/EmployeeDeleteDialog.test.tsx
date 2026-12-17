import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn() } }));

import type { KioskRpc } from "@/lib/kiosk-api";
import { EmployeeDeleteDialog } from "./EmployeeDeleteDialog";

// Všetky hodnoty sú vymyslené (osobné čísla v rade 9000001 až 9000099).
const UID = "00000000-0000-4000-8000-0000000000a6";
const COUNTS = {
  punches: 0,
  void_requests: 0,
  closures: 0,
  approved_corrections: 0,
  other_corrections: 2,
  team: 0,
  cards: 1,
  devices: 1,
  requests: 1,
};
const SUMMARY = { allowed: true, reasons: [], counts: COUNTS, confirm_with: "9000006" };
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
  const onDeleted = vi.fn();
  render(
    <EmployeeDeleteDialog
      target={{ id: UID, label: "9000006" }}
      onClose={onClose}
      onDeleted={onDeleted}
      rpc={rpc}
    />,
  );
  return { onClose, onDeleted };
}
const input = () =>
  screen.getByLabelText("Osobné číslo na potvrdenie zmazania") as HTMLInputElement;
const deleteButton = () =>
  screen.getByRole("button", { name: "Zmazať natrvalo" }) as HTMLButtonElement;

afterEach(cleanup);

describe("EmployeeDeleteDialog", () => {
  it("zatvorené okno nič nevolá", () => {
    const rpc = rpcBy({});
    render(<EmployeeDeleteDialog target={null} onClose={vi.fn()} onDeleted={vi.fn()} rpc={rpc} />);
    expect(rpc).not.toHaveBeenCalled();
    expect(screen.queryByText(/Zmazať účet/)).toBeNull();
  });

  it("ukáže, čo sa zmaže, a tlačidlo odomkne až správne osobné číslo", async () => {
    const rpc = rpcBy({
      employee_delete_summary: () => ok(SUMMARY),
      employee_delete: () => ok({ deleted: true, counts: COUNTS }),
    });
    const { onDeleted, onClose } = setup(rpc);
    await screen.findByLabelText("Osobné číslo na potvrdenie zmazania");
    expect(
      screen.getByText(/1 karta, 1 zariadenie, 2 čakajúce alebo zamietnuté opravy/),
    ).toBeTruthy();
    expect(deleteButton().disabled).toBe(true);
    fireEvent.change(input(), { target: { value: "900000" } });
    expect(deleteButton().disabled).toBe(true);
    fireEvent.change(input(), { target: { value: "9000007" } });
    expect(deleteButton().disabled).toBe(true);
    fireEvent.change(input(), { target: { value: "9000006" } });
    expect(deleteButton().disabled).toBe(false);
    fireEvent.click(deleteButton());
    await waitFor(() => expect(onDeleted).toHaveBeenCalledTimes(1));
    expect(onClose).toHaveBeenCalledTimes(1);
    expect(rpc).toHaveBeenCalledWith("employee_delete", { _user: UID, _confirm: "9000006" });
  });

  it("nič nezmaže bez potvrdenia a Zrušiť zavrie okno", async () => {
    const rpc = rpcBy({ employee_delete_summary: () => ok(SUMMARY) });
    const { onClose, onDeleted } = setup(rpc);
    await screen.findByLabelText("Osobné číslo na potvrdenie zmazania");
    fireEvent.click(deleteButton());
    fireEvent.click(screen.getByRole("button", { name: "Zrušiť" }));
    expect(onClose).toHaveBeenCalled();
    expect(onDeleted).not.toHaveBeenCalled();
    expect(rpc).toHaveBeenCalledTimes(1);
  });

  it("účet, ktorý sa zmazať nedá, ukáže dôvody a nemá tlačidlo na zmazanie", async () => {
    const rpc = rpcBy({
      employee_delete_summary: () =>
        ok({ ...SUMMARY, allowed: false, reasons: ["has_punches", "has_closures"] }),
    });
    setup(rpc);
    await screen.findByText("Tento účet sa zmazať nedá:");
    expect(screen.getByText(/Má razenia/)).toBeTruthy();
    expect(screen.getByText("Má uzavretý mesiac.")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Zmazať natrvalo" })).toBeNull();
    expect(screen.queryByLabelText("Osobné číslo na potvrdenie zmazania")).toBeNull();
  });

  it("chýbajúca funkcia (migrácia nespustená) sa vysvetlí a nedá sa mazať", async () => {
    const rpc = rpcBy({
      employee_delete_summary: () => ({
        data: null,
        error: {
          message: "Could not find the function public.employee_delete_summary",
          code: "PGRST202",
        },
        status: 404,
      }),
    });
    setup(rpc);
    await screen.findByText(/migrácia 0029/);
    expect(screen.queryByRole("button", { name: "Zmazať natrvalo" })).toBeNull();
  });

  it("po chybe mazania sa tlačidlo skryje (žiadne opakovanie) a ukáže sa text chyby", async () => {
    const rpc = rpcBy({
      employee_delete_summary: () => ok(SUMMARY),
      employee_delete: () => bad("Účet sa nedá zmazať (dôvody: has_punches)"),
    });
    const { onDeleted } = setup(rpc);
    await screen.findByLabelText("Osobné číslo na potvrdenie zmazania");
    fireEvent.change(input(), { target: { value: "9000006" } });
    fireEvent.click(deleteButton());
    await screen.findByText(/Účet sa nedá zmazať\. Má razenia/);
    expect(onDeleted).not.toHaveBeenCalled();
    expect(screen.queryByRole("button", { name: "Zmazať natrvalo" })).toBeNull();
    expect(
      (rpc as unknown as ReturnType<typeof vi.fn>).mock.calls.filter(
        (c) => c[0] === "employee_delete",
      ),
    ).toHaveLength(1);
  });

  it("po chybe spojenia pri mazaní nepovie, že sa nič nestalo, a mazanie neopakuje", async () => {
    const rpc = rpcBy({
      employee_delete_summary: () => ok(SUMMARY),
      employee_delete: () => {
        throw new TypeError("Failed to fetch");
      },
    });
    const { onDeleted } = setup(rpc);
    await screen.findByLabelText("Osobné číslo na potvrdenie zmazania");
    fireEvent.change(input(), { target: { value: "9000006" } });
    fireEvent.click(deleteButton());
    await screen.findByText(/Nie je isté, či sa účet zmazal/);
    expect(onDeleted).not.toHaveBeenCalled();
    expect(
      (rpc as unknown as ReturnType<typeof vi.fn>).mock.calls.filter(
        (c) => c[0] === "employee_delete",
      ),
    ).toHaveLength(1);
  });
});
