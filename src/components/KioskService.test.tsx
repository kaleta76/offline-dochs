import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { KioskService, SERVICE_HOLD_MS, ServiceTitle } from "./KioskService";
import { SERVICE_URL, parseServiceReply } from "@/lib/kiosk-service";

const PIN = "482913";
const STAV = {
  siete: ["wlx00 192.168.43.7"],
  internet_cez: "wlx00",
  volny_disk_pct: 71,
  bezi_minut: 125,
  cas_zosuladeny: true,
};
const call = vi.fn();
const answer = (o: unknown) => call.mockResolvedValueOnce({ json: async () => o });

beforeEach(() => {
  call.mockReset();
  vi.stubGlobal("fetch", call);
});
afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

const enterPin = async (pin = PIN) => {
  for (const d of pin) fireEvent.click(screen.getByRole("button", { name: d }));
  await act(async () => fireEvent.click(screen.getByRole("button", { name: "OK" })));
};
const show = () => {
  const onClose = vi.fn();
  const reload = vi.fn();
  render(<KioskService pending={3} serverReachable={false} onClose={onClose} reload={reload} />);
  return { onClose, reload };
};
const click = async (name: string) =>
  act(async () => fireEvent.click(screen.getByRole("button", { name })));

describe("nadpis kiosku", () => {
  it("otvorí servis až po piatich sekundách podržania, krátky dotyk nič nespraví", () => {
    vi.useFakeTimers();
    const onOpen = vi.fn();
    render(<ServiceTitle onOpen={onOpen} />);
    const h = screen.getByRole("heading");
    fireEvent.pointerDown(h);
    act(() => vi.advanceTimersByTime(SERVICE_HOLD_MS - 100));
    fireEvent.pointerUp(h);
    act(() => vi.advanceTimersByTime(SERVICE_HOLD_MS));
    expect(onOpen).not.toHaveBeenCalled();
    fireEvent.pointerDown(h);
    act(() => vi.advanceTimersByTime(SERVICE_HOLD_MS));
    expect(onOpen).toHaveBeenCalledOnce();
  });
});

describe("servisná obrazovka", () => {
  it("po správnom PIN-e ukáže stav a reštartuje počítač až po potvrdení", async () => {
    show();
    answer({ vysledok: "ok", stav: STAV });
    await enterPin();
    expect(screen.getByTestId("service-status")).toHaveTextContent("wlx00 192.168.43.7");
    expect(screen.getByTestId("service-status")).toHaveTextContent("2 h 5 min");
    await click("Reštartovať počítač");
    expect(call).toHaveBeenCalledTimes(1);
    await click("Nie");
    await click("Reštartovať počítač");
    answer({ vysledok: "ok" });
    await click("Áno, reštartovať");
    expect(call.mock.calls[1]![0]).toBe(SERVICE_URL);
    expect(JSON.parse(call.mock.calls[1]![1].body)).toEqual({ pin: PIN, akcia: "pocitac" });
    expect(screen.getByRole("alert")).toHaveTextContent("Počítač sa reštartuje");
  });

  it("nesprávny a zamknutý PIN menu neotvorí a číslice zmaže", async () => {
    show();
    answer({ vysledok: "zly_pin" });
    await enterPin();
    expect(screen.getByRole("alert")).toHaveTextContent("Nesprávny servisný PIN");
    expect(screen.getByLabelText("Zadané číslice")).toHaveTextContent("");
    answer({ vysledok: "zamknute", sekund: 890 });
    await enterPin();
    expect(screen.getByRole("alert")).toHaveTextContent("ešte 15 min");
    expect(screen.queryByRole("button", { name: "Reštartovať počítač" })).toBeNull();
  });

  it("bez služby ponúkne aspoň načítanie stránky", async () => {
    const { reload } = show();
    call.mockRejectedValueOnce(new TypeError("Failed to fetch"));
    await enterPin();
    expect(screen.getByRole("alert")).toHaveTextContent("vypínačom");
    await click("Načítať znova");
    expect(reload).toHaveBeenCalledOnce();
  });

  it("po minúte bez dotyku sa zavrie", () => {
    vi.useFakeTimers();
    const { onClose } = show();
    act(() => vi.advanceTimersByTime(60_000));
    expect(onClose).toHaveBeenCalledOnce();
  });

  it("neznáma odpoveď sa nikdy neberie ako úspech", () => {
    for (const v of [null, [], "ok", {}, { vysledok: "zla_poziadavka" }])
      expect(parseServiceReply(v).kind).toBe("error");
  });
});
