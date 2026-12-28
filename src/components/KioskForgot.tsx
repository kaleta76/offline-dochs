import { useEffect, useMemo, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { Keypad } from "@/components/KioskPin";
import {
  kioskForgotRequest,
  type KioskForgotResult,
  type KioskIdentity,
  type KioskRpc,
} from "@/lib/kiosk-api";
import { FORGOT_IDLE_MS, FORGOT_RESULT_MS, momentOf, parseHhmm } from "@/lib/kiosk-forgot";
import { DEFAULT_TERMINAL_ACTIONS, type TerminalAction } from "@/lib/terminal-actions";

/**
 * Zabudnuté razenie zadané na kiosku (migrácia 0028): zamestnanec (po preukázaní kartou alebo PIN-om) vyberie druh razenia,
 * deň (dnes, včera, predvčerom) a čas. Vznikne len žiadosť o opravu, ktorú schváli vedúci; nič sa nezapíše samo. Server
 * odmietne čas v budúcnosti, starší ako 14 dní a uzavretý mesiac.
 */

const DAYS = [
  { back: 0, label: "Dnes" },
  { back: 1, label: "Včera" },
  { back: 2, label: "Predvčerom" },
] as const;

const MSG_FUTURE = "Tento čas ešte nenastal. Zadajte skorší čas alebo vyberte včerajšok.";
const MSG_NET = "Spojenie so serverom zlyhalo. Skúste znova.";
const MSG_RESULT: Record<KioskForgotResult, string> = {
  ok: "Žiadosť je odoslaná. Doplnenie schváli vedúci.",
  duplicate: "Takúto žiadosť už máte odoslanú. Čaká na vedúceho.",
  not_valid: "Prihlásenie vypršalo. Priložte kartu alebo sa prihláste znova.",
  bad_request: "Žiadosť sa nepodarilo spracovať. Obráťte sa na správcu.",
  bad_code: "Tento druh razenia sa takto doplniť nedá. Obráťte sa na správcu.",
  bad_time:
    "Tento čas sa takto doplniť nedá (je v budúcnosti alebo príliš dávno). Obráťte sa na správcu.",
  closed_month: "Mesiac je uzavretý. Obráťte sa na správcu.",
  too_many: "Príliš veľa žiadostí naraz. Skúste neskôr alebo sa obráťte na správcu.",
};
const SUCCESS = new Set<KioskForgotResult>(["ok", "duplicate"]);

type Step = "action" | "day" | "time" | "confirm";

const pad = (n: number) => String(n).padStart(2, "0");

interface Props {
  deviceKey: string;
  identity: KioskIdentity;
  sapId: string;
  onBack: () => void;
  onExit: () => void;
  rpc?: KioskRpc;
  /** Aktuálny čas (v testoch pevný). */
  now?: () => Date;
  /** Tlačidlá kiosku (z konfigurácie z Accessu, inak pevné menu). */
  actions?: readonly TerminalAction[];
}

export function KioskForgot({
  deviceKey,
  identity,
  sapId,
  onBack,
  onExit,
  rpc,
  now,
  actions = DEFAULT_TERMINAL_ACTIONS,
}: Props) {
  const clock = useMemo(() => now ?? (() => new Date()), [now]);
  const [step, setStep] = useState<Step>("action");
  const [action, setAction] = useState<TerminalAction | null>(null);
  const [back, setBack] = useState<number>(0);
  const [digits, setDigits] = useState("");
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [result, setResult] = useState<KioskForgotResult | null>(null);

  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);
  const exitRef = useRef(onExit);
  useEffect(() => {
    exitRef.current = onExit;
  }, [onExit]);

  const [touched, setTouched] = useState(0);
  useEffect(() => {
    if (busy) return;
    const t = setTimeout(() => exitRef.current(), result ? FORGOT_RESULT_MS : FORGOT_IDLE_MS);
    return () => clearTimeout(t);
  }, [touched, busy, result]);
  const touch = () => setTouched((n) => n + 1);

  const hhmm = parseHhmm(digits);
  const shown =
    digits.length === 0
      ? " "
      : `${digits.slice(0, -2) || ""}${digits.length > 2 ? ":" : ""}${digits.slice(-2)}`;
  const timeText = hhmm ? `${pad(hhmm.hh)}:${pad(hhmm.mm)}` : "";

  function toConfirm() {
    if (!hhmm) return;
    if (momentOf(clock(), back, hhmm.hh, hhmm.mm).getTime() > clock().getTime()) {
      setNotice(MSG_FUTURE);
      touch();
      return;
    }
    setNotice(null);
    setStep("confirm");
    touch();
  }

  async function send() {
    if (busy || !action || !hhmm) return;
    setBusy(true);
    setNotice(null);
    try {
      const at = momentOf(clock(), back, hhmm.hh, hhmm.mm);
      const res = await kioskForgotRequest(
        deviceKey,
        identity,
        { code: action.code, direction: action.dir, atTime: at.toISOString() },
        rpc,
      );
      if (!mounted.current) return;
      if (!res.ok) {
        setNotice(MSG_NET);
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
    return (
      <div className="w-full max-w-2xl space-y-5" data-testid="forgot" data-state="result">
        <p
          role="status"
          className={`text-3xl font-black ${SUCCESS.has(result) ? "" : "text-destructive"}`}
          data-testid="forgot-result"
        >
          {MSG_RESULT[result]}
        </p>
        <div className="flex flex-wrap justify-center gap-3">
          <Button size="lg" onClick={onExit}>
            Hotovo
          </Button>
          {!SUCCESS.has(result) && result !== "not_valid" && (
            <Button size="lg" variant="outline" onClick={() => setResult(null)}>
              Späť
            </Button>
          )}
        </div>
      </div>
    );
  }

  const dayLabel = DAYS.find((d) => d.back === back)?.label.toLowerCase() ?? "";

  return (
    <div className="w-full max-w-3xl space-y-4" data-testid="forgot" data-state={step}>
      <p className="text-3xl font-black">Zabudnuté razenie</p>
      <p className="text-base text-muted-foreground">
        Osobné číslo <span className="num font-bold">{sapId}</span>. Vznikne žiadosť, ktorú schváli
        vedúci. Staršie razenia ako predvčerom nahláste vedúcemu.
      </p>
      {notice && (
        <p role="alert" className="text-lg font-bold text-destructive" data-testid="forgot-notice">
          {notice}
        </p>
      )}

      {step === "action" && (
        <>
          <p className="text-2xl font-bold">Čo ste zabudli zaznamenať?</p>
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
            {actions.map((a) => (
              <Button
                key={`${a.code}:${a.dir}`}
                variant={a.icon === "in" || a.icon === "out" ? "default" : "outline"}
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
                  setDigits("");
                  setStep("time");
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

      {step === "time" && action && (
        <>
          <p className="text-2xl font-bold">
            {action.label}, {dayLabel}: o koľkej? (napr. 0645)
          </p>
          <div
            className="num mx-auto min-h-16 max-w-sm border-2 border-foreground px-4 py-3 text-5xl font-black tracking-widest"
            data-testid="forgot-time"
            aria-label="Zadaný čas"
          >
            {shown}
          </div>
          <Keypad
            disabled={false}
            okDisabled={!hhmm}
            onDigit={(d) => {
              if (digits.length < 4) setDigits(digits + d);
              setNotice(null);
              touch();
            }}
            onBackspace={() => {
              setDigits(digits.slice(0, -1));
              touch();
            }}
            onOk={toConfirm}
          />
        </>
      )}

      {step === "confirm" && action && hhmm && (
        <>
          <p className="text-2xl font-bold" data-testid="forgot-summary">
            {action.label}, {dayLabel} o <span className="num">{timeText}</span>
          </p>
          <p className="text-base text-muted-foreground">
            Odošlem žiadosť vedúcemu na schválenie. Čas skontrolujte, po odoslaní sa nedá zmeniť.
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
                setStep("time");
                touch();
              }}
            >
              Opraviť čas
            </Button>
          </div>
        </>
      )}

      <div className="flex flex-wrap justify-center gap-3">
        {step !== "action" && (
          <Button
            variant="ghost"
            disabled={busy}
            onClick={() => {
              setStep(step === "day" ? "action" : step === "time" ? "day" : "time");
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
