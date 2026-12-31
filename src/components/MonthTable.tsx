import { Fragment } from "react";
import { AlertTriangle } from "lucide-react";
import { DOUBLE_ARRIVAL_TEXT, fmtMin } from "@/lib/engine";
import type { HrDayItem } from "@/lib/hr-data";
import { hm, labelOf, UNCONFIRMED_TEXT, WEEKDAYS, type MonthData } from "@/lib/month";
import { unverifiedSummary } from "@/lib/device-trace";

export interface VoidTarget {
  id: number;
  label: string;
  time: string;
  /** Razenie z klienta v Accesse: číslo nemá, určuje ho zamestnanec, čas z HR, kód a smer. */
  client?: { at: string; code: string; direction: string };
}

/**
 * Mesačná tabuľka. S `onVoid` sa pri každom razení ukáže odkaz „zneplatniť“ (žiadosť o zneplatnenie, napr. pri duplicite).
 * Zneplatnené razenia sú preškrtnuté a do výpočtu sa nezapočítavajú; s `hideVoided` (výkaz na tlač) sa neukážu vôbec.
 */
export function MonthTable({
  data,
  compact = false,
  hideVoided = false,
  onVoid,
  approvalCodes,
  labelFor = labelOf,
}: {
  data: MonthData;
  compact?: boolean;
  /** Zneplatnené razenia sa v riadkoch nevykreslia (výpočet ich nezapočítava tak či tak). */
  hideVoided?: boolean;
  onVoid?: (target: VoidTarget) => void;
  /** Kódy prerušení z konfigurácie Accessu s needs_approval = true; označenie nevyjadruje stav schválenia. */
  approvalCodes?: ReadonlySet<string>;
  /** Názov razenia pre zobrazenie (kódy z Accessu pod názvom, nie ako „SKOLENIE OUT“); predvolene pevné názvy aplikácie. */
  labelFor?: (code: string, direction: string) => string;
}) {
  // Na úzkej obrazovke (mobil) ostanú Deň, Záznamy, Spolu a Saldo, aby sa saldo zmestilo bez posúvania; výkaz a tlač sú úplné.
  const wideOnly = compact ? "" : "max-sm:hidden print:table-cell";
  // Rozdelenie na prácu a dopočet HR neposiela.
  const split = !data.hrClosed;
  return (
    <div className="overflow-x-auto print:overflow-visible">
      {data.unverifiedCount > 0 && (
        <p
          role="status"
          className="no-print mb-2 rounded-sm border border-warning bg-muted px-3 py-2 text-sm"
        >
          {unverifiedSummary(data.unverifiedCount)}
        </p>
      )}
      <table className="w-full border-collapse text-sm">
        <thead>
          <tr className="border-b-2 border-foreground text-left text-xs uppercase tracking-wider">
            <th className="py-2 pr-2">Deň</th>
            <th className="py-2 pr-2">Záznamy</th>
            {split && <th className={`py-2 pr-2 text-right ${wideOnly}`}>Práca</th>}
            {split && <th className={`py-2 pr-2 text-right ${wideOnly}`}>Dopočet</th>}
            <th className="py-2 pr-2 text-right">Spolu</th>
            <th className="py-2 text-right">Saldo</th>
          </tr>
        </thead>
        <tbody>
          {data.days.map((d) => {
            const off = d.weekend || d.holiday;
            return (
              <tr
                key={d.key}
                className={`border-b border-border ${off ? "bg-muted/60 text-muted-foreground" : ""}`}
              >
                <td className="num whitespace-nowrap py-1.5 pr-2">
                  {WEEKDAYS[d.date.getDay()]} {d.date.getDate()}.
                </td>
                <td className="py-1.5 pr-2">
                  {d.holiday && (
                    <>
                      <span className="mr-2 text-xs font-semibold">{d.holiday}</span>{" "}
                    </>
                  )}
                  {/* Medzi razeniami je medzera: bez nej (a bez tlačidla „zneplatniť“) by sa riadok nikde nezalomil a výkaz by pretekal. */}
                  {d.hrEdited && <HrEdited />}
                  {(hideVoided ? d.punches.filter((p) => !p.voided) : d.punches).map((p, i) => (
                    <Fragment key={i}>
                      <span
                        className={`mr-2 whitespace-nowrap max-sm:inline-block max-sm:whitespace-normal text-xs ${p.voided || p.replaced ? "text-muted-foreground line-through" : ""}`}
                        title={
                          p.voided
                            ? "Razenie je zneplatnené a nepočíta sa"
                            : p.replaced
                              ? d.hrEdited
                                ? "HR toto razenie zrušila alebo opravila, nepočíta sa"
                                : "V tento deň platí údaj z HR"
                              : undefined
                        }
                      >
                        {p.label ?? labelFor(p.code, p.direction)}{" "}
                        {p.absence &&
                        !d.punches.some((q) => q.code === p.code && q.direction === "IN") ? (
                          <span className="text-muted-foreground">celý deň</span>
                        ) : (
                          <span className="num">{hm(p.time)}</span>
                        )}
                        {!compact &&
                          p.source === "terminal" &&
                          Math.abs(p.drift) > data.maxDrift && (
                            <span
                              title={`Odoslané o ${p.drift} min neskôr (offline)`}
                              className="ml-0.5 inline-flex text-warning-foreground"
                            >
                              <AlertTriangle className="inline h-3 w-3 text-warning" />
                            </span>
                          )}
                        {p.source === "correction" && !p.absence && (
                          <sup className="ml-0.5 font-bold text-primary">K</sup>
                        )}
                        {p.verification === "unverified" && !p.voided && (
                          <span
                            className="ml-1 rounded-sm border border-warning px-1 text-[10px] font-semibold uppercase text-warning-foreground"
                            title="Razenie z neschváleného zariadenia. Počíta sa, kým ho vedúci nepotvrdí."
                          >
                            neoverené
                          </span>
                        )}
                        {p.client && (
                          <span
                            className="ml-1 rounded-sm border border-border px-1 text-[10px] font-semibold uppercase text-muted-foreground"
                            title="Razenie z klienta v Accesse."
                          >
                            z klienta
                          </span>
                        )}
                        {p.outside && !p.replaced && (
                          <span
                            className="ml-1 rounded-sm border border-warning px-1 text-[10px] font-semibold uppercase text-warning-foreground"
                            title="HR mesiac uzavrelo bez tohto razenia. Overte ho v HR."
                          >
                            mimo uzávierky
                          </span>
                        )}
                        {p.waiting && <NotYetInHr />}
                        {p.voidApproved && (
                          <span className="ml-1 font-semibold text-warning-foreground">
                            (zneplatnenie schválené, čaká na HR)
                          </span>
                        )}
                        {p.voidPending && (
                          <span className="ml-1 font-semibold text-warning-foreground">
                            (čaká na zneplatnenie)
                          </span>
                        )}
                        {!p.voided && !p.absence && approvalCodes?.has(p.code) && (
                          <span
                            className="ml-1 rounded-sm border border-warning px-1 text-[10px] font-semibold uppercase text-warning-foreground"
                            title="Toto prerušenie schvaľuje vedúci; terminál stav schválenia nepozná."
                          >
                            vyžaduje schválenie
                          </span>
                        )}
                        {onVoid &&
                          !p.voided &&
                          !p.voidPending &&
                          !p.absence &&
                          !p.voidApproved &&
                          (!p.client || !!p.clientAt) &&
                          !d.hrEdited &&
                          !p.replaced &&
                          !data.closedAt &&
                          !data.hrClosed && (
                            <button
                              type="button"
                              className="no-print ml-1 rounded-sm border border-border px-1 text-[10px] text-muted-foreground hover:border-foreground hover:text-foreground"
                              aria-label={`Požiadať o zneplatnenie: ${labelFor(p.code, p.direction)} ${hm(p.time)}`}
                              onClick={() =>
                                onVoid({
                                  id: p.id,
                                  label: labelFor(p.code, p.direction),
                                  time: hm(p.time),
                                  ...(p.clientAt
                                    ? {
                                        client: {
                                          at: p.clientAt,
                                          code: p.code,
                                          direction: p.direction,
                                        },
                                      }
                                    : {}),
                                })
                              }
                            >
                              zneplatniť
                            </button>
                          )}
                      </span>{" "}
                    </Fragment>
                  ))}
                  {d.hr && (
                    <span className="text-xs">
                      <HrDay items={d.hr} />
                    </span>
                  )}
                  {d.open && !d.future && (
                    <span className="text-xs font-bold text-destructive">
                      {d.anomalies?.includes("UNFINISHED_INTERRUPTION")
                        ? "chýba návrat"
                        : "chýba odchod"}
                    </span>
                  )}
                  {d.anomalies?.includes("DOUBLE_ARRIVAL") && (
                    <span className="ml-1 text-xs font-semibold text-warning-foreground">
                      {DOUBLE_ARRIVAL_TEXT}
                    </span>
                  )}
                  {d.overtimeNote && (
                    <span className="ml-1 text-xs font-semibold text-warning-foreground">
                      {d.overtimeNote}
                    </span>
                  )}
                  {d.windowNote && !d.future && (
                    <span className="ml-1 text-xs text-muted-foreground">{d.windowNote}</span>
                  )}
                  {d.unconfirmed && !d.future && (
                    <span
                      className="ml-1 rounded-sm border border-warning px-1 text-[10px] font-semibold uppercase text-warning-foreground"
                      title={UNCONFIRMED_TEXT[d.unconfirmed]}
                    >
                      nepotvrdené
                    </span>
                  )}
                </td>
                {split && (
                  <td className={`num py-1.5 pr-2 text-right ${wideOnly}`}>
                    {d.workMin ? fmtMin(d.workMin) : ""}
                  </td>
                )}
                {split && (
                  <td className={`num py-1.5 pr-2 text-right ${wideOnly}`}>
                    {d.creditMin ? fmtMin(d.creditMin) : ""}
                  </td>
                )}
                <td className="num py-1.5 pr-2 text-right font-semibold">
                  {d.totalMin ? fmtMin(d.totalMin) : ""}
                </td>
                <td
                  className={`num py-1.5 text-right ${d.balanceMin < 0 ? "text-destructive" : d.balanceMin > 0 ? "text-success" : ""}`}
                >
                  {d.balanceMin ? fmtMin(d.balanceMin) : ""}
                </td>
              </tr>
            );
          })}
        </tbody>
        <tfoot>
          <tr className="border-t-2 border-foreground font-bold">
            <td className="py-2" colSpan={2}>
              Spolu (fond {data.days.some((d) => d.future) ? "do dnes " : ""}
              {fmtMin(data.totals.expected)})
            </td>
            {split && (
              <td className={`num py-2 pr-2 text-right ${wideOnly}`}>{fmtMin(data.totals.work)}</td>
            )}
            {split && (
              <td className={`num py-2 pr-2 text-right ${wideOnly}`}>
                {fmtMin(data.totals.credit)}
              </td>
            )}
            <td className="num py-2 pr-2 text-right">{fmtMin(data.totals.total)}</td>
            <td
              className={`num py-2 text-right ${data.totals.balance < 0 ? "text-destructive" : "text-success"}`}
            >
              {fmtMin(data.totals.balance)}
            </td>
          </tr>
          {data.overtimeMin > 0 && (
            <tr>
              <td className="pb-2 text-xs" colSpan={split ? 6 : 4}>
                Nadčas s príkazom, mimo salda:{" "}
                <span className="num">{fmtMin(data.overtimeMin)}</span>
              </td>
            </tr>
          )}
        </tfoot>
      </table>
    </div>
  );
}

