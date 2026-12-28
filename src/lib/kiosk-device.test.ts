import { IDBFactory } from "fake-indexeddb";
import { beforeEach, describe, expect, it } from "vitest";
import { isDeviceKey, type KioskSync } from "./kiosk-api";
import {
  clearKioskSnapshot,
  clearKioskTerminalConfig,
  clockLooksWrong,
  clockSkewMinutes,
  findKioskCard,
  getKioskDeviceKey,
  getOrCreateKioskDeviceKey,
  loadKioskSnapshot,
  loadKioskTerminalConfig,
  replaceKioskDeviceKey,
  saveKioskSnapshot,
  saveKioskTerminalConfig,
  snapshotFromSync,
} from "./kiosk-device";
import { metaPut } from "./kiosk-db";
import { parseTerminalConfig } from "./terminal-actions";

const CARD_KEY = "0123456789abcdef".repeat(4);
const FP_A = "a".repeat(64);
const FP_B = "b".repeat(64);

const sync = (over: Partial<KioskSync> = {}): KioskSync => ({
  serverTime: "2026-12-15T08:05:00.000Z",
  kioskId: "kiosk-1",
  label: "Vchod A",
  cardKey: CARD_KEY,
  cards: [{ fp: FP_A, sapId: "9000001" }],
  pinLogin: false,
  phoneLogin: false,
  ...over,
});

beforeEach(() => {
  globalThis.indexedDB = new IDBFactory();
});

describe("device key", () => {
  it("is created once, has the right shape and survives reopening the database", async () => {
    expect(await getKioskDeviceKey()).toBeNull();
    const first = await getOrCreateKioskDeviceKey();
    expect(first.created).toBe(true);
    expect(isDeviceKey(first.key)).toBe(true);
    const again = await getOrCreateKioskDeviceKey();
    expect(again).toMatchObject({ key: first.key, created: false });
    expect(await getKioskDeviceKey()).toBe(first.key);
  });

  it("ignores a stored value with a wrong shape and makes a new key", async () => {
    await metaPut("device_key", "nie-je-kluc");
    expect(await getKioskDeviceKey()).toBeNull();
    const made = await getOrCreateKioskDeviceKey();
    expect(made.created).toBe(true);
    expect(isDeviceKey(made.key)).toBe(true);
  });
});

describe("replacing the device key (re-pairing a revoked kiosk)", () => {
  it("stores a new valid key that differs from the old one and drops the card copy", async () => {
    const { key: oldKey } = await getOrCreateKioskDeviceKey();
    await saveKioskSnapshot(snapshotFromSync(sync())!);

    const newKey = await replaceKioskDeviceKey();

    expect(isDeviceKey(newKey)).toBe(true);
    expect(newKey).not.toBe(oldKey);
    expect(await getKioskDeviceKey()).toBe(newKey);
    expect(await loadKioskSnapshot()).toBeNull();
    // the next start reuses the new key instead of making yet another one
    expect(await getOrCreateKioskDeviceKey()).toMatchObject({ key: newKey, created: false });
  });

  it("works on a device that has no key yet", async () => {
    const key = await replaceKioskDeviceKey();
    expect(await getKioskDeviceKey()).toBe(key);
  });
});

describe("snapshot", () => {
  it("is built from kiosk_sync with the clock offset and round-trips through storage", async () => {
    const now = new Date("2026-12-15T08:00:00.000Z");
    const snap = snapshotFromSync(sync(), now);
    expect(snap).toEqual({
      kioskId: "kiosk-1",
      label: "Vchod A",
      cardKey: CARD_KEY,
      cards: [{ fp: FP_A, sapId: "9000001" }],
      pinLogin: false,
      phoneLogin: false,
      fetchedAt: "2026-12-15T08:00:00.000Z",
      clockOffsetMs: 5 * 60_000,
    });
    expect(await loadKioskSnapshot()).toBeNull();
    await saveKioskSnapshot(snap!);
    expect(await loadKioskSnapshot()).toEqual(snap);
    await clearKioskSnapshot();
    expect(await loadKioskSnapshot()).toBeNull();
  });

  it("keeps the phone_login switch and treats a snapshot stored before 0038 as switched off", async () => {
    const on = snapshotFromSync(sync({ phoneLogin: true }), new Date("2026-12-15T08:00:00.000Z"))!;
    await saveKioskSnapshot(on);
    expect((await loadKioskSnapshot())?.phoneLogin).toBe(true);
    const { phoneLogin: _omit, ...old } = on;
    await saveKioskSnapshot(old as typeof on);
    expect((await loadKioskSnapshot())?.phoneLogin).toBe(false);
  });

  it("keeps the pin_login switch and treats a snapshot stored before 0027 as switched off", async () => {
    const on = snapshotFromSync(sync({ pinLogin: true }), new Date("2026-12-15T08:00:00.000Z"))!;
    expect(on.pinLogin).toBe(true);
    await saveKioskSnapshot(on);
    expect((await loadKioskSnapshot())?.pinLogin).toBe(true);
    // Kópia uložená staršou verziou kiosku pole nemá.
    const { pinLogin: _omit, ...old } = on;
    void _omit;
    await metaPut("sync", old);
    expect((await loadKioskSnapshot())?.pinLogin).toBe(false);
  });

  it("is not created when the server sent no card key (kiosk not approved or revoked)", () => {
    expect(snapshotFromSync(sync({ cardKey: null }))).toBeNull();
    expect(snapshotFromSync(sync({ cardKey: "xyz" }))).toBeNull();
  });

  it("ignores a stored snapshot with a wrong shape", async () => {
    await metaPut("sync", { kioskId: 1, cards: "nope" });
    expect(await loadKioskSnapshot()).toBeNull();
  });

  it("does not store anything but fingerprints and personal numbers of cards", () => {
    const snap = snapshotFromSync(sync())!;
    expect(Object.keys(snap.cards[0]!).sort()).toEqual(["fp", "sapId"]);
  });
});

