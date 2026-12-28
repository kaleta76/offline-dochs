import { useEffect, useMemo, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { Keypad } from "@/components/KioskPin";
import {
  kioskCorrectionRequest,
  kioskFunctionMissing,
  type KioskCorrectionResult,
  type KioskIdentity,
  type KioskRpc,
} from "@/lib/kiosk-api";
import { momentOf, parseHhmm } from "@/lib/kiosk-forgot";
import {
  CORRECTION_REASONS,
  CORRECTION_SUCCESS,
  KIOSK_MONTH_IDLE_MS,
  KIOSK_REQUEST_RESULT_MS,
  MSG_CORRECTION,
  MSG_MONTH_MISSING,
  MSG_NET,
} from "@/lib/kiosk-month";
import { DEFAULT_TERMINAL_ACTIONS, type TerminalAction } from "@/lib/terminal-actions";
import { useKioskIdle } from "@/lib/use-kiosk-idle";

/**
 * Prerušenie dodatočne „od – do“ zadané na kiosku (migrácia 0031): zamestnanec vyberie druh prerušenia (rovnaká ponuka ako na
 * tlačidlách kiosku), deň (dnes, včera, predvčerom), čas odchodu, čas návratu a dôvod zo zoznamu. Server z toho urobí dve žiadosti
 * naraz (odchod s kódom prerušenia a návrat do práce; všetko alebo nič), ktoré schváli vedúci. Nič sa nezapíše samo.
 */

const DAYS = [
  { back: 0, label: "Dnes" },
  { back: 1, label: "Včera" },
  { back: 2, label: "Predvčerom" },
] as const;

const MSG_FUTURE = "Tento čas ešte nenastal. Zadajte skorší čas alebo vyberte včerajšok.";
const MSG_ORDER = "Návrat musí byť neskôr než odchod.";

type Step = "type" | "day" | "from" | "to" | "reason" | "confirm";
const BACK: Record<Step, Step> = {
  type: "type",
  day: "type",
  from: "day",
  to: "from",
  reason: "to",
  confirm: "reason",
};

const pad = (n: number) => String(n).padStart(2, "0");
const shownOf = (digits: string) =>
  digits.length === 0
    ? " "
    : `${digits.slice(0, -2) || ""}${digits.length > 2 ? ":" : ""}${digits.slice(-2)}`;

/** Prerušenia z tlačidiel kiosku: všetko okrem práce a nadčasu (ten nekončí návratom; doplní sa cez Zabudnuté razenie). */
const interruptionsOf = (actions: readonly TerminalAction[]) =>
  actions.filter((a) => a.code !== "WORK" && !a.overtime);

interface Props {
  deviceKey: string;
  identity: KioskIdentity;
  sapId: string;
  /** Späť na Môj mesiac bez odoslania. */
  onBack: () => void;
  /** Žiadosť je odoslaná: späť na Môj mesiac (načíta sa znova). */
  onDone: () => void;
  onExit: () => void;
  rpc?: KioskRpc | undefined;
  now?: (() => Date) | undefined;
  /** Tlačidlá kiosku (z konfigurácie z Accessu, inak pevné menu). */
  actions?: readonly TerminalAction[] | undefined;
}

export function KioskInterval({
  actions = DEFAULT_TERMINAL_ACTIONS,
  deviceKey,
  identity,
  sapId,
  onBack,
  onDone,
  onExit,
  rpc,
  now,
}: Props) {
  const clock = useMemo(() => now ?? (() => new Date()), [now]);
  const [step, setStep] = useState<Step>("type");
  const [action, setAction] = useState<TerminalAction | null>(null);
  const [back, setBack] = useState(0);
  const [fromDigits, setFromDigits] = useState("");
  const [toDigits, setToDigits] = useState("");
  const [reason, setReason] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [result, setResult] = useState<KioskCorrectionResult | null>(null);

  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);
  const { touch } = useKioskIdle({
    onExit,
    idleMs: KIOSK_MONTH_IDLE_MS,
    resultMs: KIOSK_REQUEST_RESULT_MS,
    busy,
    showingResult: result !== null,
  });

  const from = parseHhmm(fromDigits);
  const to = parseHhmm(toDigits);
  const dayText = DAYS.find((d) => d.back === back)?.label.toLowerCase() ?? "";
  const fromText = from ? `${pad(from.hh)}:${pad(from.mm)}` : "";
  const toText = to ? `${pad(to.hh)}:${pad(to.mm)}` : "";

  function fromToTo() {
    if (!from) return;
    if (momentOf(clock(), back, from.hh, from.mm).getTime() > clock().getTime()) {
      setNotice(MSG_FUTURE);
      touch();
      return;
    }
    setNotice(null);
    setToDigits("");
    setStep("to");
    touch();
  }

  function toToReason() {
    if (!from || !to) return;
    const start = momentOf(clock(), back, from.hh, from.mm).getTime();
    const end = momentOf(clock(), back, to.hh, to.mm).getTime();
    if (end > clock().getTime()) {
      setNotice(MSG_FUTURE);
      touch();
      return;
    }
    if (end <= start) {
      setNotice(MSG_ORDER);
      touch();
      return;
    }
    setNotice(null);
    setStep("reason");
    touch();
  }

  async function send() {
    if (busy || !action || !from || !to || !reason) return;
    setBusy(true);
    setNotice(null);
    try {
      const start = momentOf(clock(), back, from.hh, from.mm);
      const end = momentOf(clock(), back, to.hh, to.mm);
      const res = await kioskCorrectionRequest(
        deviceKey,
        identity,
        [
          { code: action.code, direction: "OUT", atTime: start.toISOString() },
          { code: "WORK", direction: "IN", atTime: end.toISOString() },
        ],
        reason,
        rpc,
      );
      if (!mounted.current) return;
      if (!res.ok) {
        setNotice(kioskFunctionMissing(res.error) ? MSG_MONTH_MISSING : MSG_NET);
        return;
      }
      setResult(res.value);
    } finally {
      if (mounted.current) {
        setBusy(false);
        touch();
      }
    }
  }

  if (result) {
    const success = CORRECTION_SUCCESS.has(result);
    return (
      <div className="w-full max-w-2xl space-y-5" data-testid="interval" data-state="result">
        <p
          role="status"
          className={`text-3xl font-black ${success ? "" : "text-destructive"}`}
          data-testid="interval-result"
        >
          {MSG_CORRECTION[result]}
        </p>
        <div className="flex flex-wrap justify-center gap-3">
          {success && (
            <Button size="lg" variant="outline" onClick={onDone}>
              Môj mesiac
            </Button>
          )}
          <Button size="lg" onClick={onExit}>
            Hotovo
          </Button>
          {!success && result !== "not_valid" && (
            <Button size="lg" variant="outline" onClick={() => setResult(null)}>
              Späť
            </Button>
          )}
        </div>
      </div>
    );
  }

  return (
    <div className="w-full max-w-3xl space-y-4" data-testid="interval" data-state={step}>
      <p className="text-3xl font-black">Prerušenie dodatočne</p>
      <p className="text-base text-muted-foreground">
        Osobné číslo <span className="num font-bold">{sapId}</span>. Vznikne žiadosť, ktorú schváli
        vedúci. Staršie prerušenia ako predvčerom nahláste vedúcemu.
      </p>
      {notice && (
        <p
          role="alert"
          className="text-lg font-bold text-destructive"
          data-testid="interval-notice"
        >
          {notice}
        </p>
      )}

      {step === "type" && (
        <>
          <p className="text-2xl font-bold">Aké prerušenie to bolo?</p>
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">
            {interruptionsOf(actions).map((a) => (
              <Button
                key={a.code}
                variant="outline"
                className="h-auto min-h-24 whitespace-normal text-xl font-black uppercase"
                onClick={() => {
                  setAction(a);
                  setStep("day");
                  setNotice(null);
                  touch();
                }}
              >
                {a.label}
              </Button>
            ))}
          </div>
        </>
      )}

      {step === "day" && action && (
        <>
          <p className="text-2xl font-bold">{action.label}: v ktorý deň?</p>
          <div className="grid grid-cols-3 gap-3">
            {DAYS.map((d) => (
              <Button
                key={d.back}
                className="h-auto min-h-24 text-2xl font-black"
                onClick={() => {
                  setBack(d.back);
                  setFromDigits("");
                  setToDigits("");
                  setStep("from");
                  setNotice(null);
                  touch();
                }}
              >
                {d.label}
              </Button>
            ))}
          </div>
        </>
      )}

      {(step === "from" || step === "to") && action && (
        <>
          <p className="text-2xl font-bold">
            {action.label}, {dayText}:{" "}
            {step === "from" ? "odchod o koľkej? (napr. 1000)" : "návrat o koľkej? (napr. 1130)"}
          </p>
          <div
            className="num mx-auto min-h-16 max-w-sm border-2 border-foreground px-4 py-3 text-5xl font-black tracking-widest"
            data-testid="interval-time"
            aria-label={step === "from" ? "Čas odchodu" : "Čas návratu"}
          >
            {shownOf(step === "from" ? fromDigits : toDigits)}
          </div>
          <Keypad
            disabled={false}
            okDisabled={step === "from" ? !from : !to}
            onDigit={(d) => {
              const cur = step === "from" ? fromDigits : toDigits;
              if (cur.length < 4) (step === "from" ? setFromDigits : setToDigits)(cur + d);
              setNotice(null);
              touch();
            }}
            onBackspace={() => {
              const cur = step === "from" ? fromDigits : toDigits;
              (step === "from" ? setFromDigits : setToDigits)(cur.slice(0, -1));
              touch();
            }}
            onOk={step === "from" ? fromToTo : toToReason}
          />
        </>
      )}

      {step === "reason" && (
        <>
          <p className="text-2xl font-bold">Dôvod</p>
          <div className="grid gap-3 sm:grid-cols-2">
            {CORRECTION_REASONS.map((r) => (
              <Button
                key={r}
                variant="outline"
                className="h-auto min-h-20 whitespace-normal text-xl font-bold"
                onClick={() => {
                  setReason(r);
                  setStep("confirm");
                  setNotice(null);
                  touch();
                }}
              >
                {r}
              </Button>
            ))}
          </div>
        </>
      )}

      {step === "confirm" && action && from && to && reason && (
        <>
          <p className="text-2xl font-bold" data-testid="interval-summary">
            {action.label}, {dayText} od <span className="num">{fromText}</span> do{" "}
            <span className="num">{toText}</span>
          </p>
          <p className="text-lg">Dôvod: {reason}</p>
          <p className="text-base text-muted-foreground">
            Odošlem žiadosť vedúcemu na schválenie. Časy skontrolujte, po odoslaní sa nedajú zmeniť.
          </p>
          {busy && (
            <p role="status" className="text-lg font-semibold">
              Odosielam…
            </p>
          )}
          <div className="flex flex-wrap justify-center gap-3">
            <Button size="lg" disabled={busy} onClick={() => void send()}>
              Odoslať žiadosť
            </Button>
            <Button
              size="lg"
              variant="outline"
              disabled={busy}
              onClick={() => {
                setStep("from");
                setNotice(null);
                touch();
              }}
            >
              Opraviť časy
            </Button>
          </div>
        </>
      )}

      <div className="flex flex-wrap justify-center gap-3">
        {step !== "type" && (
          <Button
            variant="ghost"
            disabled={busy}
            onClick={() => {
              setStep(BACK[step]);
              setNotice(null);
              touch();
            }}
          >
            Krok späť
          </Button>
        )}
        <Button variant="outline" disabled={busy} onClick={onBack}>
          Zrušiť
        </Button>
      </div>
    </div>
  );
}
