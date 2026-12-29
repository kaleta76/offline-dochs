// Fronta razení kiosku (IndexedDB `dochadzka-kiosk`, obchod `queue`). Pravidlá sú rovnaké ako pri termináli
// (`offline-queue.ts`, AGENTS.md), len bez účtu: razenie nesie odtlačok karty. Osobné číslo ostáva len v kiosku (na server
// nejde) a slúži na to, aby odmietnuté razenie našlo svojho človeka (kiosk-rejected.ts).
//   1. Razenie sa zapíše do IndexedDB skôr, než sa ukáže potvrdenie. Ak zápis zlyhá, `enqueueKioskPunch` zlyhá
//      a obrazovka nesmie potvrdiť nič.
//   2. Zo fronty sa zmaže až po výsledku servera `ok` alebo `duplicate` (idempotentný `client_uuid`).
//   3. Trvalé odmietnutie (`isFinalRejection`: zatvorený mesiac, neplatná karta, zlý kód, zlý čas, …) sa zaparkuje:
//      nikdy sa neposiela znova v slučke a nikdy sa samo nezahodí; zahodiť ho môže len používateľ.
//   4. Všetko ostatné (výnimka, zlyhanie spojenia, nečitateľná odpoveď) je „skús neskôr“: razenie ostáva
//      vo fronte, ďalšie razenia sa neposielajú predbehnutím a opakuje sa s odstupom `backoffDelay`.
// Číslo karty (UID) sa nikdy neukladá ani neposiela; vo fronte je len odtlačok (64 hex znakov).
//
// PIN na kiosku bez siete (migrácia 0028): vo fronte sú aj položky `kind: "pin"` so zapečatenou dávkou (PIN + osobné číslo,
// pozri kiosk-offline-pin.ts); čitateľný PIN sa nikdy neukladá. Platia pre ne tie isté pravidlá, plus:
//   5. Server vždy odpovie `accepted` (neprezradí, či PIN sedel); zlé PIN-y a nepovolené razenia zapíše ako nepotvrdené
//      a zamestnanec ich po prihlásení doplní ako zabudnuté razenie.
//   6. `throttled` (kiosk mal veľa zlých PIN-ov) položku odloží: ostáva čakať, ale neblokuje razenia za ňou. Rovnako, keď PIN-y
//      nemá kto overiť (`unavailable`, chyba serverovej funkcie): ďalšie PIN-y počkajú, razenia kartou idú inou cestou a pošlú sa.
//   7. Najviac OFFLINE_PIN_MAX_QUEUE čakajúcich PIN-ov; viac sa nepríjme (obmedzuje hádanie naslepo).

import { backoffDelay } from "./offline-queue";
import {
  KIOSK_PUNCH_FINAL_RESULTS,
  kioskPunch,
  kioskQueueReport,
  type KioskCall,
  type KioskCallError,
  type KioskPunchInput,
  type KioskPunchOutcome,
  type KioskPunchRejection,
} from "./kiosk-api";
import { trustedNow } from "./kiosk-clock";
import { QUEUE_STORE, withStore } from "./kiosk-db";
import { OFFLINE_PIN_MAX_QUEUE, SEALED_RE, type OfflinePinOutcome } from "./kiosk-offline-pin";
import { sendKioskPin, type KioskPinSender } from "./kiosk-pin-send";

export type KioskDirection = "IN" | "OUT";

