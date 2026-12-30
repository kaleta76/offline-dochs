import { useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore } from "react";
import {
  Briefcase,
  CheckCircle2,
  CircleEllipsis,
  Coffee,
  Footprints,
  Home,
  KeyRound,
  LogIn,
  LogOut,
  Nfc,
  Smartphone,
  Stethoscope,
  Users,
  Utensils,
  Volume2,
  VolumeX,
} from "lucide-react";
import { Button } from "@/components/ui/button";
import {
  BRIDGE_DEFAULT_PORT,
  BRIDGE_ENABLED_KEY,
  BRIDGE_PORT_KEY,
  CardReaderClient,
  initialSnapshot,
  parsePort,
  type CardEvent,
  type ReaderSnapshot,
  type SocketLike,
} from "@/lib/card-reader";
import {
  KioskPinFlow,
  type PinFlowKind,
  type PinLoggedIn,
  type PinSealed,
} from "@/components/KioskPin";
import { KioskApprovals } from "@/components/KioskApprovals";
import { KioskForgot } from "@/components/KioskForgot";
import { KioskRejected } from "@/components/KioskRejected";
import { KioskMonth } from "@/components/KioskMonth";
import { KioskPhone } from "@/components/KioskPhone";
import { KioskService, ServiceTitle } from "@/components/KioskService";
import { KioskUnverified } from "@/components/KioskUnverified";
import {
  kioskApprovalInfo,
  kioskLoginPunch,
  kioskTap,
  kioskUnverifiedList,
  type KioskApprovalInfo,
  type KioskIdentity,
  type KioskTap,
  type KioskUnverifiedItem,
} from "@/lib/kiosk-api";
import { cardFingerprint, shortUid } from "@/lib/kiosk-card";
import { clockLooksWrong, clockSkewMinutes, findKioskCard } from "@/lib/kiosk-device";
import {
  enqueueKioskPinPunch,
  enqueueKioskPunch,
  getKioskQueueStatus,
  KioskPinQueueFullError,
  listKioskQueue,
  subscribeKioskQueue,
  triggerKioskSync,
  type KioskQueueItem,
} from "@/lib/kiosk-queue";
import { kioskPunchLabeler } from "@/lib/kiosk-month";
import { isMyRejected, rejectionReason } from "@/lib/kiosk-rejected";
import {
  fullDayCodes,
  terminalActions,
  type TerminalAction,
  type TerminalIcon,
} from "@/lib/terminal-actions";
import { OVERTIME_HINT } from "@/lib/engine";
import {
  SOUND_LABELS,
  cycleSoundLevel,
  playSound,
  soundForTransition,
  useSoundLevel,
} from "@/lib/kiosk-sound";
import { useKioskDevice } from "@/lib/use-kiosk-device";
import { useOfflinePinKey } from "@/lib/use-offline-pin-key";

const ICONS: Record<TerminalIcon, typeof LogIn> = {
  in: LogIn,
  out: LogOut,
  doctor: Stethoscope,
  family: Users,
  trip: Briefcase,
  errand: Footprints,
  private: Coffee,
  lunch: Utensils,
  home: Home,
  other: CircleEllipsis,
};

type LastPunch = Extract<KioskTap, { known: true }>["lastPunch"];

interface KnownScreen {
  kind: "known";
  /** Odtlačok priloženej karty; po prihlásení mobilom alebo PIN-om (`login`) a po PIN-e bez siete (`offline`) ho niet. */
  fp: string | null;
  sapId: string;
  last: LastPunch;
  /** Má držiteľ karty kiosk PIN (z odpovede servera); null = nevieme. */
  hasPin: boolean | null;
  /** Vstupenka po prihlásení mobilom alebo PIN-om: razenie ide priamo na server (nie cez frontu). */
  login: { loginId: string } | null;
  /** Nepotvrdené razenia zamestnanca (PIN bez siete, ktorý server neprijal); null = žiadne alebo ešte nevieme. */
  unverified: KioskUnverifiedItem[] | null;
  /** Schvaľovanie na kiosku (migrácia 0037): len držiteľ karty, ktorý má tím; null = nemá alebo ešte nevieme. */
  approval?: KioskApprovalInfo | null;
  /** Účet neeviduje dochádzku (migrácia 0050): bez tlačidiel razenia, len schvaľovanie. */
  noAttendance?: boolean;
  /** PIN zadaný bez siete: zapečatená dávka čaká na razenie, ktoré sa uloží do fronty (migrácia 0028). */
  offline: { sealed: string; clientUuid: string } | null;
}

type Screen =
  | { kind: "idle" }
  | { kind: "checking" }
  | KnownScreen
  | { kind: "unverified"; from: KnownScreen; items: KioskUnverifiedItem[] }
  | { kind: "rejected"; from: KnownScreen; items: KioskQueueItem[] }
  | { kind: "forgot"; from: KnownScreen }
  | { kind: "month"; from: KnownScreen }
  | { kind: "approvals"; from: KnownScreen }
  | { kind: "pin"; flow: PinFlowKind }
  | { kind: "phone" }
  | { kind: "pin-set"; fp: string; sapId: string }
  | { kind: "unknown"; claimCode: string; expiresAt: string; short: string }
  | { kind: "unknown-offline"; short: string }
  | {
      kind: "done";
      label: string;
      sapId: string;
      time: Date;
      direct: boolean;
      /** Razenie z PIN-u zadaného bez siete: server ho ešte neoveril. */
      pinOffline?: boolean;
      /** Razenie vo fronte: ak ho server hneď odmietne, potvrdenie sa zmení na hlásenie. */
      uuid?: string;
    }
  | { kind: "error"; message: string; ttl?: number };

