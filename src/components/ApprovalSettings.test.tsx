import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn(), from: vi.fn() } }));

import type { KioskRpc } from "@/lib/kiosk-api";
import { ApprovalSettings, type ApprovalPerson } from "./ApprovalSettings";

// Všetky hodnoty sú vymyslené (osobné čísla v rade 9000001 až 9000099).
const MGR = "00000000-0000-4000-8000-0000000000c1";
const DEP = "00000000-0000-4000-8000-0000000000c2";
const OLD = "00000000-0000-4000-8000-0000000000c3";
const EMP = "00000000-0000-4000-8000-0000000000c4";
const people: ApprovalPerson[] = [
  { id: MGR, sap_id: "9000011", roles: ["employee", "manager"] },
  { id: DEP, sap_id: "9000012", roles: ["employee"] },
  { id: OLD, sap_id: "9000013", roles: ["employee"] },
  { id: EMP, sap_id: "9000014", roles: ["employee"] },
];

type Reply = { data: unknown; error: { message: string; code?: string } | null; status?: number };
const ok = (data: unknown): Reply => ({ data, error: null, status: 200 });
const bad = (message: string, code = "P0001", status = 400): Reply => ({
  data: null,
  error: { message, code },
  status,
});
const summary = (over: Record<string, unknown> = {}) => ({
  strict: false,
  employees: 4,
  without_manager: 1,
  managers: 1,
  managers_without_deputy: 1,
  pending_corrections: 2,
  pending_voids: 1,
  ...over,
});

function rpcBy(handlers: Record<string, (args: Record<string, unknown>) => Reply>) {
  return vi.fn(async (fn: string, args: Record<string, unknown>) => {
    const h = handlers[fn];
    if (!h) throw new Error(`neočakávané volanie ${fn}`);
    return h(args);
  }) as unknown as KioskRpc & ReturnType<typeof vi.fn>;
}

function clientOf(rows: () => unknown, error: Reply["error"] = null) {
  const select = vi.fn(async () => ({ data: error ? null : rows(), error }));
  return { client: { from: vi.fn(() => ({ select })) } as never, select };
}

afterEach(cleanup);

