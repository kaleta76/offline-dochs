import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { IDBFactory } from "fake-indexeddb";
import { afterEach, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const api = vi.hoisted(() => ({
  register: vi.fn(),
  sync: vi.fn(),
  tap: vi.fn(),
  punch: vi.fn(),
  pinLogin: vi.fn(),
  loginPunch: vi.fn(),
  pinEnroll: vi.fn(),
  pinSet: vi.fn(),
  unverifiedList: vi.fn(),
  unverifiedAct: vi.fn(),
  forgot: vi.fn(),
  publicKey: vi.fn(),
  pinPunch: vi.fn(),
}));
vi.mock("@/integrations/supabase/client", () => ({ supabase: { rpc: vi.fn() } }));
vi.mock("@/lib/kiosk-api", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/kiosk-api")>()),
  kioskRegister: api.register,
  kioskSync: api.sync,
  kioskTap: api.tap,
  kioskPunch: api.punch,
  kioskPinLogin: api.pinLogin,
  kioskLoginPunch: api.loginPunch,
  kioskPinEnroll: api.pinEnroll,
  kioskPinSet: api.pinSet,
  kioskUnverifiedList: api.unverifiedList,
  kioskUnverifiedAct: api.unverifiedAct,
  kioskForgotRequest: api.forgot,
}));
vi.mock("@/lib/kiosk-offline-pin.functions", () => ({
  kioskOfflinePublicKey: api.publicKey,
  kioskOfflinePinPunch: api.pinPunch,
}));

import type { KioskCall, KioskRegistration, KioskSync, KioskTap } from "@/lib/kiosk-api";
import type { SocketLike } from "@/lib/card-reader";
import { cardFingerprint } from "@/lib/kiosk-card";
import { saveKioskSnapshot, snapshotFromSync } from "@/lib/kiosk-device";
import { metaPut } from "@/lib/kiosk-db";
import {
  bytesToBase64,
  keyIdOfSpki,
  OFFLINE_PIN_LABEL,
  OFFLINE_PIN_MAX_QUEUE,
} from "@/lib/kiosk-offline-pin";
import { enqueueKioskPinPunch, listKioskQueue, type KioskQueuedPin } from "@/lib/kiosk-queue";
import { KioskScreen } from "./KioskScreen";

// Všetky hodnoty sú vymyslené: osobné čísla v rade 9000001 až 9000099, PIN, kľúče a odtlačky.
const CARD_KEY = "0123456789abcdef".repeat(4);
const UID = "04A1B2C3";
const SAP = "9000001";
const PIN_SAP = "9000003";
const PIN = "264913";
const LOGIN_ID = "00000000-0000-4000-8000-0000000000bb";
const REJECT_ID = "00000000-0000-4000-8000-0000000000dd";

const ok = <T,>(value: T): KioskCall<T> => ({ ok: true, value });
const down = (): KioskCall<never> => ({
  ok: false,
  error: { kind: "transport", message: "Failed to fetch", code: null },
});
const registration = (): KioskRegistration => ({
  kioskId: "kiosk-1",
  status: "active",
  pairingCode: null,
  pairingExpiresAt: null,
});

let FP: string;
const syncOf = (over: Partial<KioskSync> = {}): KioskSync => ({
  serverTime: new Date().toISOString(),
  kioskId: "kiosk-1",
  label: "Vchod A",
  cardKey: CARD_KEY,
  cards: [{ fp: FP, sapId: SAP }],
  pinLogin: true,
  phoneLogin: false,
  ...over,
});

let privateKey: CryptoKey;
let spkiB64: string;
let keyId: string;

beforeAll(async () => {
  const pair = await crypto.subtle.generateKey(
    {
      name: "RSA-OAEP",
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: "SHA-256",
    },
    true,
    ["encrypt", "decrypt"],
  );
  privateKey = pair.privateKey;
  const spki = new Uint8Array(await crypto.subtle.exportKey("spki", pair.publicKey));
  spkiB64 = bytesToBase64(spki);
  keyId = await keyIdOfSpki(spki);
});

