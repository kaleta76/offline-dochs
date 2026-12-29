import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
const m = vi.hoisted(() => ({
  calls: [] as Record<string, unknown>[],
  result: {} as Record<string, unknown>,
}));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    rpc: async (_fn: string, args: Record<string, unknown>) => {
      m.calls.push(args);
      return {
        data: { ...m.result, status: args["_dry_run"] ? "preview" : "imported" },
        error: null,
      };
    },
  },
}));
import { HrDataImport } from "./HrDataImport";

const pick = (text: string) => {
  render(
    <QueryClientProvider client={new QueryClient()}>
      <HrDataImport />
    </QueryClientProvider>,
  );
  const file = new File([text], "dochs_closures.json");
  Object.defineProperty(file, "text", { value: async () => text });
  fireEvent.change(screen.getByLabelText(/Súbor údajov z HR/), { target: { files: [file] } });
};
beforeEach(() => {
  m.calls = [];
  m.result = {
    version: "2026.12.01.0800",
    closed: 3,
    reopened: 0,
    closures_unchanged: 0,
    outside: 2,
    absences: {
      from: "2026-11",
      to: "2026-12",
      older: false,
      new: 4,
      changed: 0,
      removed: 1,
      total: 4,
    },
    unknown_count: 1,
    unknown: ["9000098"],
  };
});
afterEach(cleanup);
const accept = () => screen.getByRole("button", { name: "Prijať údaje" });

describe("HrDataImport", () => {
  it("výber ukáže len náhľad, zapíše sa až po prijatí a pripomenie zmazanie", async () => {
    pick('{"closures_version":"2026.12.01.0800"}');
    await waitFor(() => expect(screen.getByTestId("hr-result")).toHaveTextContent("čo sa zmení"));
    expect(screen.getByTestId("hr-result")).toHaveTextContent("9000098");
    expect(m.calls.map((c) => c["_dry_run"])).toEqual([true]);
    fireEvent.click(accept());
    await waitFor(() => expect(screen.getByTestId("hr-result")).toHaveTextContent("sú prijaté"));
    expect(m.calls.map((c) => c["_dry_run"])).toEqual([true, false]);
    expect(screen.getByTestId("hr-result")).toHaveTextContent("zmažte");
    expect(accept()).toBeDisabled();
  });
  it("súbor bez zmien sa nedá prijať a starší je vysvetlený", async () => {
    m.result = {
      ...m.result,
      closed: 0,
      closures_unchanged: 3,
      absences: {
        from: "2026-11",
        to: "2026-12",
        older: true,
        new: 0,
        changed: 0,
        removed: 0,
        total: 4,
      },
    };
    pick('{"closures_version":"2026.12.01.0800"}');
    await waitFor(() => expect(screen.getByTestId("hr-result")).toHaveTextContent("nič nové"));
    expect(screen.getByTestId("hr-result")).toHaveTextContent("z novšieho súboru");
    expect(accept()).toBeDisabled();
  });
  it("súbor, ktorý prináša len razenia z klienta, sa dá prijať", async () => {
    m.result = {
      ...m.result,
      closed: 0,
      outside: 0,
      absences: null,
      client_punches: {
        from: "2026-12",
        to: "2026-12",
        older: false,
        new: 12,
        removed: 1,
        total: 40,
      },
    };
    pick('{"closures_version":"2026.12.01.0800"}');
    await waitFor(() => expect(screen.getByTestId("hr-result")).toHaveTextContent("nové 12"));
    expect(accept()).toBeEnabled();
  });
  it.each([
    [false, true, "príkazom na nadčas"],
    [true, false, "Príkazy na nadčas sa nepreberú"],
  ])("príkazy na nadčas bez zmien: starší %s, prijať sa dá %s", async (older, fresh, text) => {
    m.result = {
      ...m.result,
      closed: 0,
      outside: 0,
      absences: null,
      overtime_orders: {
        from: "2026-12",
        to: "2026-12",
        older,
        fresh,
        new: 0,
        removed: 0,
        total: 3,
      },
    };
    pick('{"closures_version":"2026.12.01.0800"}');
    await waitFor(() => expect(screen.getByTestId("hr-result")).toHaveTextContent(text));
    if (fresh) expect(accept()).toBeEnabled();
    else expect(accept()).toBeDisabled();
  });
  it("iný súbor sa do databázy ani nepošle", async () => {
    pick('{"config_version":"x"}');
    expect(await screen.findByRole("alert")).toHaveTextContent("nie je súbor údajov z HR");
    expect(m.calls).toEqual([]);
  });
});
