import { readFileSync } from "node:fs";
import { join } from "node:path";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { IDBFactory } from "fake-indexeddb";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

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
  month: vi.fn(),
  terminalConfig: vi.fn(),
  approvalInfo: vi.fn(),
  correction: vi.fn(),
  phoneStart: vi.fn(),
  phonePoll: vi.fn(),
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
  kioskMonth: api.month,
  kioskTerminalConfig: api.terminalConfig,
  kioskApprovalInfo: api.approvalInfo,
  kioskCorrectionRequest: api.correction,
  kioskPhoneStart: api.phoneStart,
  kioskPhonePoll: api.phonePoll,
}));
// Verejný kľúč a dodatočné overenie PIN-u sa v tomto súbore nepoužívajú; server sa tu ani nevolá (pozri KioskScreenOfflinePin.test.tsx).
vi.mock("@/lib/kiosk-offline-pin.functions", () => ({
  kioskOfflinePublicKey: vi.fn(async () => ({ publicKey: null, keyId: null })),
  kioskOfflinePinPunch: vi.fn(async () => {
    throw new TypeError("Failed to fetch");
  }),
}));

const sound = vi.hoisted(() => ({ play: vi.fn() }));
vi.mock("@/lib/kiosk-sound", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/lib/kiosk-sound")>()),
  playSound: sound.play,
}));

import type {
  KioskCall,
  KioskRegistration,
  KioskSync,
  KioskTap,
  KioskTerminalConfigReply,
} from "@/lib/kiosk-api";
import type { SocketLike } from "@/lib/card-reader";
import { cardFingerprint, shortUid } from "@/lib/kiosk-card";
import {
  getKioskDeviceKey,
  loadKioskSnapshot,
  loadKioskTerminalConfig,
  saveKioskSnapshot,
  saveKioskTerminalConfig,
  snapshotFromSync,
} from "@/lib/kiosk-device";
import { parseTerminalConfig } from "@/lib/terminal-actions";
import { enqueueKioskPunch, listKioskQueue } from "@/lib/kiosk-queue";
import { retryDelay } from "@/lib/use-kiosk-device";
import { forMonthResponse } from "@/lib/__fixtures__/settings-fixtures";
import { parseKioskMonth } from "@/lib/kiosk-api";
import { KioskScreen } from "./KioskScreen";

const CARD_KEY = "0123456789abcdef".repeat(4);
const UID = "04A1B2C3";
const OTHER_UID = "04D4E5F6";
const SAP = "9000001";

const ok = <T,>(value: T): KioskCall<T> => ({ ok: true, value });
const down = (): KioskCall<never> => ({
  ok: false,
  error: { kind: "transport", message: "Failed to fetch", code: null },
});

const functionMissing = (): KioskCall<never> => ({
  ok: false,
  error: { kind: "other", message: "Could not find the function", code: "PGRST202" },
});

/** Konfigurácia tak, ako ju kiosku posiela server (projekcia z migrácie 0035): Lekár a Školenie, bez Sprievodu, Služobnej cesty, … */
const CONFIG_DOC = {
  rules: { correction_deadline_day: 5 },
  interruptions: [
    {
      code: 2,
      name: "Lekár",
      terminal_button: true,
      terminal_label: "Lekár",
      terminal_order: 1,
      terminal_icon: "doctor",
    },
    {
      code: 9,
      name: "Školenie",
      terminal_button: true,
      terminal_label: "Školenie",
      terminal_order: 2,
      terminal_icon: "other",
    },
  ],
  terminal_code_map: [
    { code: "DOCTOR", interruption: 2 },
    { code: "TRAINING", interruption: 9 },
  ],
};
const configReply = (over: Partial<KioskTerminalConfigReply> = {}): KioskTerminalConfigReply => ({
  configVersion: "2026.12.23.1800",
  ord: 3,
  doc: CONFIG_DOC,
  ...over,
});

const registration = (over: Partial<KioskRegistration> = {}): KioskRegistration => ({
  kioskId: "kiosk-1",
  status: "active",
  pairingCode: null,
  pairingExpiresAt: null,
  ...over,
});

let FP: string;
const syncOf = (over: Partial<KioskSync> = {}): KioskSync => ({
  serverTime: new Date().toISOString(),
  kioskId: "kiosk-1",
  label: "Vchod A",
  cardKey: CARD_KEY,
  cards: [{ fp: FP, sapId: SAP }],
  pinLogin: false,
  phoneLogin: false,
  ...over,
});

/** Falošné spojenie s mostom čítačky: test ním posiela správy ako skutočný most. */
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
    sockets,
    createSocket,
    open: () => act(() => latest().onopen?.({})),
    send: (o: Record<string, unknown>) =>
      act(() => latest().onmessage?.({ data: JSON.stringify({ v: 1, ...o }) })),
  };
}

async function renderKiosk() {
  const bridge = fakeBridge();
  render(<KioskScreen createSocket={bridge.createSocket} />);
  return bridge;
}

async function connectReader(bridge: ReturnType<typeof fakeBridge>) {
  fireEvent.click(await screen.findByRole("button", { name: "Pripojiť čítačku" }));
  await bridge.open();
}

const tapCard = (bridge: ReturnType<typeof fakeBridge>, uid = UID) =>
  bridge.send({ type: "card", uid, atr: null, reader: "Čítačka 0" });

beforeEach(async () => {
  globalThis.indexedDB = new IDBFactory();
  localStorage.clear();
  FP = (await cardFingerprint(CARD_KEY, UID))!;
  for (const f of Object.values(api)) f.mockReset();
  sound.play.mockReset();
  api.register.mockResolvedValue(ok(registration()));
  api.sync.mockImplementation(async () => ok(syncOf()));
  api.tap.mockResolvedValue(down());
  api.punch.mockResolvedValue(down());
  api.pinLogin.mockResolvedValue(ok({ result: "bad_login" }));
  api.loginPunch.mockResolvedValue(down());
  api.pinEnroll.mockResolvedValue(ok("bad_login"));
  api.pinSet.mockResolvedValue(down());
  api.unverifiedList.mockResolvedValue(down());
  api.unverifiedAct.mockResolvedValue(down());
  api.forgot.mockResolvedValue(down());
  api.month.mockResolvedValue(down());
  api.correction.mockResolvedValue(down());
  // Server bez migrácie 0035: funkcia neexistuje, kiosk ostane pri pevnom menu.
  api.terminalConfig.mockResolvedValue(functionMissing());
  // Server bez migrácie 0037: schvaľovanie na kiosku sa neponúka.
  api.approvalInfo.mockResolvedValue(functionMissing());
});

afterEach(() => {
  cleanup();
});

describe("KioskScreen: kurzor myši", () => {
  it("stránka kiosku nesie triedu, ktorá skrýva ukazovateľ myši (aj nad tlačidlami)", async () => {
    await renderKiosk();
    expect(screen.getByTestId("kiosk")).toHaveClass("kiosk-no-cursor");
    // jsdom štýly zo styles.css nenačíta, preto sa skontroluje pravidlo samo: bez !important by ho prebilo `cursor-pointer`
    // z tlačidla a pri `disabled` aj `cursor-not-allowed`.
    const css = readFileSync(join(process.cwd(), "src", "styles.css"), "utf-8");
    expect(css).toMatch(
      /\.kiosk-no-cursor\s*,\s*\.kiosk-no-cursor\s+\*\s*\{\s*cursor:\s*none\s*!important;?\s*\}/,
    );
  });
});

