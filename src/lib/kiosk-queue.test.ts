import { IDBFactory } from "fake-indexeddb";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { KioskCall, KioskPunchOutcome, KioskPunchResult } from "./kiosk-api";
import { OFFLINE_PIN_MAX_QUEUE, type OfflinePinOutcome } from "./kiosk-offline-pin";
import type { KioskPinSender } from "./kiosk-pin-send";
import {
  DEFERRED_RETRY_MS,
  discardParkedKioskPunch,
  enqueueKioskPinPunch,
  enqueueKioskPunch,
  getKioskQueueStatus,
  isPinItem,
  KioskPinQueueFullError,
  listKioskQueue,
  refreshStatus,
  reportKioskQueue,
  startKioskSync,
  syncKioskQueue,
  triggerKioskSync,
  type KioskPunchSender,
  type KioskQueuedPin,
} from "./kiosk-queue";
import { backoffDelay } from "./offline-queue";

const FP_A = "a".repeat(64);
const FP_B = "b".repeat(64);
const KEY = "c".repeat(64);

const outcome = (result: KioskPunchResult): KioskCall<KioskPunchOutcome> => ({
  ok: true,
  value: { result, sapId: "9000001" },
});
const failure = (kind: "transport" | "other" = "transport"): KioskCall<KioskPunchOutcome> => ({
  ok: false,
  error: { kind, message: "Failed to fetch", code: null },
});

let n = 0;
const add = (fp = FP_A, minute = 0) =>
  enqueueKioskPunch(
    { fp, code: "PRICHOD", direction: "IN" },
    new Date(Date.UTC(2026, 11, 15, 8, minute)),
    () => `00000000-0000-4000-8000-${String(++n).padStart(12, "0")}`,
  );

beforeEach(async () => {
  globalThis.indexedDB = new IDBFactory();
  n = 0;
  await refreshStatus();
});

describe("enqueueKioskPunch", () => {
  it("stores the punch with the card fingerprint only and returns after the write", async () => {
    const item = await add();
    const rows = await listKioskQueue();
    expect(rows).toHaveLength(1);
    expect(rows[0]).toEqual(item);
    expect(Object.keys(item).sort()).toEqual(
      [
        "client_time",
        "client_uuid",
        "code",
        "created_at",
        "direction",
        "fp",
        "result",
        "state",
      ].sort(),
    );
    expect(item.state).toBe("pending");
    expect(item.client_time).toBe("2026-12-15T08:00:00.000Z");
    expect(getKioskQueueStatus().pending).toBe(1);
  });

  it("rejects bad input instead of queueing it", async () => {
    await expect(
      enqueueKioskPunch({ fp: "04A1B2C3", code: "PRICHOD", direction: "IN" }),
    ).rejects.toThrow();
    await expect(
      enqueueKioskPunch({ fp: FP_A.toUpperCase(), code: "PRICHOD", direction: "IN" }),
    ).rejects.toThrow();
    await expect(
      enqueueKioskPunch({ fp: FP_A, code: "PRICHOD", direction: "X" as "IN" }),
    ).rejects.toThrow();
    await expect(enqueueKioskPunch({ fp: FP_A, code: "", direction: "IN" })).rejects.toThrow();
    expect(await listKioskQueue()).toEqual([]);
  });

  it("fails (so the screen cannot confirm) when the storage write fails", async () => {
    const broken = {
      open: () => {
        throw new Error("úložisko nedostupné");
      },
    } as unknown as IDBFactory;
    globalThis.indexedDB = broken;
    await expect(add()).rejects.toThrow("úložisko nedostupné");
  });
});

