// Fronta razení kiosku (IndexedDB `dochadzka-kiosk`, obchod `queue`). Pravidlá sú rovnaké ako pri termináli
// (`offline-queue.ts`, AGENTS.md), len bez účtu: razenie nesie odtlačok karty, nie osobu.
//   1. Razenie sa zapíše do IndexedDB skôr, než sa ukáže potvrdenie. Ak zápis zlyhá, `enqueueKioskPunch` zlyhá
//      a obrazovka nesmie potvrdiť nič.
//   2. Zo fronty sa zmaže až po výsledku servera `ok` alebo `duplicate` (idempotentný `client_uuid`).
//   3. Trvalé odmietnutie (`isFinalRejection`: zatvorený mesiac, neplatná karta, zlý kód, zlý čas, …) sa zaparkuje:
//      nikdy sa neposiela znova v slučke a nikdy sa samo nezahodí; zahodiť ho môže len používateľ.
//   4. Všetko ostatné (výnimka, zlyhanie spojenia, nečitateľná odpoveď) je „skús neskôr“: razenie ostáva
//      vo fronte, ďalšie razenia sa neposielajú predbehnutím a opakuje sa s odstupom `backoffDelay`.
// Číslo karty (UID) sa nikdy neukladá ani neposiela; vo fronte je len odtlačok (64 hex znakov).

import { backoffDelay } from "./offline-queue";
import {
  KIOSK_PUNCH_FINAL_RESULTS,
  kioskPunch,
  type KioskCall,
  type KioskCallError,
  type KioskPunchInput,
  type KioskPunchOutcome,
  type KioskPunchRejection,
} from "./kiosk-api";
import { QUEUE_STORE, withStore } from "./kiosk-db";

export type KioskDirection = "IN" | "OUT";

export interface KioskQueuedPunch {
  client_uuid: string;
  /** Odtlačok karty (HMAC-SHA256, 64 malých hex znakov). Nikdy číslo karty. */
  fp: string;
  code: string;
  direction: KioskDirection;
  /** Čas razenia podľa hodín zariadenia (ISO 8601, UTC). */
  client_time: string;
  created_at: string;
  state: "pending" | "parked";
  /** Dôvod zaparkovania (výsledok servera), inak null. */
  result: KioskPunchRejection | null;
}

const FP = /^[0-9a-f]{64}$/;

export interface EnqueueInput {
  fp: string;
  code: string;
  direction: KioskDirection;
}

/**
 * Uloží razenie do fronty. Vráti až po úspešnom zápise (commit transakcie); pri chybe vyhodí výnimku a obrazovka
 * razenie nesmie potvrdiť. Chybný vstup je chyba programu, nie stav na opakovanie.
 */
export async function enqueueKioskPunch(
  input: EnqueueInput,
  now: Date = new Date(),
  uuid: () => string = () => crypto.randomUUID(),
): Promise<KioskQueuedPunch> {
  if (!FP.test(input.fp)) throw new Error("Odtlačok karty má neplatný tvar.");
  if (input.direction !== "IN" && input.direction !== "OUT")
    throw new Error("Neplatný smer razenia.");
  if (!input.code || input.code.length > 20) throw new Error("Neplatný kód razenia.");
  const item: KioskQueuedPunch = {
    client_uuid: uuid(),
    fp: input.fp,
    code: input.code,
    direction: input.direction,
    client_time: now.toISOString(),
    created_at: now.toISOString(),
    state: "pending",
    result: null,
  };
  await withStore(QUEUE_STORE, "readwrite", (s) => s.add(item));
  await refreshStatus();
  return item;
}

/** Všetky razenia vo fronte od najstaršieho. */
export async function listKioskQueue(): Promise<KioskQueuedPunch[]> {
  const rows = await withStore<KioskQueuedPunch[]>(QUEUE_STORE, "readonly", (s) => s.getAll());
  return rows.sort(
    (a, b) =>
      a.client_time.localeCompare(b.client_time) ||
      a.created_at.localeCompare(b.created_at) ||
      a.client_uuid.localeCompare(b.client_uuid),
  );
}

