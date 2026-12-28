import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn(), from: vi.fn() } }));
import { KIOSK_MONTH_IDLE_MS, kioskPunchLabeler } from "@/lib/kiosk-month";
import { KioskAbsence } from "./KioskAbsence";

// Všetky hodnoty sú vymyslené.
const KEY = "ab".repeat(32);
const FP = "11".repeat(32);
const NOW = new Date(2026, 11, 28, 14, 0);
const leave = {
  id: "l1",
  code: "LEAVE",
  from: "2026-12-29",
  to: "2027-01-05",
  half_start_min: null,
  half_min: null,
  needs_approval: true,
  status: "approved",
  cancel_from: null,
};

function show(over: Record<string, unknown> = {}) {
  const ops: Record<string, unknown> = {
    info: {
      result: "ok",
      types: [
        { code: "LEAVE", label: "Dovolenka", needs_approval: true },
        { code: "SICK", label: "Nemoc", needs_approval: false },
      ],
      items: [],
    },
    preview: { result: "ok", days: 3, fund_min: 450, total_min: 1350, with_punches: 0 },
    request: { result: "ok" },
    cancel: { result: "waiting" },
    extend: { result: "ok" },
    ...over,
  };
  const rpc = vi.fn(async (_fn: string, args: Record<string, unknown>) => {
    const data = ops[args["_op"] as string];
    return data instanceof Error
      ? { data: null, error: { message: data.message, code: data.name }, status: 404 }
      : { data, error: null, status: 200 };
  });
  const onExit = vi.fn();
  render(
    <KioskAbsence
      deviceKey={KEY}
      identity={{ fp: FP }}
      sapId="9000001"
      onBack={vi.fn()}
      onExit={onExit}
      rpc={rpc as never}
      now={() => NOW}
      labelFor={kioskPunchLabeler(null)}
    />,
  );
  const sent = (op: string) =>
    rpc.mock.calls.filter(([, a]) => a["_op"] === op).map(([, a]) => a["_p"]);
  return { rpc, sent, onExit };
}
const settle = () => act(async () => undefined);
const tap = async (name: string | RegExp) => {
  fireEvent.click(screen.getByRole("button", { name }));
  await settle();
};
const state = () => screen.getByTestId("absence").dataset["state"];
afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

describe("KioskAbsence", () => {
  it("dovolenka cez viac dní aj koniec roka", async () => {
    const { rpc, sent } = show();
    await settle();
    await tap("Nová neprítomnosť");
    await tap(/Dovolenka/);
    await tap(/29\. 12\./);
    await tap("Viac dní");
    expect(screen.getByRole("button", { name: /28\. 12\./ })).toBeDisabled();
    await tap("Nasledujúci mesiac");
    await tap(/ 5\. 1\./);
    expect(screen.getByTestId("absence-summary")).toHaveTextContent("3 pracovné dni");
    await tap("Odoslať");
    expect(sent("request")).toEqual([
      { code: "LEAVE", from: "2026-12-29", to: "2027-01-05", half_start: null },
    ]);
    expect(rpc.mock.calls[0]).toEqual([
      "kiosk_absence",
      { _key: KEY, _fp: FP, _login_id: null, _op: "info", _p: {} },
    ]);
    expect(screen.getByTestId("absence-result")).toHaveTextContent("Schváli ju vedúci");
  });

  it("pol dňa PN: začiatok z klávesnice, koniec dopočítaný", async () => {
    const { sent } = show();
    await settle();
    await tap("Nová neprítomnosť");
    await tap(/Nemoc/);
    await tap(/28\. 12\./);
    await tap("Pol dňa");
    for (const d of "1145") await tap(d);
    await tap("OK");
    expect(screen.getByTestId("absence-summary")).toHaveTextContent("11:45 – 15:30");
    await tap("Zapísať");
    expect(sent("request")).toEqual([
      { code: "SICK", from: "2026-12-28", to: "2026-12-28", half_start: 705 },
    ]);
  });

  it("schválenú dovolenku možno len skrátiť a rozhodne vedúci", async () => {
    const info = {
      result: "ok",
      types: [{ code: "LEAVE", label: "Dovolenka", needs_approval: true }],
      items: [leave],
    };
    const { sent } = show({ info });
    await settle();
    await tap("Zmeniť koniec");
    expect(screen.getByRole("button", { name: / 5\. 1\./ })).toBeDisabled();
    await tap("Predchádzajúci mesiac");
    await tap(/30\. 12\./);
    await tap("Áno, skrátiť");
    expect(sent("cancel")).toEqual([{ id: "l1", from: "2026-12-31" }]);
    expect(screen.getByTestId("absence-result")).toHaveTextContent("Kým ju vedúci neschváli");
  });

  it("deň bez pracovného dňa sa nedá odoslať", async () => {
    show({ preview: { result: "ok", days: 0, fund_min: 0, total_min: 0, with_punches: 0 } });
    await settle();
    await tap("Nová neprítomnosť");
    await tap(/Dovolenka/);
    await tap(/31\. 12\./);
    await tap("Len tento deň");
    expect(screen.getByRole("button", { name: "Odoslať" })).toBeDisabled();
  });

  it("server bez migrácie 0039 a neplatná karta", async () => {
    const missing = Object.assign(new Error("Could not find the function"), { name: "PGRST202" });
    show({ info: missing });
    await settle();
    expect(screen.getByTestId("absence-error")).toHaveTextContent("ešte nie je na serveri");
    cleanup();
    show({ info: { result: "not_valid" } });
    await settle();
    expect(screen.getByTestId("absence-error")).toHaveTextContent("vypršalo");
    expect(screen.queryByRole("button", { name: "Nová neprítomnosť" })).toBeNull();
  });

  it("bez dotyku sa obrazovka zatvorí", async () => {
    vi.useFakeTimers();
    const { onExit } = show();
    await settle();
    await tap("Nová neprítomnosť");
    act(() => void vi.advanceTimersByTime(KIOSK_MONTH_IDLE_MS + 10));
    expect(onExit).toHaveBeenCalled();
    expect(state()).toBe("type");
  });
});
