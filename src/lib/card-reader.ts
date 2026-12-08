// Čítačka bezkontaktných kariet (NFC) pre terminál: klient lokálneho mosta.
//
// Prehliadač (PWA) čítačku PC/SC nevidí: Web NFC je len na Androide a WebUSB ani WebHID s čítačkou, ktorú Windows
// ovláda sám (ovládač CCID), nepracujú. Preto na počítači s čítačkou beží malý program „most“
// (tools/citacka/citacka-most.ps1), ktorý číta číslo karty (UID) a posiela ho stránke cez WebSocket na 127.0.0.1.
// Tento súbor je jeho klient: overí každú správu, drží stav a pripája sa znova po výpadku.
//
// Rozsah (zatiaľ test): číslo karty sa len ukáže. Nič sa neukladá, neodosiela ani neviaže na zamestnanca.
// UID nie je tajný (dá sa prečítať aj skopírovať), preto nikdy nesmie sám dokazovať totožnosť (docs/CITACKA-KARIET.md).

export const BRIDGE_PROTOCOL = 1;
export const BRIDGE_DEFAULT_PORT = 8765;
export const BRIDGE_PORT_KEY = "dochadzka.citacka.port";
export const BRIDGE_ENABLED_KEY = "dochadzka.citacka.zapnuta";

/** Najdlhšia správa od mosta, ktorú vôbec skúsime čítať (bežná má do 200 znakov). */
const MAX_MESSAGE_CHARS = 2000;
const MAX_READERS = 8;
const MAX_TEXT = 200;
export const MAX_CARD_HISTORY = 5;

/** Ak od mosta nepríde nič (most posiela „ping“ každých 5 s), spojenie sa považuje za mŕtve. */
export const SILENCE_LIMIT_MS = 15_000;
const RECONNECT_DELAYS_MS = [1000, 2000, 4000, 8000, 10_000];

export type BridgeMessage =
  | { type: "hello"; bridge: string; version: string }
  | { type: "status"; readers: string[]; card: boolean }
  | { type: "card"; uid: string; atr: string | null; reader: string | null }
  | { type: "removed" }
  | { type: "error"; message: string }
  | { type: "ping" };

const cleanText = (value: unknown, max = MAX_TEXT): string | null => {
  if (typeof value !== "string") return null;
  // eslint-disable-next-line no-control-regex
  const text = value.replace(/[\u0000-\u001f\u007f]/g, " ").trim();
  return text ? text.slice(0, max) : null;
};

/**
 * Overí jednu správu od mosta. Neplatná, príliš dlhá alebo cudzia správa (iná verzia protokolu) sa zahodí (null).
 * UID: 4, 7 alebo 10 bajtov ako veľké hexadecimálne číslice; ATR najviac 33 bajtov.
 */
export function parseBridgeMessage(raw: unknown): BridgeMessage | null {
  if (typeof raw !== "string" || raw.length === 0 || raw.length > MAX_MESSAGE_CHARS) return null;
  let data: unknown;
  try {
    data = JSON.parse(raw);
  } catch {
    return null;
  }
  if (typeof data !== "object" || data === null || Array.isArray(data)) return null;
  const o = data as Record<string, unknown>;
  if (o["v"] !== BRIDGE_PROTOCOL) return null;
  switch (o["type"]) {
    case "hello": {
      const bridge = cleanText(o["bridge"], 40);
      const version = cleanText(o["version"], 20);
      return bridge && version ? { type: "hello", bridge, version } : null;
    }
    case "status": {
      if (!Array.isArray(o["readers"]) || typeof o["card"] !== "boolean") return null;
      const readers = o["readers"]
        .slice(0, MAX_READERS)
        .map((r) => cleanText(r, 120))
        .filter((r): r is string => r !== null);
      return { type: "status", readers, card: o["card"] };
    }
    case "card": {
      const uid = o["uid"];
      if (
        typeof uid !== "string" ||
        !/^(?:[0-9A-F]{2}){4,10}$/.test(uid) ||
        ![8, 14, 20].includes(uid.length)
      )
        return null;
      const atrRaw = o["atr"];
      const atr =
        typeof atrRaw === "string" && /^(?:[0-9A-F]{2}){1,33}$/.test(atrRaw) ? atrRaw : null;
      return { type: "card", uid, atr, reader: cleanText(o["reader"], 120) };
    }
    case "removed":
      return { type: "removed" };
    case "error": {
      const message = cleanText(o["message"], 300);
      return message ? { type: "error", message } : null;
    }
    case "ping":
      return { type: "ping" };
    default:
      return null;
  }
}

/** `04A1B2C3` → `04:A1:B2:C3` (čitateľnejšie a rovnako ako ho ukazujú iné nástroje). */
export const formatUid = (uid: string): string => uid.replace(/(..)(?=.)/g, "$1:");

export function parsePort(value: unknown): number | null {
  const n =
    typeof value === "number"
      ? value
      : typeof value === "string" && /^\d{1,5}$/.test(value.trim())
        ? Number(value)
        : NaN;
  return Number.isInteger(n) && n >= 1024 && n <= 65535 ? n : null;
}

/** Adresa mosta. Vždy len slučka (127.0.0.1): stránka nikdy nehovorí s iným počítačom. */
export const bridgeUrl = (port: number): string => `ws://127.0.0.1:${port}/`;

export type ConnectionState = "off" | "connecting" | "connected" | "lost";

export type CardEvent = { uid: string; atr: string | null; reader: string | null; at: number };

