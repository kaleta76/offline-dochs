import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import ExcelJS from "exceljs";

const m = vi.hoisted(() => ({
  owned: false,
  codesError: null as { message: string } | null,
  blob: null as Blob | null,
  exempt: [] as { id: string; from: string; to: string | null }[],
}));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    rpc: async () => ({ data: m.exempt, error: null }),
    from: () => ({
      select: () => ({
        order: async () => ({
          data: [
            { code: "WORK", sap_code: "1000", name: "Práca" },
            { code: "PRER3", sap_code: "PRER3", name: "PRER3" },
          ],
          error: m.codesError,
        }),
      }),
    }),
  },
}));
vi.mock("@/lib/month", async (o) => ({
  ...(await o<typeof import("@/lib/month")>()),
  loadMonth: async (id: string) => ({
    byCode: id === "a" ? { WORK: 510, PRER3: 360 } : {},
    hrClosed: false,
    closedAt: null,
  }),
}));
vi.mock("@/lib/settings-model", async (o) => ({
  ...(await o<typeof import("@/lib/settings-model")>()),
  loadSettingsForMonth: async () => ({
    ownedByAccess: m.owned,
    config: {
      interruptions: [{ code: 3, name: "Nadčas", calc: "COUNTED" }],
      terminal_code_map: [{ code: "PRER3", interruption: 3 }],
    },
  }),
}));
import { HoursExport } from "./HoursExport";

const show = (sap = "9000062") =>
  render(
    <QueryClientProvider client={new QueryClient()}>
      <HoursExport
        people={[
          { id: "a", sap_id: sap, department: "S1" },
          { id: "b", sap_id: "9000063" },
        ]}
        loading={false}
        failed={false}
        organizationId="org"
      />
    </QueryClientProvider>,
  );
const click = () => fireEvent.click(screen.getByRole("button", { name: "Stiahnuť .xlsx" }));

beforeEach(() => {
  m.owned = false;
  m.codesError = null;
  m.blob = null;
  m.exempt = [];
  URL.createObjectURL = (b) => {
    m.blob = b as Blob;
    return "blob:x";
  };
  URL.revokeObjectURL = () => undefined;
  vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => undefined);
});
afterEach(() => {
  cleanup();
  vi.restoreAllMocks();
});

describe("Hodiny za mesiac (.xlsx)", () => {
  it("nadčas je samostatný riadok s názvom z nastavení", async () => {
    show();
    click();
    await waitFor(() => expect(m.blob).not.toBeNull());
    const bytes = await new Promise<ArrayBuffer>((done) => {
      const r = new FileReader();
      r.onload = () => done(r.result as ArrayBuffer);
      r.readAsArrayBuffer(m.blob!);
    });
    const wb = new ExcelJS.Workbook();
    await wb.xlsx.load(bytes);
    const rows = wb.worksheets[0]!.getSheetValues().slice(1) as unknown[][];
    expect(rows.map((r) => r.slice(1))).toEqual([
      ["Osobné číslo", "Stredisko", "Kód", "Názov", "Hodiny", "Uzavreté"],
      ["9000062", "S1", "1000", "Práca", 8.5, "NIE"],
      ["9000062", "S1", "PRER3", "Nadčas", 6, "NIE"],
    ]);
  });
  it("mesiac z HR upozorní, že záväzné sú čísla v Accesse", async () => {
    m.owned = true;
    show();
    expect(await screen.findByText(/Záväzné sú čísla v HR Accesse/)).toBeTruthy();
  });
  it("kto neeviduje dochádzku, v súbore nie je a jeho číslo sa nekontroluje", async () => {
    m.exempt = [{ id: "a", from: "2020-01-01", to: null }];
    show("");
    click();
    await waitFor(() => expect(m.blob).not.toBeNull());
    const bytes = await new Promise<ArrayBuffer>((done) => {
      const r = new FileReader();
      r.onload = () => done(r.result as ArrayBuffer);
      r.readAsArrayBuffer(m.blob!);
    });
    const wb = new ExcelJS.Workbook();
    await wb.xlsx.load(bytes);
    expect(wb.worksheets[0]?.rowCount).toBe(1);
  });

  it("bez osobného čísla alebo číselníka súbor nevznikne", async () => {
    show("");
    click();
    expect((await screen.findByRole("alert")).textContent).toContain("osobné čísla");
    cleanup();
    m.codesError = { message: "x" };
    show();
    click();
    expect((await screen.findByRole("alert")).textContent).toContain("nepodarilo načítať");
    expect(m.blob).toBeNull();
  });
});
