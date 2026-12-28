import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { IDBFactory } from "fake-indexeddb";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn() } }));
import { parseApprovalInfo, parseApprovalList, parseApprovalLogin } from "@/lib/kiosk-api";
import { kioskPunchLabeler } from "@/lib/kiosk-month";
import {
  enqueueKioskPunch,
  listKioskQueue,
  syncKioskQueue,
  refreshStatus,
} from "@/lib/kiosk-queue";
import { APPROVAL_IDLE_MS, KioskApprovals } from "./KioskApprovals";

const KEY = "a".repeat(64);
const FP = "b".repeat(64);
const item = (over: Record<string, unknown> = {}) => ({
  kind: "correction",
  id: "c1",
  sap_id: "9000013",
  code: "WORK",
  direction: "OUT",
  at_time: "2026-12-22T14:00:00Z",
  reason: "Zabudnuté",
  ...over,
});

function server(over: Record<string, (args: Record<string, unknown>) => unknown> = {}) {
  const fns: Record<string, (args: Record<string, unknown>) => unknown> = {
    kiosk_approval_login: () => ({ result: "ok", session: "s1" }),
    kiosk_approval_list: () => ({ result: "ok", total: 1, items: [item()] }),
    kiosk_approval_decide: () => ({ result: "ok" }),
    ...over,
  };
  return vi.fn(async (fn: string, args: Record<string, unknown>) => {
    const data = fns[fn]!(args);
    return data instanceof Error
      ? { data: null, error: { message: data.message, code: null }, status: 0 }
      : { data, error: null, status: 200 };
  });
}

function show(rpc: ReturnType<typeof server>) {
  const onExit = vi.fn();
  render(
    <KioskApprovals
      deviceKey={KEY}
      fp={FP}
      sapId="9000011"
      labelFor={kioskPunchLabeler(null)}
      onBack={vi.fn()}
      onExit={onExit}
      rpc={rpc as never}
    />,
  );
  return { onExit };
}
async function enterPin(pin = "482915") {
  for (const d of pin) fireEvent.click(screen.getByRole("button", { name: d }));
  fireEvent.click(screen.getByRole("button", { name: "OK" }));
  await act(async () => undefined);
}
const calls = (rpc: ReturnType<typeof server>, fn: string) =>
  rpc.mock.calls.filter((c) => c[0] === fn).map((c) => c[1]);

afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

describe("KioskApprovals", () => {
  it("bez PIN-u nenačíta nič a PIN neukáže", async () => {
    const rpc = server();
    show(rpc);
    fireEvent.click(screen.getByRole("button", { name: "4" }));
    expect(screen.getByTestId("approval-pin")).toHaveTextContent("•");
    expect(screen.getByTestId("approval-pin")).not.toHaveTextContent("4");
    expect(screen.getByRole("button", { name: "OK" })).toBeDisabled();
    expect(rpc).not.toHaveBeenCalled();
  });

  it("zlý PIN ukáže hlásenie, vymaže číslice a zoznam nenačíta", async () => {
    const rpc = server({ kiosk_approval_login: () => ({ result: "bad_pin" }) });
    show(rpc);
    await enterPin();
    expect(await screen.findByTestId("approval-notice")).toHaveTextContent(/PIN nesedí/);
    expect(screen.getByTestId("approval-pin")).not.toHaveTextContent("•");
    expect(calls(rpc, "kiosk_approval_list")).toHaveLength(0);
  });

  it("schváli až po potvrdení a pošle kartu, vstupenku a práve vybranú žiadosť", async () => {
    let left = [item(), item({ id: "v1", kind: "void", sap_id: "9000014" })];
    const rpc = server({
      kiosk_approval_list: () => ({ result: "ok", total: left.length, items: left }),
      kiosk_approval_decide: (a) => {
        left = left.filter((i) => i.id !== a["_id"]);
        return { result: "ok" };
      },
    });
    show(rpc);
    await enterPin();
    expect(await screen.findByText("Žiadosti na schválenie: 2")).toBeInTheDocument();
    fireEvent.click(screen.getAllByRole("button", { name: "Schváliť" })[1]!);
    expect(calls(rpc, "kiosk_approval_decide")).toHaveLength(0);
    expect(screen.getByText("9000014")).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Áno, schváliť" }));
    expect(await screen.findByText("Žiadosti na schválenie: 1")).toBeInTheDocument();
    expect(screen.getByTestId("approval-notice")).toHaveTextContent("Žiadosť je schválená.");
    expect(calls(rpc, "kiosk_approval_decide")).toEqual([
      { _key: KEY, _fp: FP, _session: "s1", _kind: "void", _id: "v1", _approve: true },
    ]);
  });

  it("zamietnutie pošle _approve = false; návrat na zoznam nepošle nič", async () => {
    const rpc = server();
    show(rpc);
    await enterPin();
    fireEvent.click(await screen.findByRole("button", { name: "Zamietnuť" }));
    fireEvent.click(screen.getByRole("button", { name: "Späť na zoznam" }));
    expect(calls(rpc, "kiosk_approval_decide")).toHaveLength(0);
    fireEvent.click(screen.getByRole("button", { name: "Zamietnuť" }));
    fireEvent.click(screen.getByRole("button", { name: "Áno, zamietnuť" }));
    await waitFor(() =>
      expect(calls(rpc, "kiosk_approval_decide")[0]).toMatchObject({ _approve: false }),
    );
  });

  it("vypršaná vstupenka vráti na zadanie PIN-u a zoznam zmizne", async () => {
    const rpc = server({ kiosk_approval_decide: () => ({ result: "expired" }) });
    show(rpc);
    await enterPin();
    fireEvent.click(await screen.findByRole("button", { name: "Schváliť" }));
    fireEvent.click(screen.getByRole("button", { name: "Áno, schváliť" }));
    expect(await screen.findByTestId("approval-pin")).toBeInTheDocument();
    expect(screen.getByTestId("approval-notice")).toHaveTextContent(/vypršalo/);
    expect(screen.queryByText("9000013")).toBeNull();
  });

  it("odmietnutie servera aj výpadok spojenia sa ukážu, úspech sa netvrdí", async () => {
    let reply: unknown = { result: "closed_month" };
    const rpc = server({ kiosk_approval_decide: () => reply });
    show(rpc);
    await enterPin();
    for (const [next, text] of [
      [{ result: "closed_month" }, /Mesiac je uzavretý/],
      [new Error("Failed to fetch"), /Spojenie zlyhalo/],
    ] as const) {
      reply = next;
      fireEvent.click(await screen.findByRole("button", { name: "Schváliť" }));
      fireEvent.click(screen.getByRole("button", { name: "Áno, schváliť" }));
      await waitFor(() => expect(screen.getByTestId("approval-notice")).toHaveTextContent(text));
    }
  });

  it("bez dotyku sa obrazovka zatvorí", async () => {
    vi.useFakeTimers();
    const { onExit } = show(server());
    act(() => {
      vi.advanceTimersByTime(APPROVAL_IDLE_MS + 10);
    });
    expect(onExit).toHaveBeenCalledTimes(1);
  });

  it("neplatné odpovede servera sa neprijmú", () => {
    expect(
      parseApprovalInfo({ result: "ok", approver: true, has_pin: true, pending: -1 }),
    ).toBeNull();
    expect(parseApprovalInfo({ result: "not_valid" })).toEqual({
      approver: false,
      hasPin: false,
      pending: 0,
    });
    expect(parseApprovalLogin({ result: "ok" })).toBeNull();
    expect(
      parseApprovalList({ result: "ok", total: 1, items: [item({ kind: "device" })] }),
    ).toBeNull();
  });
});