describe("KioskScreen: párovanie", () => {
  it("neschválený kiosk ukáže párovací kód a čaká", async () => {
    api.register.mockResolvedValue(
      ok(registration({ status: "pending", pairingCode: "482913", pairingExpiresAt: null })),
    );
    await renderKiosk();
    expect(await screen.findByTestId("pairing-code")).toHaveTextContent("482913");
    expect(screen.getByText(/čaká na schválenie/i)).toBeInTheDocument();
    expect(api.sync).not.toHaveBeenCalled();
    expect(await loadKioskSnapshot()).toBeNull();
  });

  it("po schválení stiahne zoznam kariet a uloží ho na kiosk", async () => {
    api.register.mockResolvedValueOnce(
      ok(registration({ status: "pending", pairingCode: "482913" })),
    );
    await renderKiosk();
    await screen.findByTestId("pairing-code");

    api.register.mockResolvedValue(ok(registration()));
    act(() => {
      window.dispatchEvent(new Event("online"));
    });

    expect(await screen.findByText("Priložte kartu")).toBeInTheDocument();
    expect(screen.queryByTestId("pairing-code")).toBeNull();
    const saved = await loadKioskSnapshot();
    expect(saved?.cards).toEqual([{ fp: FP, sapId: SAP }]);
    expect(saved?.cardKey).toBe(CARD_KEY);
  });

  it("zrušený kiosk ukáže, že je odpojený, zmaže zoznam kariet, ale nie frontu razení", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf())!);
    await enqueueKioskPunch({ fp: FP, code: "WORK", direction: "IN" });
    api.register.mockResolvedValue(ok(registration({ status: "revoked" })));
    await renderKiosk();

    expect(await screen.findByText("Kiosk je odpojený")).toBeInTheDocument();
    expect(screen.queryByText("Priložte kartu")).toBeNull();
    await waitFor(async () => expect(await loadKioskSnapshot()).toBeNull());
    expect(await listKioskQueue()).toHaveLength(1);
  });
});

describe("KioskScreen: znovu-spárovanie zrušeného kiosku", () => {
  /** Server zrušený kľúč vráti ako zrušený navždy; nový kľúč je pre neho nový kiosk, najprv čakajúci na schválenie. */
  async function revokedKiosk() {
    await saveKioskSnapshot(snapshotFromSync(syncOf())!);
    await enqueueKioskPunch({ fp: FP, code: "WORK", direction: "IN" });
    let approved = false;
    let oldKey: string | null = null;
    api.register.mockImplementation(async (key: string) => {
      oldKey ??= key;
      if (key === oldKey) return ok(registration({ status: "revoked" }));
      return ok(
        approved
          ? registration({ kioskId: "kiosk-2", status: "active" })
          : registration({ kioskId: "kiosk-2", status: "pending", pairingCode: "715204" }),
      );
    });
    api.sync.mockImplementation(async (key: string) =>
      ok(syncOf({ kioskId: key === oldKey ? "kiosk-1" : "kiosk-2" })),
    );
    await renderKiosk();
    await screen.findByText("Kiosk je odpojený");
    return {
      oldKey: oldKey!,
      approve: () => {
        approved = true;
      },
    };
  }

  it("zrušený kiosk vysvetlí, čo sa stalo, a spýta sa pred novým párovaním", async () => {
    const { oldKey } = await revokedKiosk();
    expect(screen.getByTestId("revoked-notice")).toHaveTextContent(/Správca tento kiosk odpojil/);
    expect(screen.getByTestId("revoked-waiting")).toHaveTextContent("Čakajúce razenia (1)");

    fireEvent.click(screen.getByRole("button", { name: "Spárovať znova" }));
    expect(screen.getByText("Spárovať tento kiosk znova?")).toBeInTheDocument();

    // „Späť“ nič nezmení: kľúč je ten istý a server sa na nový kľúč nepýtal.
    fireEvent.click(screen.getByRole("button", { name: "Späť" }));
    expect(screen.queryByText("Spárovať tento kiosk znova?")).toBeNull();
    expect(await getKioskDeviceKey()).toBe(oldKey);
    expect(api.register.mock.calls.every(([k]) => k === oldKey)).toBe(true);
  });

  it("po potvrdení vymení kľúč, ukáže nový párovací kód a nechá frontu razení", async () => {
    const { oldKey } = await revokedKiosk();
    fireEvent.click(screen.getByRole("button", { name: "Spárovať znova" }));
    fireEvent.click(screen.getByRole("button", { name: "Áno, spárovať" }));

    expect(await screen.findByTestId("pairing-code")).toHaveTextContent("715204");
    expect(screen.queryByText("Kiosk je odpojený")).toBeNull();

    const newKey = await getKioskDeviceKey();
    expect(newKey).not.toBe(oldKey);
    expect(newKey).toMatch(/^[0-9a-f]{64}$/);
    expect(api.register.mock.calls.some(([k]) => k === newKey)).toBe(true);
    // Zoznam kariet starého kiosku sa nevrátil a razenie čaká ďalej.
    expect(await loadKioskSnapshot()).toBeNull();
    expect(await listKioskQueue()).toHaveLength(1);
  });

  it("po schválení kiosk pracuje s novým kľúčom a čakajúce razenie odošle ním", async () => {
    const { oldKey, approve } = await revokedKiosk();
    // Server zrušený kľúč neprijme, nový (schválený) áno: fronta sa vyprázdni len vtedy, ak sa razenie pošle novým kľúčom.
    api.punch.mockImplementation(async (key: string) =>
      key === oldKey ? down() : ok({ result: "ok", sapId: SAP }),
    );
    fireEvent.click(screen.getByRole("button", { name: "Spárovať znova" }));
    fireEvent.click(screen.getByRole("button", { name: "Áno, spárovať" }));
    await screen.findByTestId("pairing-code");

    approve();
    // Schválenie kiosk zistí pri najbližšom dopyte (každých pár sekúnd); test ho vyvolá návratom siete.
    await act(async () => {
      window.dispatchEvent(new Event("online"));
    });

    expect(await screen.findByText("Priložte kartu")).toBeInTheDocument();
    const newKey = await getKioskDeviceKey();
    expect(newKey).not.toBe(oldKey);
    await waitFor(() => expect(api.punch.mock.calls.some(([k]) => k === newKey)).toBe(true));
    await waitFor(async () => expect(await listKioskQueue()).toHaveLength(0));
  });

  it("keď sa kľúč nepodarí vymeniť, kiosk ostane odpojený a povie to", async () => {
    const { oldKey } = await revokedKiosk();
    const db = await import("@/lib/kiosk-db");
    const put = vi.spyOn(db, "metaPut").mockRejectedValueOnce(new Error("úložisko zlyhalo"));
    try {
      fireEvent.click(screen.getByRole("button", { name: "Spárovať znova" }));
      fireEvent.click(screen.getByRole("button", { name: "Áno, spárovať" }));
      expect(await screen.findByRole("alert")).toHaveTextContent(/nepodarilo pripraviť/);
      expect(screen.getByText("Kiosk je odpojený")).toBeInTheDocument();
      expect(await getKioskDeviceKey()).toBe(oldKey);
    } finally {
      put.mockRestore();
    }
  });
});