describe("syncKioskQueue", () => {
  it("sends oldest first with the exact arguments and deletes ok and duplicate", async () => {
    const late = await add(FP_B, 5);
    const early = await add(FP_A, 1);
    const sent: string[] = [];
    const send: KioskPunchSender = async (key, input) => {
      expect(key).toBe(KEY);
      sent.push(input.clientUuid);
      expect(input).toMatchObject({ code: "PRICHOD", direction: "IN" });
      return outcome(sent.length === 1 ? "ok" : "duplicate");
    };
    const report = await syncKioskQueue(KEY, send);
    expect(sent).toEqual([early.client_uuid, late.client_uuid]);
    expect(report).toEqual({
      sent: 1,
      duplicates: 1,
      parked: 0,
      failed: null,
      deferred: 0,
      remaining: 0,
    });
    expect(await listKioskQueue()).toEqual([]);
  });

  it("parks a definite rejection, never resends it and never drops it by itself", async () => {
    const item = await add();
    const send = vi.fn<KioskPunchSender>(async () => outcome("closed_month"));
    const first = await syncKioskQueue(KEY, send);
    expect(first).toMatchObject({ parked: 1, sent: 0, failed: null, remaining: 0 });
    const rows = await listKioskQueue();
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      client_uuid: item.client_uuid,
      state: "parked",
      result: "closed_month",
    });
    await syncKioskQueue(KEY, send);
    expect(send).toHaveBeenCalledTimes(1);
    await refreshStatus();
    expect(getKioskQueueStatus()).toMatchObject({ pending: 0, parked: 1 });
  });

  it("keeps everything and stops at the first failure, then resumes from the same punch", async () => {
    const first = await add(FP_A, 1);
    const second = await add(FP_B, 2);
    const send = vi.fn<KioskPunchSender>(async () => failure());
    const down = await syncKioskQueue(KEY, send);
    expect(send).toHaveBeenCalledTimes(1);
    expect(down.failed?.kind).toBe("transport");
    expect(down).toMatchObject({ sent: 0, remaining: 2 });
    expect((await listKioskQueue()).map((p) => p.state)).toEqual(["pending", "pending"]);

    const order: string[] = [];
    const up: KioskPunchSender = async (_k, input) => {
      order.push(input.clientUuid);
      return outcome("ok");
    };
    const report = await syncKioskQueue(KEY, up);
    expect(order).toEqual([first.client_uuid, second.client_uuid]);
    expect(report).toMatchObject({ sent: 2, failed: null, remaining: 0 });
  });

  it("treats an unknown result or a thrown error as 'try later', never as success", async () => {
    await add();
    const unknown = await syncKioskQueue(KEY, async () => outcome("whatever" as KioskPunchResult));
    expect(unknown.failed?.kind).toBe("bad_response");
    const thrown = await syncKioskQueue(KEY, async () => {
      throw new Error("boom");
    });
    expect(thrown.failed).toMatchObject({ kind: "other", message: "boom" });
    expect(await listKioskQueue()).toHaveLength(1);
    expect((await listKioskQueue())[0]?.state).toBe("pending");
  });

  it("shares one run between concurrent calls so a punch is never sent twice at once", async () => {
    await add();
    let release: () => void = () => {};
    const gate = new Promise<void>((r) => (release = r));
    const send = vi.fn<KioskPunchSender>(async () => {
      await gate;
      return outcome("ok");
    });
    const a = syncKioskQueue(KEY, send);
    const b = syncKioskQueue(KEY, send);
    release();
    const [ra, rb] = await Promise.all([a, b]);
    expect(send).toHaveBeenCalledTimes(1);
    expect(ra).toBe(rb);
  });
});

describe("discardParkedKioskPunch", () => {
  it("removes only parked punches", async () => {
    const pending = await add(FP_A, 1);
    const parked = await add(FP_B, 2);
    await syncKioskQueue(KEY, async (_k, input) =>
      input.clientUuid === parked.client_uuid ? outcome("unknown_card") : failure(),
    );
    // prvé razenie zlyhalo ako prvé a zastavilo odosielanie, druhé je ešte čakajúce: zaparkujeme ho ručne druhým behom
    await syncKioskQueue(KEY, async (_k, input) =>
      input.clientUuid === pending.client_uuid ? outcome("ok") : outcome("unknown_card"),
    );
    expect(await discardParkedKioskPunch(pending.client_uuid)).toBe(false);
    expect(await discardParkedKioskPunch(parked.client_uuid)).toBe(true);
    expect(await listKioskQueue()).toEqual([]);
  });

  it("refuses to drop a pending punch", async () => {
    const item = await add();
    expect(await discardParkedKioskPunch(item.client_uuid)).toBe(false);
    expect(await listKioskQueue()).toHaveLength(1);
  });
});

