import { useEffect, useMemo, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import {
  kioskPhonePoll,
  kioskPhoneStart,
  type KioskCall,
  type KioskPhoneStart,
  type KioskRpc,
} from "@/lib/kiosk-api";
import type { PinLoggedIn } from "@/components/KioskPin";
import { kioskQrText, qrSvgPath } from "@/lib/kiosk-qr";

/**
 * Prihlásenie na kiosku mobilom (migrácia 0038): doplnok ku karte, pred PIN-om. Kiosk ukáže kód, zamestnanec ho potvrdí vo svojej
 * prihlásenej aplikácii a kiosk sa na to pýta servera. Po potvrdení dostane rovnakú jednorazovú vstupenku ako po PIN-e; razí sa
 * až ťuknutím na kiosku. Kód ani vstupenka sa nikde neukladajú. Priložená karta má prednosť: obrazovka kiosku túto časť odstráni
 * a neskorá odpoveď servera sa zahodí.
 */

/** Ako často sa kiosk pýta, či už bol kód potvrdený. */
export const PHONE_POLL_MS = 1_000;
/** Ako dlho ostane hlásenie (vypršaný kód, chyba), kým sa obrazovka sama zatvorí. */
export const PHONE_MESSAGE_MS = 15_000;
/** O koľko po skončení platnosti kódu to kiosk vzdá, keď server neodpovedá. */
const PHONE_GRACE_MS = 10_000;

const MSG_EXPIRED = "Kód vypršal.";
const MSG_OFFLINE = "Server je nedostupný. Priložte kartu.";
const MSG_FAILED = "Prihlásenie sa nepodarilo. Skúste nový kód alebo priložte kartu.";
const MSG_DISABLED = "Prihlásenie mobilom nie je zapnuté. Priložte kartu.";
const MSG_TOO_MANY = "Priveľa kódov za sebou. Skúste o chvíľu alebo priložte kartu.";

type State =
  | { kind: "starting" }
  | { kind: "code"; id: string; code: string; until: number }
  | { kind: "message"; text: string; retry: boolean };

/** Vždy tmavé moduly na bielom podklade, aj v tmavom režime: inak ho čítačky nemusia prečítať. */
function QrCode({ text }: { text: string }) {
  const { size, path } = useMemo(() => qrSvgPath(text), [text]);
  return (
    <svg
      role="img"
      aria-label="QR kód na prihlásenie"
      data-testid="phone-qr"
      viewBox={`0 0 ${size} ${size}`}
      shapeRendering="crispEdges"
      className="mx-auto h-[min(34vh,24rem)] w-auto"
    >
      <rect width={size} height={size} fill="#fff" />
      <path d={path} fill="#000" />
    </svg>
  );
}

interface Props {
  deviceKey: string;
  onLoggedIn: (login: PinLoggedIn) => void;
  onExit: () => void;
  rpc?: KioskRpc;
}

export function KioskPhone({ deviceKey, onLoggedIn, onExit, rpc }: Props) {
  const [attempt, setAttempt] = useState(0);
  const [state, setState] = useState<State>({ kind: "starting" });
  const [left, setLeft] = useState(0);
  // Jeden pokus = jeden kód, aj keď sa efekt spustí dvakrát (druhý kód by ten zobrazený zneplatnil).
  const started = useRef<{ attempt: number; reply: Promise<KioskCall<KioskPhoneStart>> } | null>(
    null,
  );

  useEffect(() => {
    let cancelled = false;
    if (started.current?.attempt !== attempt)
      started.current = { attempt, reply: kioskPhoneStart(deviceKey, rpc) };
    setState({ kind: "starting" });
    void started.current.reply.then((res) => {
      if (cancelled) return;
      if (!res.ok) setState({ kind: "message", text: MSG_OFFLINE, retry: true });
      else if (res.value.result === "ok") {
        const { id, code, ttl } = res.value;
        setLeft(ttl);
        setState({ kind: "code", id, code, until: Date.now() + ttl * 1000 });
      } else
        setState({
          kind: "message",
          text: res.value.result === "disabled" ? MSG_DISABLED : MSG_TOO_MANY,
          retry: false,
        });
    });
    return () => {
      cancelled = true;
    };
  }, [attempt, deviceKey, rpc]);

  const onLoggedInRef = useRef(onLoggedIn);
  useEffect(() => {
    onLoggedInRef.current = onLoggedIn;
  }, [onLoggedIn]);

  // Odpočet na obrazovke. O platnosti rozhoduje server: potvrdenie v poslednej chvíli ešte platí, preto sa pýta aj po nule.
  useEffect(() => {
    if (state.kind !== "code") return;
    const iv = setInterval(
      () => setLeft(Math.max(0, Math.ceil((state.until - Date.now()) / 1000))),
      500,
    );
    return () => clearInterval(iv);
  }, [state]);

  // Dopytovanie: vždy najviac jeden rozbehnutý dopyt.
  useEffect(() => {
    if (state.kind !== "code") return;
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout>;
    const poll = async () => {
      const res = await kioskPhonePoll(deviceKey, state.id, rpc);
      if (cancelled) return;
      if (res.ok) {
        const v = res.value;
        if (v.result === "ok") {
          onLoggedInRef.current({ loginId: v.loginId, sapId: v.sapId, lastPunch: v.lastPunch });
          return;
        }
        if (v.result !== "waiting") {
          setState({
            kind: "message",
            text:
              v.result === "expired"
                ? MSG_EXPIRED
                : v.result === "disabled"
                  ? MSG_DISABLED
                  : MSG_FAILED,
            retry: v.result !== "disabled",
          });
          return;
        }
      }
      if (Date.now() > state.until + PHONE_GRACE_MS) {
        setState({ kind: "message", text: res.ok ? MSG_EXPIRED : MSG_OFFLINE, retry: true });
        return;
      }
      timer = setTimeout(() => void poll(), PHONE_POLL_MS);
    };
    timer = setTimeout(() => void poll(), PHONE_POLL_MS);
    return () => {
      cancelled = true;
      clearTimeout(timer);
    };
  }, [state, deviceKey, rpc]);

  const onExitRef = useRef(onExit);
  useEffect(() => {
    onExitRef.current = onExit;
  }, [onExit]);
  useEffect(() => {
    if (state.kind !== "message") return;
    const t = setTimeout(() => onExitRef.current(), PHONE_MESSAGE_MS);
    return () => clearTimeout(t);
  }, [state]);

  return (
    <div className="w-full max-w-3xl space-y-3" data-testid="phone-login">
      <p className="text-4xl font-black uppercase">Prihlásenie mobilom</p>
      {state.kind === "starting" && (
        <p role="status" className="text-2xl font-bold">
          Pripravujem kód…
        </p>
      )}
      {state.kind === "code" && (
        <>
          <p className="text-lg">
            V mobile otvorte aplikáciu Dochádzka, zvoľte „Kiosk“ a namierte fotoaparát sem:
          </p>
          <QrCode text={kioskQrText(state.code)} />
          <p className="text-lg">alebo opíšte kód</p>
          <div
            aria-label="Kód na prihlásenie"
            className="num text-5xl font-black tracking-widest"
            data-testid="phone-code"
          >
            {state.code.slice(0, 3)} {state.code.slice(3)}
          </div>
          <p className="num text-lg text-muted-foreground" data-testid="phone-left">
            Platí ešte {left} s. Razenie vyberiete tu na kiosku.
          </p>
        </>
      )}
      {state.kind === "message" && (
        <p role="alert" className="text-2xl font-bold">
          {state.text}
        </p>
      )}
      <div className="flex flex-wrap justify-center gap-3">
        {state.kind === "message" && state.retry && (
          <Button size="lg" onClick={() => setAttempt((n) => n + 1)}>
            Nový kód
          </Button>
        )}
        <Button size="lg" variant="outline" onClick={onExit}>
          Zrušiť
        </Button>
      </div>
    </div>
  );
}
