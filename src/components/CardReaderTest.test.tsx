import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { BRIDGE_ENABLED_KEY, BRIDGE_PORT_KEY } from "@/lib/card-reader";
import { CardReaderTest } from "./CardReaderTest";

class FakeWebSocket {
  static instances: FakeWebSocket[] = [];
  onopen: ((ev: unknown) => void) | null = null;
  onmessage: ((ev: { data: unknown }) => void) | null = null;
  onclose: ((ev: unknown) => void) | null = null;
  onerror: ((ev: unknown) => void) | null = null;
  closed = false;
  constructor(readonly url: string) {
    FakeWebSocket.instances.push(this);
  }
  close() {
    this.closed = true;
  }
}

const msg = (o: Record<string, unknown>) => JSON.stringify({ v: 1, ...o });
const sock = () => FakeWebSocket.instances[FakeWebSocket.instances.length - 1] as FakeWebSocket;

describe("CardReaderTest (skúška čítačky kariet)", () => {
  beforeEach(() => {
    FakeWebSocket.instances = [];
    localStorage.clear();
    vi.stubGlobal("WebSocket", FakeWebSocket);
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.useRealTimers();
  });

  it("nič nepripája, kým používateľ neklikne (prehliadač by inak pýtal povolenie bez kliknutia)", () => {
    render(<CardReaderTest />);
    expect(FakeWebSocket.instances).toHaveLength(0);
    expect(screen.getByRole("status").textContent).toContain("Nepripojené");
  });

  it("po kliknutí sa pripojí na slučku a zapamätá si port aj zapnutie", () => {
    render(<CardReaderTest />);
    fireEvent.click(screen.getByRole("button", { name: "Pripojiť k mostu" }));
    expect(sock().url).toBe("ws://127.0.0.1:8765/");
    expect(localStorage.getItem(BRIDGE_PORT_KEY)).toBe("8765");
    expect(localStorage.getItem(BRIDGE_ENABLED_KEY)).toBe("1");
    expect(screen.getByRole("status").textContent).toContain("Pripájam");
  });

  it("ukáže čítačku a číslo priloženej karty po bajtoch", () => {
    render(<CardReaderTest />);
    fireEvent.click(screen.getByRole("button", { name: "Pripojiť k mostu" }));
    const s = sock();
    act(() => s.onopen?.({}));
    act(() =>
      s.onmessage?.({ data: msg({ type: "hello", bridge: "citacka-most", version: "0.1.0" }) }),
    );
    act(() =>
      s.onmessage?.({
        data: msg({ type: "status", readers: ["Trust Ceto Contactless 0"], card: false }),
      }),
    );
    expect(screen.getByRole("status").textContent).toContain("Pripojené k mostu (verzia 0.1.0)");
    expect(screen.getByText("Trust Ceto Contactless 0")).toBeTruthy();
    expect(screen.getByText("Priložte kartu")).toBeTruthy();
    act(() =>
      s.onmessage?.({
        data: msg({ type: "card", uid: "04A1B2C3", reader: "Trust Ceto Contactless 0" }),
      }),
    );
    expect(screen.getByTestId("card-uid").textContent).toBe("04:A1:B2:C3");
    expect(screen.getByText("Karta je priložená")).toBeTruthy();
    act(() => s.onmessage?.({ data: msg({ type: "removed" }) }));
    expect(screen.getByText("Priložte kartu")).toBeTruthy();
    expect(screen.getByTestId("card-uid").textContent).toBe("04:A1:B2:C3");
  });

  it("hlásenie mosta (napr. nebeží služba kariet) sa ukáže ako upozornenie", () => {
    render(<CardReaderTest />);
    fireEvent.click(screen.getByRole("button", { name: "Pripojiť k mostu" }));
    const s = sock();
    act(() => s.onopen?.({}));
    act(() => s.onmessage?.({ data: msg({ type: "error", message: "Služba kariet nebeží" }) }));
    expect(screen.getByRole("alert").textContent).toContain("Služba kariet nebeží");
  });

  it("neplatný port sa neprijme a nič sa nepripojí", () => {
    render(<CardReaderTest />);
    fireEvent.change(screen.getByLabelText("Port mosta"), { target: { value: "80" } });
    fireEvent.click(screen.getByRole("button", { name: "Pripojiť k mostu" }));
    expect(screen.getByRole("alert").textContent).toContain("1024 do 65535");
    expect(FakeWebSocket.instances).toHaveLength(0);
    expect(localStorage.getItem(BRIDGE_ENABLED_KEY)).toBeNull();
  });

  it("Odpojiť zavrie spojenie a vypne samočinné pripájanie", () => {
    render(<CardReaderTest />);
    fireEvent.click(screen.getByRole("button", { name: "Pripojiť k mostu" }));
    const s = sock();
    act(() => s.onopen?.({}));
    fireEvent.click(screen.getByRole("button", { name: "Odpojiť" }));
    expect(s.closed).toBe(true);
    expect(localStorage.getItem(BRIDGE_ENABLED_KEY)).toBeNull();
    expect(screen.getByRole("status").textContent).toContain("Nepripojené");
  });

  it("pri výpadku mosta ukáže návod, ako ho spustiť", () => {
    render(<CardReaderTest />);
    fireEvent.click(screen.getByRole("button", { name: "Pripojiť k mostu" }));
    act(() => sock().onclose?.({}));
    expect(screen.getByText(/citacka-most\.ps1/)).toBeTruthy();
    expect(screen.getByRole("status").textContent).toContain("skúšam znova");
  });

  it("po obnovení stránky sa samo nepripojí bez povolenia prehliadača, ani keď to bolo zapnuté", async () => {
    localStorage.setItem(BRIDGE_ENABLED_KEY, "1");
    vi.stubGlobal("navigator", {
      ...navigator,
      permissions: { query: vi.fn().mockResolvedValue({ state: "prompt" }) },
    });
    render(<CardReaderTest />);
    await act(async () => {
      await Promise.resolve();
    });
    expect(FakeWebSocket.instances).toHaveLength(0);
  });

  it("po obnovení stránky sa samo pripojí, ak to bolo zapnuté a prehliadač spojenie už povolil", async () => {
    localStorage.setItem(BRIDGE_ENABLED_KEY, "1");
    localStorage.setItem(BRIDGE_PORT_KEY, "9100");
    vi.stubGlobal("navigator", {
      ...navigator,
      permissions: { query: vi.fn().mockResolvedValue({ state: "granted" }) },
    });
    render(<CardReaderTest />);
    await waitFor(() => expect(FakeWebSocket.instances).toHaveLength(1));
    expect(sock().url).toBe("ws://127.0.0.1:9100/");
  });

  it("pri odchode zo stránky sa spojenie zavrie", () => {
    const { unmount } = render(<CardReaderTest />);
    fireEvent.click(screen.getByRole("button", { name: "Pripojiť k mostu" }));
    const s = sock();
    unmount();
    expect(s.closed).toBe(true);
  });
});