describe("KioskApprovals: odmietnuté razenia bez vlastníka", () => {
  beforeEach(async () => {
    globalThis.indexedDB = new IDBFactory();
    await refreshStatus();
  });

  it("po PIN-e ukáže len tie, ktoré si zamestnanec nevybaví sám, a zahodí ich po potvrdení", async () => {
    const DAY = 86_400_000;
    const add = (sapId: string | undefined, days: number) =>
      enqueueKioskPunch(
        { fp: FP, ...(sapId ? { sapId } : {}), code: "WORK", direction: "IN" },
        new Date(Date.now() - days * DAY),
      );
    await add(undefined, 1);
    await add("9000003", 20);
    const own = await add("9000004", 1);
    await syncKioskQueue(KEY, async () => ({
      ok: true,
      value: { result: "bad_time", sapId: null },
    }));
    await refreshStatus();
    show(server());
    expect(screen.queryByTestId("rejected-admin")).toBeNull();
    await enterPin();
    expect(await screen.findByTestId("rejected-admin")).toHaveTextContent("kiosku: 2");
    expect(screen.getAllByTestId("rejected-item").map((e) => e.textContent)).toEqual([
      expect.stringContaining("9000003"),
      expect.stringContaining("neznáme"),
    ]);
    expect(screen.queryByRole("button", { name: "Požiadať o doplnenie" })).toBeNull();
    for (let left = 1; left >= 0; left--) {
      fireEvent.click(screen.getAllByRole("button", { name: "Zahodiť" })[0]!);
      fireEvent.click(screen.getByRole("button", { name: "Áno, zahodiť" }));
      await waitFor(() => expect(screen.queryAllByTestId("rejected-item")).toHaveLength(left));
      await waitFor(() => expect(screen.getByRole("button", { name: "Hotovo" })).toBeEnabled());
    }
    expect((await listKioskQueue()).map((i) => i.client_uuid)).toEqual([own.client_uuid]);
  });
});

describe("KioskApprovals: neprítomnosti (0039)", () => {
  const absence = (kind: string, over = {}) =>
    item({
      kind,
      id: "n1",
      code: "SICK",
      reason: "",
      date_from: "2026-12-28",
      date_to: "2026-12-30",
      half_start_min: null,
      half_min: null,
      ...over,
    });

  it("PN sa len berie na vedomie, zamietnuť sa nedá", async () => {
    const rpc = server({
      kiosk_approval_list: () => ({ result: "ok", total: 1, items: [absence("absence_ack")] }),
    });
    show(rpc);
    await enterPin();
    expect(screen.queryByRole("button", { name: "Zamietnuť" })).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Na vedomie" }));
    fireEvent.click(screen.getByRole("button", { name: "Beriem na vedomie" }));
    await act(async () => undefined);
    expect(calls(rpc, "kiosk_approval_decide")).toMatchObject([
      { _kind: "absence_ack", _id: "n1", _approve: true },
    ]);
    expect(screen.getByTestId("approval-notice")).toHaveTextContent("na vedomie");
  });

  it("dovolenka ukáže dni a dá sa zamietnuť", async () => {
    const rpc = server({
      kiosk_approval_list: () => ({
        result: "ok",
        total: 1,
        items: [absence("absence", { code: "LEAVE" })],
      }),
    });
    show(rpc);
    await enterPin();
    expect(screen.getByTestId("approval-items")).toHaveTextContent(/28\. 12\. – .*30\. 12\./);
    fireEvent.click(screen.getByRole("button", { name: "Zamietnuť" }));
    expect(screen.queryByText(/Dôvod/)).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Áno, zamietnuť" }));
    await act(async () => undefined);
    expect(calls(rpc, "kiosk_approval_decide")).toMatchObject([
      { _kind: "absence", _approve: false },
    ]);
  });
});