describe("terminal config copy (buttons and code names from Access)", () => {
  const config = () =>
    parseTerminalConfig(
      "2026.12.23.1800",
      {
        rules: { correction_deadline_day: 5 },
        interruptions: [
          { code: 2, name: "Lekár", terminal_button: true, terminal_order: 1 },
          { code: 9, name: "Školenie" },
        ],
        terminal_code_map: [
          { code: "DOCTOR", interruption: 2 },
          { code: "TRAINING", interruption: 9 },
        ],
      },
      3,
    )!;

  it("round-trips through storage and has no copy until the first download", async () => {
    expect(await loadKioskTerminalConfig()).toBeNull();
    await saveKioskTerminalConfig(config());
    expect(await loadKioskTerminalConfig()).toEqual(config());
    await clearKioskTerminalConfig();
    expect(await loadKioskTerminalConfig()).toBeNull();
  });

  it("ignores a stored copy with a wrong shape", async () => {
    await metaPut("terminal_config", { version: 1, buttons: "x" });
    expect(await loadKioskTerminalConfig()).toBeNull();
  });

  it("is dropped together with the card copy and with a replaced device key, the card copy is independent", async () => {
    await saveKioskSnapshot(snapshotFromSync(sync())!);
    await saveKioskTerminalConfig(config());
    await clearKioskSnapshot();
    expect(await loadKioskSnapshot()).toBeNull();
    expect(await loadKioskTerminalConfig()).toBeNull();

    await getOrCreateKioskDeviceKey();
    await saveKioskTerminalConfig(config());
    await replaceKioskDeviceKey();
    expect(await loadKioskTerminalConfig()).toBeNull();

    // vymazanie samotnej konfigurácie nezoberie zoznam kariet
    await saveKioskSnapshot(snapshotFromSync(sync())!);
    await saveKioskTerminalConfig(config());
    await clearKioskTerminalConfig();
    expect(await loadKioskSnapshot()).not.toBeNull();
  });

  it("holds only buttons, request types and code names, no personal data", () => {
    expect(Object.keys(config()).sort()).toEqual([
      "buttons",
      "correctionDeadlineDay",
      "names",
      "ord",
      "requests",
      "version",
    ]);
  });
});

describe("card lookup and clock check", () => {
  const snap = snapshotFromSync(sync(), new Date("2026-12-15T08:00:00.000Z"))!;

  it("finds a card by fingerprint and knows an unknown one", () => {
    expect(findKioskCard(snap, FP_A)).toEqual({ fp: FP_A, sapId: "9000001" });
    expect(findKioskCard(snap, FP_B)).toBeUndefined();
    expect(findKioskCard(null, FP_A)).toBeUndefined();
  });

  it("warns only when the device clock is off by more than the limit", () => {
    expect(clockSkewMinutes(snap)).toBe(5);
    expect(clockLooksWrong(snap)).toBe(false);
    expect(clockLooksWrong({ ...snap, clockOffsetMs: 6 * 60_000 })).toBe(true);
    expect(clockLooksWrong({ ...snap, clockOffsetMs: -6 * 60_000 })).toBe(true);
    expect(clockLooksWrong({ ...snap, clockOffsetMs: 6 * 60_000 }, 10)).toBe(false);
  });
});