describe("startKioskSync runtime", () => {
  // IndexedDB v testoch potrebuje skutočné časovače, preto sa opakovanie plánuje cez vlastný plánovač a spúšťa ručne.
  const scheduled: Array<{ fn: () => unknown; ms: number; cancelled: boolean }> = [];
  const schedule = (fn: () => unknown, ms: number) => {
    const entry = { fn, ms, cancelled: false };
    scheduled.push(entry);
    return entry;
  };
  const cancel = (h: unknown) => {
    (h as { cancelled: boolean }).cancelled = true;
  };
  const active = () => scheduled.filter((e) => !e.cancelled);
  const options = (send: KioskPunchSender) => ({ send, random: () => 0.5, schedule, cancel });
  beforeEach(() => {
    scheduled.length = 0;
  });

  it("reports a card rejection so the kiosk can reload its card list at once", async () => {
    await add();
    const onCardRejected = vi.fn();
    const send = vi.fn<KioskPunchSender>(async () => outcome("card_not_valid"));
    const stop = startKioskSync(() => KEY, { ...options(send), onCardRejected });
    await vi.waitFor(() => expect(onCardRejected).toHaveBeenCalledTimes(1));
    stop();
  });

  it("does not report other rejections as a card problem", async () => {
    await add();
    const onCardRejected = vi.fn();
    const send = vi.fn<KioskPunchSender>(async () => outcome("closed_month"));
    const stop = startKioskSync(() => KEY, { ...options(send), onCardRejected });
    await vi.waitFor(() => expect(getKioskQueueStatus()).toMatchObject({ parked: 1 }));
    expect(onCardRejected).not.toHaveBeenCalled();
    stop();
  });

  it("retries with growing delay after a failure and resets after success", async () => {
    await add();
    let up = false;
    const send = vi.fn<KioskPunchSender>(async () => (up ? outcome("ok") : failure()));
    const stop = startKioskSync(() => KEY, options(send));
    await vi.waitFor(() => expect(getKioskQueueStatus().failures).toBe(1));
    expect(send).toHaveBeenCalledTimes(1);
    expect(getKioskQueueStatus()).toMatchObject({ pending: 1, syncing: false });
    expect(getKioskQueueStatus().lastError?.kind).toBe("transport");
    expect(active()).toHaveLength(1);
    expect(active()[0]?.ms).toBe(backoffDelay(1, () => 0.5));
    await active()[0]?.fn();
    expect(send).toHaveBeenCalledTimes(2);
    expect(getKioskQueueStatus().failures).toBe(2);
    expect(active().at(-1)?.ms).toBe(backoffDelay(2, () => 0.5));
    expect(active().at(-1)?.ms).toBeGreaterThan(backoffDelay(1, () => 0.5));
    up = true;
    await active().at(-1)?.fn();
    expect(send).toHaveBeenCalledTimes(3);
    expect(getKioskQueueStatus()).toMatchObject({
      failures: 0,
      pending: 0,
      nextAttemptAt: null,
      lastError: null,
    });
    stop();
  });

  it("tries again at once when the network comes back and starts the delay over", async () => {
    await add();
    const send = vi.fn<KioskPunchSender>(async () => failure());
    const stop = startKioskSync(() => KEY, options(send));
    await vi.waitFor(() => expect(getKioskQueueStatus().failures).toBe(1));
    await active()[0]?.fn();
    expect(getKioskQueueStatus().failures).toBe(2);
    window.dispatchEvent(new Event("online"));
    await vi.waitFor(() => expect(send).toHaveBeenCalledTimes(3));
    await vi.waitFor(() => expect(getKioskQueueStatus().syncing).toBe(false));
    expect(getKioskQueueStatus().failures).toBe(1);
    expect(active()).toHaveLength(1);
    stop();
  });

  it("does nothing without a device key and stops cleanly", async () => {
    await add();
    const send = vi.fn<KioskPunchSender>(async () => outcome("ok"));
    const stop = startKioskSync(() => null, options(send));
    await vi.waitFor(() => expect(getKioskQueueStatus().pending).toBe(1));
    expect(send).not.toHaveBeenCalled();
    expect(scheduled).toHaveLength(0);
    stop();
    expect(await triggerKioskSync()).toBeNull();
  });

  it("cancels the pending retry on stop()", async () => {
    await add();
    const send = vi.fn<KioskPunchSender>(async () => failure());
    const stop = startKioskSync(() => KEY, options(send));
    await vi.waitFor(() => expect(getKioskQueueStatus().failures).toBe(1));
    expect(active()).toHaveLength(1);
    stop();
    expect(active()).toHaveLength(0);
    expect(getKioskQueueStatus().nextAttemptAt).toBeNull();
  });

  it("sends a punch that was queued while a run was already in flight", async () => {
    await add(FP_A, 0);
    let release: () => void = () => undefined;
    const gate = new Promise<void>((r) => (release = r));
    const send = vi.fn<KioskPunchSender>(async () => {
      await gate;
      return outcome("ok");
    });
    const stop = startKioskSync(() => KEY, { send });
    await vi.waitFor(() => expect(send).toHaveBeenCalledTimes(1));
    await add(FP_B, 1);
    const second = triggerKioskSync();
    release();
    await second;
    await vi.waitFor(async () => expect(await listKioskQueue()).toEqual([]));
    expect(send.mock.calls.map((c) => c[1].fp)).toEqual([FP_A, FP_B]);
    stop();
  });

  it("does not schedule a retry (and does not throw) when stopped while a send is in flight", async () => {
    await add();
    let release: (call: KioskCall<KioskPunchOutcome>) => void = () => undefined;
    const send = vi.fn<KioskPunchSender>(() => new Promise((resolve) => (release = resolve)));
    const stop = startKioskSync(() => KEY, options(send));
    await vi.waitFor(() => expect(send).toHaveBeenCalledTimes(1));
    stop();
    release(failure());
    await vi.waitFor(() => expect(getKioskQueueStatus().syncing).toBe(false));
    await new Promise((r) => setTimeout(r, 20));
    expect(active()).toHaveLength(0);
    expect(await listKioskQueue()).toHaveLength(1);
  });
});