/** Zahodenie zaparkovaného razenia: len na pokyn používateľa po potvrdení. Čakajúce razenie sa takto zahodiť nedá. */
export async function discardParkedKioskPunch(uuid: string): Promise<boolean> {
  const row = await withStore<KioskQueuedPunch | undefined>(QUEUE_STORE, "readonly", (s) =>
    s.get(uuid),
  );
  if (!row || row.state !== "parked") return false;
  await withStore(QUEUE_STORE, "readwrite", (s) => s.delete(uuid));
  await refreshStatus();
  return true;
}

export interface KioskSyncReport {
  /** Razenia, ktoré server prijal (`ok`). */
  sent: number;
  /** Razenia, ktoré server už mal (`duplicate`). */
  duplicates: number;
  /** Razenia, ktoré server trvalo odmietol a zaparkovali sa. */
  parked: number;
  /** Prvá chyba, pri ktorej sa odosielanie zastavilo (zvyšok ostáva vo fronte); inak null. */
  failed: KioskCallError | null;
  /** Čakajúce razenia, ktoré ostali vo fronte. */
  remaining: number;
}

export type KioskPunchSender = (
  key: string,
  input: KioskPunchInput,
) => Promise<KioskCall<KioskPunchOutcome>>;

let running: Promise<KioskSyncReport> | null = null;

/**
 * Odošle čakajúce razenia po jednom, od najstaršieho. Súbežné volania zdieľajú jeden beh (jedno razenie sa tak
 * nikdy neodosiela dvakrát naraz). Po prvej chybe sa zastaví, aby sa razenia neposielali mimo poradia.
 */
export function syncKioskQueue(
  key: string,
  send: KioskPunchSender = kioskPunch,
): Promise<KioskSyncReport> {
  if (!running) {
    running = runSync(key, send).finally(() => {
      running = null;
    });
  }
  return running;
}

async function runSync(key: string, send: KioskPunchSender): Promise<KioskSyncReport> {
  const report: KioskSyncReport = { sent: 0, duplicates: 0, parked: 0, failed: null, remaining: 0 };
  const pending = (await listKioskQueue()).filter((p) => p.state === "pending");
  for (const item of pending) {
    let call: KioskCall<KioskPunchOutcome>;
    try {
      call = await send(key, {
        fp: item.fp,
        code: item.code,
        direction: item.direction,
        clientUuid: item.client_uuid,
        clientTime: item.client_time,
      });
    } catch (e) {
      call = {
        ok: false,
        error: { kind: "other", message: e instanceof Error ? e.message : String(e), code: null },
      };
    }
    if (!call.ok) {
      report.failed = call.error;
      break;
    }
    const result = call.value.result;
    if (result === "ok" || result === "duplicate") {
      await withStore(QUEUE_STORE, "readwrite", (s) => s.delete(item.client_uuid));
      if (result === "ok") report.sent += 1;
      else report.duplicates += 1;
    } else if ((KIOSK_PUNCH_FINAL_RESULTS as readonly string[]).includes(result)) {
      await withStore(QUEUE_STORE, "readwrite", (s) =>
        s.put({
          ...item,
          state: "parked",
          result: result as KioskPunchRejection,
        } satisfies KioskQueuedPunch),
      );
      report.parked += 1;
    } else {
      // Neznámy výsledok: nikdy ho nepovažuj za úspech ani za trvalé odmietnutie.
      report.failed = { kind: "bad_response", message: "Neznámy výsledok razenia.", code: null };
      break;
    }
  }
  report.remaining = (await listKioskQueue()).filter((p) => p.state === "pending").length;
  return report;
}

// ---------------------------------------------------------------------------------------------
// Stav a plánovanie opakovania
// ---------------------------------------------------------------------------------------------

export interface KioskQueueStatus {
  pending: number;
  parked: number;
  /** Počet po sebe idúcich zlyhaní odosielania (0 = posledný pokus prešiel alebo nič nebolo treba). */
  failures: number;
  /** Čas (ms od epochy) plánovaného ďalšieho pokusu, inak null. */
  nextAttemptAt: number | null;
  lastError: KioskCallError | null;
  syncing: boolean;
}

let status: KioskQueueStatus = {
  pending: 0,
  parked: 0,
  failures: 0,
  nextAttemptAt: null,
  lastError: null,
  syncing: false,
};
const listeners = new Set<() => void>();
let snapshot: Readonly<KioskQueueStatus> = status;

