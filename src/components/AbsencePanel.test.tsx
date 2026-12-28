import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// Všetky hodnoty sú vymyslené.
const ME = "00000000-0000-4000-8000-0000000000e1";
const m = vi.hoisted(() => ({
  calls: [] as [string, Record<string, unknown>][],
  rows: [] as unknown[],
  types: [] as unknown[] | null,
  answer: { result: "ok" } as Record<string, unknown>,
}));
vi.mock("@/integrations/supabase/client", () => {
  const q: Record<string, unknown> = {
    then: (ok: (v: unknown) => unknown) => Promise.resolve({ data: m.rows, error: null }).then(ok),
  };
  for (const f of ["select", "eq", "neq", "gte", "order", "limit"]) q[f] = () => q;
  return {
    supabase: {
      from: () => q,
      rpc: async (fn: string, args: Record<string, unknown>) => {
        m.calls.push([fn, args]);
        if (fn === "absence_options")
          return m.types
            ? { data: m.types, error: null }
            : { data: null, error: { code: "PGRST202", message: "" } };
        if (fn === "absence_preview")
          return {
            data: { result: "ok", days: 5, fund_min: 450, total_min: 2250, with_punches: 1 },
            error: null,
          };
        return { data: m.answer, error: null };
      },
    },
  };
});
import { AbsencePanel } from "./AbsencePanel";

const show = (self = true) =>
  render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <AbsencePanel userId={ME} self={self} />
    </QueryClientProvider>,
  );
const sent = (fn: string) => m.calls.filter(([f]) => f === fn).map(([, a]) => a);
const set = (label: string, value: string) =>
  fireEvent.change(screen.getByLabelText(label), { target: { value } });
const sick = {
  id: "s1",
  user_id: ME,
  code: "SICK",
  date_from: "2027-01-04",
  date_to: "2027-01-08",
  half_start_min: null,
  half_min: null,
  needs_approval: false,
  status: "approved",
  cancel_from: null,
  ack_at: null,
};

beforeEach(() => {
  m.calls = [];
  m.rows = [];
  m.answer = { result: "ok" };
  m.types = [
    { code: "LEAVE", label: "Dovolenka", needs_approval: true },
    { code: "SICK", label: "Nemoc", needs_approval: false },
  ];
});
afterEach(cleanup);

describe("AbsencePanel", () => {
  it("bez migrácie 0039 sa neukáže nič", async () => {
    m.types = null;
    show();
    await waitFor(() => expect(sent("absence_options")).toHaveLength(1));
    expect(screen.queryByTestId("absence-panel")).toBeNull();
  });

  it("dovolenka od – do: počet dní, upozornenie na razenie a odoslanie", async () => {
    show();
    await screen.findByTestId("absence-panel");
    set("Prvý deň", "2027-01-04");
    set("Posledný deň", "2027-01-08");
    await waitFor(() =>
      expect(screen.getByTestId("absence-preview")).toHaveTextContent("5 pracovných dní"),
    );
    expect(screen.getByTestId("absence-preview")).toHaveTextContent("už je razenie");
    fireEvent.click(screen.getByRole("button", { name: "Požiadať" }));
    expect(await screen.findByRole("status")).toHaveTextContent("Schváli ju vedúci");
    expect(sent("absence_request")).toEqual([
      { _code: "LEAVE", _from: "2027-01-04", _to: "2027-01-08", _half_start: null, _user: null },
    ]);
  });

  it("pol dňa: jeden deň a začiatok v minútach", async () => {
    show();
    await screen.findByTestId("absence-panel");
    set("Prvý deň", "2027-01-04");
    fireEvent.click(screen.getByLabelText("Len pol dňa"));
    set("Od hodiny", "11:45");
    fireEvent.click(screen.getByRole("button", { name: "Požiadať" }));
    await waitFor(() =>
      expect(sent("absence_request")).toEqual([
        { _code: "LEAVE", _from: "2027-01-04", _to: "2027-01-04", _half_start: 705, _user: null },
      ]),
    );
  });

  it("odmietnutie servera sa ukáže ako chyba", async () => {
    m.answer = { result: "overlap" };
    show();
    await screen.findByTestId("absence-panel");
    set("Prvý deň", "2027-01-04");
    fireEvent.click(screen.getByRole("button", { name: "Požiadať" }));
    expect(await screen.findByRole("alert")).toHaveTextContent("už neprítomnosť máte");
  });

  it("PN: skoršia koncová dátum skráti, neskoršia predĺži", async () => {
    m.rows = [sick];
    show();
    fireEvent.click(await screen.findByRole("button", { name: "Zmeniť koniec" }));
    set("Nový posledný deň", "2027-01-06");
    fireEvent.click(screen.getByRole("button", { name: "Uložiť" }));
    await waitFor(() =>
      expect(sent("absence_cancel")).toEqual([{ _id: "s1", _from: "2027-01-07" }]),
    );
    fireEvent.click(await screen.findByRole("button", { name: "Zmeniť koniec" }));
    set("Nový posledný deň", "2027-01-12");
    await waitFor(() => expect(screen.getByRole("button", { name: "Uložiť" })).toBeEnabled());
    fireEvent.click(screen.getByRole("button", { name: "Uložiť" }));
    await waitFor(() => expect(sent("absence_extend")).toEqual([{ _id: "s1", _to: "2027-01-12" }]));
  });

  it("vedúci zapisuje za zamestnanca: volania nesú jeho id", async () => {
    m.types = [{ code: "SICK", label: "Nemoc", needs_approval: false }];
    show(false);
    await screen.findByTestId("absence-panel");
    set("Prvý deň", "2027-01-04");
    fireEvent.click(screen.getByRole("button", { name: "Zapísať" }));
    await waitFor(() => expect(sent("absence_request")[0]).toMatchObject({ _user: ME }));
    expect(sent("absence_options")).toEqual([{ _user: ME }]);
  });
});