describe("KioskScreen: štart bez servera", () => {
  it("schválený kiosk s uloženou kópiou pracuje aj bez servera", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf())!);
    api.register.mockResolvedValue(down());
    await renderKiosk();

    expect(await screen.findByText("Priložte kartu")).toBeInTheDocument();
    expect(await screen.findByText(/Server je nedostupný/)).toBeInTheDocument();
  });

  it("kiosk, ktorý nikdy nebol spárovaný a server nie je dostupný, to povie a nehlási chybu v kóde", async () => {
    api.register.mockResolvedValue(down());
    await renderKiosk();
    expect(await screen.findByText(/Server je zatiaľ nedostupný/)).toBeInTheDocument();
    expect(screen.queryByText("Priložte kartu")).toBeNull();
  });
});

describe("KioskScreen: karta a razenie", () => {
  it("známa karta ukáže osobné číslo a tlačidlá, razenie sa zapíše do fronty a odošle", async () => {
    api.punch.mockResolvedValue(ok({ result: "ok", sapId: SAP }));
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    expect(bridge.sockets[0]!.url).toBe("ws://127.0.0.1:8765/");

    await tapCard(bridge);
    expect(await screen.findByTestId("known-sap")).toHaveTextContent(SAP);

    fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
    expect(await screen.findByText("Zaevidované.")).toBeInTheDocument();

    await waitFor(() => expect(api.punch).toHaveBeenCalledTimes(1));
    const [key, input] = api.punch.mock.calls[0]!;
    expect(key).toMatch(/^[0-9a-f]{64}$/);
    expect(input).toMatchObject({ fp: FP, code: "WORK", direction: "IN" });
    expect(JSON.stringify(input)).not.toContain(UID);
    await waitFor(async () => expect(await listKioskQueue()).toHaveLength(0));
  });

  it("keď server odmietne kartu, zoznam kariet sa stiahne hneď, nie až pri ďalšom pravidelnom overení", async () => {
    api.punch.mockResolvedValue(ok({ result: "card_not_valid", sapId: SAP }));
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
    const before = api.sync.mock.calls.length;

    fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
    await waitFor(() => expect(api.sync.mock.calls.length).toBeGreaterThan(before));
  });

  it("karta zo zoznamu, ktorú server už nepozná, neukáže tlačidlá a zoznam sa stiahne hneď", async () => {
    api.tap.mockResolvedValue(
      ok<KioskTap>({
        known: false,
        claimCode: "K7F4Q2",
        expiresAt: new Date(Date.now() + 10 * 60_000).toISOString(),
      }),
    );
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    const before = api.sync.mock.calls.length;
    await tapCard(bridge);

    expect(await screen.findByTestId("claim-code")).toHaveTextContent("K7F4Q2");
    expect(screen.queryByTestId("known-sap")).toBeNull();
    expect(screen.queryByRole("button", { name: "Príchod" })).toBeNull();
    await waitFor(() => expect(api.sync.mock.calls.length).toBeGreaterThan(before));
    expect(await listKioskQueue()).toHaveLength(0);
  });

  it("odpoveď o neplatnej karte po stlačení tlačidla obrazovku neprepíše, ale zoznam obnoví", async () => {
    let answer!: (v: KioskCall<KioskTap>) => void;
    api.tap.mockReturnValue(new Promise<KioskCall<KioskTap>>((resolve) => (answer = resolve)));
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
    fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
    await screen.findByText(/Zaevidované/);
    const before = api.sync.mock.calls.length;

    await act(async () => {
      answer(
        ok<KioskTap>({
          known: false,
          claimCode: "K7F4Q2",
          expiresAt: new Date(Date.now() + 10 * 60_000).toISOString(),
        }),
      );
    });

    expect(screen.getByText(/Zaevidované/)).toBeInTheDocument();
    expect(screen.queryByTestId("claim-code")).toBeNull();
    await waitFor(() => expect(api.sync.mock.calls.length).toBeGreaterThan(before));
  });

  it("pri nedostupnom serveri sa razenie uloží vo fronte a obrazovka to povie", async () => {
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);
    await screen.findByTestId("known-sap");

    fireEvent.click(screen.getByRole("button", { name: "Odchod" }));
    expect(await screen.findByText(/Zaevidované v kiosku/)).toBeInTheDocument();

    const queue = await listKioskQueue();
    expect(queue).toHaveLength(1);
    expect(queue[0]).toMatchObject({ fp: FP, code: "WORK", direction: "OUT", state: "pending" });
    expect(await screen.findByTestId("queue-pending")).toHaveTextContent("1");
  });

  it("dvojité ťuknutie zapíše jedno razenie", async () => {
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);
    await screen.findByTestId("known-sap");

    const button = screen.getByRole("button", { name: "Lekár" });
    fireEvent.click(button);
    fireEvent.click(button);
    await screen.findByText(/Zaevidované/);

    expect(await listKioskQueue()).toHaveLength(1);
  });

  it("známa karta ukáže posledné razenie zo servera, keď je dostupný", async () => {
    api.tap.mockResolvedValue(
      ok<KioskTap>({
        known: true,
        sapId: SAP,
        hasPin: null,
        lastPunch: { direction: "OUT", code: "WORK", clientTime: "2026-12-15T07:30:00.000Z" },
      }),
    );
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);

    expect(await screen.findByTestId("last-punch")).toHaveTextContent(/Posledné razenie: Odchod/);
  });

  it("neznáma karta ukáže kód na priradenie a nikde nevypíše celé číslo karty", async () => {
    api.tap.mockResolvedValue(
      ok<KioskTap>({
        known: false,
        claimCode: "K7F4Q2",
        expiresAt: new Date(Date.now() + 10 * 60_000).toISOString(),
      }),
    );
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge, OTHER_UID);

    expect(await screen.findByTestId("claim-code")).toHaveTextContent("K7F4Q2");
    expect(screen.queryByTestId("known-sap")).toBeNull();
    expect(screen.queryByRole("button", { name: "Príchod" })).toBeNull();
    const text = document.body.textContent ?? "";
    expect(text).toContain(shortUid(OTHER_UID));
    expect(text).not.toContain(OTHER_UID);
    expect(text).not.toContain("04:D4:E5:F6");
    expect(api.tap.mock.calls[0]![1]).toMatch(/^[0-9a-f]{64}$/);
  });

  it("karta, ktorú server medzitým priradil, sa prijme aj keď ju kiosk ešte nemá v zozname", async () => {
    api.sync.mockImplementation(async () => ok(syncOf({ cards: [] })));
    api.tap.mockResolvedValue(
      ok<KioskTap>({ known: true, sapId: "9000002", lastPunch: null, hasPin: null }),
    );
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);

    expect(await screen.findByTestId("known-sap")).toHaveTextContent("9000002");
  });

  it("neznáma karta bez servera povie, že karta nie je v zozname, a nič nezapíše", async () => {
    api.sync.mockImplementation(async () => ok(syncOf({ cards: [] })));
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);

    expect(await screen.findByText("Karta nie je v zozname")).toBeInTheDocument();
    expect(await listKioskQueue()).toHaveLength(0);
  });

  it("zaparkované razenie ukáže upozornenie na obrazovke", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf())!);
    await enqueueKioskPunch({ fp: FP, code: "WORK", direction: "IN" });
    api.punch.mockResolvedValue(ok({ result: "closed_month", sapId: SAP }));
    await renderKiosk();

    expect(await screen.findByTestId("queue-parked")).toHaveTextContent(/Odmietnuté serverom: 1/);
  });
});