export interface KioskQueuedPunch {
  client_uuid: string;
  /** Odtlačok karty (HMAC-SHA256, 64 malých hex znakov). Nikdy číslo karty. */
  fp: string;
  /** Osobné číslo držiteľa v čase razenia; len pre kiosk, server ho nedostane. Staršie položky ho nemajú. */
  sap_id?: string;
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
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** Položka fronty s PIN-om na dodatočné overenie. Žiadny čitateľný PIN ani osobné číslo: len zapečatená dávka. */
export interface KioskQueuedPin {
  kind: "pin";
  client_uuid: string;
  sealed: string;
  code: string;
  direction: KioskDirection;
  client_time: string;
  created_at: string;
  state: "pending" | "parked";
  /** Dôvod zaparkovania (výsledok servera), inak null. */
  result: KioskPinParkReason | null;
}

/** Výsledky servera, po ktorých sa PIN-položka zaparkuje (neopakuje sa). */
export const KIOSK_PIN_PARK_RESULTS = [
  "bad_request",
  "bad_code",
  "bad_time",
  "disabled",
  "bad_seal",
] as const;
export type KioskPinParkReason = (typeof KIOSK_PIN_PARK_RESULTS)[number];

export type KioskQueueItem = KioskQueuedPunch | KioskQueuedPin;
export const isPinItem = (item: KioskQueueItem): item is KioskQueuedPin =>
  "kind" in item && item.kind === "pin";

/** Fronta už má najviac povolený počet čakajúcich PIN-ov. */
export class KioskPinQueueFullError extends Error {
  constructor() {
    super("Fronta PIN-ov je plná.");
    this.name = "KioskPinQueueFullError";
  }
}

export interface EnqueueInput {
  fp: string;
  sapId?: string;
  code: string;
  direction: KioskDirection;
}

/**
 * Uloží razenie do fronty. Vráti až po úspešnom zápise (commit transakcie); pri chybe vyhodí výnimku a obrazovka
 * razenie nesmie potvrdiť. Chybný vstup je chyba programu, nie stav na opakovanie.
 */
export async function enqueueKioskPunch(
  input: EnqueueInput,
  now: Date = trustedNow(),
  uuid: () => string = () => crypto.randomUUID(),
): Promise<KioskQueuedPunch> {
  if (!FP.test(input.fp)) throw new Error("Odtlačok karty má neplatný tvar.");
  if (input.direction !== "IN" && input.direction !== "OUT")
    throw new Error("Neplatný smer razenia.");
  if (!input.code || input.code.length > 20) throw new Error("Neplatný kód razenia.");
  const item: KioskQueuedPunch = {
    client_uuid: uuid(),
    fp: input.fp,
    ...(input.sapId ? { sap_id: input.sapId } : {}),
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

export interface EnqueuePinInput {
  /** Zapečatená dávka (kiosk-offline-pin.ts), zviazaná s `clientUuid`. */
  sealed: string;
  clientUuid: string;
  code: string;
  direction: KioskDirection;
}

/**
 * Uloží do fronty PIN na dodatočné overenie serverom. Vráti až po úspešnom zápise; pri plnej fronte vyhodí
 * `KioskPinQueueFullError` a obrazovka nesmie potvrdiť nič. Čas razenia je čas na hodinách kiosku.
 */
export async function enqueueKioskPinPunch(
  input: EnqueuePinInput,
  now: Date = trustedNow(),
): Promise<KioskQueuedPin> {
  if (!SEALED_RE.test(input.sealed)) throw new Error("Zapečatená dávka má neplatný tvar.");
  if (!UUID_RE.test(input.clientUuid)) throw new Error("Neplatný identifikátor razenia.");
  if (input.direction !== "IN" && input.direction !== "OUT")
    throw new Error("Neplatný smer razenia.");
  if (!input.code || input.code.length > 20) throw new Error("Neplatný kód razenia.");
  const waiting = (await listKioskQueue()).filter((p) => isPinItem(p) && p.state === "pending");
  if (waiting.length >= OFFLINE_PIN_MAX_QUEUE) throw new KioskPinQueueFullError();
  const item: KioskQueuedPin = {
    kind: "pin",
    client_uuid: input.clientUuid,
    sealed: input.sealed,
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
export async function listKioskQueue(): Promise<KioskQueueItem[]> {
  const rows = await withStore<KioskQueueItem[]>(QUEUE_STORE, "readonly", (s) => s.getAll());
  return rows.sort(
    (a, b) =>
      a.client_time.localeCompare(b.client_time) ||
      a.created_at.localeCompare(b.created_at) ||
      a.client_uuid.localeCompare(b.client_uuid),
  );
}

/** Zahodenie zaparkovaného razenia: len na pokyn používateľa po potvrdení. Čakajúce razenie sa takto zahodiť nedá. */
export async function discardParkedKioskPunch(uuid: string): Promise<boolean> {
  const row = await withStore<KioskQueueItem | undefined>(QUEUE_STORE, "readonly", (s) =>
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
  /** Prvá chyba odosielania (razenie, ktorého sa týka, ostáva vo fronte a skúsi sa neskôr); inak null. */
  failed: KioskCallError | null;
  /** PIN-položky, ktoré server odložil (`throttled`): ostali čakať, neblokujú ostatné a skúsia sa neskôr. */
  deferred: number;
  /** Čakajúce razenia, ktoré ostali vo fronte. */
  remaining: number;
  /** Server odmietol razenie kvôli karte (`unknown_card`, `card_not_valid`): lokálny zoznam kariet je zastaraný. */
  cardRejected?: true;
}

export type KioskPunchSender = (
  key: string,
  input: KioskPunchInput,
) => Promise<KioskCall<KioskPunchOutcome>>;

let running: Promise<KioskSyncReport> | null = null;

/**
 * Odošle čakajúce razenia po jednom, od najstaršieho. Súbežné volania zdieľajú jeden beh (jedno razenie sa tak
 * nikdy neodosiela dvakrát naraz). Po prvej chybe razenia kartou sa zastaví, aby sa razenia neposielali mimo poradia; chyba PIN-u
 * zastaví len ďalšie PIN-y.
 */
export function syncKioskQueue(
  key: string,
  send: KioskPunchSender = kioskPunch,
  sendPin: KioskPinSender = sendKioskPin,
): Promise<KioskSyncReport> {
  if (!running) {
    running = runSync(key, send, sendPin).finally(() => {
      running = null;
    });
  }
  return running;
}

async function runSync(
  key: string,
  send: KioskPunchSender,
  sendPin: KioskPinSender,
): Promise<KioskSyncReport> {
  const report: KioskSyncReport = {
    sent: 0,
    duplicates: 0,
    parked: 0,
    failed: null,
    deferred: 0,
    remaining: 0,
  };
  const pending = (await listKioskQueue()).filter((p) => p.state === "pending");
  let pinDown = false;
  for (const item of pending) {
    if (isPinItem(item)) {
      if (!pinDown) pinDown = (await sendPinItem(key, item, sendPin, report)) === "stop";
      continue;
    }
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
      if (result === "unknown_card" || result === "card_not_valid") report.cardRejected = true;
    } else {
      // Neznámy výsledok: nikdy ho nepovažuj za úspech ani za trvalé odmietnutie.
      report.failed = { kind: "bad_response", message: "Neznámy výsledok razenia.", code: null };
      break;
    }
  }
  report.remaining = (await listKioskQueue()).filter((p) => p.state === "pending").length;
  return report;
}

/**
 * Odošle jednu PIN-položku a upraví hlásenie. Vráti "stop", keď sa ďalšie PIN-y v tomto behu nemajú skúšať (chyba spojenia alebo
 * neznámy výsledok), inak "next". `throttled` položku len odloží.
 */
async function sendPinItem(
  key: string,
  item: KioskQueuedPin,
  sendPin: KioskPinSender,
  report: KioskSyncReport,
): Promise<"next" | "stop"> {
  let call: KioskCall<OfflinePinOutcome>;
  try {
    call = await sendPin(key, {
      sealed: item.sealed,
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
    return "stop";
  }
  const result = call.value;
  if (result === "accepted") {
    await withStore(QUEUE_STORE, "readwrite", (s) => s.delete(item.client_uuid));
    report.sent += 1;
    return "next";
  }
  if (result === "throttled") {
    report.deferred += 1;
    return "next";
  }
  if ((KIOSK_PIN_PARK_RESULTS as readonly string[]).includes(result)) {
    await withStore(QUEUE_STORE, "readwrite", (s) =>
      s.put({
        ...item,
        state: "parked",
        result: result as KioskPinParkReason,
      } satisfies KioskQueuedPin),
    );
    report.parked += 1;
    return "next";
  }
  // `unavailable` (server nemá kľúč) alebo neznámy výsledok: nikdy to nie je úspech ani trvalé odmietnutie.
  report.failed = {
    kind: "other",
    message: "Server zatiaľ nevie overiť PIN.",
    code: null,
  };
  return "stop";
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

/** Po akej dobe sa skúsia znova PIN-položky, ktoré server odložil (`throttled`). */
export const DEFERRED_RETRY_MS = 5 * 60_000;

interface Runtime {
  getKey: () => string | null;
  send: KioskPunchSender;
  sendPin: KioskPinSender;
  random: () => number;
  schedule: (fn: () => unknown, ms: number) => unknown;
  cancel: (handle: unknown) => void;
  onCardRejected?: (() => void) | undefined;
  onSent?: (() => void) | undefined;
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
    report = await syncKioskQueue(key, rt.send, rt.sendPin);
  } finally {
    publish({ syncing: false });
  }
  await refreshStatus();
  if (report.cardRejected && runtime === rt) rt.onCardRejected?.();
  if (report.failed) {
    // Beh sa mohol počas odosielania zastaviť (stránka sa zatvorila, kiosk bol zrušený): nič ďalšie sa neplánuje.
    if (runtime !== rt) return report;
    const failures = status.failures + 1;
    const delay = backoffDelay(failures, rt.random);
    publish({ failures, lastError: report.failed, nextAttemptAt: Date.now() + delay });
    timer = rt.schedule(() => triggerKioskSync(), delay);
  } else {
    publish({ failures: 0, lastError: null });
    if (runtime === rt) rt.onSent?.();
    // Odložené PIN-položky (server hlási veľa zlých PIN-ov z tohto kiosku) sa skúsia znova o niekoľko minút.
    if (report.deferred > 0 && runtime === rt)
      timer = rt.schedule(() => triggerKioskSync(), DEFERRED_RETRY_MS);
    // Razenie pribudlo počas odosielania (beh už mal svoj zoznam): odošle sa hneď, nie až s ďalším razením.
    if (report.remaining > report.deferred && runtime === rt) await triggerKioskSync();
  }
  return report;
}

export interface StartKioskSyncOptions {
  send?: KioskPunchSender;
  sendPin?: KioskPinSender;
  random?: () => number;
  /** Plánovač opakovania (predvolene setTimeout); testy ho nahrádzajú, lebo IndexedDB nezničí falošné časovače. */
  schedule?: (fn: () => unknown, ms: number) => unknown;
  cancel?: (handle: unknown) => void;
  /** Volá sa, keď server odmietol razenie kvôli karte; kiosk vtedy hneď obnoví zoznam kariet. */
  onCardRejected?: () => void;
  /** Volá sa po každom behu bez chyby; kiosk vtedy nahlási serveru počet čakajúcich razení, ak sa zmenil. */
  onSent?: () => void;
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
    sendPin: options.sendPin ?? sendKioskPin,
    random: options.random ?? Math.random,
    schedule: options.schedule ?? ((fn, ms) => setTimeout(fn, ms)),
    cancel: options.cancel ?? ((h) => clearTimeout(h as ReturnType<typeof setTimeout>)),
    onCardRejected: options.onCardRejected,
    onSent: options.onSent,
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

// ---------------------------------------------------------------------------------------------
// Hlásenie počtu čakajúcich razení (migrácia 0047): server podľa neho vie, či je dávka pre HR úplná.
// ---------------------------------------------------------------------------------------------
let reported: { key: string; waiting: number } | null = null;
let reporting: Promise<void> = Promise.resolve();

/**
 * Nahlási, koľko razení kiosk ešte neodoslal (zaparkované sa už neodošlú, nepočítajú sa). `always` = pravidelné hlásenie, inak len pri
 * zmene. Hlásenia idú za sebou a počet sa číta až pred odoslaním, aby staršie číslo neprebilo novšie. Chyba razenie nikdy neovplyvní.
 */
export function reportKioskQueue(
  key: string,
  always: boolean,
  send: (key: string, waiting: number) => Promise<unknown> = kioskQueueReport,
): Promise<void> {
  reporting = reporting.then(async () => {
    try {
      const waiting = (await listKioskQueue()).filter((p) => p.state === "pending").length;
      if (!always && reported?.key === key && reported.waiting === waiting) return;
      reported = { key, waiting };
      await send(key, waiting);
    } catch {
      /* skúsi sa pri ďalšom pravidelnom hlásení */
    }
  });
  return reporting;
}
