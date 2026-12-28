import { useEffect, useMemo, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { Keypad } from "@/components/KioskPin";
import {
  addDays,
  canCancel,
  canExtend,
  dayOf,
  dayText,
  daysText,
  isoOf,
  minText,
  MSG_ABSENCE,
  rangeText,
  sentText,
  STATUS_ABSENCE,
  type AbsenceItem,
  type AbsencePreview,
  type AbsenceType,
} from "@/lib/absence";
import {
  kioskAbsenceAct,
  kioskAbsenceInfo,
  kioskAbsencePreview,
  kioskFunctionMissing,
  type KioskAbsenceAction,
  type KioskIdentity,
  type KioskRpc,
} from "@/lib/kiosk-api";
import { parseHhmm } from "@/lib/kiosk-forgot";
import {
  KIOSK_MONTH_IDLE_MS,
  KIOSK_REQUEST_RESULT_MS,
  MSG_EXPIRED,
  MSG_MONTH_MISSING,
  MSG_NET,
} from "@/lib/kiosk-month";
import { useKioskIdle } from "@/lib/use-kiosk-idle";

/**
 * Dovolenka, PN a iné neprítomnosti na kiosku (migrácia 0039): zoznam vlastných žiadostí, nová žiadosť na celé dni alebo pol dňa,
 * zrušenie a zmena konca. Pravidlá rozhoduje databáza; kiosk ukáže len počet dní a jej odpoveď. Dôvod ani diagnóza sa nepýta.
 */

type Step =
  | { kind: "list" }
  | { kind: "type" }
  | { kind: "from"; type: AbsenceType }
  | { kind: "span"; type: AbsenceType; from: string }
  | { kind: "to"; type: AbsenceType; from: string }
  | { kind: "time"; type: AbsenceType; from: string }
  | { kind: "confirm"; type: AbsenceType; from: string; to: string; halfStart: number | null }
  | { kind: "cancel"; item: AbsenceItem }
  | { kind: "end"; item: AbsenceItem }
  | { kind: "endConfirm"; item: AbsenceItem; last: string }
  | { kind: "result"; ok: boolean; text: string };

const BIG = "h-auto min-h-24 whitespace-normal text-xl font-black";

interface Props {
  deviceKey: string;
  identity: KioskIdentity;
  sapId: string;
  onBack: () => void;
  onExit: () => void;
  rpc?: KioskRpc | undefined;
  now?: (() => Date) | undefined;
  labelFor: (code: string, direction: string) => string;
}

export function KioskAbsence({
  deviceKey,
  identity,
  sapId,
  onBack,
  onExit,
  rpc,
  now,
  labelFor,
}: Props) {
  const today = useMemo(() => isoOf((now ?? (() => new Date()))()), [now]);
  const [step, setStep] = useState<Step>({ kind: "list" });
  const [info, setInfo] = useState<{ types: AbsenceType[]; items: AbsenceItem[] } | null>(null);
  const [preview, setPreview] = useState<AbsencePreview | null>(null);
  const [digits, setDigits] = useState("");
  const [busy, setBusy] = useState(true);
  const [error, setError] = useState<string | null>(null);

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
    showingResult: step.kind === "result",
  });

  const load = async () => {
    setBusy(true);
    setError(null);
    const res = await kioskAbsenceInfo(deviceKey, identity, rpc);
    if (!mounted.current) return;
    setBusy(false);
    if (!res.ok) setError(kioskFunctionMissing(res.error) ? MSG_MONTH_MISSING : MSG_NET);
    else if (res.value.result === "not_valid") setError(MSG_EXPIRED);
    else setInfo(res.value);
  };
  useEffect(() => {
    void load();
    // eslint-disable-next-line react-hooks/exhaustive-deps -- načíta sa raz pri otvorení; ďalej len po zmene
  }, []);

  const go = (next: Step) => {
    setError(null);
    setStep(next);
    touch();
  };

  const toConfirm = async (
    type: AbsenceType,
    from: string,
    to: string,
    halfStart: number | null,
  ) => {
    if (busy) return;
    setBusy(true);
    setPreview(null);
    const res = await kioskAbsencePreview(deviceKey, identity, from, to, rpc);
    if (!mounted.current) return;
    setBusy(false);
    // Bez prehľadu sa dá odoslať aj tak: dni aj tak skontroluje server.
    setPreview(res.ok ? res.value : null);
    go({ kind: "confirm", type, from, to, halfStart });
  };

  const act = async (action: KioskAbsenceAction, okText: string) => {
    if (busy) return;
    setBusy(true);
    setError(null);
    const res = await kioskAbsenceAct(deviceKey, identity, action, rpc);
    if (!mounted.current) return;
    setBusy(false);
    touch();
    if (!res.ok) {
      setError(`${MSG_NET} Pred opakovaním sa pozrite do zoznamu, či sa zmena nezapísala.`);
      return;
    }
    const r = res.value;
    setStep({
      kind: "result",
      ok: r === "ok" || r === "waiting",
      text: r === "ok" ? okText : MSG_ABSENCE[r],
    });
  };

  const toList = () => {
    go({ kind: "list" });
    void load();
  };
  const label = (code: string) =>
    info?.types.find((t) => t.code === code)?.label ?? labelFor(code, "OUT");

  const back = (to: Step) => (
    <Button size="lg" variant="outline" disabled={busy} onClick={() => go(to)}>
      Späť
    </Button>
  );
  const errorLine = error && (
    <p role="alert" className="text-xl font-bold text-destructive" data-testid="absence-error">
      {error}
    </p>
  );
  const frame = (title: string, body: React.ReactNode, foot: React.ReactNode) => (
    <div className="w-full max-w-4xl space-y-4" data-testid="absence" data-state={step.kind}>
      <div>
        <p className="text-3xl font-black">{title}</p>
        <p className="text-base text-muted-foreground">
          Osobné číslo <span className="num font-bold">{sapId}</span>
        </p>
      </div>
      {errorLine}
      {body}
      <div className="flex flex-wrap justify-center gap-3">{foot}</div>
    </div>
  );

  switch (step.kind) {
    case "result":
      return frame(
        step.ok ? "Hotovo" : "Nepodarilo sa",
        <p
          role={step.ok ? "status" : "alert"}
          className={`text-2xl font-bold ${step.ok ? "" : "text-destructive"}`}
          data-testid="absence-result"
        >
          {step.text}
        </p>,
        <>
          <Button size="lg" variant="outline" onClick={toList}>
            Dovolenka a PN
          </Button>
          <Button size="lg" onClick={onExit}>
            Hotovo
          </Button>
        </>,
      );

    case "type":
      return frame(
        "Aká neprítomnosť?",
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">
          {info?.types.map((type) => (
            <Button
              key={type.code}
              variant="outline"
              className={BIG}
              onClick={() => go({ kind: "from", type })}
            >
              <span>
                {type.label}
                {type.needsApproval && (
                  <span className="block text-sm font-normal">schvaľuje vedúci</span>
                )}
              </span>
            </Button>
          ))}
        </div>,
        back({ kind: "list" }),
      );

    case "from":
      return frame(
        `${step.type.label}: prvý deň`,
        <DayPicker
          key="from"
          shown={today}
          min={addDays(today, -62)}
          max={addDays(today, 366)}
          today={today}
          onTouch={touch}
          onPick={(from) => go({ kind: "span", type: step.type, from })}
        />,
        back({ kind: "type" }),
      );

    case "span": {
      const { type, from } = step;
      return frame(
        `${type.label} od ${dayText(from)}`,
        <div className="grid gap-3 sm:grid-cols-3">
          <Button
            className={BIG}
            disabled={busy}
            onClick={() => void toConfirm(type, from, from, null)}
          >
            Len tento deň
          </Button>
          <Button className={BIG} disabled={busy} onClick={() => go({ kind: "to", type, from })}>
            Viac dní
          </Button>
          <Button
            className={BIG}
            disabled={busy}
            onClick={() => {
              setDigits("");
              go({ kind: "time", type, from });
            }}
          >
            Pol dňa
          </Button>
        </div>,
        back({ kind: "from", type }),
      );
    }

    case "to": {
      const { type, from } = step;
      return frame(
        `${type.label} od ${dayText(from)}: posledný deň`,
        <>
          {!type.needsApproval && (
            <p className="text-lg">Ak koniec neviete, zadajte odhad. Neskôr ho posuniete.</p>
          )}
          <DayPicker
            key="to"
            shown={from}
            min={from}
            max={addDays(today, 366)}
            today={today}
            onTouch={touch}
            onPick={(to) => void toConfirm(type, from, to, null)}
          />
        </>,
        back({ kind: "span", type, from }),
      );
    }

    case "time": {
      const { type, from } = step;
      const t = parseHhmm(digits);
      return frame(
        `${type.label} na pol dňa: od koľkej?`,
        <>
          <p className="text-lg">
            {dayText(from)}, začiatok neprítomnosti (napr. 800 alebo 1145). Koniec sa vypočíta.
          </p>
          <div
            className="num mx-auto min-h-16 max-w-sm border-2 border-foreground px-4 py-3 text-5xl font-black tracking-widest"
            data-testid="absence-time"
          >
            {digits.length > 2 ? `${digits.slice(0, -2)}:${digits.slice(-2)}` : digits || " "}
          </div>
          <Keypad
            disabled={busy}
            okDisabled={!t}
            onDigit={(d) => {
              if (digits.length < 4) setDigits(digits + d);
              touch();
            }}
            onBackspace={() => {
              setDigits(digits.slice(0, -1));
              touch();
            }}
            onOk={() => t && void toConfirm(type, from, from, t.hh * 60 + t.mm)}
          />
        </>,
        back({ kind: "span", type, from }),
      );
    }

    case "confirm": {
      const { type, from, to, halfStart } = step;
      const halfMin = preview && halfStart !== null ? Math.floor(preview.fundMin / 2) : null;
      return frame(
        type.needsApproval ? "Odoslať žiadosť?" : "Zapísať neprítomnosť?",
        <div className="space-y-2" data-testid="absence-summary">
          <p className="text-3xl font-black">{type.label}</p>
          <p className="text-2xl font-bold">
            {halfStart !== null && halfMin === null
              ? `${dayText(from)}, od ${minText(halfStart)} (pol dňa)`
              : rangeText({ from, to, halfStartMin: halfStart, halfMin })}
          </p>
          {preview && preview.days > 0 && halfStart === null && (
            <p className="text-xl">{daysText(preview.days)}</p>
          )}
          {preview?.days === 0 && (
            <p className="text-xl font-bold text-destructive">{MSG_ABSENCE.no_workdays}</p>
          )}
          {preview && preview.withPunches > 0 && (
            <p className="text-lg font-semibold">
              Pozor: v týchto dňoch už je razenie (počet dní: {preview.withPunches}).
            </p>
          )}
          <p className="text-lg text-muted-foreground">
            {type.needsApproval
              ? "Žiadosť schváli vedúci."
              : "Platí hneď, vedúci ju dostane na vedomie."}
          </p>
        </div>,
        <>
          <Button
            size="lg"
            disabled={busy || preview?.days === 0}
            onClick={() =>
              void act(
                { op: "request", code: type.code, from, to, half_start: halfStart },
                sentText(type.needsApproval),
              )
            }
          >
            {type.needsApproval ? "Odoslať" : "Zapísať"}
          </Button>
          {back({ kind: "span", type, from })}
        </>,
      );
    }

    case "cancel": {
      const { item } = step;
      return frame(
        "Zrušiť celú neprítomnosť?",
        <div className="space-y-2">
          <p className="text-2xl font-bold">
            {label(item.code)}, {rangeText(item)}
          </p>
          {item.from < today && item.from < item.to && (
            <p className="text-lg font-semibold">Zrušia sa aj dni, ktoré už prešli.</p>
          )}
          {item.status === "approved" && item.needsApproval && (
            <p className="text-lg">Zrušenie musí schváliť vedúci.</p>
          )}
        </div>,
        <>
          <Button
            size="lg"
            variant="destructive"
            disabled={busy}
            onClick={() =>
              void act({ op: "cancel", id: item.id, from: null }, "Neprítomnosť je zrušená.")
            }
          >
            Áno, zrušiť
          </Button>
          {back({ kind: "list" })}
        </>,
      );
    }

    case "end": {
      const { item } = step;
      return frame(
        `${label(item.code)} ${rangeText(item)}: nový posledný deň`,
        <DayPicker
          key="end"
          shown={item.to}
          min={item.from}
          max={canExtend(item) ? addDays(today, 366) : addDays(item.to, -1)}
          today={today}
          onTouch={touch}
          onPick={(last) => last !== item.to && go({ kind: "endConfirm", item, last })}
        />,
        back({ kind: "list" }),
      );
    }

    case "endConfirm": {
      const { item, last } = step;
      const longer = last > item.to;
      return frame(
        longer ? "Predĺžiť neprítomnosť?" : "Skrátiť neprítomnosť?",
        <div className="space-y-2">
          <p className="text-2xl font-bold">
            {label(item.code)}, posledný deň bude {dayText(last)}
          </p>
          {!longer && item.status === "approved" && item.needsApproval && (
            <p className="text-lg">Skrátenie musí schváliť vedúci.</p>
          )}
        </div>,
        <>
          <Button
            size="lg"
            disabled={busy}
            onClick={() =>
              void act(
                longer
                  ? { op: "extend", id: item.id, to: last }
                  : { op: "cancel", id: item.id, from: addDays(last, 1) },
                "Koniec je zmenený.",
              )
            }
          >
            {longer ? "Áno, predĺžiť" : "Áno, skrátiť"}
          </Button>
          {back({ kind: "end", item })}
        </>,
      );
    }

    case "list":
      return frame(
        "Dovolenka a PN",
        <>
          {busy && <p role="status">Načítavam…</p>}
          {info && info.types.length === 0 && (
            <p className="text-lg">HR ešte nenastavilo druhy neprítomnosti. Obráťte sa na HR.</p>
          )}
          {info && info.items.length === 0 && info.types.length > 0 && (
            <p className="text-lg text-muted-foreground">Nemáte žiadnu zapísanú neprítomnosť.</p>
          )}
          {info && info.items.length > 0 && (
            <ul
              className="max-h-[50vh] space-y-3 overflow-y-auto text-left"
              onScroll={touch}
              data-testid="absence-items"
            >
              {info.items.map((i) => (
                <li
                  key={i.id}
                  className="flex flex-wrap items-center justify-between gap-3 border-2 border-foreground p-3"
                >
                  <div>
                    <p className="text-xl font-bold">
                      {label(i.code)} · {rangeText(i)}
                    </p>
                    <p className="text-base text-muted-foreground">{STATUS_ABSENCE(i)}</p>
                  </div>
                  {canCancel(i) && (
                    <div className="flex gap-2">
                      {i.halfMin === null && (canExtend(i) || i.from < i.to) && (
                        <Button
                          size="lg"
                          variant="outline"
                          disabled={busy}
                          onClick={() => go({ kind: "end", item: i })}
                        >
                          Zmeniť koniec
                        </Button>
                      )}
                      <Button
                        size="lg"
                        variant="outline"
                        disabled={busy}
                        onClick={() => go({ kind: "cancel", item: i })}
                      >
                        Zrušiť
                      </Button>
                    </div>
                  )}
                </li>
              ))}
            </ul>
          )}
        </>,
        <>
          {info && info.types.length > 0 && (
            <Button size="lg" disabled={busy} onClick={() => go({ kind: "type" })}>
              Nová neprítomnosť
            </Button>
          )}
          {!info && error && error !== MSG_EXPIRED && (
            <Button size="lg" disabled={busy} onClick={() => void load()}>
              Skúsiť znova
            </Button>
          )}
          <Button size="lg" variant="outline" onClick={onBack}>
            Môj mesiac
          </Button>
          <Button size="lg" variant="outline" onClick={onExit}>
            Hotovo
          </Button>
        </>,
      );
  }
}

