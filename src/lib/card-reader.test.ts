import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import {
  BRIDGE_DEFAULT_PORT,
  CardReaderClient,
  MAX_CARD_HISTORY,
  SILENCE_LIMIT_MS,
  bridgeUrl,
  formatUid,
  parseBridgeMessage,
  parsePort,
  type ReaderSnapshot,
  type SocketLike,
} from "./card-reader";

const msg = (o: Record<string, unknown>) => JSON.stringify({ v: 1, ...o });

describe("parseBridgeMessage (overenie správ od mosta)", () => {
  it("prijme správu o karte s UID a ATR", () => {
    expect(
      parseBridgeMessage(
        msg({
          type: "card",
          uid: "04A1B2C3",
          atr: "3B8F8001804F0CA0000003060300010000000068",
          reader: "Trust Ceto 0",
        }),
      ),
    ).toEqual({
      type: "card",
      uid: "04A1B2C3",
      atr: "3B8F8001804F0CA0000003060300010000000068",
      reader: "Trust Ceto 0",
    });
  });

  it("UID má 4, 7 alebo 10 bajtov a len veľké hexadecimálne číslice", () => {
    for (const uid of ["04A1B2C3", "04A1B2C3D4E5F6", "04A1B2C3D4E5F6A7B8C9"]) {
      expect(parseBridgeMessage(msg({ type: "card", uid }))?.type).toBe("card");
    }
    for (const uid of [
      "",
      "04A1B2",
      "04a1b2c3",
      "04A1B2C3D4",
      "04A1B2C3D4E5F6A7B8C9D0",
      "ZZ11AA22",
      12345678,
      null,
    ]) {
      expect(parseBridgeMessage(msg({ type: "card", uid }))).toBeNull();
    }
  });

  it("neplatný ATR sa zahodí, karta ostane", () => {
    expect(
      parseBridgeMessage(msg({ type: "card", uid: "04A1B2C3", atr: "nie hex" })),
    ).toMatchObject({ atr: null });
  });

  it("zahodí cudziu verziu protokolu, neplatný JSON, polia a príliš dlhý text", () => {
    expect(parseBridgeMessage(JSON.stringify({ v: 2, type: "ping" }))).toBeNull();
    expect(parseBridgeMessage(JSON.stringify({ type: "ping" }))).toBeNull();
    expect(parseBridgeMessage("{nie json")).toBeNull();
    expect(parseBridgeMessage("[]")).toBeNull();
    expect(parseBridgeMessage("null")).toBeNull();
    expect(parseBridgeMessage(new ArrayBuffer(4))).toBeNull();
    expect(parseBridgeMessage(msg({ type: "error", message: "x".repeat(3000) }))).toBeNull();
    expect(parseBridgeMessage(msg({ type: "neznama" }))).toBeNull();
  });

  it("stav: zoznam čítačiek sa orezá, vyčistí a vyžaduje boolean", () => {
    const readers = Array.from({ length: 12 }, (_, i) => `Čítačka ${i}`);
    const parsed = parseBridgeMessage(
      msg({ type: "status", readers: [...readers, 5, ""], card: false }),
    );
    expect(parsed).toMatchObject({ type: "status", card: false });
    expect(parsed?.type === "status" && parsed.readers).toHaveLength(8);
    expect(parseBridgeMessage(msg({ type: "status", readers: "x", card: false }))).toBeNull();
    expect(parseBridgeMessage(msg({ type: "status", readers: [], card: "áno" }))).toBeNull();
  });

  it("riadiace znaky v texte sa nahradia medzerou", () => {
    expect(
      parseBridgeMessage(msg({ type: "error", message: "Služba\nkariet\u0000nebeží" })),
    ).toEqual({ type: "error", message: "Služba kariet nebeží" });
  });

  it("hello, removed a ping", () => {
    expect(
      parseBridgeMessage(msg({ type: "hello", bridge: "citacka-most", version: "0.1.0" })),
    ).toEqual({ type: "hello", bridge: "citacka-most", version: "0.1.0" });
    expect(parseBridgeMessage(msg({ type: "hello", bridge: "citacka-most" }))).toBeNull();
    expect(parseBridgeMessage(msg({ type: "removed" }))).toEqual({ type: "removed" });
    expect(parseBridgeMessage(msg({ type: "ping" }))).toEqual({ type: "ping" });
  });
});

