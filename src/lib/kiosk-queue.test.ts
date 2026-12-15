import { IDBFactory } from "fake-indexeddb";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { KioskCall, KioskPunchOutcome, KioskPunchResult } from "./kiosk-api";
import {
  discardParkedKioskPunch,
  enqueueKioskPunch,
  getKioskQueueStatus,
  listKioskQueue,
  refreshStatus,
  startKioskSync,
  syncKioskQueue,
  triggerKioskSync,
  type KioskPunchSender,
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
    expect(report).toEqual({ sent: 1, duplicates: 1, parked: 0, failed: null, remaining: 0 });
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