/** Deň ručne upravený v HR (aplikácia aj kiosk). */
export function HrEdited() {
  return (
    <span
      className="mr-2 whitespace-nowrap rounded-sm border border-foreground px-1 text-[10px] font-semibold uppercase"
      title="Razenia a čas tohto dňa platia tak, ako ich upravilo HR. Zmenu nahláste HR."
      data-testid="hr-edited"
    >
      upravilo HR
    </span>
  );
}
/** Razenie, ktoré v dni upravenom v HR ešte nie je započítané (aplikácia aj kiosk). */
export function NotYetInHr() {
  return <span className="ml-1 font-semibold text-warning-foreground">(HR ešte nezapočítalo)</span>;
}

/** Neprítomnosť z HR v riadku dňa (aplikácia aj kiosk). */
export function HrDay({ items }: { items: readonly HrDayItem[] }) {
  return (
    <span className="mr-2 inline-flex flex-wrap items-center gap-x-1" data-testid="hr-day">
      {items.length === 0
        ? "neprítomnosť HR neuznalo"
        : items.map((i) => (
            <span key={i.code}>
              {i.label} <span className="num">{fmtMin(i.minutes)}</span>
            </span>
          ))}
      <span className="rounded-sm border border-foreground px-1 text-[0.8em] font-semibold uppercase">
        z HR
      </span>
    </span>
  );
}

export function MonthPicker({
  ym,
  onChange,
}: {
  ym: { y: number; m: number };
  onChange: (v: { y: number; m: number }) => void;
}) {
  const shift = (d: number) => {
    const dt = new Date(ym.y, ym.m - 1 + d, 1);
    onChange({ y: dt.getFullYear(), m: dt.getMonth() + 1 });
  };
  const label = new Date(ym.y, ym.m - 1, 1).toLocaleDateString("sk-SK", {
    month: "long",
    year: "numeric",
  });
  return (
    <div className="flex items-center gap-1">
      <button
        className="rounded-sm border-2 border-foreground px-2.5 py-1 font-bold"
        onClick={() => shift(-1)}
        aria-label="Predchádzajúci mesiac"
      >
        ‹
      </button>
      <span className="min-w-36 text-center font-bold capitalize">{label}</span>
      <button
        className="rounded-sm border-2 border-foreground px-2.5 py-1 font-bold"
        onClick={() => shift(1)}
        aria-label="Nasledujúci mesiac"
      >
        ›
      </button>
    </div>
  );
}