describe("správy presne v tvare, v akom ich skladá most (tools/citacka/citacka-most.ps1)", () => {
  // Skript skladá JSON ručne zreťazením textov; tieto reťazce sú jeho výstup bez medzier, rovnako ako ho posiela po sieti.
  it("hello, ping, removed", () => {
    expect(
      parseBridgeMessage('{"v":1,"type":"hello","bridge":"citacka-most","version":"0.1.0"}'),
    ).toEqual({ type: "hello", bridge: "citacka-most", version: "0.1.0" });
    expect(parseBridgeMessage('{"v":1,"type":"ping"}')).toEqual({ type: "ping" });
    expect(parseBridgeMessage('{"v":1,"type":"removed"}')).toEqual({ type: "removed" });
  });

  it("status bez čítačky, s jednou a s dvoma", () => {
    expect(parseBridgeMessage('{"v":1,"type":"status","readers":[],"card":false}')).toEqual({
      type: "status",
      readers: [],
      card: false,
    });
    expect(
      parseBridgeMessage(
        '{"v":1,"type":"status","readers":["Trust Ceto Contactless 0"],"card":true}',
      ),
    ).toEqual({
      type: "status",
      readers: ["Trust Ceto Contactless 0"],
      card: true,
    });
    expect(
      parseBridgeMessage('{"v":1,"type":"status","readers":["A","B"],"card":false}'),
    ).toMatchObject({ readers: ["A", "B"] });
  });

  it("karta s ATR aj bez ATR, názov čítačky s diakritikou a úvodzovkami", () => {
    expect(
      parseBridgeMessage(
        '{"v":1,"type":"card","uid":"04A1B2C3D4E5F6","atr":"3B8F8001804F0CA0000003060300010000000068","reader":"Simulovaná čítačka"}',
      ),
    ).toEqual({
      type: "card",
      uid: "04A1B2C3D4E5F6",
      atr: "3B8F8001804F0CA0000003060300010000000068",
      reader: "Simulovaná čítačka",
    });
    expect(
      parseBridgeMessage('{"v":1,"type":"card","uid":"08123401","reader":"Čítačka \\"X\\""}'),
    ).toEqual({ type: "card", uid: "08123401", atr: null, reader: 'Čítačka "X"' });
  });

  it("chyba s diakritikou a escapovaným riadiacim znakom (\\u000a)", () => {
    expect(
      parseBridgeMessage(
        '{"v":1,"type":"error","message":"Kartu sa nepodarilo prečítať: SW 6A81"}',
      ),
    ).toEqual({ type: "error", message: "Kartu sa nepodarilo prečítať: SW 6A81" });
    expect(parseBridgeMessage('{"v":1,"type":"error","message":"riadok\\u000adruhý"}')).toEqual({
      type: "error",
      message: "riadok druhý",
    });
  });
});

describe("pomocné funkcie", () => {
  it("formatUid oddelí bajty dvojbodkou", () => {
    expect(formatUid("04A1B2C3")).toBe("04:A1:B2:C3");
    expect(formatUid("04A1B2C3D4E5F6")).toBe("04:A1:B2:C3:D4:E5:F6");
  });

  it("parsePort prijme len porty 1024 až 65535", () => {
    expect(parsePort("8765")).toBe(8765);
    expect(parsePort(" 8765 ")).toBe(8765);
    expect(parsePort(BRIDGE_DEFAULT_PORT)).toBe(8765);
    for (const bad of ["80", "1023", "65536", "abc", "", "87.65", "-8765", null, undefined, 8765.5])
      expect(parsePort(bad)).toBeNull();
  });

  it("adresa mosta je vždy slučka 127.0.0.1", () => {
    expect(bridgeUrl(8765)).toBe("ws://127.0.0.1:8765/");
  });
});

class FakeSocket implements SocketLike {
  onopen: ((ev: unknown) => void) | null = null;
  onmessage: ((ev: { data: unknown }) => void) | null = null;
  onclose: ((ev: unknown) => void) | null = null;
  onerror: ((ev: unknown) => void) | null = null;
  closed = false;
  constructor(readonly url: string) {}
  close() {
    this.closed = true;
  }
  open() {
    this.onopen?.({});
  }
  send(data: unknown) {
    this.onmessage?.({ data });
  }
  drop() {
    this.onclose?.({});
  }
}