const HEAD = ["Po", "Ut", "St", "Št", "Pi", "So", "Ne"];

/** Mesačný kalendár s veľkými tlačidlami na dotyk; bez písania dátumu. */
function DayPicker({
  shown,
  min,
  max,
  today,
  onPick,
  onTouch,
}: {
  /** Deň, ktorého mesiac sa ukáže ako prvý. */
  shown: string;
  min: string;
  max: string;
  today: string;
  onPick: (iso: string) => void;
  onTouch: () => void;
}) {
  const [first, setFirst] = useState(`${shown.slice(0, 7)}-01`);
  const start = dayOf(first);
  const count = new Date(start.getFullYear(), start.getMonth() + 1, 0).getDate();
  const move = (n: number) => {
    setFirst(isoOf(new Date(start.getFullYear(), start.getMonth() + n, 1)));
    onTouch();
  };
  return (
    <div className="mx-auto max-w-2xl space-y-2" data-testid="day-picker">
      <div className="flex items-center justify-between gap-3">
        <Button
          size="lg"
          variant="outline"
          aria-label="Predchádzajúci mesiac"
          disabled={first <= min}
          onClick={() => move(-1)}
        >
          ‹
        </Button>
        <p className="text-2xl font-black capitalize" data-testid="picker-month">
          {start.toLocaleDateString("sk-SK", { month: "long", year: "numeric" })}
        </p>
        <Button
          size="lg"
          variant="outline"
          aria-label="Nasledujúci mesiac"
          disabled={addDays(first, count) > max}
          onClick={() => move(1)}
        >
          ›
        </Button>
      </div>
      <div className="grid grid-cols-7 gap-2 text-center">
        {HEAD.map((h) => (
          <span key={h} className="text-sm font-bold uppercase text-muted-foreground">
            {h}
          </span>
        ))}
        {Array.from({ length: count }, (_, i) => {
          const iso = addDays(first, i);
          const weekday = (start.getDay() + 6 + i) % 7;
          return (
            <Button
              key={iso}
              variant="outline"
              aria-label={dayText(iso)}
              style={i === 0 ? { gridColumnStart: weekday + 1 } : undefined}
              className={`num h-14 text-2xl font-bold ${weekday > 4 ? "bg-muted text-muted-foreground" : ""} ${iso === today ? "border-4 border-foreground" : ""}`}
              disabled={iso < min || iso > max}
              onClick={() => onPick(iso)}
            >
              {i + 1}
            </Button>
          );
        })}
      </div>
    </div>
  );
}