// ---------------------------------------------------------------------------------------------
// PIN na kiosku bez siete (migrácia 0028)
// ---------------------------------------------------------------------------------------------

// Zapečatená dávka má v skutočnosti 344 znakov base64; test ju nahrádza vymysleným reťazcom rovnakého tvaru.
const SEALED = "A".repeat(340) + "bcd=";
const pinUuid = (i: number) => `00000000-0000-4000-9000-${String(i).padStart(12, "0")}`;
const addPin = (i = 1, minute = 0, direction: "IN" | "OUT" = "IN") =>
  enqueueKioskPinPunch(
    { sealed: SEALED, clientUuid: pinUuid(i), code: "PRICHOD", direction },
    new Date(Date.UTC(2026, 11, 17, 6, minute)),
  );
const pinOutcome = (r: OfflinePinOutcome): KioskCall<OfflinePinOutcome> => ({ ok: true, value: r });
const pinFailure = (): KioskCall<OfflinePinOutcome> => ({
  ok: false,
  error: { kind: "transport", message: "Failed to fetch", code: null },
});
const neverCard: KioskPunchSender = async () => {
  throw new Error("kartové razenie sa tu nemalo poslať");
};

describe("enqueueKioskPinPunch", () => {
  it("stores only the sealed batch (never a readable PIN or personal number) and counts as pending", async () => {
    const item = await addPin(1, 5, "OUT");
    const rows = await listKioskQueue();
    expect(rows).toEqual([item]);
    expect(Object.keys(item).sort()).toEqual(
      [
        "client_time",
        "client_uuid",
        "code",
        "created_at",
        "direction",
        "kind",
        "result",
        "sealed",
        "state",
      ].sort(),
    );
    expect(item).toMatchObject({
      kind: "pin",
      state: "pending",
      result: null,
      direction: "OUT",
      client_time: "2026-12-17T06:05:00.000Z",
    });
    expect(isPinItem(rows[0]!)).toBe(true);
    expect(getKioskQueueStatus().pending).toBe(1);
  });

  it("rejects a malformed sealed batch, uuid, direction or code instead of queueing it", async () => {
    const base = {
      sealed: SEALED,
      clientUuid: pinUuid(1),
      code: "PRICHOD",
      direction: "IN" as const,
    };
    await expect(enqueueKioskPinPunch({ ...base, sealed: "123456" })).rejects.toThrow();
    await expect(
      enqueueKioskPinPunch({ ...base, sealed: "x".repeat(344) + "!" }),
    ).rejects.toThrow();
    await expect(enqueueKioskPinPunch({ ...base, clientUuid: "nie-uuid" })).rejects.toThrow();
    await expect(enqueueKioskPinPunch({ ...base, direction: "X" as "IN" })).rejects.toThrow();
    await expect(enqueueKioskPinPunch({ ...base, code: "" })).rejects.toThrow();
    expect(await listKioskQueue()).toEqual([]);
  });

  it("accepts at most the maximum of waiting PIN entries; card punches do not count and parked ones free a place", async () => {
    for (let i = 1; i <= OFFLINE_PIN_MAX_QUEUE; i++) await addPin(i, i % 50);
    await expect(addPin(OFFLINE_PIN_MAX_QUEUE + 1)).rejects.toBeInstanceOf(KioskPinQueueFullError);
    // kartové razenie sa dá uložiť aj pri plnej fronte PIN-ov
    await add();
    expect(await listKioskQueue()).toHaveLength(OFFLINE_PIN_MAX_QUEUE + 1);
    // zaparkovaná položka už nečaká, takže uvoľní miesto
    await syncKioskQueue(
      KEY,
      async () => outcome("ok"),
      async (_k, input) => pinOutcome(input.clientUuid === pinUuid(1) ? "bad_code" : "throttled"),
    );
    const rows = await listKioskQueue();
    expect(rows.filter((r) => r.state === "parked")).toHaveLength(1);
    await expect(addPin(OFFLINE_PIN_MAX_QUEUE + 1)).resolves.toMatchObject({ kind: "pin" });
  });
});