describe("CardReaderClient", () => {
  let sockets: FakeSocket[];
  let snapshots: ReaderSnapshot[];
  let client: CardReaderClient;
  let clock: number;

  beforeEach(() => {
    vi.useFakeTimers();
    sockets = [];
    snapshots = [];
    clock = 1_000;
    client = new CardReaderClient({
      port: 8765,
      onChange: (s) => snapshots.push(s),
      createSocket: (url) => {
        const s = new FakeSocket(url);
        sockets.push(s);
        return s;
      },
      now: () => clock,
    });
  });
  afterEach(() => {
    client.disconnect();
    vi.useRealTimers();
  });

  const last = () => snapshots[snapshots.length - 1] as ReaderSnapshot;

  it("pripojí sa len na slučku a po otvorení je „pripojené“", () => {
    client.connect();
    expect(sockets[0]?.url).toBe("ws://127.0.0.1:8765/");
    expect(last().connection).toBe("connecting");
    sockets[0]?.open();
    expect(last().connection).toBe("connected");
  });

  it("zobrazí čítačky, kartu a jej odloženie", () => {
    client.connect();
    const s = sockets[0] as FakeSocket;
    s.open();
    s.send(msg({ type: "hello", bridge: "citacka-most", version: "0.1.0" }));
    s.send(msg({ type: "status", readers: ["Trust Ceto 0"], card: false }));
    expect(last()).toMatchObject({
      bridgeVersion: "0.1.0",
      readers: ["Trust Ceto 0"],
      cardPresent: false,
    });
    clock = 5_000;
    s.send(msg({ type: "card", uid: "04A1B2C3", reader: "Trust Ceto 0" }));
    expect(last().cardPresent).toBe(true);
    expect(last().cards).toEqual([
      { uid: "04A1B2C3", atr: null, reader: "Trust Ceto 0", at: 5_000 },
    ]);
    s.send(msg({ type: "removed" }));
    expect(last().cardPresent).toBe(false);
    expect(last().cards).toHaveLength(1);
  });

  it("história má najviac päť kariet, najnovšia je prvá", () => {
    client.connect();
    const s = sockets[0] as FakeSocket;
    s.open();
    for (let i = 0; i < MAX_CARD_HISTORY + 2; i++)
      s.send(msg({ type: "card", uid: `0000000${i}` }));
    expect(last().cards).toHaveLength(MAX_CARD_HISTORY);
    expect(last().cards[0]?.uid).toBe(`0000000${MAX_CARD_HISTORY + 1}`);
  });

  it("neplatné správy stav nemenia", () => {
    client.connect();
    const s = sockets[0] as FakeSocket;
    s.open();
    const before = snapshots.length;
    s.send("nie json");
    s.send(msg({ type: "card", uid: "xyz" }));
    s.send(JSON.stringify({ v: 9, type: "card", uid: "04A1B2C3" }));
    expect(snapshots.length).toBe(before + 0);
  });

  it("hlásenie mosta sa ukáže a zmizne po správe o stave", () => {
    client.connect();
    const s = sockets[0] as FakeSocket;
    s.open();
    s.send(msg({ type: "error", message: "Služba kariet nebeží" }));
    expect(last().bridgeError).toBe("Služba kariet nebeží");
    s.send(msg({ type: "status", readers: ["R"], card: false }));
    expect(last().bridgeError).toBeNull();
  });

  it("po výpadku sa pripája znova s predlžujúcim sa odstupom a po úspechu sa odstup vráti", () => {
    client.connect();
    (sockets[0] as FakeSocket).drop();
    expect(last().connection).toBe("lost");
    vi.advanceTimersByTime(999);
    expect(sockets).toHaveLength(1);
    vi.advanceTimersByTime(1);
    expect(sockets).toHaveLength(2);
    (sockets[1] as FakeSocket).drop();
    vi.advanceTimersByTime(1999);
    expect(sockets).toHaveLength(2);
    vi.advanceTimersByTime(1);
    expect(sockets).toHaveLength(3);
    (sockets[2] as FakeSocket).open();
    (sockets[2] as FakeSocket).drop();
    vi.advanceTimersByTime(1000);
    expect(sockets).toHaveLength(4);
  });

  it("výpadok vyčistí čítačky a kartu, história kariet ostane", () => {
    client.connect();
    const s = sockets[0] as FakeSocket;
    s.open();
    s.send(msg({ type: "status", readers: ["R"], card: true }));
    s.send(msg({ type: "card", uid: "04A1B2C3" }));
    s.drop();
    expect(last()).toMatchObject({ connection: "lost", readers: [], cardPresent: false });
    expect(last().cards).toHaveLength(1);
  });

  it("ak most mlčí dlhšie než limit, spojenie sa zahodí a obnoví", () => {
    client.connect();
    const s = sockets[0] as FakeSocket;
    s.open();
    vi.advanceTimersByTime(SILENCE_LIMIT_MS - 1);
    s.send(msg({ type: "ping" }));
    vi.advanceTimersByTime(SILENCE_LIMIT_MS - 1);
    expect(last().connection).toBe("connected");
    vi.advanceTimersByTime(1);
    expect(last().connection).toBe("lost");
    expect(s.closed).toBe(true);
    vi.advanceTimersByTime(1000);
    expect(sockets).toHaveLength(2);
  });

  it("disconnect zastaví pripájanie a zavrie spojenie", () => {
    client.connect();
    const s = sockets[0] as FakeSocket;
    s.open();
    client.disconnect();
    expect(s.closed).toBe(true);
    expect(last().connection).toBe("off");
    vi.advanceTimersByTime(60_000);
    expect(sockets).toHaveLength(1);
  });

  it("zrušené spojenie nemôže neskôr zmeniť stav (stará atrapa)", () => {
    client.connect();
    const old = sockets[0] as FakeSocket;
    client.disconnect();
    client.connect();
    old.open();
    old.send(msg({ type: "card", uid: "04A1B2C3" }));
    expect(last().cards).toHaveLength(0);
    expect(last().connection).toBe("connecting");
  });

  it("výnimka pri vytváraní spojenia sa berie ako výpadok", () => {
    const failing = new CardReaderClient({
      port: 8765,
      onChange: (s) => snapshots.push(s),
      createSocket: () => {
        throw new Error("zablokované");
      },
    });
    failing.connect();
    expect(last().connection).toBe("lost");
    failing.disconnect();
  });
});