describe("KioskScreen: tlačidlá z konfigurácie z Accessu (migrácia 0035)", () => {
  async function knownEmployee() {
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
    return bridge;
  }
  const labels = () =>
    screen
      .getAllByRole("button")
      .map((b) => b.getAttribute("aria-label"))
      .filter((l): l is string => l !== null);

  it("menu má tlačidlá z konfigurácie a razenie posiela kód z Accessu", async () => {
    api.terminalConfig.mockResolvedValue(ok(configReply()));
    api.punch.mockResolvedValue(ok({ result: "ok", sapId: SAP }));
    await knownEmployee();

    await waitFor(() =>
      expect(screen.getByRole("button", { name: "Školenie" })).toBeInTheDocument(),
    );
    expect(screen.getByRole("button", { name: "Príchod" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Odchod" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Lekár" })).toBeInTheDocument();
    // tlačidlá, ktoré v Accesse nie sú, sa neukážu
    expect(screen.queryByRole("button", { name: "Sprievod" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Služobná cesta" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Súkromne" })).toBeNull();

    fireEvent.click(screen.getByRole("button", { name: "Školenie" }));
    await waitFor(() => expect(api.punch).toHaveBeenCalledTimes(1));
    expect(api.punch.mock.calls[0]![1]).toMatchObject({
      fp: FP,
      code: "TRAINING",
      direction: "OUT",
    });
    // kiosk volá funkciu len s kľúčom zariadenia, nie s kartou ani s osobným číslom
    expect(api.terminalConfig.mock.calls[0]).toHaveLength(1);
    expect(api.terminalConfig.mock.calls[0]![0]).toMatch(/^[0-9a-f]{64}$/);
  });

  it("konfigurácia sa uloží do kiosku a po reštarte bez siete je menu rovnaké", async () => {
    api.terminalConfig.mockResolvedValue(ok(configReply()));
    await knownEmployee();
    await waitFor(async () => expect(await loadKioskTerminalConfig()).not.toBeNull());
    cleanup();

    // po reštarte kiosk neodpovedá server ani konfigurácia
    api.register.mockResolvedValue(down());
    api.terminalConfig.mockResolvedValue(down());
    await knownEmployee();
    expect(screen.getByRole("button", { name: "Školenie" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Súkromne" })).toBeNull();
  });

  it("server bez migrácie 0035 nechá pevné menu a nič neuloží", async () => {
    await knownEmployee();
    expect(labels()).toEqual(
      expect.arrayContaining([
        "Príchod",
        "Odchod",
        "Lekár",
        "Sprievod",
        "Služobná cesta",
        "Služobné vzdialenie",
        "Súkromne",
      ]),
    );
    expect(await loadKioskTerminalConfig()).toBeNull();
    // razenie a synchronizácia kariet funkciu 0035 nepotrebujú
    expect((await loadKioskSnapshot())?.cards).toEqual([{ fp: FP, sapId: SAP }]);
  });

  it("chyba pri sťahovaní konfigurácie nechá doterajšie menu aj uloženú kópiu", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf())!);
    await saveKioskTerminalConfig(parseTerminalConfig(configReply().configVersion, CONFIG_DOC, 3)!);
    api.terminalConfig.mockResolvedValue(down());
    await knownEmployee();
    expect(screen.getByRole("button", { name: "Školenie" })).toBeInTheDocument();
    expect((await loadKioskTerminalConfig())?.buttons).toHaveLength(2);
  });

  it("poškodená odpoveď servera nezmení menu", async () => {
    api.terminalConfig.mockResolvedValue(
      ok(configReply({ doc: { interruptions: "nie", terminal_code_map: [] } })),
    );
    await knownEmployee();
    expect(screen.getByRole("button", { name: "Súkromne" })).toBeInTheDocument();
    expect(await loadKioskTerminalConfig()).toBeNull();
  });

  it("starší stav z servera nenahradí novší (poradie verzií)", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf())!);
    await saveKioskTerminalConfig(parseTerminalConfig(configReply().configVersion, CONFIG_DOC, 5)!);
    api.terminalConfig.mockResolvedValue(
      ok(
        configReply({
          ord: 2,
          doc: { ...CONFIG_DOC, interruptions: CONFIG_DOC.interruptions.slice(0, 1) },
        }),
      ),
    );
    await knownEmployee();
    await waitFor(() => expect(api.terminalConfig).toHaveBeenCalled());
    expect(screen.getByRole("button", { name: "Školenie" })).toBeInTheDocument();
    expect((await loadKioskTerminalConfig())?.ord).toBe(5);
  });

  it("organizácia bez verzie nastavení zruší uloženú kópiu a menu je pevné", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf())!);
    await saveKioskTerminalConfig(parseTerminalConfig(configReply().configVersion, CONFIG_DOC, 3)!);
    api.terminalConfig.mockResolvedValue(ok({ configVersion: "", ord: 0, doc: null }));
    await knownEmployee();
    await waitFor(() =>
      expect(screen.getByRole("button", { name: "Súkromne" })).toBeInTheDocument(),
    );
    expect(screen.queryByRole("button", { name: "Školenie" })).toBeNull();
    await waitFor(async () => expect(await loadKioskTerminalConfig()).toBeNull());
  });

  it("zabudnuté razenie ponúka tie isté tlačidlá ako menu", async () => {
    api.terminalConfig.mockResolvedValue(ok(configReply()));
    await knownEmployee();
    await waitFor(() =>
      expect(screen.getByRole("button", { name: "Školenie" })).toBeInTheDocument(),
    );
    fireEvent.click(screen.getByRole("button", { name: "Zabudnuté razenie" }));

    expect(await screen.findByText("Čo ste zabudli zaznamenať?")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Školenie" })).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Príchod" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Sprievod" })).toBeNull();
  });

  it("nepotvrdené razenie s kódom z Accessu sa ukáže pod názvom", async () => {
    api.terminalConfig.mockResolvedValue(ok(configReply()));
    api.unverifiedList.mockResolvedValue(
      ok({
        result: "ok" as const,
        items: [
          {
            id: "u-1",
            direction: "OUT" as const,
            code: "TRAINING",
            clientTime: "2026-12-23T09:00:00.000Z",
            canRequest: true,
          },
        ],
      }),
    );
    await knownEmployee();
    await waitFor(() =>
      expect(screen.getByRole("button", { name: "Školenie" })).toBeInTheDocument(),
    );
    fireEvent.click(await screen.findByRole("button", { name: "Pozrieť a doplniť" }));
    expect(await screen.findByTestId("unverified-item")).toHaveTextContent("Školenie");
    expect(screen.getByTestId("unverified-item")).not.toHaveTextContent("TRAINING");
  });

  it("zrušený kiosk zmaže aj kópiu konfigurácie", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf())!);
    await saveKioskTerminalConfig(parseTerminalConfig(configReply().configVersion, CONFIG_DOC, 3)!);
    api.register.mockResolvedValue(ok(registration({ status: "revoked" })));
    await renderKiosk();
    expect(await screen.findByText("Kiosk je odpojený")).toBeInTheDocument();
    await waitFor(async () => expect(await loadKioskTerminalConfig()).toBeNull());
    expect(api.terminalConfig).not.toHaveBeenCalled();
  });
});