/** Hlásenie o odmietnutom razení ostane dlhšie než bežná chyba, aby sa stihlo prečítať. */
const REJECTED_MS = 12_000;
const IDLE: Screen = { kind: "idle" };

/** Ako dlho ostane obrazovka, kým sa sama vráti na „priložte kartu“ (aby ďalší človek nezačal pod cudzím číslom). */
const SCREEN_TTL_MS: Partial<Record<Screen["kind"], number>> = {
  known: 20_000,
  unknown: 45_000,
  "unknown-offline": 8_000,
  done: 3_500,
  error: 6_000,
};

/** Dlhšie hlásenie po PIN-e bez siete sa číta dlhšie. */
const PIN_OFFLINE_DONE_MS = 10_000;

/** Ako sa zamestnanec na obrazovke preukázal serveru; null = nijako (PIN bez siete sa overí až dodatočne). */
const identityOf = (s: KnownScreen): KioskIdentity | null =>
  s.fp !== null ? { fp: s.fp } : s.login ? { loginId: s.login.loginId } : null;

const timeOf = (d: Date) => d.toLocaleTimeString("sk-SK", { hour: "2-digit", minute: "2-digit" });

const readStore = (key: string): string | null => {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
};
const writeStore = (key: string, value: string | null) => {
  try {
    if (value === null) localStorage.removeItem(key);
    else localStorage.setItem(key, value);
  } catch {
    /* súkromný režim: len sa nezapamätá */
  }
};

/** Prehliadač pri prvom spojení na vlastný počítač pýta povolenie; po povolení sa dá pripájať aj bez kliknutia. */
async function loopbackAlreadyAllowed(): Promise<boolean> {
  try {
    const status = await navigator.permissions.query({
      name: "loopback-network" as PermissionName,
    });
    return status.state === "granted";
  } catch {
    return false;
  }
}

/**
 * Čítačka kariet pre kiosk: pripája sa k lokálnemu mostu (card-reader.ts) a pri každej novej karte zavolá `onCard`.
 * Spojenie sa otvára po kliknutí; po povolení prehliadačom sa po obnovení stránky pripojí samo.
 */
function useKioskReader(
  onCard: (event: CardEvent) => void,
  createSocket?: (url: string) => SocketLike,
) {
  const [reader, setReader] = useState<ReaderSnapshot>(initialSnapshot);
  const clientRef = useRef<CardReaderClient | null>(null);
  const lastEvent = useRef<CardEvent | null>(null);
  const onCardRef = useRef(onCard);
  useEffect(() => {
    onCardRef.current = onCard;
  }, [onCard]);

  const start = useCallback(
    (port: number) => {
      clientRef.current?.disconnect();
      const client = new CardReaderClient({
        port,
        ...(createSocket ? { createSocket } : {}),
        onChange: (snapshot) => {
          setReader(snapshot);
          const event = snapshot.cards[0];
          if (event && event !== lastEvent.current) {
            lastEvent.current = event;
            onCardRef.current(event);
          }
        },
      });
      clientRef.current = client;
      client.connect();
    },
    [createSocket],
  );

  useEffect(() => {
    let cancelled = false;
    const port = parsePort(readStore(BRIDGE_PORT_KEY) ?? BRIDGE_DEFAULT_PORT);
    if (readStore(BRIDGE_ENABLED_KEY) === "1" && port !== null) {
      void loopbackAlreadyAllowed().then((ok) => {
        if (ok && !cancelled) start(port);
      });
    }
    return () => {
      cancelled = true;
      clientRef.current?.disconnect();
      clientRef.current = null;
    };
  }, [start]);

  const connect = useCallback(() => {
    const port =
      parsePort(readStore(BRIDGE_PORT_KEY) ?? BRIDGE_DEFAULT_PORT) ?? BRIDGE_DEFAULT_PORT;
    writeStore(BRIDGE_ENABLED_KEY, "1");
    start(port);
  }, [start]);

  return { reader, connect };
}

const band = "w-full px-6 py-2 text-center text-sm font-bold";

/**
 * Okno zrušeného kiosku: povie, čo sa stalo a čo robiť. Znovu-spárovanie vymení kľúč zariadenia za nový a ukáže nový
 * párovací kód, ktorý musí v Správe schváliť správca; samo nič nepovoľuje. Čakajúce razenia ostávajú v zariadení.
 */
function RevokedNotice({
  waiting,
  onRepair,
}: {
  waiting: number;
  onRepair: () => Promise<boolean>;
}) {
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);

  const repair = async () => {
    setBusy(true);
    setFailed(false);
    const done = await onRepair();
    // Po úspechu okno zmizne (kiosk prejde na párovanie), preto sa stav vracia len pri neúspechu.
    if (!done) {
      setBusy(false);
      setFailed(true);
      setConfirming(false);
    }
  };

  return (
    <div className="w-full max-w-2xl space-y-4" data-testid="revoked-notice">
      <p className="text-4xl font-black uppercase">Kiosk je odpojený</p>
      <p className="text-lg text-muted-foreground">
        Správca tento kiosk odpojil, preto sa na ňom nedá raziť. Ak má kiosk ďalej slúžiť, spárujte
        ho znova: zobrazí sa nový kód, ktorý správca zadá v Správe. Inak sa obráťte na správcu.
      </p>
      {waiting > 0 && (
        <p className="text-base font-semibold" data-testid="revoked-waiting">
          Čakajúce razenia ({waiting}) ostávajú uložené v kiosku a odošlú sa po novom schválení.
        </p>
      )}
      {failed && (
        <p role="alert" className="text-base font-bold text-destructive">
          Nové párovanie sa nepodarilo pripraviť. Skúste to znova.
        </p>
      )}
      {!confirming ? (
        <Button size="lg" onClick={() => setConfirming(true)}>
          Spárovať znova
        </Button>
      ) : (
        <div className="space-y-3 border-2 border-foreground p-4">
          <p className="text-lg font-bold">Spárovať tento kiosk znova?</p>
          <p className="text-base text-muted-foreground">
            Kiosk dostane nový párovací kód a nebude raziť, kým ho správca neschváli.
          </p>
          <div className="flex flex-wrap justify-center gap-3">
            <Button size="lg" disabled={busy} onClick={() => void repair()}>
              Áno, spárovať
            </Button>
            <Button
              size="lg"
              variant="outline"
              disabled={busy}
              onClick={() => setConfirming(false)}
            >
              Späť
            </Button>
          </div>
        </div>
      )}
    </div>
  );
}