function fakeBridge() {
  const sockets: Array<SocketLike & { url: string }> = [];
  const createSocket = (url: string) => {
    const s: SocketLike & { url: string } = {
      url,
      onopen: null,
      onmessage: null,
      onclose: null,
      onerror: null,
      close: () => undefined,
    };
    sockets.push(s);
    return s;
  };
  const latest = () => sockets[sockets.length - 1]!;
  return {
    createSocket,
    open: () => act(() => latest().onopen?.({})),
    send: (o: Record<string, unknown>) =>
      act(() => latest().onmessage?.({ data: JSON.stringify({ v: 1, ...o }) })),
  };
}
type Bridge = ReturnType<typeof fakeBridge>;

async function renderKiosk(): Promise<Bridge> {
  const bridge = fakeBridge();
  render(<KioskScreen createSocket={bridge.createSocket} />);
  return bridge;
}
async function tapCard(bridge: Bridge) {
  fireEvent.click(await screen.findByRole("button", { name: "Pripojiť čítačku" }));
  await bridge.open();
  await bridge.send({ type: "card", uid: UID, atr: null, reader: "Čítačka 0" });
}

const press = (digits: string) => {
  for (const d of digits) fireEvent.click(screen.getByRole("button", { name: d }));
};
const okKey = () => fireEvent.click(screen.getByRole("button", { name: "OK" }));
const click = (name: string | RegExp) => fireEvent.click(screen.getByRole("button", { name }));

async function storeOfflineKey() {
  await metaPut("offline_pin_key", {
    spki: spkiB64,
    keyId,
    fetchedAt: "2026-12-17T10:00:00.000Z",
  });
}

/** Rozpečatí dávku súkromným kľúčom (len v teste: kiosk to nikdy nevie). */
async function unseal(sealed: string): Promise<unknown> {
  const raw = atob(sealed);
  const bytes = Uint8Array.from(raw, (c) => c.charCodeAt(0));
  const plain = await crypto.subtle.decrypt(
    { name: "RSA-OAEP", label: new TextEncoder().encode(OFFLINE_PIN_LABEL) as BufferSource },
    privateKey,
    bytes as BufferSource,
  );
  return JSON.parse(new TextDecoder().decode(plain));
}

beforeEach(async () => {
  globalThis.indexedDB = new IDBFactory();
  localStorage.clear();
  FP = (await cardFingerprint(CARD_KEY, UID))!;
  for (const f of Object.values(api)) f.mockReset();
  api.register.mockResolvedValue(ok(registration()));
  api.sync.mockImplementation(async () => ok(syncOf()));
  api.tap.mockResolvedValue(down());
  api.punch.mockResolvedValue(down());
  api.pinLogin.mockResolvedValue(ok({ result: "bad_login" }));
  api.loginPunch.mockResolvedValue(down());
  api.unverifiedList.mockResolvedValue(down());
  api.unverifiedAct.mockResolvedValue(down());
  api.forgot.mockResolvedValue(down());
  api.publicKey.mockResolvedValue({ publicKey: spkiB64, keyId });
  api.pinPunch.mockRejectedValue(new TypeError("Failed to fetch"));
});

afterEach(() => {
  cleanup();
  vi.useRealTimers();
});

/** Kiosk s uloženou kópiou kariet a verejným kľúčom, server neodpovedá. */
async function startOffline(withKey = true) {
  await saveKioskSnapshot(snapshotFromSync(syncOf())!);
  if (withKey) await storeOfflineKey();
  api.register.mockResolvedValue(down());
  const bridge = await renderKiosk();
  await screen.findByText(/Server je nedostupný/);
  return bridge;
}