describe("KioskScreen: zvukové odozvy", () => {
  it("karta zapípa hneď, razenie zahrá potvrdenie a ťuknutie na tlačidlo cvaknutie", async () => {
    api.punch.mockResolvedValue(ok({ result: "ok", sapId: SAP }));
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    sound.play.mockClear();

    await tapCard(bridge);
    await screen.findByTestId("known-sap");
    expect(sound.play.mock.calls.map((c) => c[0])).toEqual(["card"]);

    const button = screen.getByRole("button", { name: "Príchod" });
    fireEvent.pointerDown(button);
    expect(sound.play).toHaveBeenLastCalledWith("tap");
    fireEvent.click(button);
    await screen.findByText("Zaevidované.");
    expect(sound.play).toHaveBeenLastCalledWith("ok");
  });

  it("neznáma karta zahrá chybový tón", async () => {
    api.tap.mockResolvedValue(
      ok<KioskTap>({
        known: false,
        claimCode: "K7F4Q2",
        expiresAt: new Date(Date.now() + 10 * 60_000).toISOString(),
      }),
    );
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    sound.play.mockClear();
    await tapCard(bridge, OTHER_UID);
    await screen.findByTestId("claim-code");
    // Obrazovka „kontrola“ sa pri rýchlej odpovedi nemusí ani vykresliť, preto sa „karta“ nepočíta: rozhoduje, že ostane chyba a nie potvrdenie.
    const played = sound.play.mock.calls.map((c) => c[0]);
    expect(played.at(-1)).toBe("error");
    expect(played).not.toContain("ok");
  });

  it("vypnutý ťuknutím na „Zvuk“ nič nehrá, nastavenie ostane na zariadení", async () => {
    await renderKiosk();
    await screen.findByText("Priložte kartu");
    const toggle = await screen.findByTestId("sound-toggle");
    expect(toggle).toHaveTextContent("Zvuk: stredne");
    fireEvent.click(toggle);
    expect(toggle).toHaveTextContent("Zvuk: hlasno");
    fireEvent.click(toggle);
    expect(toggle).toHaveTextContent("Zvuk: vypnuté");
    expect(JSON.parse(localStorage.getItem("kiosk-sound-v1")!)).toEqual({ level: 0 });
  });
});

describe("KioskScreen: čítačka", () => {
  it("bez pripojenia ukáže tlačidlo a pripája sa až po kliknutí", async () => {
    const bridge = await renderKiosk();
    const button = await screen.findByRole("button", { name: "Pripojiť čítačku" });
    expect(bridge.sockets).toHaveLength(0);
    fireEvent.click(button);
    expect(bridge.sockets).toHaveLength(1);
    expect(localStorage.getItem("dochadzka.citacka.zapnuta")).toBe("1");
  });
});

describe("retryDelay", () => {
  it("rastie od 3 s, zdvojnásobuje sa a končí na 60 s", () => {
    expect([1, 2, 3, 4, 5, 6, 7].map(retryDelay)).toEqual([
      3000, 6000, 12000, 24000, 48000, 60000, 60000,
    ]);
    expect(retryDelay(0)).toBe(3000);
  });
});

describe("KioskScreen: prihlásenie PIN-om (zabudnutá karta)", () => {
  const PIN_SAP = "9000003";
  const PIN = "264913";
  const LOGIN_ID = "00000000-0000-4000-8000-0000000000bb";

  const loginOk = (over: Record<string, unknown> = {}) =>
    ok({
      result: "ok" as const,
      loginId: LOGIN_ID,
      sapId: PIN_SAP,
      lastPunch: null,
      expiresAt: null,
      ...over,
    });

  const press = (digits: string) => {
    for (const d of digits) fireEvent.click(screen.getByRole("button", { name: d }));
  };
  const okKey = () => fireEvent.click(screen.getByRole("button", { name: "OK" }));

  async function startLogin() {
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    fireEvent.click(await screen.findByRole("button", { name: /Zabudnutá karta/ }));
    return bridge;
  }
  async function typeLogin() {
    press(PIN_SAP);
    okKey();
    press(PIN);
    okKey();
  }

  beforeEach(() => {
    api.sync.mockImplementation(async () => ok(syncOf({ pinLogin: true })));
  });

  it("tlačidlo „Zabudnutá karta“ sa neukáže, keď organizácia prihlásenie PIN-om nezapla", async () => {
    api.sync.mockImplementation(async () => ok(syncOf({ pinLogin: false })));
    await renderKiosk();
    await screen.findByText("Priložte kartu");
    expect(screen.queryByRole("button", { name: /Zabudnutá karta/ })).toBeNull();
  });

  it("tlačidlo sa neukáže, keď server neodpovedá (PIN sa dá overiť len na serveri)", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf({ pinLogin: true }))!);
    api.register.mockResolvedValue(down());
    await renderKiosk();
    await screen.findByText(/Server je nedostupný/);
    expect(screen.getByText("Priložte kartu")).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /Zabudnutá karta/ })).toBeNull();
  });

  it("číslo, PIN, razenie: ide priamo na server, nie cez frontu, a UID sa nikde nespomína", async () => {
    api.pinLogin.mockResolvedValue(
      loginOk({
        lastPunch: { direction: "OUT", code: "WORK", clientTime: "2026-12-16T07:00:00.000Z" },
      }),
    );
    api.loginPunch.mockResolvedValue(ok({ result: "ok", sapId: PIN_SAP }));
    await startLogin();
    await typeLogin();

    expect(await screen.findByTestId("known-sap")).toHaveTextContent(PIN_SAP);
    expect(screen.getByTestId("last-punch")).toHaveTextContent("Posledné razenie: Odchod");
    const [key, sap, pin] = api.pinLogin.mock.calls[0]!;
    expect(key).toMatch(/^[0-9a-f]{64}$/);
    expect([sap, pin]).toEqual([PIN_SAP, PIN]);
    // Po prihlásení sa „Nastaviť PIN“ neponúka (nie je odtlačok karty a PIN už existuje).
    expect(screen.queryByRole("button", { name: /Nastaviť PIN/ })).toBeNull();

    fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
    expect(await screen.findByText("Zaevidované.")).toBeInTheDocument();
    expect(api.loginPunch).toHaveBeenCalledTimes(1);
    const [k2, input] = api.loginPunch.mock.calls[0]!;
    expect(k2).toBe(key);
    expect(input).toMatchObject({ loginId: LOGIN_ID, code: "WORK", direction: "IN" });
    expect(input.clientUuid).toMatch(/^[0-9a-f-]{36}$/);
    expect(api.punch).not.toHaveBeenCalled();
    expect(await listKioskQueue()).toHaveLength(0);
    // Hlásenie „odošle sa po obnovení spojenia“ sa tu nikdy neukáže: razenie je už na serveri.
    expect(screen.queryByText(/odošle sa po obnovení/)).toBeNull();
  });

  it("zlé číslo alebo PIN: hlásenie, nič sa neukáže a ďalší človek začne od čísla", async () => {
    await startLogin();
    await typeLogin();
    expect(await screen.findByTestId("pin-notice")).toHaveTextContent(/Číslo alebo PIN nesedí/);
    expect(screen.queryByTestId("known-sap")).toBeNull();
    expect(screen.getByText("Zadajte osobné číslo")).toBeInTheDocument();
  });

  it("priložená karta má prednosť: zahodí rozpísané číslo a ukáže kartu", async () => {
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    fireEvent.click(await screen.findByRole("button", { name: /Zabudnutá karta/ }));
    press("900");
    expect(screen.getByTestId("pin-display")).toHaveTextContent("900");

    await tapCard(bridge);
    expect(await screen.findByTestId("known-sap")).toHaveTextContent(SAP);
    expect(screen.queryByTestId("pin-flow")).toBeNull();
    expect(api.pinLogin).not.toHaveBeenCalled();
  });

  it("výpadok spojenia pri razení: hlásenie a druhý pokus pošle ten istý UUID (server druhé razenie nezapíše)", async () => {
    api.pinLogin.mockResolvedValue(loginOk());
    api.loginPunch
      .mockResolvedValueOnce(down())
      .mockResolvedValue(ok({ result: "duplicate", sapId: null }));
    await startLogin();
    await typeLogin();
    await screen.findByTestId("known-sap");

    fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
    expect(await screen.findByTestId("login-notice")).toHaveTextContent(
      /Spojenie so serverom zlyhalo/,
    );
    expect(screen.getByTestId("known-sap")).toBeInTheDocument();

    fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
    expect(await screen.findByText("Zaevidované.")).toBeInTheDocument();
    expect(api.loginPunch).toHaveBeenCalledTimes(2);
    expect(api.loginPunch.mock.calls[1]![1].clientUuid).toBe(
      api.loginPunch.mock.calls[0]![1].clientUuid,
    );
  });

  it("uzavretý mesiac, vypršaná vstupenka a ostatné odmietnutia majú svoju správu", async () => {
    api.pinLogin.mockResolvedValue(loginOk());
    const cases: Array<[string, RegExp]> = [
      ["closed_month", /Mesiac je uzavretý/],
      ["expired", /Prihlásenie vypršalo/],
      ["not_valid", /Prihlásenie vypršalo/],
      ["bad_code", /nepodarilo zapísať/],
    ];
    for (const [result, text] of cases) {
      api.loginPunch.mockResolvedValue(ok({ result, sapId: null }));
      await startLogin();
      await typeLogin();
      await screen.findByTestId("known-sap");
      fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
      expect(await screen.findByRole("alert")).toHaveTextContent(text);
      expect(screen.queryByText("Zaevidované.")).toBeNull();
      cleanup();
    }
  });

  it("po prihlásení PIN-om ide Môj mesiac vstupenkou, nie kartou", async () => {
    api.pinLogin.mockResolvedValue(loginOk());
    api.month.mockResolvedValue(down());
    await startLogin();
    await typeLogin();
    await screen.findByTestId("known-sap");
    fireEvent.click(screen.getByRole("button", { name: "Môj mesiac" }));
    await screen.findByTestId("month-error");
    expect(api.month.mock.calls[0]![1]).toEqual({ loginId: LOGIN_ID });
    // PIN ani osobné číslo sa do volania nedostanú, len vstupenka
    expect(JSON.stringify(api.month.mock.calls)).not.toContain(PIN);
  });

  it("kód od správcu: číslo, kód, PIN, PIN znova a potom prihlásenie", async () => {
    api.pinEnroll.mockResolvedValue(ok("ok"));
    await startLogin();
    fireEvent.click(screen.getByRole("button", { name: "Mám kód od správcu" }));
    press(PIN_SAP);
    okKey();
    press("48291657");
    okKey();
    press(PIN);
    okKey();
    press(PIN);
    okKey();
    expect(await screen.findByTestId("pin-success")).toBeInTheDocument();
    expect(api.pinEnroll.mock.calls[0]!.slice(1, 4)).toEqual([PIN_SAP, "48291657", PIN]);

    fireEvent.click(screen.getByRole("button", { name: "Prihlásiť sa" }));
    expect(await screen.findByText("Zadajte osobné číslo")).toBeInTheDocument();
  });
});