describe("syncKioskQueue with PIN entries", () => {
  it("sends PIN entries and card punches together, oldest first, with exact arguments", async () => {
    const pin = await addPin(1, 1, "OUT");
    const card = await add(FP_A, 30);
    const order: string[] = [];
    const sendPin = vi.fn<KioskPinSender>(async (key, input) => {
      expect(key).toBe(KEY);
      expect(input).toEqual({
        sealed: SEALED,
        code: "PRICHOD",
        direction: "OUT",
        clientUuid: pin.client_uuid,
        clientTime: "2026-12-17T06:01:00.000Z",
      });
      order.push("pin");
      return pinOutcome("accepted");
    });
    const send: KioskPunchSender = async () => {
      order.push("card");
      return outcome("ok");
    };
    const report = await syncKioskQueue(KEY, send, sendPin);
    // PIN (2026-12-17 06:01) je novší ako kartové razenie z 15. 12., takže karta ide prvá
    expect(card.client_time < pin.client_time).toBe(true);
    expect(order).toEqual(["card", "pin"]);
    expect(report).toMatchObject({ sent: 2, failed: null, deferred: 0, remaining: 0 });
    expect(await listKioskQueue()).toEqual([]);
  });

  it("deletes an accepted PIN entry (accepted never reveals whether the PIN matched)", async () => {
    await addPin();
    const report = await syncKioskQueue(KEY, neverCard, async () => pinOutcome("accepted"));
    expect(report).toMatchObject({ sent: 1, parked: 0, failed: null });
    expect(await listKioskQueue()).toEqual([]);
  });

  it("parks definite rejections, never resends them and never drops them by itself", async () => {
    for (const r of ["bad_request", "bad_code", "bad_time", "disabled", "bad_seal"] as const) {
      globalThis.indexedDB = new IDBFactory();
      await refreshStatus();
      const item = await addPin();
      const sendPin = vi.fn<KioskPinSender>(async () => pinOutcome(r));
      const first = await syncKioskQueue(KEY, neverCard, sendPin);
      expect(first).toMatchObject({ parked: 1, sent: 0, failed: null, remaining: 0 });
      const rows = await listKioskQueue();
      expect(rows[0]).toMatchObject({ client_uuid: item.client_uuid, state: "parked", result: r });
      expect((rows[0] as KioskQueuedPin).sealed).toBe(SEALED);
      await syncKioskQueue(KEY, neverCard, sendPin);
      expect(sendPin).toHaveBeenCalledTimes(1);
    }
  });

  it("defers a throttled entry without blocking the entries behind it and without counting a failure", async () => {
    const throttled = await addPin(1, 1);
    const other = await addPin(2, 2);
    const card = await add(FP_B, 40);
    const sentPins: string[] = [];
    const sendPin: KioskPinSender = async (_k, input) => {
      sentPins.push(input.clientUuid);
      return pinOutcome(input.clientUuid === throttled.client_uuid ? "throttled" : "accepted");
    };
    const report = await syncKioskQueue(KEY, async () => outcome("ok"), sendPin);
    expect(sentPins).toEqual([throttled.client_uuid, other.client_uuid]);
    expect(report).toMatchObject({ sent: 2, deferred: 1, failed: null, remaining: 1 });
    const rows = await listKioskQueue();
    expect(rows.map((r) => r.client_uuid)).toEqual([throttled.client_uuid]);
    expect(rows[0]?.state).toBe("pending");
    expect(rows.some((r) => r.client_uuid === card.client_uuid)).toBe(false);
  });

  it("stops at a connection failure and keeps everything, then resumes", async () => {
    const first = await addPin(1, 1);
    const second = await addPin(2, 2);
    const down = vi.fn<KioskPinSender>(async () => pinFailure());
    const report = await syncKioskQueue(KEY, neverCard, down);
    expect(report.failed?.kind).toBe("transport");
    expect(down).toHaveBeenCalledTimes(1);
    expect(report.remaining).toBe(2);
    // razenie kartou ide inou cestou: výpadok overenia PIN-u ho nezdrží, PIN-y ostanú čakať
    await enqueueKioskPunch({ fp: "a".repeat(64), code: "WORK", direction: "IN" });
    const sendCard = vi.fn(async () => ({
      ok: true as const,
      value: { result: "ok" as const, sapId: null },
    }));
    const mixed = await syncKioskQueue(KEY, sendCard, async () => pinOutcome("unavailable"));
    expect(sendCard).toHaveBeenCalledTimes(1);
    expect(mixed).toMatchObject({ sent: 1, remaining: 2 });
    expect(mixed.failed).not.toBeNull();
    const order: string[] = [];
    await syncKioskQueue(KEY, neverCard, async (_k, input) => {
      order.push(input.clientUuid);
      return pinOutcome("accepted");
    });
    expect(order).toEqual([first.client_uuid, second.client_uuid]);
    expect(await listKioskQueue()).toEqual([]);
  });

  it("treats 'unavailable' (server has no key), an unknown result and a thrown error as 'try later', never as success", async () => {
    await addPin();
    const none = await syncKioskQueue(KEY, neverCard, async () => pinOutcome("unavailable"));
    expect(none.failed).not.toBeNull();
    const odd = await syncKioskQueue(KEY, neverCard, async () =>
      pinOutcome("hocico" as OfflinePinOutcome),
    );
    expect(odd.failed).not.toBeNull();
    const thrown = await syncKioskQueue(KEY, neverCard, async () => {
      throw new Error("boom");
    });
    expect(thrown.failed).toMatchObject({ kind: "other", message: "boom" });
    const rows = await listKioskQueue();
    expect(rows).toHaveLength(1);
    expect(rows[0]?.state).toBe("pending");
  });

  it("does not put the sealed batch or the device key into a failure message of the queue", async () => {
    await addPin();
    const report = await syncKioskQueue(KEY, neverCard, async () => pinOutcome("unavailable"));
    const text = JSON.stringify(report);
    expect(text).not.toContain(SEALED);
    expect(text).not.toContain(KEY);
  });
});