describe("KioskScreen: PIN bez siete", () => {
  it("bez servera a s uloženým verejným kľúčom ponúkne „Zabudnutá karta“; PIN sa zapečatí a do fronty ide len zapečatená dávka", async () => {
    await startOffline();
    fireEvent.click(await screen.findByRole("button", { name: /Zabudnutá karta/ }));
    expect(screen.getByTestId("pin-offline-hint")).toBeInTheDocument();
    // „Mám kód od správcu“ potrebuje server, bez siete sa neponúka.
    expect(screen.queryByRole("button", { name: /Mám kód od správcu/ })).toBeNull();

    press(PIN_SAP);
    okKey();
    press(PIN);
    okKey();

    expect(await screen.findByTestId("known-sap")).toHaveTextContent(PIN_SAP);
    expect(screen.getByTestId("offline-note")).toBeInTheDocument();
    // PIN sa nikam neposlal: server sa nevolal vôbec.
    expect(api.pinLogin).not.toHaveBeenCalled();
    // Bez spojenia sa nedá zabudnuté razenie ani zoznam nepotvrdených.
    expect(screen.queryByRole("button", { name: /Zabudnuté razenie/ })).toBeNull();

    click("Príchod");
    expect(await screen.findByTestId("done-note")).toHaveTextContent(/zatiaľ nepotvrdené/);
    expect(screen.queryByText("Zaevidované.")).toBeNull();

    const rows = await listKioskQueue();
    expect(rows).toHaveLength(1);
    const item = rows[0] as KioskQueuedPin;
    expect(item).toMatchObject({ kind: "pin", state: "pending", code: "WORK", direction: "IN" });
    expect(item.sealed).toHaveLength(344);
    // V úložisku nie je čitateľný PIN ani osobné číslo.
    const stored = JSON.stringify(rows);
    expect(stored).not.toContain(PIN);
    expect(stored).not.toContain(PIN_SAP);
    // Súkromným kľúčom sa dá dávka rozpečatiť: je v nej PIN, osobné číslo a UUID razenia.
    expect(await unseal(item.sealed)).toEqual({ p: PIN, s: PIN_SAP, u: item.client_uuid });
  });

  it("bez uloženého verejného kľúča sa „Zabudnutá karta“ bez servera neponúka", async () => {
    await startOffline(false);
    // Text sa objaví až po vykreslení stavu bez siete; na pomalšom stroji (CI) ho okamžité čítanie nestihne.
    expect(await screen.findByText("Priložte kartu", {}, { timeout: 3000 })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /Zabudnutá karta/ })).toBeNull();
  });

  it("keď organizácia PIN nezapla, neponúka sa ani bez siete", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf({ pinLogin: false }))!);
    await storeOfflineKey();
    api.register.mockResolvedValue(down());
    await renderKiosk();
    await screen.findByText(/Server je nedostupný/);
    expect(screen.queryByRole("button", { name: /Zabudnutá karta/ })).toBeNull();
  });

  it("server sa tvári dostupný, ale prihlásenie zlyhá chybou spojenia: PIN sa zapečatí namiesto chyby", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf())!);
    await storeOfflineKey();
    api.pinLogin.mockResolvedValue(down());
    await renderKiosk();
    await screen.findByText("Priložte kartu");
    // Kľúč sa načíta na pozadí hneď po aktivácii kiosku; počkáme, kým ho kiosk má.
    await waitFor(() => expect(api.publicKey).toHaveBeenCalled());
    await act(async () => {
      await new Promise((r) => setTimeout(r, 50));
    });
    fireEvent.click(await screen.findByRole("button", { name: /Zabudnutá karta/ }));
    press(PIN_SAP);
    okKey();
    press(PIN);
    okKey();
    expect(await screen.findByTestId("offline-note")).toBeInTheDocument();
    expect(api.pinLogin).toHaveBeenCalledTimes(1);
    expect(screen.queryByTestId("pin-notice")).toBeNull();
    click("Odchod");
    await screen.findByTestId("done-note");
    const [item] = (await listKioskQueue()) as KioskQueuedPin[];
    expect(item).toMatchObject({ kind: "pin", direction: "OUT" });
    expect(await unseal(item!.sealed)).toMatchObject({ p: PIN, s: PIN_SAP });
  });

  it("kiosk si verejný kľúč stiahne zo servera a uloží, keď je online", async () => {
    await renderKiosk();
    await screen.findByText("Priložte kartu");
    await waitFor(() => expect(api.publicKey).toHaveBeenCalled());
    const { loadOfflinePinKey } = await import("@/lib/kiosk-offline-key");
    await waitFor(async () => expect((await loadOfflinePinKey())?.keyId).toBe(keyId));
  });

  it("chyba spojenia bez verejného kľúča ostáva chybou (PIN sa nikam neukladá)", async () => {
    api.pinLogin.mockResolvedValue(down());
    api.publicKey.mockResolvedValue({ publicKey: null, keyId: null });
    await renderKiosk();
    await screen.findByText("Priložte kartu");
    fireEvent.click(await screen.findByRole("button", { name: /Zabudnutá karta/ }));
    press(PIN_SAP);
    okKey();
    press(PIN);
    okKey();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/Server je nedostupný/);
    expect(await listKioskQueue()).toHaveLength(0);
  });

  it("plná fronta PIN-ov: razenie sa neuloží a obrazovka povie, aby zamestnanec priložil kartu", async () => {
    await startOffline();
    for (let i = 1; i <= OFFLINE_PIN_MAX_QUEUE; i++)
      await enqueueKioskPinPunch({
        sealed: "A".repeat(340) + "bcd=",
        clientUuid: `00000000-0000-4000-9000-${String(i).padStart(12, "0")}`,
        code: "WORK",
        direction: "IN",
      });
    fireEvent.click(await screen.findByRole("button", { name: /Zabudnutá karta/ }));
    press(PIN_SAP);
    okKey();
    press(PIN);
    okKey();
    await screen.findByTestId("known-sap");
    click("Príchod");
    expect(await screen.findByRole("alert")).toHaveTextContent(/Priložte kartu/);
    expect(await listKioskQueue()).toHaveLength(OFFLINE_PIN_MAX_QUEUE);
  });
});