describe("KioskScreen: Môj mesiac", () => {
  /** Odpoveď servera (migrácia 0031) prečítaná tým istým parserom ako na kiosku; mesiac bez plánu a bez razení. */
  const monthOk = () => {
    const r = parseKioskMonth({
      result: "ok",
      month: "2026-11",
      daily_fund: 7.5,
      settings: forMonthResponse("terminal"),
      plan: null,
      punches: [],
      pending_voids: [],
      pending_corrections: [],
    });
    if (!r) throw new Error("odpoveď sa nepodarilo prečítať");
    return ok(r);
  };

  async function knownCard() {
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
    return bridge;
  }

  it("po priložení karty je tlačidlo „Môj mesiac“; otvorí mesiac kartou (odtlačok, nie UID) a „Späť“ vráti na kartu", async () => {
    api.month.mockResolvedValue(monthOk());
    await knownCard();
    fireEvent.click(screen.getByRole("button", { name: "Môj mesiac" }));
    expect(await screen.findByTestId("month-summary")).toBeInTheDocument();
    expect(api.month).toHaveBeenCalledTimes(1);
    const [key, identity, month] = api.month.mock.calls[0]!;
    expect(key).toMatch(/^[0-9a-f]{64}$/);
    expect(identity).toEqual({ fp: FP });
    expect(month).toBeNull();
    expect(JSON.stringify(api.month.mock.calls)).not.toContain(UID);

    fireEvent.click(screen.getByRole("button", { name: "Späť" }));
    expect(await screen.findByTestId("known-sap")).toHaveTextContent(SAP);
  });

  it("chýbajúca migrácia na serveri nerozbije kartu: mesiac to povie a razenie funguje ďalej", async () => {
    api.month.mockResolvedValue({
      ok: false,
      error: { kind: "other", message: "Could not find the function", code: "PGRST202" },
    });
    api.punch.mockResolvedValue(ok({ result: "ok", sapId: SAP }));
    await knownCard();
    fireEvent.click(screen.getByRole("button", { name: "Môj mesiac" }));
    expect(await screen.findByTestId("month-error")).toHaveTextContent(/ešte nie je na serveri/);
    fireEvent.click(screen.getByRole("button", { name: "Späť" }));
    await screen.findByTestId("known-sap");
    fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
    expect(await screen.findByText("Zaevidované.")).toBeInTheDocument();
  });

  it("„Hotovo“ vráti kiosk na „priložte kartu“", async () => {
    api.month.mockResolvedValue(monthOk());
    await knownCard();
    fireEvent.click(screen.getByRole("button", { name: "Môj mesiac" }));
    await screen.findByTestId("month-summary");
    fireEvent.click(screen.getByRole("button", { name: "Hotovo" }));
    expect(await screen.findByText("Priložte kartu")).toBeInTheDocument();
    expect(screen.queryByTestId("month")).toBeNull();
  });

  it("bez servera sa „Môj mesiac“ neponúka (údaje sú len na serveri)", async () => {
    await saveKioskSnapshot(snapshotFromSync(syncOf())!);
    api.register.mockResolvedValue(down());
    const bridge = await renderKiosk();
    await screen.findByText(/Server je nedostupný/);
    await connectReader(bridge);
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
    expect(screen.queryByRole("button", { name: "Môj mesiac" })).toBeNull();
    expect(api.month).not.toHaveBeenCalled();
  });
});

