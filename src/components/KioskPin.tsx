import { useCallback, useEffect, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { sealOfflinePin } from "@/lib/kiosk-offline-pin";
import type { OfflinePinKeyHandle } from "@/lib/kiosk-offline-key";
import {
  KIOSK_INVITE_CODE_RE,
  KIOSK_PIN_RE,
  KIOSK_SAP_RE,
  kioskPinEnroll,
  kioskPinLogin,
  kioskPinSet,
  type KioskCall,
  type KioskLastPunch,
  type KioskRpc,
} from "@/lib/kiosk-api";

/**
 * Obrazovky kiosku s číselnou klávesnicou (migrácia 0027): prihlásenie osobným číslom a PIN-om (keď zamestnanec nemá kartu
 * pri sebe), prvý PIN podľa jednorazového kódu od správcu a nastavenie PIN-u držiteľom karty.
 *
 * PIN bez siete (migrácia 0028): keď server nie je dostupný a kiosk má verejný kľúč servera, prihlásenie osobným číslom a PIN-om
 * PIN nikam neposiela: zapečatí ho (kiosk-offline-pin.ts) a odovzdá obrazovke zapečatenú dávku (`onSealed`). Čitateľný PIN sa
 * nikdy neukladá. To isté sa stane, keď sa pokus o online prihlásenie nepodarí kvôli chybe spojenia.
 *
 * Číslo, kód ani PIN sa nikde neukladajú: ostávajú len v pamäti tejto obrazovky a po odchode (priložená karta, vypršaný čas,
 * hotovo) zaniknú. Po odoslaní sa PIN z pamäte hneď zahodí. Odpovede servera sa zámerne nerozlišujú viac, než server povie:
 * pri prihlásení je každý neúspech „číslo alebo PIN nesedí, alebo je prihlásenie dočasne zablokované“.
 */

/** Po akej dobe bez dotyku sa obrazovka sama zatvorí (aby ďalší človek nezačal pod cudzím číslom alebo s cudzou polovicou PIN-u). */
export const PIN_IDLE_MS = 30_000;
/** Ako dlho ostane hlásenie o úspechu, kým sa obrazovka sama zatvorí. */
export const PIN_RESULT_MS = 12_000;

export type PinFlowKind = "login" | "enroll" | "set";
type Step = "sap" | "code" | "pin" | "pin2";

const STEPS: Record<PinFlowKind, Step[]> = {
  login: ["sap", "pin"],
  enroll: ["sap", "code", "pin", "pin2"],
  set: ["pin", "pin2"],
};

const MAX_LEN: Record<Step, number> = { sap: 8, code: 8, pin: 8, pin2: 8 };
const SECRET: Record<Step, boolean> = { sap: false, code: true, pin: true, pin2: true };

const TITLE: Record<Step, string> = {
  sap: "Zadajte osobné číslo",
  code: "Zadajte kód od správcu",
  pin: "Zadajte PIN",
  pin2: "Zopakujte PIN",
};
const TITLE_NEW_PIN: Record<"pin" | "pin2", string> = {
  pin: "Vymyslite si nový PIN (6 až 8 číslic)",
  pin2: "Zopakujte nový PIN",
};

const MSG_BAD_LOGIN =
  "Číslo alebo PIN nesedí, alebo je prihlásenie dočasne zablokované. PIN platí len pre zamestnancov s vypnutým razením z aplikácie. Skúste znova alebo priložte kartu.";
const MSG_OFFLINE = "Server je nedostupný. PIN sa dá použiť len s pripojením. Priložte kartu.";
const MSG_SEAL_FAILED = "PIN sa nepodarilo uložiť. Priložte kartu.";
const MSG_OFFLINE_HINT =
  "Server je nedostupný. PIN sa overí po obnovení spojenia. Ak nesedí, razenie doplníte ako zabudnuté.";
const MSG_DISABLED =
  "Prihlásenie PIN-om nie je zapnuté. Priložte kartu alebo sa obráťte na správcu.";
const MSG_WEAK_PIN =
  "Tento PIN je príliš jednoduchý (samé rovnaké číslice, rad čísel alebo časť osobného čísla). Zvoľte iný.";
const MSG_MISMATCH = "PIN-y sa nezhodujú. Zadajte nový PIN znova.";

/** PIN zapečatený na kiosku bez siete: server ho overí dodatočne (migrácia 0028). */
export interface PinSealed {
  sapId: string;
  sealed: string;
  /** client_uuid razenia, ku ktorému je dávka zviazaná (použije sa pri uložení do fronty). */
  clientUuid: string;
}

export interface PinLoggedIn {
  loginId: string;
  sapId: string;
  lastPunch: KioskLastPunch | null;
}

interface Props {
  kind: PinFlowKind;
  deviceKey: string;
  /** Odtlačok priloženej karty (len pre `set`: PIN pre držiteľa karty). */
  fp?: string;
  /** Osobné číslo držiteľa karty (len pre `set`, na zobrazenie). */
  sapId?: string;
  onLoggedIn?: (login: PinLoggedIn) => void;
  /** Verejný kľúč servera pre PIN bez siete (len pre `login`); null = offline PIN nie je k dispozícii. */
  offlineKey?: OfflinePinKeyHandle | null;
  /** Server je teraz nedostupný: online pokus sa preskočí a PIN sa rovno zapečatí (potrebuje `offlineKey` a `onSealed`). */
  offline?: boolean;
  onSealed?: (sealed: PinSealed) => void;
  /** Prepnutie medzi „prihlásiť sa“ a „mám kód od správcu“. */
  onSwitch?: (to: "login" | "enroll") => void;
  onExit: () => void;
  rpc?: KioskRpc;
}

const stepOk = (step: Step, value: string): boolean =>
  step === "sap"
    ? KIOSK_SAP_RE.test(value)
    : step === "code"
      ? KIOSK_INVITE_CODE_RE.test(value)
      : KIOSK_PIN_RE.test(value);

export function Keypad({
  onDigit,
  onBackspace,
  onOk,
  okDisabled,
  disabled,
}: {
  onDigit: (d: string) => void;
  onBackspace: () => void;
  onOk: () => void;
  okDisabled: boolean;
  disabled: boolean;
}) {
  const keyCls = "h-20 text-3xl font-black";
  return (
    <div className="mx-auto grid w-full max-w-sm grid-cols-3 gap-3" data-testid="keypad">
      {["1", "2", "3", "4", "5", "6", "7", "8", "9"].map((d) => (
        <Button
          key={d}
          variant="outline"
          className={keyCls}
          disabled={disabled}
          onClick={() => onDigit(d)}
        >
          {d}
        </Button>
      ))}
      <Button
        variant="outline"
        className={`${keyCls} text-xl`}
        disabled={disabled}
        aria-label="Zmazať poslednú číslicu"
        onClick={onBackspace}
      >
        Zmazať
      </Button>
      <Button variant="outline" className={keyCls} disabled={disabled} onClick={() => onDigit("0")}>
        0
      </Button>
      <Button className={`${keyCls} text-xl`} disabled={disabled || okDisabled} onClick={onOk}>
        OK
      </Button>
    </div>
  );
}

export function KioskPinFlow({
  kind,
  deviceKey,
  fp,
  sapId,
  onLoggedIn,
  offlineKey,
  offline,
  onSealed,
  onSwitch,
  onExit,
  rpc,
}: Props) {
  const steps = STEPS[kind];
  const [stepIdx, setStepIdx] = useState(0);
  const [values, setValues] = useState<Record<Step, string>>({
    sap: "",
    code: "",
    pin: "",
    pin2: "",
  });
  const [busy, setBusy] = useState(false);
  const [revealed, setRevealed] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [success, setSuccess] = useState<string | null>(null);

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

  // Bez dotyku sa obrazovka zatvorí; každá zmena údajov časovač obnoví. Po úspechu platí kratší limit na prečítanie hlásenia.
  const [touched, setTouched] = useState(0);
  useEffect(() => {
    if (busy) return;
    const t = setTimeout(() => exitRef.current(), success ? PIN_RESULT_MS : PIN_IDLE_MS);
    return () => clearTimeout(t);
  }, [touched, busy, success]);

  const canSeal = kind === "login" && !!offlineKey && !!onSealed;
  const sealOnly = canSeal && offline === true;

  const step = steps[stepIdx]!;
  const value = values[step];
  const secret = SECRET[step];

  const setValue = useCallback(
    (v: string) => {
      setValues((s) => ({ ...s, [step]: v }));
      setTouched((n) => n + 1);
    },
    [step],
  );

  const restart = (to: Step, message: string | null, clear: Step[]) => {
    setValues((s) => {
      const next = { ...s };
      for (const c of clear) next[c] = "";
      return next;
    });
    setStepIdx(steps.indexOf(to));
    setRevealed(false);
    setNotice(message);
    setTouched((n) => n + 1);
  };

  const fail = (res: KioskCall<unknown>, to: Step, clear: Step[]) => {
    // Chyba spojenia: server údaje nedostal alebo sa to nedá vedieť. Všetko sa zahodí a človek začne znova (alebo priloží kartu).
    if (!res.ok) restart(to, MSG_OFFLINE, clear);
  };

  /** Zapečatí PIN a odovzdá dávku obrazovke. Čitateľný PIN a osobné číslo zo stavu zmiznú hneď. */
  async function seal(sap: string, pin: string) {
    if (!offlineKey || !onSealed) return;
    const clientUuid = crypto.randomUUID();
    try {
      const sealed = await sealOfflinePin(offlineKey.publicKey, { p: pin, s: sap, u: clientUuid });
      if (!mounted.current) return;
      setValues({ sap: "", code: "", pin: "", pin2: "" });
      onSealed({ sapId: sap, sealed, clientUuid });
    } catch {
      if (mounted.current) restart("sap", MSG_SEAL_FAILED, ["sap", "pin"]);
    }
  }

  async function submit() {
    if (busy) return;
    const last = stepIdx === steps.length - 1;
    if (!last) {
      setStepIdx(stepIdx + 1);
      setRevealed(false);
      setNotice(null);
      setTouched((n) => n + 1);
      return;
    }
    const { sap, code, pin, pin2 } = values;
    if (kind !== "login" && pin !== pin2) {
      restart("pin", MSG_MISMATCH, ["pin", "pin2"]);
      return;
    }
    setBusy(true);
    setNotice(null);
    try {
      if (kind === "login") {
        if (sealOnly) {
          await seal(sap, pin);
          return;
        }
        const res = await kioskPinLogin(deviceKey, sap, pin, rpc);
        if (!mounted.current) return;
        if (!res.ok) {
          // Chyba spojenia: server PIN možno nedostal. S verejným kľúčom sa PIN zapečatí a overí sa dodatočne.
          if (canSeal) {
            await seal(sap, pin);
            return;
          }
          return fail(res, "sap", ["sap", "pin"]);
        }
        const r = res.value;
        if (r.result === "ok") {
          onLoggedIn?.({ loginId: r.loginId, sapId: r.sapId, lastPunch: r.lastPunch });
          return;
        }
        restart("sap", r.result === "disabled" ? MSG_DISABLED : MSG_BAD_LOGIN, ["sap", "pin"]);
      } else if (kind === "enroll") {
        const res = await kioskPinEnroll(deviceKey, sap, code, pin, rpc);
        if (!mounted.current) return;
        if (!res.ok) return fail(res, "code", ["code", "pin", "pin2"]);
        switch (res.value) {
          case "ok":
            setValues({ sap: "", code: "", pin: "", pin2: "" });
            setSuccess("PIN je nastavený. Teraz sa môžete prihlásiť osobným číslom a PIN-om.");
            return;
          case "bad_pin":
            restart("pin", MSG_WEAK_PIN, ["pin", "pin2"]);
            return;
          case "disabled":
            restart("sap", MSG_DISABLED, ["sap", "code", "pin", "pin2"]);
            return;
          default:
            restart(
              "sap",
              "Číslo alebo kód nesedí, alebo kód už neplatí. Požiadajte správcu o nový kód.",
              ["sap", "code", "pin", "pin2"],
            );
        }
      } else {
        const res = await kioskPinSet(deviceKey, fp ?? "", pin, rpc);
        if (!mounted.current) return;
        if (!res.ok) return fail(res, "pin", ["pin", "pin2"]);
        switch (res.value) {
          case "ok":
            setValues({ sap: "", code: "", pin: "", pin2: "" });
            setSuccess("PIN je nastavený. Nabudúce sa môžete prihlásiť osobným číslom a PIN-om.");
            return;
          case "already_set":
            setValues({ sap: "", code: "", pin: "", pin2: "" });
            setSuccess(
              "PIN už máte nastavený. Ak ho chcete zmeniť, požiadajte správcu o jeho zrušenie.",
            );
            return;
          case "bad_pin":
            restart("pin", MSG_WEAK_PIN, ["pin", "pin2"]);
            return;
          default:
            restart("pin", "Kartu sa nepodarilo overiť. Priložte kartu znova.", ["pin", "pin2"]);
        }
      }
    } finally {
      if (mounted.current) setBusy(false);
    }
  }

  const title =
    kind !== "login" && (step === "pin" || step === "pin2") ? TITLE_NEW_PIN[step] : TITLE[step];
  const shown = secret && !revealed ? "•".repeat(value.length) : value;

  if (success) {
    return (
      <div className="w-full max-w-2xl space-y-5" data-testid="pin-flow" data-state="success">
        <p role="status" className="text-3xl font-black" data-testid="pin-success">
          {success}
        </p>
        <div className="flex flex-wrap justify-center gap-3">
          {kind === "enroll" && onSwitch && (
            <Button size="lg" onClick={() => onSwitch("login")}>
              Prihlásiť sa
            </Button>
          )}
          <Button size="lg" variant="outline" onClick={onExit}>
            Hotovo
          </Button>
        </div>
      </div>
    );
  }

  return (
    <div className="w-full max-w-2xl space-y-4" data-testid="pin-flow" data-state={step}>
      <p className="text-3xl font-black">{title}</p>
      {kind === "set" && sapId && (
        <p className="text-base text-muted-foreground">
          Osobné číslo <span className="num font-bold">{sapId}</span>
        </p>
      )}
      {kind !== "login" && step === "sap" && (
        <p className="text-base text-muted-foreground">
          Kód vám vydal správca. Platí 24 hodín a po piatich chybách zanikne.
        </p>
      )}
      {sealOnly && step === "sap" && (
        <p className="text-base text-muted-foreground" data-testid="pin-offline-hint">
          {MSG_OFFLINE_HINT}
        </p>
      )}
      <div
        className="num mx-auto min-h-16 max-w-sm border-2 border-foreground px-4 py-3 text-5xl font-black tracking-widest"
        data-testid="pin-display"
        aria-label={secret ? "Zadané číslice (skryté)" : "Zadané číslice"}
      >
        {shown || " "}
      </div>
      {notice && (
        <p role="alert" className="text-lg font-bold text-destructive" data-testid="pin-notice">
          {notice}
        </p>
      )}
      {busy && (
        <p role="status" className="text-lg font-semibold">
          Overujem…
        </p>
      )}
      <Keypad
        disabled={busy}
        okDisabled={!stepOk(step, value)}
        onDigit={(d) => value.length < MAX_LEN[step] && setValue(value + d)}
        onBackspace={() => setValue(value.slice(0, -1))}
        onOk={() => void submit()}
      />
      <div className="flex flex-wrap items-center justify-center gap-3">
        {secret && (
          <Button variant="ghost" onClick={() => setRevealed((r) => !r)} disabled={busy}>
            {revealed ? "Skryť číslice" : "Ukázať číslice"}
          </Button>
        )}
        {kind === "login" && step === "sap" && onSwitch && !sealOnly && (
          <Button variant="ghost" disabled={busy} onClick={() => onSwitch("enroll")}>
            Mám kód od správcu
          </Button>
        )}
        <Button variant="outline" disabled={busy} onClick={onExit}>
          Zrušiť
        </Button>
      </div>
    </div>
  );
}