describe("KioskScreen: nepotvrdené razenia", () => {
  const item = {
    id: REJECT_ID,
    direction: "IN" as const,
    code: "WORK",
    clientTime: "2026-12-17T05:45:00.000Z",
    canRequest: true,
  };

  async function knownWithUnverified(items = [item]) {
    api.tap.mockResolvedValue(
      ok<KioskTap>({ known: true, sapId: SAP, lastPunch: null, hasPin: true }),
    );
    api.unverifiedList.mockResolvedValue(ok({ result: "ok" as const, items }));
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
  }

  it("po priložení karty ukáže, že čakajú nepotvrdené razenia, a pýta ich s odtlačkom karty", async () => {
    await knownWithUnverified();
    expect(await screen.findByTestId("unverified-banner")).toHaveTextContent(
      "Máte nepotvrdené razenia: 1",
    );
    const [key, id] = api.unverifiedList.mock.calls[0]!;
    expect(key).toMatch(/^[0-9a-f]{64}$/);
    expect(id).toEqual({ fp: FP });
    expect(JSON.stringify(api.unverifiedList.mock.calls)).not.toContain(UID);
  });

  it("bez nepotvrdených razení sa nič nezobrazí; bez servera tiež nie", async () => {
    await knownWithUnverified([]);
    expect(screen.queryByTestId("unverified-banner")).toBeNull();
    cleanup();
    api.unverifiedList.mockResolvedValue(down());
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
    expect(screen.queryByTestId("unverified-banner")).toBeNull();
  });

  it("po prihlásení PIN-om sa pýta so vstupenkou, nie s odtlačkom karty", async () => {
    api.pinLogin.mockResolvedValue(
      ok({
        result: "ok" as const,
        loginId: LOGIN_ID,
        sapId: PIN_SAP,
        lastPunch: null,
        expiresAt: null,
      }),
    );
    api.unverifiedList.mockResolvedValue(ok({ result: "ok" as const, items: [item] }));
    await renderKiosk();
    await screen.findByText("Priložte kartu");
    fireEvent.click(await screen.findByRole("button", { name: /Zabudnutá karta/ }));
    press(PIN_SAP);
    okKey();
    press(PIN);
    okKey();
    expect(await screen.findByTestId("unverified-banner")).toBeInTheDocument();
    expect(api.unverifiedList.mock.calls[0]![1]).toEqual({ loginId: LOGIN_ID });
  });

  it("požiadať o doplnenie: server dostane id razenia a akciu, položka zmizne a zobrazí sa výsledok", async () => {
    api.unverifiedAct.mockResolvedValue(ok("ok"));
    await knownWithUnverified();
    click("Pozrieť a doplniť");
    const list = await screen.findByTestId("unverified");
    expect(within(list).getByTestId("unverified-item")).toHaveTextContent("Príchod");
    click("Požiadať o doplnenie");
    expect(await screen.findByTestId("unverified-notice")).toHaveTextContent(
      "Žiadosť je odoslaná. Doplnenie schváli vedúci.",
    );
    expect(api.unverifiedAct).toHaveBeenCalledTimes(1);
    expect(api.unverifiedAct.mock.calls[0]!.slice(1, 4)).toEqual([
      { fp: FP },
      REJECT_ID,
      "request",
    ]);
    expect(screen.getByTestId("unverified-empty")).toBeInTheDocument();
    // Späť na obrazovku zamestnanca: nepotvrdené už nie sú, ponuka zmizla.
    click("Späť");
    await screen.findByTestId("known-sap");
    expect(screen.queryByTestId("unverified-banner")).toBeNull();
  });

  it("„nebolo moje“ sa najprv potvrdí a až potom sa zahodí", async () => {
    api.unverifiedAct.mockResolvedValue(ok("ok"));
    await knownWithUnverified();
    click("Pozrieť a doplniť");
    await screen.findByTestId("unverified");
    click("Nebolo moje (zahodiť)");
    expect(api.unverifiedAct).not.toHaveBeenCalled();
    click("Nie");
    expect(screen.queryByText("Naozaj zahodiť?")).toBeNull();
    click("Nebolo moje (zahodiť)");
    click("Áno, zahodiť");
    expect(await screen.findByTestId("unverified-notice")).toHaveTextContent("Zahodené.");
    expect(api.unverifiedAct.mock.calls[0]!.slice(1, 4)).toEqual([
      { fp: FP },
      REJECT_ID,
      "dismiss",
    ]);
  });

  it("razenie, ktoré sa doplniť nedá, ponúkne len zahodenie; chyby majú svoje hlásenia", async () => {
    api.unverifiedAct.mockResolvedValueOnce(down()).mockResolvedValueOnce(ok("closed_month"));
    await knownWithUnverified([item, { ...item, id: "x2", canRequest: false }]);
    click("Pozrieť a doplniť");
    const items = await screen.findAllByTestId("unverified-item");
    expect(items).toHaveLength(2);
    expect(within(items[1]!).queryByRole("button", { name: "Požiadať o doplnenie" })).toBeNull();
    expect(items[1]).toHaveTextContent(/Doplniť sa nedá/);
    click("Požiadať o doplnenie");
    expect(await screen.findByTestId("unverified-notice")).toHaveTextContent(
      /Spojenie so serverom zlyhalo/,
    );
    expect(screen.getAllByTestId("unverified-item")).toHaveLength(2);
    click("Požiadať o doplnenie");
    await waitFor(() =>
      expect(screen.getByTestId("unverified-notice")).toHaveTextContent("Mesiac je uzavretý."),
    );
    expect(screen.getAllByTestId("unverified-item")).toHaveLength(2);
  });
});

