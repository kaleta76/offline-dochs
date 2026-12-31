import { Fragment, useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { KioskAbsence } from "@/components/KioskAbsence";
import { HrDay, HrEdited, NotYetInHr } from "@/components/MonthTable";
import { KioskInterval } from "@/components/KioskInterval";
import { KioskVoid } from "@/components/KioskVoid";
import { DOUBLE_ARRIVAL_TEXT, fmtMin } from "@/lib/engine";
import {
  kioskFunctionMissing,
  kioskMonth,
  type KioskIdentity,
  type KioskMonthData,
  type KioskRpc,
} from "@/lib/kiosk-api";
import {
  canVoidOnKiosk,
  daysToShow,
  kioskMonthView,
  KIOSK_MONTH_IDLE_MS,
  MSG_BAD_RESPONSE,
  MSG_EXPIRED,
  MSG_MONTH_MISSING,
  MSG_NET,
  punchLabel,
} from "@/lib/kiosk-month";
import { hm, ordersInfo, UNCONFIRMED_TEXT, WEEKDAYS, type DayRow } from "@/lib/month";
import type { TerminalAction } from "@/lib/terminal-actions";
import { useKioskIdle } from "@/lib/use-kiosk-idle";

/**
 * Môj mesiac na kiosku (migrácia 0031): zamestnanec po priložení karty (alebo prihlásení PIN-om) vidí fond, odpracované, saldo a
 * koľko mu do konca mesiaca zostáva, dni s razeniami a čakajúce žiadosti. Z dňa môže požiadať o zneplatnenie razenia a o prerušenie
 * dodatočne (od – do); vždy vznikne len žiadosť, ktorú schváli vedúci. Čísla počíta rovnaký výpočet ako v aplikácii (`buildMonth`),
 * server vracia len vstupy. Mesiac je orientačný, kým ho HR neuzavrie. Bez migrácie 0031 na serveri obrazovka len povie, že ešte
 * nie je k dispozícii; razenie tým nie je dotknuté.
 */

type Which = "current" | "previous";
type Load =
  | { state: "loading" }
  | { state: "error"; message: string }
  | { state: "ready"; raw: KioskMonthData };
type Mode =
  | { kind: "view" }
  | { kind: "interval" }
  | { kind: "absence" }
  | { kind: "void"; punch: { id: number; label: string; time: Date } };

interface Props {
  deviceKey: string;
  identity: KioskIdentity;
  sapId: string;
  onBack: () => void;
  onExit: () => void;
  rpc?: KioskRpc;
  /** Aktuálny čas (v testoch pevný). */
  now?: () => Date;
  /** Tlačidlá kiosku (z konfigurácie z Accessu) pre žiadosť o prerušenie; bez nich pevné menu. */
  actions?: readonly TerminalAction[];
  /** Názov razenia (z konfigurácie z Accessu); bez neho pevné názvy. */
  labelFor?: (code: string, direction: string) => string;
  /** Celodenné kódy (dovolenka, PN, …); ich razenia sa rušia v obrazovke Dovolenka a PN, nie zneplatnením. */
  absenceCodes?: ReadonlySet<string>;
}

const DEFAULT_ABSENCE_CODES: ReadonlySet<string> = new Set(["LEAVE", "SICK"]);

const dayLabel = (d: DayRow) => `${WEEKDAYS[d.date.getDay()]} ${d.date.getDate()}.`;

const monthName = (y: number, m: number) =>
  new Date(y, m - 1, 1).toLocaleDateString("sk-SK", { month: "long", year: "numeric" });

export function KioskMonth({
  deviceKey,
  identity,
  sapId,
  onBack,
  onExit,
  rpc,
  now,
  actions,
  labelFor = punchLabel,
  absenceCodes = DEFAULT_ABSENCE_CODES,
}: Props) {
  const clock = useMemo(() => now ?? (() => new Date()), [now]);
  const [which, setWhich] = useState<Which>("current");
  const [load, setLoad] = useState<Load>({ state: "loading" });
  const [mode, setMode] = useState<Mode>({ kind: "view" });
  const [reloads, setReloads] = useState(0);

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
    resultMs: KIOSK_MONTH_IDLE_MS,
    busy: load.state === "loading",
    showingResult: false,
    enabled: mode.kind === "view",
  });

  // `identity` sa v rodičovi nemení počas obrazovky; závislosť je na jeho hodnotách, aby sa dopyt nezopakoval pri novom objekte.
  const idKey = "fp" in identity ? `fp:${identity.fp}` : `login:${identity.loginId}`;
  useEffect(() => {
    let cancelled = false;
    setLoad({ state: "loading" });
    const t = clock();
    const prev = new Date(t.getFullYear(), t.getMonth() - 1, 1);
    const target = which === "current" ? null : { y: prev.getFullYear(), m: prev.getMonth() + 1 };
    void kioskMonth(deviceKey, identity, target, rpc).then((res) => {
      if (cancelled || !mounted.current) return;
      if (!res.ok) {
        setLoad({
          state: "error",
          message: kioskFunctionMissing(res.error)
            ? MSG_MONTH_MISSING
            : res.error.kind === "bad_response"
              ? MSG_BAD_RESPONSE
              : MSG_NET,
        });
        return;
      }
      if (res.value.result === "ok") setLoad({ state: "ready", raw: res.value.data });
      else if (res.value.result === "not_valid") setLoad({ state: "error", message: MSG_EXPIRED });
      else setLoad({ state: "error", message: "Tento mesiac sa na kiosku nedá zobraziť." });
    });
    return () => {
      cancelled = true;
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps -- `identity`, `rpc` a `clock` sa počas obrazovky nemenia (pozri idKey)
  }, [which, reloads, deviceKey, idKey]);

  const view = useMemo(
    () => (load.state === "ready" ? kioskMonthView(load.raw, clock()) : null),
    // `clock()` je okamih načítania; prepočet pri každom vykreslení nie je potrebný
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [load],
  );

  const backToView = useCallback(() => {
    setMode({ kind: "view" });
    setReloads((n) => n + 1);
    touch();
  }, [touch]);

  if (mode.kind === "absence") {
    return (
      <KioskAbsence
        deviceKey={deviceKey}
        identity={identity}
        sapId={sapId}
        onBack={backToView}
        onExit={onExit}
        rpc={rpc}
        now={now}
        labelFor={labelFor}
      />
    );
  }
  if (mode.kind === "interval") {
    return (
      <KioskInterval
        deviceKey={deviceKey}
        identity={identity}
        sapId={sapId}
        onBack={() => {
          setMode({ kind: "view" });
          touch();
        }}
        onDone={backToView}
        onExit={onExit}
        rpc={rpc}
        now={now}
        actions={actions}
      />
    );
  }
  if (mode.kind === "void") {
    return (
      <KioskVoid
        deviceKey={deviceKey}
        identity={identity}
        sapId={sapId}
        punch={mode.punch}
        onBack={() => {
          setMode({ kind: "view" });
          touch();
        }}
        onDone={backToView}
        onExit={onExit}
        rpc={rpc}
        now={now}
      />
    );
  }

  const t = clock();
  const rows = view ? daysToShow(view.days, t).slice().reverse() : [];

  return (
    <div className="w-full max-w-5xl space-y-4" data-testid="month" data-state={load.state}>
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <p className="text-3xl font-black">Môj mesiac</p>
          <p className="text-base text-muted-foreground">
            Osobné číslo <span className="num font-bold">{sapId}</span>
            {load.state === "ready" && (
              <>
                {" · "}
                <span className="capitalize" data-testid="month-name">
                  {monthName(load.raw.year, load.raw.monthNumber)}
                </span>
              </>
            )}
          </p>
        </div>
        <div className="flex gap-2">
          <Button
            variant={which === "current" ? "default" : "outline"}
            disabled={load.state === "loading"}
            onClick={() => {
              setWhich("current");
              touch();
            }}
          >
            Tento mesiac
          </Button>
          <Button
            variant={which === "previous" ? "default" : "outline"}
            disabled={load.state === "loading"}
            onClick={() => {
              setWhich("previous");
              touch();
            }}
          >
            Minulý mesiac
          </Button>
        </div>
      </div>

      {load.state === "loading" && (
        <p role="status" className="text-2xl font-bold" data-testid="month-loading">
          Načítavam…
        </p>
      )}

      {load.state === "error" && (
        <div className="space-y-3">
          <p role="alert" className="text-xl font-bold text-destructive" data-testid="month-error">
            {load.message}
          </p>
          <Button
            variant="outline"
            onClick={() => {
              setReloads((n) => n + 1);
              touch();
            }}
          >
            Skúsiť znova
          </Button>
        </div>
      )}

      {view && load.state === "ready" && (
        <>
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-4" data-testid="month-summary">
            <Tile
              label="Fond celého mesiaca"
              value={fmtMin(view.summary.fundMin)}
              testid="sum-fund"
            />
            <Tile label="Odpracované" value={fmtMin(view.summary.workedMin)} testid="sum-worked" />
            <Tile
              label="Saldo"
              value={fmtMin(view.summary.balanceMin)}
              testid="sum-balance"
              tone={view.summary.balanceMin < 0 ? "bad" : "good"}
            />
            {which === "current" && !view.closed ? (
              <Tile
                label="Zostáva do konca mesiaca"
                value={fmtMin(view.summary.leftMin)}
                testid="sum-left"
              />
            ) : (
              <Tile label="Chýba do fondu" value={fmtMin(view.summary.leftMin)} testid="sum-left" />
            )}
          </div>

          <div className="space-y-1 text-sm text-muted-foreground" data-testid="month-notes">
            {view.hrClosed ? (
              <p className="font-semibold">
                Uzavreté v HR. Čísla sú konečné z HR, zmeny hláste HR.
                {view.hrClosed.outsideCount > 0 &&
                  ` Razenia, ktoré HR nezarátalo: ${view.hrClosed.outsideCount}.`}
              </p>
            ) : view.closed ? (
              <p>Mesiac je uzavretý. Čísla sú z uzávierky.</p>
            ) : (
              <p>
                {view.usesHr
                  ? "Čísla sú orientačné, záväzné sú po uzávierke v HR. Dovolenka a PN zadaná len v HR sa tu ukáže, až keď HR pošle údaje."
                  : "Čísla sú orientačné, záväzné sú, až keď vedúci mesiac uzavrie."}
              </p>
            )}
            {view.unconfirmedDays > 0 && (
              <p className="font-semibold text-warning-foreground" data-testid="month-unconfirmed">
                Pri {view.unconfirmedDays} dňoch sa saldo nedá potvrdiť (
                {view.usesHr ? "chýba plán z HR alebo neznámy kód" : "neznámy kód"}). Overí ho
                správca.
              </p>
            )}
            {view.unverifiedCount > 0 && (
              <p>Razenia z neschváleného zariadenia: {view.unverifiedCount}. Potvrdí ich vedúci.</p>
            )}
            {ordersInfo(view.ordersAt) && <p>{ordersInfo(view.ordersAt)}</p>}
            {view.usesHr && <p>Razenia z klienta v Accesse sa tu ukážu, až keď HR pošle údaje.</p>}
          </div>

          {load.raw.pendingCorrections.length > 0 && (
            <div
              className="space-y-1 rounded-sm border-2 border-foreground bg-card p-3"
              data-testid="month-pending"
            >
              <p className="text-base font-bold">Čaká na vedúceho</p>
              <ul className="text-base">
                {load.raw.pendingCorrections.map((c, i) => {
                  const at = new Date(c.atTime);
                  return (
                    <li key={`${c.code}:${c.direction}:${c.atTime}:${i}`}>
                      {labelFor(c.code, c.direction)} {at.getDate()}.{at.getMonth() + 1}. {hm(at)}
                    </li>
                  );
                })}
              </ul>
            </div>
          )}

          {rows.length === 0 ? (
            <p className="text-lg text-muted-foreground" data-testid="month-empty">
              V tomto mesiaci zatiaľ nie sú žiadne razenia.
            </p>
          ) : (
            <div
              className="max-h-[38vh] overflow-y-auto rounded-sm border-2 border-foreground"
              data-testid="month-days"
            >
              <table className="w-full border-collapse text-base">
                <thead className="sticky top-0 bg-secondary text-secondary-foreground">
                  <tr className="text-left text-xs uppercase tracking-wider">
                    <th className="px-2 py-2">Deň</th>
                    <th className="px-2 py-2">Razenia</th>
                    <th className="px-2 py-2 text-right">Spolu</th>
                    <th className="px-2 py-2 text-right">Saldo</th>
                  </tr>
                </thead>
                <tbody>
                  {rows.map((d) => (
                    <DayLine
                      key={d.key}
                      d={d}
                      closed={view.closed}
                      absenceCodes={absenceCodes}
                      now={t}
                      labelFor={labelFor}
                      onVoid={(p) => {
                        setMode({
                          kind: "void",
                          punch: { id: p.id, label: labelFor(p.code, p.direction), time: p.time },
                        });
                        touch();
                      }}
                    />
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}

      <div className="flex flex-wrap justify-center gap-3">
        {load.state === "ready" && !view?.closed && (
          <Button
            variant="outline"
            onClick={() => {
              setMode({ kind: "interval" });
              touch();
            }}
          >
            Doplniť prerušenie (od – do)
          </Button>
        )}
        {load.state === "ready" && (
          <Button
            variant="outline"
            onClick={() => {
              setMode({ kind: "absence" });
              touch();
            }}
          >
            Dovolenka a PN
          </Button>
        )}
        <Button variant="outline" onClick={onBack}>
          Späť
        </Button>
        <Button onClick={onExit}>Hotovo</Button>
      </div>
    </div>
  );
}

function Tile({
  label,
  value,
  testid,
  tone,
}: {
  label: string;
  value: string;
  testid: string;
  tone?: "good" | "bad";
}) {
  return (
    <div className="border-2 border-foreground bg-card p-3">
      <div className="text-xs font-semibold uppercase tracking-widest text-muted-foreground">
        {label}
      </div>
      <div
        className={`num text-4xl font-black ${tone === "bad" ? "text-destructive" : ""}`}
        data-testid={testid}
      >
        {value}
      </div>
    </div>
  );
}

function DayLine({
  d,
  closed,
  absenceCodes,
  now,
  labelFor,
  onVoid,
}: {
  d: DayRow;
  closed: boolean;
  absenceCodes: ReadonlySet<string>;
  now: Date;
  labelFor: (code: string, direction: string) => string;
  onVoid: (p: DayRow["punches"][number]) => void;
}) {
  const off = d.weekend || d.holiday;
  // Kiosk nedostáva, z akej žiadosti razenie vzniklo; celodenný kód doplnený opravou je vždy neprítomnosť.
  const isAbsence = (p: DayRow["punches"][number]) =>
    p.source === "correction" && absenceCodes.has(p.code);
  return (
    <tr className={`border-t border-border align-top ${off ? "bg-muted/60" : ""}`} data-day={d.key}>
      <td className="num whitespace-nowrap px-2 py-2 font-bold">{dayLabel(d)}</td>
      <td className="px-2 py-2">
        <div className="flex flex-wrap items-center gap-x-3 gap-y-1">
          {d.holiday && <span className="text-xs font-semibold">{d.holiday}</span>}
          {d.hrEdited && <HrEdited />}
          {d.punches.map((p) => (
            <Fragment key={p.id}>
              <span
                className={`whitespace-nowrap ${p.voided || p.replaced ? "text-muted-foreground line-through" : ""}`}
                data-testid={`punch-${p.id}`}
              >
                {p.label ?? labelFor(p.code, p.direction)}{" "}
                {isAbsence(p) &&
                !d.punches.some((q) => q.code === p.code && q.direction === "IN") ? (
                  "celý deň"
                ) : (
                  <span className="num font-bold">{hm(p.time)}</span>
                )}
                {p.client && <span className="ml-1 text-sm font-semibold">(z klienta)</span>}
                {p.outside && !p.replaced && (
                  <span className="ml-1 text-sm font-semibold">(mimo uzávierky)</span>
                )}
                {p.waiting && <NotYetInHr />}
                {p.voidApproved && (
                  <span className="ml-1 text-sm font-semibold">
                    (zneplatnenie schválené, čaká na HR)
                  </span>
                )}
                {p.voidPending && (
                  <span className="ml-1 text-sm font-semibold">(čaká na zneplatnenie)</span>
                )}
              </span>
              {!isAbsence(p) && !d.hrEdited && canVoidOnKiosk(p, closed, now) && (
                <Button
                  size="sm"
                  variant="outline"
                  aria-label={`Zneplatniť: ${labelFor(p.code, p.direction)} ${hm(p.time)}`}
                  onClick={() => onVoid(p)}
                >
                  Zneplatniť
                </Button>
              )}
            </Fragment>
          ))}
          {d.hr && <HrDay items={d.hr} />}
          {d.open && !d.future && (
            <span className="text-sm font-bold text-destructive">
              {d.anomalies?.includes("UNFINISHED_INTERRUPTION") ? "chýba návrat" : "chýba odchod"}
            </span>
          )}
          {d.anomalies?.includes("DOUBLE_ARRIVAL") && (
            <span className="text-sm font-semibold">{DOUBLE_ARRIVAL_TEXT}</span>
          )}
          {d.overtimeNote && <span className="text-sm font-semibold">{d.overtimeNote}</span>}
          {d.windowNote && !d.future && <span className="text-sm">{d.windowNote}</span>}
          {d.unconfirmed && !d.future && (
            <span
              className="text-xs font-semibold uppercase"
              title={UNCONFIRMED_TEXT[d.unconfirmed]}
            >
              nepotvrdené
            </span>
          )}
        </div>
      </td>
      <td className="num whitespace-nowrap px-2 py-2 text-right font-semibold">
        {d.totalMin ? fmtMin(d.totalMin) : ""}
      </td>
      <td
        className={`num whitespace-nowrap px-2 py-2 text-right ${d.balanceMin < 0 ? "text-destructive" : ""}`}
      >
        {d.balanceMin ? fmtMin(d.balanceMin) : ""}
      </td>
    </tr>
  );
}