describe("startKioskSync with deferred PIN entries", () => {
  const scheduled: Array<{ fn: () => unknown; ms: number; cancelled: boolean }> = [];
  const schedule = (fn: () => unknown, ms: number) => {
    const entry = { fn, ms, cancelled: false };
    scheduled.push(entry);
    return entry;
  };
  const cancel = (h: unknown) => {
    (h as { cancelled: boolean }).cancelled = true;
  };
  const active = () => scheduled.filter((e) => !e.cancelled);
  beforeEach(() => {
    scheduled.length = 0;
  });

  it("tries a throttled entry again later without showing a failure", async () => {
    await addPin();
    let throttled = true;
    const sendPin = vi.fn<KioskPinSender>(async () =>
      pinOutcome(throttled ? "throttled" : "accepted"),
    );
    const stop = startKioskSync(() => KEY, {
      send: neverCard,
      sendPin,
      random: () => 0.5,
      schedule,
      cancel,
    });
    await vi.waitFor(() => expect(sendPin).toHaveBeenCalledTimes(1));
    await vi.waitFor(() => expect(getKioskQueueStatus().syncing).toBe(false));
    expect(getKioskQueueStatus()).toMatchObject({ failures: 0, lastError: null, pending: 1 });
    expect(active()).toHaveLength(1);
    expect(active()[0]?.ms).toBe(DEFERRED_RETRY_MS);
    throttled = false;
    await active()[0]?.fn();
    expect(sendPin).toHaveBeenCalledTimes(2);
    expect(getKioskQueueStatus().pending).toBe(0);
    stop();
  });
});