describe("ApprovalSettings", () => {
  it("na serveri bez migrácie 0032 povie, že migrácia chýba, a nič iné nevolá", async () => {
    const rpc = rpcBy({
      approval_setup_summary: () => bad("Could not find the function", "PGRST202", 404),
    });
    const { client, select } = clientOf(() => []);
    render(<ApprovalSettings people={people} rpc={rpc} client={client} />);
    expect(await screen.findByText(/nebola spustená migrácia 0032/)).toBeTruthy();
    expect(rpc).toHaveBeenCalledTimes(1);
    expect(select).not.toHaveBeenCalled();
    expect(screen.queryByRole("button", { name: /Zapnúť prísne/ })).toBeNull();
  });

  it("ukáže stav, počty, zástupcov a záložné rozhodnutia; zástupca vo výbere je ten nastavený", async () => {
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary()),
      approval_exceptions: () =>
        ok([
          {
            at_time: "2026-12-17T10:00:00Z",
            kind: "correction_approved",
            actor_id: DEP,
            employee_id: EMP,
            basis: "admin_fallback",
          },
        ]),
    });
    const { client } = clientOf(() => [{ id: MGR, deputy_id: DEP }]);
    render(<ApprovalSettings people={people} rpc={rpc} client={client} />);
    expect(await screen.findByText(/Prísne schvaľovanie: vypnuté/)).toBeTruthy();
    expect(screen.getByText(/Zamestnanci bez vedúceho/).textContent).toContain("1 z 4");
    expect(screen.getByText(/Vedúci bez zástupcu/).textContent).toContain("1 z 1");
    const select = (await screen.findByLabelText("Zástupca vedúceho 9000011")) as HTMLSelectElement;
    await waitFor(() => expect(select.value).toBe(DEP));
    // Vedúci nemôže byť svojím zástupcom: v zozname nie je.
    expect([...select.options].map((o) => o.textContent)).not.toContain("9000011");
    const table = (await screen.findByText("Oprava schválená")).closest("tr") as HTMLElement;
    expect(within(table).getByText("správca ako záloha")).toBeTruthy();
    expect(within(table).getByText("9000014")).toBeTruthy();
  });

  it("neaktívny účet sa nedá vybrať za zástupcu, ale už nastavený sa ukáže", async () => {
    const inactive = new Map([[OLD, "2026-12-01T08:00:00Z"]]);
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary()),
      approval_exceptions: () => ok([]),
    });
    const { client } = clientOf(() => []);
    const { rerender } = render(
      <ApprovalSettings people={people} inactive={inactive} rpc={rpc} client={client} />,
    );
    const select = (await screen.findByLabelText("Zástupca vedúceho 9000011")) as HTMLSelectElement;
    expect([...select.options].map((o) => o.textContent)).not.toContain("9000013 (neaktívny)");
    const { client: withOld } = clientOf(() => [{ id: MGR, deputy_id: OLD }]);
    rerender(<ApprovalSettings people={people} inactive={inactive} rpc={rpc} client={withOld} />);
    await waitFor(() => {
      const labels = [
        ...(screen.getByLabelText("Zástupca vedúceho 9000011") as HTMLSelectElement).options,
      ].map((o) => o.textContent);
      expect(labels).toContain("9000013 (neaktívny)");
    });
  });

  it("zmena zástupcu volá set_deputy a potom znova načíta stav", async () => {
    let deputy: string | null = null;
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary({ managers_without_deputy: deputy ? 0 : 1 })),
      approval_exceptions: () => ok([]),
      set_deputy: (args) => {
        deputy = (args["_deputy"] as string | null) ?? null;
        return ok({ changed: true });
      },
    });
    const { client } = clientOf(() => (deputy ? [{ id: MGR, deputy_id: deputy }] : []));
    render(<ApprovalSettings people={people} rpc={rpc} client={client} />);
    const select = (await screen.findByLabelText("Zástupca vedúceho 9000011")) as HTMLSelectElement;
    fireEvent.change(select, { target: { value: DEP } });
    expect(await screen.findByText("Zástupca bol nastavený.")).toBeTruthy();
    expect(rpc).toHaveBeenCalledWith("set_deputy", { _manager: MGR, _deputy: DEP });
    await waitFor(() =>
      expect((screen.getByLabelText("Zástupca vedúceho 9000011") as HTMLSelectElement).value).toBe(
        DEP,
      ),
    );
    await waitFor(() =>
      expect(screen.getByText(/Vedúci bez zástupcu/).textContent).toContain("0 z 1"),
    );
    fireEvent.change(screen.getByLabelText("Zástupca vedúceho 9000011"), { target: { value: "" } });
    expect(await screen.findByText("Zástupca bol zrušený.")).toBeTruthy();
    expect(rpc).toHaveBeenLastCalledWith("approval_setup_summary", {});
    expect(rpc).toHaveBeenCalledWith("set_deputy", { _manager: MGR, _deputy: null });
  });

  it("chyba pri nastavení zástupcu sa ukáže a zoznam sa obnoví", async () => {
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary()),
      approval_exceptions: () => ok([]),
      set_deputy: () => bad("Zástupca neexistuje alebo je neaktívny"),
    });
    const { client } = clientOf(() => []);
    render(<ApprovalSettings people={people} rpc={rpc} client={client} />);
    fireEvent.change(await screen.findByLabelText("Zástupca vedúceho 9000011"), {
      target: { value: DEP },
    });
    expect((await screen.findByRole("alert")).textContent).toMatch(/neaktívny/);
  });

  it("zapnutie prísneho schvaľovania: najprv potvrdenie s upozorneniami, až potom volanie", async () => {
    let strict = false;
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary({ strict })),
      approval_exceptions: () => ok([]),
      set_strict_approval: (args) => {
        strict = args["_on"] === true;
        return ok({ strict, changed: true });
      },
    });
    const { client } = clientOf(() => []);
    render(<ApprovalSettings people={people} rpc={rpc} client={client} />);
    fireEvent.click(await screen.findByRole("button", { name: /Zapnúť prísne schvaľovanie/ }));
    const dialog = await screen.findByRole("alertdialog");
    expect(within(dialog).getByText(/nikto neschvaľuje vlastnú žiadosť/)).toBeTruthy();
    expect(dialog.textContent).toMatch(/1 zamestnanec nemá vedúceho/);
    expect(dialog.textContent).toMatch(/Čakajúce žiadosti \(3\)/);
    expect(rpc).not.toHaveBeenCalledWith("set_strict_approval", expect.anything());
    fireEvent.click(within(dialog).getByRole("button", { name: "Zapnúť" }));
    expect(await screen.findByText("Prísne schvaľovanie je zapnuté.")).toBeTruthy();
    expect(rpc).toHaveBeenCalledWith("set_strict_approval", { _on: true });
    expect(await screen.findByText(/Prísne schvaľovanie: zapnuté/)).toBeTruthy();
    expect(screen.queryByRole("alertdialog")).toBeNull();
    expect(screen.getByRole("button", { name: /Vypnúť prísne schvaľovanie/ })).toBeTruthy();
  });

  it("zrušenie v okne nič nevolá", async () => {
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary()),
      approval_exceptions: () => ok([]),
    });
    const { client } = clientOf(() => []);
    render(<ApprovalSettings people={people} rpc={rpc} client={client} />);
    fireEvent.click(await screen.findByRole("button", { name: /Zapnúť prísne schvaľovanie/ }));
    fireEvent.click(await screen.findByRole("button", { name: "Zrušiť" }));
    await waitFor(() => expect(screen.queryByRole("alertdialog")).toBeNull());
    expect(rpc).not.toHaveBeenCalledWith("set_strict_approval", expect.anything());
  });

  it("chyba pri zapnutí nechá okno otvorené s textom chyby a dá ju zopakovať", async () => {
    let attempts = 0;
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary()),
      approval_exceptions: () => ok([]),
      set_strict_approval: () => {
        attempts += 1;
        return attempts === 1
          ? bad("Prebieha prenos organizácie (export)")
          : ok({ strict: true, changed: true });
      },
    });
    const { client } = clientOf(() => []);
    render(<ApprovalSettings people={people} rpc={rpc} client={client} />);
    fireEvent.click(await screen.findByRole("button", { name: /Zapnúť prísne schvaľovanie/ }));
    const dialog = await screen.findByRole("alertdialog");
    fireEvent.click(within(dialog).getByRole("button", { name: "Zapnúť" }));
    expect((await within(dialog).findByRole("alert")).textContent).toMatch(/prenáša/);
    fireEvent.click(within(dialog).getByRole("button", { name: /Skúsiť znova: Zapnúť/ }));
    expect(await screen.findByText("Prísne schvaľovanie je zapnuté.")).toBeTruthy();
    expect(attempts).toBe(2);
  });

  it("vypnutie nepýta upozornenia o zamestnancoch bez vedúceho a volá _on = false", async () => {
    let strict = true;
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary({ strict })),
      approval_exceptions: () => ok([]),
      set_strict_approval: (args) => {
        strict = args["_on"] === true;
        return ok({ strict, changed: true });
      },
    });
    const { client } = clientOf(() => []);
    render(<ApprovalSettings people={people} rpc={rpc} client={client} />);
    fireEvent.click(await screen.findByRole("button", { name: /Vypnúť prísne schvaľovanie/ }));
    const dialog = await screen.findByRole("alertdialog");
    expect(dialog.textContent).not.toMatch(/nemá vedúceho/);
    fireEvent.click(within(dialog).getByRole("button", { name: "Vypnúť" }));
    expect(await screen.findByText("Prísne schvaľovanie je vypnuté.")).toBeTruthy();
    expect(rpc).toHaveBeenCalledWith("set_strict_approval", { _on: false });
  });

  it("výber minulého mesiaca načíta záložné rozhodnutia za iné obdobie", async () => {
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary()),
      approval_exceptions: () => ok([]),
    });
    const { client } = clientOf(() => []);
    render(<ApprovalSettings people={people} rpc={rpc} client={client} />);
    expect(await screen.findByText(/Žiadne záložné rozhodnutia v tomto období/)).toBeTruthy();
    const first = rpc.mock.calls.filter((c) => c[0] === "approval_exceptions");
    expect(first).toHaveLength(1);
    fireEvent.change(screen.getByLabelText("Obdobie záložných rozhodnutí"), {
      target: { value: "previous" },
    });
    await waitFor(() =>
      expect(rpc.mock.calls.filter((c) => c[0] === "approval_exceptions")).toHaveLength(2),
    );
    const [a, b] = rpc.mock.calls.filter((c) => c[0] === "approval_exceptions");
    expect((a?.[1] as { _from: string })._from).not.toBe((b?.[1] as { _from: string })._from);
    expect((b?.[1] as { _to: string })._to).toBe((a?.[1] as { _from: string })._from);
  });

  it("bez vedúcich sekcia zástupcov povie, že rola manažér nie je nikomu pridelená", async () => {
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary({ managers: 0 })),
      approval_exceptions: () => ok([]),
    });
    const { client } = clientOf(() => []);
    render(
      <ApprovalSettings
        people={people.map((p) => ({ ...p, roles: ["employee"] }))}
        rpc={rpc}
        client={client}
      />,
    );
    expect(await screen.findByText(/Nikto nemá rolu manažér/)).toBeTruthy();
  });

  it("chyba pri čítaní zástupcov sa ukáže, no prepínač a výpis ostávajú", async () => {
    const rpc = rpcBy({
      approval_setup_summary: () => ok(summary()),
      approval_exceptions: () => ok([]),
    });
    const { client } = clientOf(() => [], { code: "57014", message: "timeout" });
    render(<ApprovalSettings people={people} rpc={rpc} client={client} />);
    expect(await screen.findByText("Zástupcov sa nepodarilo načítať.")).toBeTruthy();
    expect(screen.getByRole("button", { name: /Zapnúť prísne schvaľovanie/ })).toBeTruthy();
    expect(screen.queryByLabelText("Zástupca vedúceho 9000011")).toBeNull();
  });
});