function publish(next: Partial<KioskQueueStatus>) {
  status = { ...status, ...next };
  snapshot = status;
  for (const l of listeners) l();
}

export const getKioskQueueStatus = (): Readonly<KioskQueueStatus> => snapshot;

export function subscribeKioskQueue(listener: () => void): () => void {
  listeners.add(listener);
  return () => void listeners.delete(listener);
}

/** Prečíta počty z úložiska (čakajúce a zaparkované). */
export async function refreshStatus(): Promise<void> {
  try {
    const all = await listKioskQueue();
    publish({
      pending: all.filter((p) => p.state === "pending").length,
      parked: all.filter((p) => p.state === "parked").length,
    });
  } catch {
    /* úložisko je nedostupné: počty ostanú, razenie samo zlyhá pri zápise */
  }
}

interface Runtime {
  getKey: () => string | null;
  send: KioskPunchSender;
  random: () => number;
  schedule: (fn: () => unknown, ms: number) => unknown;
  cancel: (handle: unknown) => void;
}
let runtime: Runtime | null = null;
let timer: unknown = null;

function clearTimer() {
  if (timer !== null && runtime) runtime.cancel(timer);
  timer = null;
  if (status.nextAttemptAt !== null) publish({ nextAttemptAt: null });
}

/**
 * Pokúsi sa odoslať frontu (ak je spustený beh, kľúč zariadenia a čo odosielať). Po zlyhaní naplánuje ďalší pokus
 * s rastúcim odstupom, po úspechu odstup vynuluje. `reset` (návrat siete, ručné odoslanie) začne odstup odznova.
 */
export async function triggerKioskSync(reset = false): Promise<KioskSyncReport | null> {
  const rt = runtime;
  if (!rt) return null;
  const key = rt.getKey();
  if (!key) {
    await refreshStatus();
    return null;
  }
  if (reset) publish({ failures: 0 });
  clearTimer();
  publish({ syncing: true });
  let report: KioskSyncReport;
  try {
    report = await syncKioskQueue(key, rt.send);
  } finally {
    publish({ syncing: false });
  }
  await refreshStatus();
  if (report.failed) {
    // Beh sa mohol počas odosielania zastaviť (stránka sa zatvorila, kiosk bol zrušený): nič ďalšie sa neplánuje.
    if (runtime !== rt) return report;
    const failures = status.failures + 1;
    const delay = backoffDelay(failures, rt.random);
    publish({ failures, lastError: report.failed, nextAttemptAt: Date.now() + delay });
    timer = rt.schedule(() => triggerKioskSync(), delay);
  } else {
    publish({ failures: 0, lastError: null });
  }
  return report;
}

export interface StartKioskSyncOptions {
  send?: KioskPunchSender;
  random?: () => number;
  /** Plánovač opakovania (predvolene setTimeout); testy ho nahrádzajú, lebo IndexedDB nezničí falošné časovače. */
  schedule?: (fn: () => unknown, ms: number) => unknown;
  cancel?: (handle: unknown) => void;
}

/**
 * Spustí odosielanie fronty: hneď, po každom návrate siete (`online`) a po každom zápise cez `triggerKioskSync`.
 * Beh je jeden (nie po jednom pre každú obrazovku). Vráti funkciu, ktorá ho zastaví; fronta ostáva v úložisku.
 */
export function startKioskSync(
  getKey: () => string | null,
  options: StartKioskSyncOptions = {},
): () => void {
  runtime = {
    getKey,
    send: options.send ?? kioskPunch,
    random: options.random ?? Math.random,
    schedule: options.schedule ?? ((fn, ms) => setTimeout(fn, ms)),
    cancel: options.cancel ?? ((h) => clearTimeout(h as ReturnType<typeof setTimeout>)),
  };
  const onOnline = () => void triggerKioskSync(true);
  if (typeof window !== "undefined") window.addEventListener("online", onOnline);
  void triggerKioskSync(true);
  return () => {
    if (typeof window !== "undefined") window.removeEventListener("online", onOnline);
    clearTimer();
    runtime = null;
  };
}