/** Hlasitosť zvukových odoziev: len na tomto zariadení (pozri kiosk-sound.ts). Ťuknutie prepína potichu, stredne, hlasno, vypnuté. */
function SoundToggle() {
  const level = useSoundLevel();
  const Icon = level === 0 ? VolumeX : Volume2;
  return (
    <Button
      variant="outline"
      size="sm"
      data-testid="sound-toggle"
      aria-label={`Zvuk: ${SOUND_LABELS[level]}. Ťuknutím zmeníte hlasitosť.`}
      onClick={() => {
        const next = cycleSoundLevel();
        playSound("card", next);
      }}
    >
      <Icon className="mr-1 h-4 w-4" aria-hidden />
      Zvuk: {SOUND_LABELS[level]}
    </Button>
  );
}

/**
 * Obrazovka kiosku (/kiosk): zamestnanec priloží kartu, ukáže sa jeho osobné číslo a razenie sa zapíše až ťuknutím na tlačidlo.
 * Kiosk nemá účet ani reláciu (kľúč zariadenia, lokálna kópia kariet, pozri use-kiosk-device.ts). Razenie sa najprv uloží do
 * lokálnej fronty (kiosk-queue.ts) a odošle sa, keď server odpovedá; číslo karty sa nikam neukladá ani neposiela, len odtlačok.
 */