describe("KioskScreen: zabudnuté razenie", () => {
  async function knownCard() {
    api.tap.mockResolvedValue(
      ok<KioskTap>({ known: true, sapId: SAP, lastPunch: null, hasPin: true }),
    );
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
  }

  it("výber razenia, dňa a času a odoslanie žiadosti s odtlačkom karty a miestnym časom", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date(2026, 11, 17, 10, 0, 0));
    api.forgot.mockResolvedValue(ok("ok"));
    await knownCard();
    click("Zabudnuté razenie");
    fireEvent.click(await screen.findByRole("button", { name: "Príchod" }));
    click("Včera");
    press("0645");
    expect(screen.getByTestId("forgot-time")).toHaveTextContent("06:45");
    okKey();
    expect(screen.getByTestId("forgot-summary")).toHaveTextContent("Príchod, včera o 06:45");
    click("Odoslať žiadosť");
    expect(await screen.findByTestId("forgot-result")).toHaveTextContent(
      "Žiadosť je odoslaná. Doplnenie schváli vedúci.",
    );
    expect(api.forgot).toHaveBeenCalledTimes(1);
    const [key, id, input] = api.forgot.mock.calls[0]!;
    expect(key).toMatch(/^[0-9a-f]{64}$/);
    expect(id).toEqual({ fp: FP });
    expect(input).toEqual({
      code: "WORK",
      direction: "IN",
      atTime: new Date(2026, 11, 16, 6, 45).toISOString(),
    });
    expect(JSON.stringify(api.forgot.mock.calls)).not.toContain(UID);
  });

  it("čas v budúcnosti sa odmietne ešte na kiosku; neplatný čas sa nedá potvrdiť", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date(2026, 11, 17, 10, 0, 0));
    await knownCard();
    click("Zabudnuté razenie");
    fireEvent.click(await screen.findByRole("button", { name: "Odchod" }));
    click("Dnes");
    press("2575");
    expect(screen.getByRole("button", { name: "OK" })).toBeDisabled();
    for (let i = 0; i < 4; i++)
      fireEvent.click(screen.getByRole("button", { name: "Zmazať poslednú číslicu" }));
    press("1030");
    okKey();
    expect(screen.getByTestId("forgot-notice")).toHaveTextContent(/ešte nenastal/);
    expect(api.forgot).not.toHaveBeenCalled();
  });

  it("odpovede servera majú svoje hlásenia; chyba spojenia dovolí skúsiť znova", async () => {
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date(2026, 11, 17, 10, 0, 0));
    api.forgot.mockResolvedValueOnce(down()).mockResolvedValueOnce(ok("closed_month"));
    await knownCard();
    click("Zabudnuté razenie");
    fireEvent.click(await screen.findByRole("button", { name: "Odchod" }));
    click("Včera");
    press("1530");
    okKey();
    click("Odoslať žiadosť");
    expect(await screen.findByTestId("forgot-notice")).toHaveTextContent(
      /Spojenie so serverom zlyhalo/,
    );
    click("Odoslať žiadosť");
    expect(await screen.findByTestId("forgot-result")).toHaveTextContent("Mesiac je uzavretý.");
    expect(api.forgot).toHaveBeenCalledTimes(2);
    // Druhé odoslanie ide s tým istým časom a smerom.
    expect(api.forgot.mock.calls[1]![2]).toEqual(api.forgot.mock.calls[0]![2]);
  });

  it("ponuka sa bez servera neukáže a po prihlásení PIN-om sa použije vstupenka", async () => {
    api.pinLogin.mockResolvedValue(
      ok({
        result: "ok" as const,
        loginId: LOGIN_ID,
        sapId: PIN_SAP,
        lastPunch: null,
        expiresAt: null,
      }),
    );
    api.forgot.mockResolvedValue(ok("duplicate"));
    vi.useFakeTimers({ toFake: ["Date"] });
    vi.setSystemTime(new Date(2026, 11, 17, 10, 0, 0));
    await renderKiosk();
    await screen.findByText("Priložte kartu");
    fireEvent.click(await screen.findByRole("button", { name: /Zabudnutá karta/ }));
    press(PIN_SAP);
    okKey();
    press(PIN);
    okKey();
    await screen.findByTestId("known-sap");
    click("Zabudnuté razenie");
    fireEvent.click(await screen.findByRole("button", { name: "Príchod" }));
    click("Dnes");
    press("0630");
    okKey();
    click("Odoslať žiadosť");
    expect(await screen.findByTestId("forgot-result")).toHaveTextContent(
      "Takúto žiadosť už máte odoslanú.",
    );
    expect(api.forgot.mock.calls[0]![1]).toEqual({ loginId: LOGIN_ID });
  });
});