describe("KioskScreen: účet, ktorý neeviduje dochádzku", () => {
  it("nemá tlačidlá razenia ani mesiac", async () => {
    api.tap.mockResolvedValue(
      ok<KioskTap>({ known: true, sapId: SAP, lastPunch: null, hasPin: true, noAttendance: true }),
    );
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);
    expect(await screen.findByTestId("no-attendance")).toHaveTextContent("neeviduje dochádzku");
    expect(
      screen.queryByRole("button", { name: /Príchod|Odchod|Môj mesiac|Zabudnuté/i }),
    ).toBeNull();
  });
});

describe("KioskScreen: nastavenie PIN-u po priložení karty", () => {
  const PIN = "264913";
  const press = (digits: string) => {
    for (const d of digits) fireEvent.click(screen.getByRole("button", { name: d }));
  };
  const okKey = () => fireEvent.click(screen.getByRole("button", { name: "OK" }));

  async function tapKnown(pinLogin: boolean, hasPin: boolean | null) {
    api.sync.mockImplementation(async () => ok(syncOf({ pinLogin })));
    api.tap.mockResolvedValue(ok<KioskTap>({ known: true, sapId: SAP, lastPunch: null, hasPin }));
    const bridge = await renderKiosk();
    await screen.findByText("Priložte kartu");
    await connectReader(bridge);
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
    return bridge;
  }

  it("držiteľ karty bez PIN-u dostane ponuku, nastaví PIN dvakrát a server dostane odtlačok karty", async () => {
    api.pinSet.mockResolvedValue(ok("ok"));
    await tapKnown(true, false);
    fireEvent.click(await screen.findByRole("button", { name: /Nastaviť PIN \(záloha\)/ }));

    expect(screen.getByText(SAP)).toBeInTheDocument();
    press(PIN);
    okKey();
    press(PIN);
    okKey();
    expect(await screen.findByTestId("pin-success")).toHaveTextContent("PIN je nastavený.");
    const [key, fp, pin] = api.pinSet.mock.calls[0]!;
    expect(key).toMatch(/^[0-9a-f]{64}$/);
    expect(fp).toBe(FP);
    expect(pin).toBe(PIN);
    expect(JSON.stringify(api.pinSet.mock.calls)).not.toContain(UID);
  });

  it("ponuka sa neukáže, keď PIN už je, keď to server nepovedal alebo keď je prihlásenie PIN-om vypnuté", async () => {
    await tapKnown(true, true);
    expect(screen.queryByRole("button", { name: /Nastaviť PIN/ })).toBeNull();
    cleanup();

    await tapKnown(true, null);
    expect(screen.queryByRole("button", { name: /Nastaviť PIN/ })).toBeNull();
    cleanup();

    await tapKnown(false, false);
    expect(screen.queryByRole("button", { name: /Nastaviť PIN/ })).toBeNull();
  });
});

describe("KioskScreen: schvaľovanie na kiosku (migrácia 0037)", () => {
  const info = (over = {}) => ok({ approver: true, hasPin: true, pending: 3, ...over });
  async function tapped() {
    const bridge = await renderKiosk();
    await connectReader(bridge);
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
    await act(async () => undefined);
    return bridge;
  }

  it("vedúci s PIN-om vidí tlačidlo s počtom a otvorí zadanie PIN-u", async () => {
    api.approvalInfo.mockResolvedValue(info());
    await tapped();
    expect(await screen.findByTestId("open-approvals")).toHaveTextContent("Schvaľovanie (3)");
    fireEvent.click(screen.getByTestId("open-approvals"));
    expect(screen.getByTestId("approvals")).toHaveAttribute("data-state", "pin");
  });

  it("bežný zamestnanec ani server bez migrácie tlačidlo neukážu, razenie funguje", async () => {
    api.approvalInfo.mockResolvedValue(info({ approver: false }));
    await tapped();
    expect(api.approvalInfo).toHaveBeenCalled();
    expect(screen.queryByTestId("open-approvals")).toBeNull();
    cleanup();
    api.approvalInfo.mockResolvedValue(functionMissing());
    await tapped();
    expect(screen.queryByTestId("open-approvals")).toBeNull();
    expect(screen.getByRole("button", { name: "Príchod" })).toBeEnabled();
  });

  it("vedúcemu bez PIN-u ponúkne nastavenie PIN-u aj pri vypnutom prihlásení PIN-om", async () => {
    api.approvalInfo.mockResolvedValue(info({ hasPin: false }));
    await tapped();
    expect(await screen.findByRole("button", { name: /Nastaviť PIN/ })).toBeInTheDocument();
    expect(screen.queryByTestId("open-approvals")).toBeNull();
  });

  it("iná karta počas schvaľovania obrazovku hneď prevezme", async () => {
    const otherFp = (await cardFingerprint(CARD_KEY, OTHER_UID))!;
    api.sync.mockImplementation(async () =>
      ok(
        syncOf({
          cards: [
            { fp: FP, sapId: SAP },
            { fp: otherFp, sapId: "9000002" },
          ],
        }),
      ),
    );
    api.approvalInfo.mockImplementation(async (_k: string, fp: string) =>
      info({ approver: fp === FP }),
    );
    const bridge = await tapped();
    fireEvent.click(await screen.findByTestId("open-approvals"));
    await bridge.send({ type: "removed" });
    await tapCard(bridge, OTHER_UID);
    expect(await screen.findByTestId("known-sap")).toHaveTextContent("9000002");
    expect(screen.queryByTestId("approvals")).toBeNull();
    expect(screen.queryByTestId("open-approvals")).toBeNull();
  });
});