export function KioskScreen({ createSocket }: { createSocket?: (url: string) => SocketLike } = {}) {
  const device = useKioskDevice();
  const queue = useSyncExternalStore(subscribeKioskQueue, getKioskQueueStatus, getKioskQueueStatus);
  // Tlačidlá a názvy kódov z konfigurácie z Accessu (migrácia 0035); bez nej pevné menu ako doteraz.
  const actions = useMemo(() => terminalActions(device.terminalConfig), [device.terminalConfig]);
  const labelFor = useMemo(() => kioskPunchLabeler(device.terminalConfig), [device.terminalConfig]);
  const absenceCodes = useMemo(
    () => new Set(["LEAVE", "SICK", ...fullDayCodes(device.terminalConfig)]),
    [device.terminalConfig],
  );
  const deviceRef = useRef(device);
  useEffect(() => {
    deviceRef.current = device;
  }, [device]);

  const [screen, setScreen] = useState<Screen>(IDLE);
  const [busy, setBusy] = useState(false);
  const locked = useRef(false);
  // Poradie priložených kariet: výsledok staršieho dopytu nesmie prepísať obrazovku novšej karty.
  const seq = useRef(0);
  const [now, setNow] = useState<Date | null>(null);

  useEffect(() => {
    setNow(new Date());
    const iv = setInterval(() => setNow(new Date()), 1000);
    return () => clearInterval(iv);
  }, []);

  useEffect(() => {
    const ttl =
      screen.kind === "done" && screen.pinOffline
        ? PIN_OFFLINE_DONE_MS
        : screen.kind === "error" && screen.ttl
          ? screen.ttl
          : SCREEN_TTL_MS[screen.kind];
    if (!ttl) return;
    const t = setTimeout(() => {
      seq.current += 1;
      setScreen(IDLE);
    }, ttl);
    return () => clearTimeout(t);
  }, [screen]);

  // Razenia, ktoré server odmietol. Ak je medzi nimi to práve potvrdené, „Zaevidované.“ nahradí hlásenie s dôvodom.
  const [parked, setParked] = useState<KioskQueueItem[]>([]);
  useEffect(() => {
    let current = true;
    void (queue.parked > 0 ? listKioskQueue() : Promise.resolve([]))
      .then((all) => {
        if (current) setParked(all.filter((i) => i.state === "parked"));
      })
      .catch(() => undefined);
    return () => {
      current = false;
    };
  }, [queue]);
  useEffect(() => {
    if (screen.kind !== "done" || !screen.uuid) return;
    const refused = parked.find((i) => i.client_uuid === screen.uuid);
    if (!refused) return;
    setScreen({
      kind: "error",
      message: `Server razenie neprijal: ${rejectionReason(refused)}. Doplniť ho môžete po ďalšom prihlásení na kiosku.`,
      ttl: REJECTED_MS,
    });
  }, [parked, screen]);

  // Zvuková odozva na zmenu obrazovky (karta, razenie, chyba); nikdy nezdrží ani nepokazí razenie.
  const lastKind = useRef<string>(screen.kind);
  useEffect(() => {
    const sound = soundForTransition(lastKind.current, screen.kind);
    lastKind.current = screen.kind;
    if (sound) playSound(sound);
  }, [screen]);

  // Nepotvrdené razenia zamestnanca (len informácia navyše: bez servera sa nezobrazia). Výsledok staršieho dopytu obrazovku neprepíše.
  const fetchUnverified = useCallback((identity: KioskIdentity, n: number) => {
    const key = deviceRef.current.key;
    if (!key) return;
    void kioskUnverifiedList(key, identity).then((res) => {
      if (n !== seq.current || !res.ok || res.value.result !== "ok") return;
      const items = res.value.items;
      if (items.length === 0) return;
      setScreen((s) => {
        if (s.kind !== "known") return s;
        const mine = identityOf(s);
        const same =
          mine !== null &&
          ("fp" in identity
            ? "fp" in mine && mine.fp === identity.fp
            : "loginId" in mine && mine.loginId === identity.loginId);
        return same ? { ...s, unverified: items } : s;
      });
    });
  }, []);

  // Má držiteľ karty tím a čakajúce žiadosti? Len informácia navyše; server bez migrácie 0037 alebo výpadok tlačidlo neukáže.
  const fetchApproval = useCallback((fp: string, n: number) => {
    const key = deviceRef.current.key;
    if (!key) return;
    void kioskApprovalInfo(key, fp).then((res) => {
      if (n !== seq.current || !res.ok || !res.value.approver) return;
      const approval = res.value;
      setScreen((s) => (s.kind === "known" && s.fp === fp ? { ...s, approval } : s));
    });
  }, []);

  const handleCard = useCallback(
    async (event: CardEvent) => {
      const d = deviceRef.current;
      if (d.phase !== "active" || !d.snapshot || !d.key) return;
      const n = ++seq.current;
      const short = shortUid(event.uid);
      let fp: string | null;
      try {
        fp = await cardFingerprint(d.snapshot.cardKey, event.uid);
      } catch {
        setScreen({ kind: "error", message: "Kartu sa nepodarilo spracovať. Skúste znova." });
        return;
      }
      if (fp === null || n !== seq.current) return;
      const local = findKioskCard(d.snapshot, fp);
      if (local) {
        setScreen({
          kind: "known",
          fp,
          sapId: local.sapId,
          last: null,
          hasPin: null,
          login: null,
          unverified: null,
          offline: null,
        });
        fetchUnverified({ fp }, n);
        fetchApproval(fp, n);
        // Posledné razenie a to, či má držiteľ PIN, sú len informácie navyše: bez servera sa nezobrazia a tlačidlá fungujú tak či tak.
        void kioskTap(d.key, fp).then((tap) => {
          if (!tap.ok) return;
          if (!tap.value.known) {
            // Server kartu už nepozná (napr. ju správca zrušil): kópia zoznamu je stará. Obnoví sa hneď a tlačidlá zmiznú.
            d.refreshCards();
            if (n !== seq.current) return;
            const { claimCode, expiresAt } = tap.value;
            setScreen((s) =>
              s.kind === "known" && s.fp === fp
                ? { kind: "unknown", claimCode, expiresAt, short }
                : s,
            );
            return;
          }
          if (n !== seq.current) return;
          const { lastPunch: last, hasPin, noAttendance = false } = tap.value;
          setScreen((s) =>
            s.kind === "known" && s.fp === fp ? { ...s, last, hasPin, noAttendance } : s,
          );
        });
        return;
      }
      // Karta nie je v lokálnom zozname: zoznam môže byť starý, preto sa spýtame servera (ak odpovedá).
      setScreen({ kind: "checking" });
      const tap = await kioskTap(d.key, fp);
      if (n !== seq.current) return;
      if (!tap.ok) {
        setScreen({ kind: "unknown-offline", short });
      } else if (tap.value.known) {
        setScreen({
          kind: "known",
          fp,
          sapId: tap.value.sapId,
          last: tap.value.lastPunch,
          hasPin: tap.value.hasPin,
          noAttendance: tap.value.noAttendance === true,
          login: null,
          unverified: null,
          offline: null,
        });
        fetchUnverified({ fp }, n);
        fetchApproval(fp, n);
      } else {
        setScreen({
          kind: "unknown",
          claimCode: tap.value.claimCode,
          expiresAt: tap.value.expiresAt,
          short,
        });
      }
    },
    [fetchUnverified, fetchApproval],
  );

  const { reader, connect } = useKioskReader(handleCard, createSocket);

  // Razenie po prihlásení PIN-om, ktoré server nepotvrdil (výpadok spojenia): opakovanie s tým istým UUID je bezpečné,
  // server druhé razenie nezapíše, ale vráti `duplicate`.
  const pendingLoginPunch = useRef<{
    loginId: string;
    code: string;
    dir: string;
    uuid: string;
  } | null>(null);
  const [loginNotice, setLoginNotice] = useState<string | null>(null);

  async function punchWithLogin(a: TerminalAction, loginId: string, sapId: string) {
    const d = deviceRef.current;
    if (!d.key) return;
    const prev = pendingLoginPunch.current;
    const uuid =
      prev && prev.loginId === loginId && prev.code === a.code && prev.dir === a.dir
        ? prev.uuid
        : crypto.randomUUID();
    pendingLoginPunch.current = { loginId, code: a.code, dir: a.dir, uuid };
    setLoginNotice(null);
    const res = await kioskLoginPunch(d.key, {
      loginId,
      code: a.code,
      direction: a.dir,
      clientUuid: uuid,
    });
    if (!res.ok) {
      setLoginNotice("Spojenie so serverom zlyhalo. Skúste to znova, razenie sa nezapíše dvakrát.");
      return;
    }
    pendingLoginPunch.current = null;
    seq.current += 1;
    switch (res.value.result) {
      case "ok":
      case "duplicate":
        setScreen({ kind: "done", label: a.label, sapId, time: new Date(), direct: true });
        return;
      case "closed_month":
        setScreen({ kind: "error", message: "Mesiac je uzavretý. Obráťte sa na správcu." });
        return;
      case "expired":
      case "not_valid":
        setScreen({ kind: "error", message: "Prihlásenie vypršalo. Prihláste sa znova." });
        return;
      default:
        setScreen({
          kind: "error",
          message: "Razenie sa nepodarilo zapísať. Obráťte sa na správcu.",
        });
    }
  }

  async function punch(a: TerminalAction) {
    if (locked.current || screen.kind !== "known" || screen.noAttendance) return;
    locked.current = true;
    setBusy(true);
    const { fp, sapId, login, offline } = screen;
    try {
      if (offline) {
        // PIN zadaný bez siete: do fronty ide len zapečatená dávka, server PIN overí dodatočne (migrácia 0028).
        const item = await enqueueKioskPinPunch({
          sealed: offline.sealed,
          clientUuid: offline.clientUuid,
          code: a.code,
          direction: a.dir,
        });
        void triggerKioskSync();
        seq.current += 1;
        setScreen({
          kind: "done",
          label: a.label,
          sapId,
          time: new Date(item.client_time),
          direct: false,
          pinOffline: true,
        });
        return;
      }
      if (login) {
        await punchWithLogin(a, login.loginId, sapId);
        return;
      }
      if (fp === null) return;
      // Zápis do lokálnej fronty prebehne skôr, než sa ukáže potvrdenie; razenie sa nikdy potichu nezahodí.
      const item = await enqueueKioskPunch({ fp, sapId, code: a.code, direction: a.dir });
      void triggerKioskSync();
      seq.current += 1;
      setScreen({
        kind: "done",
        label: a.label,
        sapId,
        time: new Date(item.client_time),
        direct: false,
        uuid: item.client_uuid,
      });
    } catch (e) {
      setScreen({
        kind: "error",
        message:
          e instanceof KioskPinQueueFullError
            ? "Čaká priveľa PIN-ov na overenie. Priložte kartu."
            : login
              ? "Razenie sa nepodarilo zapísať. Prihláste sa znova."
              : offline
                ? "Záznam sa nepodarilo uložiť. Zadajte PIN znova alebo priložte kartu."
                : "Záznam sa nepodarilo uložiť. Priložte kartu a skúste znova.",
      });
    } finally {
      locked.current = false;
      setBusy(false);
    }
  }

  const exitToIdle = useCallback(() => {
    seq.current += 1;
    pendingLoginPunch.current = null;
    setLoginNotice(null);
    setScreen(IDLE);
  }, []);

  const onLoggedIn = useCallback(
    (login: PinLoggedIn) => {
      seq.current += 1;
      pendingLoginPunch.current = null;
      setLoginNotice(null);
      setScreen({
        kind: "known",
        fp: null,
        sapId: login.sapId,
        last: login.lastPunch,
        hasPin: true,
        login: { loginId: login.loginId },
        unverified: null,
        offline: null,
      });
      fetchUnverified({ loginId: login.loginId }, seq.current);
    },
    [fetchUnverified],
  );

  // PIN zadaný bez siete (alebo pri zlyhaní spojenia): zapečatená dávka čaká, kým zamestnanec vyberie razenie.
  const onSealed = useCallback((sealed: PinSealed) => {
    seq.current += 1;
    pendingLoginPunch.current = null;
    setLoginNotice(null);
    setScreen({
      kind: "known",
      fp: null,
      sapId: sealed.sapId,
      last: null,
      hasPin: null,
      login: null,
      unverified: null,
      offline: { sealed: sealed.sealed, clientUuid: sealed.clientUuid },
    });
  }, []);

  const [serviceOpen, setServiceOpen] = useState(false);
  const serverDown = device.serverReachable === false || queue.failures > 0;
  // Mobil (migrácia 0038) potrebuje server; bez spojenia ostáva karta a PIN.
  const phoneAvailable = device.snapshot?.phoneLogin === true && device.serverReachable !== false;
  // PIN sa overuje na serveri, preto sa ponúka len keď organizácia prihlásenie PIN-om zapla a server odpovedá.
  const pinAvailable = device.snapshot?.pinLogin === true && device.serverReachable !== false;
  // Bez servera sa PIN ponúka, keď kiosk má verejný kľúč servera: PIN sa zapečatí a server ho overí dodatočne (migrácia 0028).
  const offlineKey = useOfflinePinKey(
    device.phase === "active" && device.snapshot?.pinLogin === true,
    device.serverReachable === true ? (device.snapshot?.fetchedAt ?? null) : null,
  );
  const offlinePinAvailable =
    device.snapshot?.pinLogin === true && device.serverReachable === false && offlineKey !== null;
  const subIdentity =
    screen.kind === "unverified" ||
    screen.kind === "rejected" ||
    screen.kind === "forgot" ||
    screen.kind === "month"
      ? identityOf(screen.from)
      : null;
  // Vlastné odmietnuté razenia až po preukázaní totožnosti; PIN bez siete ju nepreukazuje.
  const myRejected =
    screen.kind === "known" && identityOf(screen) !== null
      ? parked.filter((i) => isMyRejected(i, screen))
      : [];
  const skew =
    device.snapshot && clockLooksWrong(device.snapshot) ? clockSkewMinutes(device.snapshot) : null;

  return (
    <main
      className="kiosk-no-cursor flex min-h-screen flex-col bg-background text-foreground"
      data-testid="kiosk"
      onPointerDownCapture={(e) => {
        const button = (e.target as Element | null)?.closest?.("button");
        if (button && !button.disabled) playSound("tap");
      }}
    >
      <header className="flex items-center justify-between border-b-4 border-primary bg-secondary px-6 py-3 text-secondary-foreground">
        <ServiceTitle onOpen={() => setServiceOpen(true)} />
        <div className="text-sm font-semibold">{device.snapshot?.label ?? "Kiosk"}</div>
      </header>

      {device.storageFailed && (
        <p role="alert" className={`${band} bg-destructive text-destructive-foreground`}>
          Úložisko prehliadača nie je dostupné. Razenia sa nedajú bezpečne uložiť, obráťte sa na
          správcu.
        </p>
      )}
      {serverDown && device.phase !== "revoked" && (
        <p role="status" className={`${band} bg-warning text-warning-foreground`}>
          Server je nedostupný. Razenia sa ukladajú v kiosku a odošlú sa po obnovení spojenia.
        </p>
      )}
      {device.problem && (
        <p role="alert" className={`${band} bg-destructive text-destructive-foreground`}>
          {device.problem}
        </p>
      )}

      <section className="flex flex-1 flex-col items-center justify-center gap-6 p-6 text-center">
        {device.phase === "loading" && !device.storageFailed && (
          <p role="status" className="text-2xl font-bold">
            {device.serverReachable === false
              ? "Server je zatiaľ nedostupný. Párovanie sa zopakuje samo."
              : "Pripájam sa k serveru…"}
          </p>
        )}

        {device.phase === "pairing" && (
          <div className="space-y-4">
            <p className="text-2xl font-bold">Kiosk čaká na schválenie správcom</p>
            {device.pairing ? (
              <>
                <div
                  aria-label="Párovací kód"
                  className="num text-8xl font-black tracking-widest"
                  data-testid="pairing-code"
                >
                  {device.pairing.code}
                </div>
                <p className="text-lg text-muted-foreground">
                  Správca zadá tento kód v Správe.
                  {device.pairing.expiresAt && !Number.isNaN(Date.parse(device.pairing.expiresAt))
                    ? ` Platí do ${timeOf(new Date(device.pairing.expiresAt))}.`
                    : ""}
                </p>
              </>
            ) : (
              <p className="text-lg text-muted-foreground">Párovací kód sa načítava…</p>
            )}
          </div>
        )}

        {device.phase === "revoked" && (
          <RevokedNotice waiting={queue.pending} onRepair={device.repair} />
        )}

        {device.phase === "active" && screen.kind === "idle" && (
          <div className="space-y-4">
            <Nfc className="mx-auto h-24 w-24" aria-hidden />
            <p className="text-5xl font-black uppercase">Priložte kartu</p>
            <div className="num text-7xl font-bold leading-none">
              {now ? now.toLocaleTimeString("sk-SK") : "--:--:--"}
            </div>
            <div className="text-lg text-muted-foreground">
              {now?.toLocaleDateString("sk-SK", { weekday: "long", day: "numeric", month: "long" })}
            </div>
            <ReaderLine reader={reader} onConnect={connect} />
            <div className="flex flex-wrap justify-center gap-3">
              {phoneAvailable && (
                <Button
                  variant="outline"
                  size="lg"
                  onClick={() => {
                    seq.current += 1;
                    setScreen({ kind: "phone" });
                  }}
                >
                  <Smartphone className="mr-2 h-5 w-5" aria-hidden />
                  Prihlásiť mobilom
                </Button>
              )}
              {(pinAvailable || offlinePinAvailable) && (
                <Button
                  variant="outline"
                  size="lg"
                  onClick={() => {
                    seq.current += 1;
                    setScreen({ kind: "pin", flow: "login" });
                  }}
                >
                  <KeyRound className="mr-2 h-5 w-5" aria-hidden />
                  Zabudnutá karta
                </Button>
              )}
            </div>
          </div>
        )}

        {device.phase === "active" && screen.kind === "phone" && device.key && (
          <KioskPhone deviceKey={device.key} onLoggedIn={onLoggedIn} onExit={exitToIdle} />
        )}

        {device.phase === "active" && screen.kind === "pin" && device.key && (
          <KioskPinFlow
            key={screen.flow}
            kind={screen.flow}
            deviceKey={device.key}
            onLoggedIn={onLoggedIn}
            offlineKey={offlineKey}
            offline={device.serverReachable === false}
            onSealed={onSealed}
            onSwitch={(to) => setScreen({ kind: "pin", flow: to })}
            onExit={exitToIdle}
          />
        )}

        {device.phase === "active" && screen.kind === "unverified" && device.key && subIdentity && (
          <KioskUnverified
            deviceKey={device.key}
            identity={subIdentity}
            sapId={screen.from.sapId}
            items={screen.items}
            labelFor={labelFor}
            onBack={(remaining) =>
              setScreen({ ...screen.from, unverified: remaining.length > 0 ? remaining : null })
            }
            onExit={exitToIdle}
          />
        )}

        {device.phase === "active" && screen.kind === "rejected" && device.key && subIdentity && (
          <KioskRejected
            deviceKey={device.key}
            identity={subIdentity}
            sapId={screen.from.sapId}
            items={screen.items}
            labelFor={labelFor}
            onBack={() => setScreen(screen.from)}
            onExit={exitToIdle}
          />
        )}

        {device.phase === "active" && screen.kind === "forgot" && device.key && subIdentity && (
          <KioskForgot
            actions={actions}
            deviceKey={device.key}
            identity={subIdentity}
            sapId={screen.from.sapId}
            onBack={() => setScreen(screen.from)}
            onExit={exitToIdle}
          />
        )}

        {device.phase === "active" && screen.kind === "month" && device.key && subIdentity && (
          <KioskMonth
            actions={actions}
            absenceCodes={absenceCodes}
            labelFor={labelFor}
            deviceKey={device.key}
            identity={subIdentity}
            sapId={screen.from.sapId}
            onBack={() => setScreen(screen.from)}
            onExit={exitToIdle}
          />
        )}

        {device.phase === "active" &&
          screen.kind === "approvals" &&
          device.key &&
          screen.from.fp !== null && (
            <KioskApprovals
              deviceKey={device.key}
              fp={screen.from.fp}
              sapId={screen.from.sapId}
              labelFor={labelFor}
              onBack={() => setScreen(screen.from)}
              onExit={exitToIdle}
            />
          )}

        {device.phase === "active" && screen.kind === "pin-set" && device.key && (
          <KioskPinFlow
            kind="set"
            deviceKey={device.key}
            fp={screen.fp}
            sapId={screen.sapId}
            onExit={exitToIdle}
          />
        )}

        {device.phase === "active" && screen.kind === "checking" && (
          <p role="status" className="text-3xl font-bold">
            Overujem kartu…
          </p>
        )}

        {device.phase === "active" && screen.kind === "known" && (
          <div className="w-full max-w-5xl space-y-6">
            <div>
              <div className="text-sm font-semibold uppercase tracking-widest text-muted-foreground">
                Osobné číslo
              </div>
              <div className="num text-7xl font-black" data-testid="known-sap">
                {screen.sapId}
              </div>
              {screen.last && (
                <div className="mt-1 text-lg text-muted-foreground" data-testid="last-punch">
                  Posledné razenie: {labelFor(screen.last.code, screen.last.direction)}{" "}
                  {timeOf(new Date(screen.last.clientTime))}
                </div>
              )}
            </div>
            {screen.unverified && screen.unverified.length > 0 && (
              <div
                role="status"
                className="space-y-2 border-2 border-foreground bg-warning p-3 text-warning-foreground"
                data-testid="unverified-banner"
              >
                <p className="text-xl font-black">
                  Máte nepotvrdené razenia: {screen.unverified.length}
                </p>
                <Button
                  disabled={busy}
                  onClick={() => {
                    seq.current += 1;
                    setScreen({ kind: "unverified", from: screen, items: screen.unverified ?? [] });
                  }}
                >
                  Pozrieť a doplniť
                </Button>
              </div>
            )}
            {myRejected.length > 0 && (
              <div
                role="alert"
                className="space-y-2 border-2 border-foreground bg-destructive p-3 text-destructive-foreground"
                data-testid="rejected-banner"
              >
                <p className="text-xl font-black">
                  Server neprijal vaše razenia: {myRejected.length}
                </p>
                <Button
                  variant="outline"
                  className="text-foreground"
                  disabled={busy}
                  onClick={() => {
                    seq.current += 1;
                    setScreen({ kind: "rejected", from: screen, items: myRejected });
                  }}
                >
                  Pozrieť a vybaviť
                </Button>
              </div>
            )}
            {screen.offline && (
              <p className="text-base text-muted-foreground" data-testid="offline-note">
                Bez spojenia: PIN sa overí po obnovení spojenia.
              </p>
            )}
            {screen.noAttendance && (
              <p role="status" className="text-2xl font-bold" data-testid="no-attendance">
                Tento účet neeviduje dochádzku. Na kiosku môžete len schvaľovať.
              </p>
            )}
            <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
              {(screen.noAttendance ? [] : actions).map((a, i) => {
                const Icon = ICONS[a.icon];
                const cls =
                  a.icon === "in"
                    ? "bg-success text-success-foreground"
                    : a.icon === "out"
                      ? "bg-secondary text-secondary-foreground"
                      : "bg-card text-foreground border-2 border-foreground";
                return (
                  <Button
                    key={`${a.code}:${a.dir}`}
                    disabled={busy}
                    aria-label={a.overtime ? `${a.label}, ${OVERTIME_HINT}` : a.label}
                    onClick={() => void punch(a)}
                    className={`h-auto min-h-36 min-w-0 flex flex-col items-center justify-center gap-2 rounded-sm px-3 py-6 text-xl font-black uppercase whitespace-normal shadow-[4px_4px_0_0_var(--foreground)] transition active:translate-x-1 active:translate-y-1 active:shadow-none ${cls} ${i < 2 ? "sm:col-span-2 sm:min-h-44" : ""}`}
                  >
                    <Icon className="h-9 w-9 shrink-0" />
                    <span className="w-full break-words">{a.label}</span>
                    {a.overtime && (
                      <span className="text-sm font-bold normal-case">{OVERTIME_HINT}</span>
                    )}
                  </Button>
                );
              })}
            </div>
            {loginNotice && screen.login && (
              <p
                role="alert"
                className="text-lg font-bold text-destructive"
                data-testid="login-notice"
              >
                {loginNotice}
              </p>
            )}
            <div className="flex flex-wrap justify-center gap-3">
              {device.serverReachable !== false &&
                identityOf(screen) !== null &&
                !screen.noAttendance && (
                  <Button
                    variant="outline"
                    disabled={busy}
                    onClick={() => {
                      seq.current += 1;
                      setScreen({ kind: "month", from: screen });
                    }}
                  >
                    Môj mesiac
                  </Button>
                )}
              {device.serverReachable !== false &&
                identityOf(screen) !== null &&
                !screen.noAttendance && (
                  <Button
                    variant="ghost"
                    disabled={busy}
                    onClick={() => {
                      seq.current += 1;
                      setScreen({ kind: "forgot", from: screen });
                    }}
                  >
                    Zabudnuté razenie
                  </Button>
                )}
              {device.serverReachable !== false &&
                screen.fp !== null &&
                screen.approval?.hasPin && (
                  <Button
                    disabled={busy}
                    data-testid="open-approvals"
                    onClick={() => {
                      seq.current += 1;
                      setScreen({ kind: "approvals", from: screen });
                    }}
                  >
                    Schvaľovanie ({screen.approval.pending})
                  </Button>
                )}
              {((pinAvailable && screen.fp !== null && screen.hasPin === false) ||
                (device.serverReachable !== false && screen.approval?.hasPin === false)) && (
                <Button
                  variant="ghost"
                  disabled={busy}
                  onClick={() => {
                    if (screen.fp === null) return;
                    seq.current += 1;
                    setScreen({ kind: "pin-set", fp: screen.fp, sapId: screen.sapId });
                  }}
                >
                  <KeyRound className="mr-2 h-4 w-4" aria-hidden />
                  Nastaviť PIN (záloha)
                </Button>
              )}
              <Button variant="outline" onClick={exitToIdle}>
                Zrušiť
              </Button>
            </div>
          </div>
        )}

        {device.phase === "active" && screen.kind === "unknown" && (
          <div className="space-y-4">
            <p className="text-4xl font-black uppercase">Karta nie je priradená</p>
            <p className="text-lg">Správca ju priradí podľa tohto kódu:</p>
            <div className="num text-7xl font-black tracking-widest" data-testid="claim-code">
              {screen.claimCode}
            </div>
            <p className="text-sm text-muted-foreground">
              Karta {screen.short}
              {!Number.isNaN(Date.parse(screen.expiresAt))
                ? ` · kód platí do ${timeOf(new Date(screen.expiresAt))}`
                : ""}
            </p>
          </div>
        )}

        {device.phase === "active" && screen.kind === "unknown-offline" && (
          <div className="space-y-3">
            <p className="text-4xl font-black uppercase">Karta nie je v zozname</p>
            <p className="text-lg text-muted-foreground">
              Server je nedostupný, skúste to neskôr. Karta {screen.short}.
            </p>
          </div>
        )}

        {device.phase === "active" && screen.kind === "done" && (
          <div className="space-y-3">
            <CheckCircle2 className="mx-auto h-24 w-24 text-success" aria-hidden />
            <p className="text-5xl font-black uppercase">{screen.label}</p>
            <div className="num text-7xl font-bold">{timeOf(screen.time)}</div>
            <p className="num text-2xl font-bold">{screen.sapId}</p>
            <p role="status" className="text-lg text-muted-foreground" data-testid="done-note">
              {screen.pinOffline
                ? "Uložené bez spojenia, zatiaľ nepotvrdené. PIN sa overí po obnovení spojenia. Ak nesedí, doplníte razenie ako zabudnuté."
                : serverDown && !screen.direct
                  ? "Zaevidované v kiosku, odošle sa po obnovení spojenia."
                  : "Zaevidované."}
            </p>
          </div>
        )}

        {device.phase === "active" && screen.kind === "error" && (
          <p role="alert" className="text-3xl font-bold text-destructive">
            {screen.message}
          </p>
        )}
      </section>

      <footer className="flex flex-wrap items-center justify-between gap-2 border-t-2 border-foreground px-6 py-2 text-sm">
        <div className="flex flex-wrap gap-4">
          {queue.pending > 0 && (
            <span data-testid="queue-pending" className="font-bold">
              Čaká na odoslanie: {queue.pending}
            </span>
          )}
          {queue.parked > 0 && (
            <span role="alert" data-testid="queue-parked" className="font-bold text-destructive">
              Odmietnuté serverom: {queue.parked}. Po prihlásení na kiosku uvidíte svoje.
            </span>
          )}
          {skew !== null && (
            <span role="alert" data-testid="clock-skew" className="font-bold text-destructive">
              Hodiny kiosku sa líšia od servera o {Math.abs(skew)} min.
            </span>
          )}
        </div>
        <div className="flex items-center gap-3">
          <span className="text-muted-foreground">
            {device.phase === "active" && reader.connection === "connected"
              ? "Čítačka pripojená"
              : ""}
          </span>
          {device.phase === "active" && <SoundToggle />}
        </div>
      </footer>

      {serviceOpen && (
        <KioskService
          pending={queue.pending}
          serverReachable={device.serverReachable}
          onClose={() => setServiceOpen(false)}
        />
      )}
    </main>
  );
}

function ReaderLine({ reader, onConnect }: { reader: ReaderSnapshot; onConnect: () => void }) {
  if (reader.connection === "off") {
    return (
      <Button variant="outline" onClick={onConnect}>
        Pripojiť čítačku
      </Button>
    );
  }
  if (reader.connection === "connecting") {
    return (
      <p role="status" className="text-sm text-muted-foreground">
        Pripájam čítačku…
      </p>
    );
  }
  if (reader.connection === "lost") {
    return (
      <p role="alert" className="text-sm font-bold text-destructive">
        Čítačka (most) neodpovedá, skúšam znova…
      </p>
    );
  }
  if (reader.bridgeError) {
    return (
      <p role="alert" className="text-sm font-bold text-destructive">
        Chyba čítačky: {reader.bridgeError}
      </p>
    );
  }
  if (reader.readers.length === 0) {
    return (
      <p role="alert" className="text-sm font-bold text-destructive">
        Čítačka nie je pripojená k počítaču.
      </p>
    );
  }
  return null;
}