describe("reportKioskQueue (migrácia 0047)", () => {
  it("counts only waiting punches, repeats only on change or when regular", async () => {
    const seen: number[] = [];
    const send = async (_key: string, waiting: number) => void seen.push(waiting);
    await add();
    await add(FP_B, 1);
    await reportKioskQueue(KEY, true, send);
    await reportKioskQueue(KEY, false, send);
    expect(seen).toEqual([2]);
    await syncKioskQueue(KEY, async (_k, p) => outcome(p.fp === FP_A ? "ok" : "closed_month"));
    expect(await listKioskQueue()).toHaveLength(1); // zaparkované sa už neodošle
    await reportKioskQueue(KEY, false, send);
    await reportKioskQueue(KEY, true, send);
    expect(seen).toEqual([2, 0, 0]);
  });
  it("sends in order and a failure changes nothing", async () => {
    const seen: number[] = [];
    let release = () => undefined as void;
    const slow = new Promise<void>((r) => (release = r));
    await add();
    const first = reportKioskQueue(KEY, true, async (_k, w) => {
      await slow;
      seen.push(w);
      throw new Error("offline");
    });
    await syncKioskQueue(KEY, async () => outcome("ok"));
    const second = reportKioskQueue(KEY, true, async (_k, w) => void seen.push(w));
    release();
    await Promise.all([first, second]);
    expect(seen[1]).toBe(0);
    expect(seen).toHaveLength(2);
  });
  it("runs after every successful queue run, not after a failed one", async () => {
    const onSent = vi.fn();
    let ok = false;
    const stop = startKioskSync(() => KEY, {
      send: async () => (ok ? outcome("ok") : failure()),
      schedule: () => 0,
      cancel: () => undefined,
      onSent,
    });
    await add();
    await triggerKioskSync();
    const before = onSent.mock.calls.length;
    await triggerKioskSync();
    expect(onSent.mock.calls.length).toBe(before);
    ok = true;
    await triggerKioskSync();
    expect(onSent.mock.calls.length).toBeGreaterThan(before);
    stop();
  });
});