describe("KioskScreen: prihlásenie mobilom (migrácia 0038)", () => {
  const LOGIN = "11111111-1111-4111-8111-111111111111";
  const PHONE_ID = "22222222-2222-4222-8222-222222222222";
  const withPhone = () =>
    api.sync.mockImplementation(async () => ok(syncOf({ phoneLogin: true, pinLogin: true })));
  const openPhone = async () => {
    const bridge = await renderKiosk();
    await connectReader(bridge);
    fireEvent.click(await screen.findByRole("button", { name: "Prihlásiť mobilom" }));
    return bridge;
  };
  beforeEach(() => {
    api.phoneStart.mockReset();
    api.phonePoll.mockReset();
    api.phoneStart.mockResolvedValue(ok({ result: "ok", id: PHONE_ID, code: "012345", ttl: 60 }));
    api.phonePoll.mockResolvedValue(ok({ result: "waiting" }));
  });

  it("tlačidlo je len keď ho organizácia zapla a stojí pred PIN-om", async () => {
    await renderKiosk();
    await screen.findByText("Priložte kartu");
    expect(screen.queryByRole("button", { name: "Prihlásiť mobilom" })).toBeNull();
    cleanup();

    withPhone();
    await renderKiosk();
    const phone = await screen.findByRole("button", { name: "Prihlásiť mobilom" });
    const pin = screen.getByRole("button", { name: "Zabudnutá karta" });
    expect(phone.compareDocumentPosition(pin) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  it("kód, potvrdenie v mobile, razenie vstupenkou; bez ťuknutia sa nerazí", async () => {
    withPhone();
    api.phonePoll
      .mockResolvedValueOnce(ok({ result: "waiting" }))
      .mockResolvedValue(
        ok({ result: "ok", loginId: LOGIN, sapId: SAP, lastPunch: null, expiresAt: null }),
      );
    api.loginPunch.mockResolvedValue(ok({ result: "ok", sapId: SAP }));
    await openPhone();
    expect(await screen.findByTestId("phone-code")).toHaveTextContent("012 345");
    expect(screen.getByRole("img", { name: "QR kód na prihlásenie" })).toBeInTheDocument();

    expect(await screen.findByTestId("known-sap", {}, { timeout: 4000 })).toHaveTextContent(SAP);
    expect(api.phonePoll.mock.calls[0]!.slice(1, 2)).toEqual([PHONE_ID]);
    expect(api.loginPunch).not.toHaveBeenCalled();

    fireEvent.click(screen.getByRole("button", { name: "Príchod" }));
    expect(await screen.findByText("Zaevidované.")).toBeInTheDocument();
    expect(api.loginPunch.mock.calls[0]![1]).toMatchObject({ loginId: LOGIN });
    expect(api.punch).not.toHaveBeenCalled();
    expect(api.phoneStart).toHaveBeenCalledTimes(1);
  });

  it("priložená karta má prednosť a neskorá odpoveď mobilu sa zahodí", async () => {
    withPhone();
    let answer: (v: unknown) => void = () => undefined;
    api.phonePoll.mockImplementation(() => new Promise((resolve) => (answer = resolve)));
    const bridge = await openPhone();
    await screen.findByTestId("phone-code");
    await waitFor(() => expect(api.phonePoll).toHaveBeenCalled(), { timeout: 4000 });

    await tapCard(bridge);
    expect(await screen.findByTestId("known-sap")).toHaveTextContent(SAP);
    await act(async () =>
      answer(
        ok({ result: "ok", loginId: LOGIN, sapId: "9000002", lastPunch: null, expiresAt: null }),
      ),
    );
    expect(screen.getByTestId("known-sap")).toHaveTextContent(SAP);
  });

  it("vypršaný kód: hlásenie a nový kód na požiadanie", async () => {
    withPhone();
    api.phonePoll.mockResolvedValueOnce(ok({ result: "expired" }));
    await openPhone();
    expect(await screen.findByText("Kód vypršal.", {}, { timeout: 4000 })).toBeInTheDocument();
    api.phoneStart.mockResolvedValue(ok({ result: "ok", id: PHONE_ID, code: "654321", ttl: 60 }));
    fireEvent.click(screen.getByRole("button", { name: "Nový kód" }));
    expect(await screen.findByTestId("phone-code")).toHaveTextContent("654 321");
  });

  it("server neodpovie na žiadosť o kód: ostáva karta, Zrušiť vráti úvod", async () => {
    withPhone();
    api.phoneStart.mockResolvedValue(down());
    await openPhone();
    expect(await screen.findByRole("alert")).toHaveTextContent(/Server je nedostupný/);
    fireEvent.click(screen.getByRole("button", { name: "Zrušiť" }));
    expect(await screen.findByText("Priložte kartu")).toBeInTheDocument();
  });
});

describe("KioskScreen: odmietnuté razenia", () => {
  const refuse = (result: "closed_month" | "card_not_valid") =>
    api.punch.mockResolvedValue(ok({ result, sapId: SAP }));
  /** Odmietnuté razenie zo skoršieho času; `sapId` null = položka z verzie, ktorá osobné číslo ešte neukladala. */
  async function parkedPunch(sapId: string | null = SAP, fp = FP, at = Date.now() - 3_600_000) {
    refuse("card_not_valid");
    return enqueueKioskPunch(
      { fp, ...(sapId ? { sapId } : {}), code: "WORK", direction: "IN" },
      new Date(at),
    );
  }
  async function tapped() {
    const bridge = await renderKiosk();
    await screen.findByTestId("queue-parked").catch(() => undefined);
    await connectReader(bridge);
    await tapCard(bridge);
    await screen.findByTestId("known-sap");
    await act(async () => undefined);
    return bridge;
  }

  it("okamžité odmietnutie nahradí „Zaevidované.“ hlásením s dôvodom", async () => {
    const bridge = await renderKiosk();
    await connectReader(bridge);
    refuse("closed_month");
    await tapCard(bridge);
    fireEvent.click(await screen.findByRole("button", { name: "Príchod" }));
    expect(
      await screen.findByText(/Server razenie neprijal: mesiac je uzavretý/),
    ).toBeInTheDocument();
    expect(screen.queryByTestId("done-note")).toBeNull();
    expect(await listKioskQueue()).toMatchObject([{ state: "parked", sap_id: SAP }]);
    expect(JSON.stringify(api.punch.mock.calls)).not.toContain(SAP);
  });

  it("zamestnanec požiada o doplnenie a razenie zmizne až po prijatej žiadosti", async () => {
    const item = await parkedPunch();
    await tapped();
    expect(await screen.findByTestId("rejected-banner")).toHaveTextContent("razenia: 1");
    fireEvent.click(screen.getByRole("button", { name: "Pozrieť a vybaviť" }));
    expect(screen.getByTestId("rejected-item")).toHaveTextContent("karta v tom čase neplatila");

    fireEvent.click(screen.getByRole("button", { name: "Požiadať o doplnenie" }));
    expect(await screen.findByTestId("rejected-notice")).toHaveTextContent(/Spojenie/);
    expect(await listKioskQueue()).toHaveLength(1);

    api.correction.mockResolvedValue(ok("closed_month"));
    fireEvent.click(screen.getByRole("button", { name: "Požiadať o doplnenie" }));
    expect(await screen.findByText(/Mesiac je uzavretý/)).toBeInTheDocument();
    expect(await listKioskQueue()).toHaveLength(1);

    api.correction.mockResolvedValue(ok("ok"));
    fireEvent.click(screen.getByRole("button", { name: "Požiadať o doplnenie" }));
    expect(await screen.findByText(/Žiadosť je odoslaná/)).toBeInTheDocument();
    expect(await listKioskQueue()).toHaveLength(0);
    expect(api.correction.mock.calls[2]!.slice(1, 3)).toEqual([
      { fp: FP },
      [{ code: "WORK", direction: "IN", atTime: item.client_time }],
    ]);
  });

  it("zahodenie treba potvrdiť", async () => {
    await parkedPunch();
    await tapped();
    fireEvent.click(await screen.findByRole("button", { name: "Pozrieť a vybaviť" }));
    fireEvent.click(screen.getByRole("button", { name: "Zahodiť" }));
    fireEvent.click(screen.getByRole("button", { name: "Nie" }));
    expect(await listKioskQueue()).toHaveLength(1);
    fireEvent.click(screen.getByRole("button", { name: "Zahodiť" }));
    fireEvent.click(screen.getByRole("button", { name: "Áno, zahodiť" }));
    expect(await screen.findByText("Zahodené.")).toBeInTheDocument();
    expect(await listKioskQueue()).toHaveLength(0);
  });

  it("cudzie razenie neukáže, ani keď tú istú kartu má dnes niekto iný; po výmene karty svoje nájde", async () => {
    await parkedPunch("9000002", FP);
    await tapped();
    expect(screen.getByTestId("queue-parked")).toBeInTheDocument();
    expect(screen.queryByTestId("rejected-banner")).toBeNull();
    cleanup();
    await parkedPunch(SAP, "e".repeat(64));
    await tapped();
    expect(await screen.findByTestId("rejected-banner")).toHaveTextContent("razenia: 1");
  });
});