export type ReaderSnapshot = {
  connection: ConnectionState;
  bridgeVersion: string | null;
  readers: string[];
  cardPresent: boolean;
  /** Posledné karty, najnovšia prvá (najviac MAX_CARD_HISTORY). */
  cards: CardEvent[];
  /** Posledné hlásenie mosta (napr. služba kariet nebeží); zmizne po ďalšej úspešnej správe o stave. */
  bridgeError: string | null;
};

export const initialSnapshot: ReaderSnapshot = {
  connection: "off",
  bridgeVersion: null,
  readers: [],
  cardPresent: false,
  cards: [],
  bridgeError: null,
};

/** Len to, čo z WebSocketu používame; v testoch ho nahradí atrapa. */
export type SocketLike = {
  onopen: ((ev: unknown) => void) | null;
  onmessage: ((ev: { data: unknown }) => void) | null;
  onclose: ((ev: unknown) => void) | null;
  onerror: ((ev: unknown) => void) | null;
  close: () => void;
};

type Options = {
  port: number;
  onChange: (snapshot: ReaderSnapshot) => void;
  createSocket?: (url: string) => SocketLike;
  now?: () => number;
};

export class CardReaderClient {
  private snapshot: ReaderSnapshot = initialSnapshot;
  private socket: SocketLike | null = null;
  private wanted = false;
  private attempt = 0;
  private reconnectTimer: ReturnType<typeof setTimeout> | null = null;
  private silenceTimer: ReturnType<typeof setTimeout> | null = null;

  constructor(private readonly options: Options) {}

  get state(): ReaderSnapshot {
    return this.snapshot;
  }

  /** Spustí pripájanie. Volá sa po kliknutí používateľa (prehliadač pri prvom spojení na localhost pýta povolenie). */
  connect(): void {
    this.wanted = true;
    this.attempt = 0;
    this.open();
  }

  /** Zastaví pripájanie a zavrie spojenie; stav sa vráti na „vypnuté“. */
  disconnect(): void {
    this.wanted = false;
    this.clearTimers();
    const s = this.socket;
    this.socket = null;
    if (s) this.detach(s);
    this.update({ ...initialSnapshot, cards: this.snapshot.cards });
  }

  private open(): void {
    this.clearTimers();
    const old = this.socket;
    this.socket = null;
    if (old) this.detach(old);
    this.update({ ...this.snapshot, connection: "connecting" });
    let socket: SocketLike;
    try {
      socket = (
        this.options.createSocket ?? ((url) => new WebSocket(url) as unknown as SocketLike)
      )(bridgeUrl(this.options.port));
    } catch {
      this.lost();
      return;
    }
    this.socket = socket;
    socket.onopen = () => {
      if (this.socket !== socket) return;
      this.attempt = 0;
      this.update({ ...this.snapshot, connection: "connected", bridgeError: null });
      this.armSilence();
    };
    socket.onmessage = (ev) => {
      if (this.socket !== socket) return;
      this.armSilence();
      const message = parseBridgeMessage(ev.data);
      if (message) this.apply(message);
    };
    socket.onerror = () => {
      /* podrobnosti prehliadač neukáže; o spojení rozhodne onclose */
    };
    socket.onclose = () => {
      if (this.socket !== socket) return;
      this.socket = null;
      this.lost();
    };
  }

  private apply(message: BridgeMessage): void {
    const s = this.snapshot;
    switch (message.type) {
      case "hello":
        this.update({ ...s, bridgeVersion: message.version });
        return;
      case "status":
        this.update({
          ...s,
          readers: message.readers,
          cardPresent: message.card,
          bridgeError: null,
        });
        return;
      case "card": {
        const event: CardEvent = {
          uid: message.uid,
          atr: message.atr,
          reader: message.reader,
          at: (this.options.now ?? Date.now)(),
        };
        this.update({
          ...s,
          cardPresent: true,
          bridgeError: null,
          cards: [event, ...s.cards].slice(0, MAX_CARD_HISTORY),
        });
        return;
      }
      case "removed":
        this.update({ ...s, cardPresent: false });
        return;
      case "error":
        this.update({ ...s, bridgeError: message.message });
        return;
      case "ping":
        return;
    }
  }

  private lost(): void {
    this.clearTimers();
    if (!this.wanted) return;
    this.update({ ...this.snapshot, connection: "lost", readers: [], cardPresent: false });
    const delay = RECONNECT_DELAYS_MS[
      Math.min(this.attempt, RECONNECT_DELAYS_MS.length - 1)
    ] as number;
    this.attempt += 1;
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = null;
      if (this.wanted) this.open();
    }, delay);
  }

  private armSilence(): void {
    if (this.silenceTimer) clearTimeout(this.silenceTimer);
    this.silenceTimer = setTimeout(() => {
      this.silenceTimer = null;
      const s = this.socket;
      if (!s) return;
      this.socket = null;
      this.detach(s);
      this.lost();
    }, SILENCE_LIMIT_MS);
  }

  private detach(socket: SocketLike): void {
    socket.onopen = socket.onmessage = socket.onclose = socket.onerror = null;
    try {
      socket.close();
    } catch {
      /* už zatvorený */
    }
  }

  private clearTimers(): void {
    if (this.reconnectTimer) clearTimeout(this.reconnectTimer);
    if (this.silenceTimer) clearTimeout(this.silenceTimer);
    this.reconnectTimer = null;
    this.silenceTimer = null;
  }

  private update(next: ReaderSnapshot): void {
    this.snapshot = next;
    this.options.onChange(next);
  }
}
