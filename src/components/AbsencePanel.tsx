import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  addDays,
  canCancel,
  canExtend,
  cancelAbsence,
  daysText,
  extendAbsence,
  isoOf,
  loadAbsences,
  loadAbsenceTypes,
  minText,
  MSG_ABSENCE,
  previewAbsence,
  rangeText,
  requestAbsence,
  sentText,
  STATUS_ABSENCE,
  type AbsenceItem,
  type AbsenceResult,
} from "@/lib/absence";

/** Ponuka druhov neprítomnosti. `forUser` null = sám za seba; `data` null = databáza ešte nemá migráciu 0039. */
export const useAbsenceTypes = (uid: string | undefined, forUser: string | null) =>
  useQuery({
    queryKey: ["absence-types", uid, forUser],
    enabled: !!uid,
    queryFn: () => loadAbsenceTypes(forUser),
    staleTime: 5 * 60_000,
    retry: false,
  });

const minutesOf = (time: string): number | null => {
  const m = /^(\d{2}):(\d{2})$/.exec(time);
  return m ? Number(m[1]) * 60 + Number(m[2]) : null;
};

/**
 * Neprítomnosť na celé dni alebo pol dňa (migrácia 0039): žiadosť a zoznam vlastných žiadostí. V Môj tím ten istý panel zapíše PN
 * za zamestnanca (`self` = false); databáza vtedy ponúkne len druhy bez schvaľovania.
 */
export function AbsencePanel({ userId, self }: { userId: string; self: boolean }) {
  const forUser = self ? null : userId;
  const qc = useQueryClient();
  const types = useAbsenceTypes(userId, forUser);
  const items = useQuery({
    queryKey: ["absences", userId],
    enabled: !!types.data,
    queryFn: () => loadAbsences(userId),
  });

  const [code, setCode] = useState("");
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [half, setHalf] = useState(false);
  const [halfTime, setHalfTime] = useState("08:00");
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);

  const type = types.data?.find((t) => t.code === code) ?? types.data?.[0];
  const last = half ? from : to || from;
  const rangeOk = from !== "" && last >= from;
  const preview = useQuery({
    queryKey: ["absence-preview", userId, from, last],
    enabled: rangeOk && !!type,
    queryFn: () => previewAbsence(from, last, forUser),
    retry: false,
  });

  const done = (result: AbsenceResult, okText: string) => {
    setMsg(
      result === "ok"
        ? { ok: true, text: okText }
        : { ok: result === "waiting", text: MSG_ABSENCE[result] },
    );
    for (const key of [
      "absences",
      "absence-preview",
      "month",
      "absences-to-decide",
      "team",
      "presence",
    ])
      void qc.invalidateQueries({ queryKey: [key] });
  };
  const onError = (e: Error) => setMsg({ ok: false, text: e.message });
  const send = useMutation({
    mutationFn: async () => {
      if (!type) throw new Error("Vyberte druh neprítomnosti.");
      const start = half ? minutesOf(halfTime) : null;
      if (half && start === null) throw new Error("Zadajte čas, od ktorého pol dňa začína.");
      const needsApproval = type.needsApproval;
      const result = await requestAbsence({
        code: type.code,
        from,
        to: last,
        halfStart: start,
        user: forUser,
      });
      return { result, needsApproval };
    },
    onSuccess: ({ result, needsApproval }) => {
      done(result, sentText(needsApproval));
      if (result === "ok") {
        setFrom("");
        setTo("");
        setHalf(false);
      }
    },
    onError,
  });
  const change = useMutation({
    mutationFn: ({ item, lastDay }: { item: AbsenceItem; lastDay: string | null }) =>
      lastDay === null
        ? cancelAbsence(item.id, null)
        : lastDay > item.to
          ? extendAbsence(item.id, lastDay)
          : cancelAbsence(item.id, addDays(lastDay, 1)),
    onSuccess: (result, { lastDay }) =>
      done(result, lastDay === null ? "Neprítomnosť je zrušená." : "Koniec je zmenený."),
    onError,
  });

  if (types.data === null) return null;
  if (types.isLoading) return null;
  if (types.isError)
    return (
      <p className="text-sm text-muted-foreground">
        Neprítomnosti sa nepodarilo načítať (ste offline?).
      </p>
    );
  if (!type)
    return self ? null : (
      <p className="text-sm text-muted-foreground">
        HR nemá nastavený druh neprítomnosti, ktorý môže zadať vedúci (napríklad PN).
      </p>
    );

  const labelOf = (c: string) => types.data?.find((t) => t.code === c)?.label ?? c;
  const p = preview.data;
  const today = isoOf(new Date());
  const shown = (items.data ?? []).filter((i) => self || !i.needsApproval);

  return (
    <section
      className="space-y-3 rounded-sm border-2 border-foreground bg-card p-4"
      data-testid="absence-panel"
    >
      <h2 className="text-sm font-bold uppercase tracking-widest">
        {self ? "Neprítomnosť" : "Zapísať neprítomnosť"}
      </h2>
      <form
        className="space-y-3"
        onSubmit={(e) => {
          e.preventDefault();
          setMsg(null);
          send.mutate();
        }}
      >
        <select
          className="h-9 w-full rounded-sm border border-input bg-background px-2 text-sm"
          value={type.code}
          onChange={(e) => setCode(e.target.value)}
          aria-label="Druh neprítomnosti"
        >
          {types.data?.map((t) => (
            <option key={t.code} value={t.code}>
              {t.label}
              {t.needsApproval ? " (schvaľuje vedúci)" : ""}
            </option>
          ))}
        </select>
        <div className="grid grid-cols-2 gap-2">
          <label className="min-w-0 text-xs">
            {half ? "Deň" : "Prvý deň"}
            <Input
              type="date"
              required
              value={from}
              onChange={(e) => {
                setFrom(e.target.value);
                if (to && to < e.target.value) setTo("");
              }}
            />
          </label>
          {half ? (
            <label className="min-w-0 text-xs">
              Od hodiny
              <Input
                type="time"
                required
                value={halfTime}
                onChange={(e) => setHalfTime(e.target.value)}
              />
            </label>
          ) : (
            <label className="min-w-0 text-xs">
              Posledný deň
              <Input
                type="date"
                min={from || undefined}
                value={to || from}
                required
                onChange={(e) => setTo(e.target.value)}
              />
            </label>
          )}
        </div>
        <label className="flex items-center gap-2 text-sm">
          <input type="checkbox" checked={half} onChange={(e) => setHalf(e.target.checked)} />
          Len pol dňa
        </label>
        {!type.needsApproval && !half && (
          <p className="text-xs text-muted-foreground">
            Ak koniec ešte nie je známy, zadajte odhad. Neskôr sa dá posunúť.
          </p>
        )}
        {rangeOk && p && (
          <div className="text-sm" data-testid="absence-preview">
            {p.days === 0 ? (
              <p className="text-destructive">{MSG_ABSENCE.no_workdays}</p>
            ) : (
              <p className="font-semibold">
                {half ? `Pol dňa: ${minText(Math.floor(p.fundMin / 2))} h` : daysText(p.days)}
              </p>
            )}
            {p.withPunches > 0 && (
              <p className="text-warning-foreground">
                Pozor: v týchto dňoch už je razenie (počet dní: {p.withPunches}).
              </p>
            )}
          </div>
        )}
        <Button
          type="submit"
          className="w-full"
          disabled={!rangeOk || send.isPending || p?.days === 0}
        >
          {type.needsApproval ? "Požiadať" : "Zapísať"}
        </Button>
      </form>
      {msg && (
        <p
          role={msg.ok ? "status" : "alert"}
          className={`text-sm ${msg.ok ? "" : "text-destructive"}`}
        >
          {msg.text}
        </p>
      )}
      {items.isError && (
        <p className="text-sm text-muted-foreground">Zoznam sa nepodarilo načítať.</p>
      )}
      {shown.length > 0 && (
        <ul className="space-y-2 text-sm" aria-label="Neprítomnosti">
          {shown.map((i) => (
            <AbsenceRow
              key={i.id}
              item={i}
              label={labelOf(i.code)}
              today={today}
              busy={change.isPending}
              onChange={(lastDay) => {
                setMsg(null);
                change.mutate({ item: i, lastDay });
              }}
            />
          ))}
        </ul>
      )}
    </section>
  );
}

function AbsenceRow({
  item,
  label,
  today,
  busy,
  onChange,
}: {
  item: AbsenceItem;
  label: string;
  today: string;
  busy: boolean;
  /** Nový posledný deň; null = zrušiť celú. */
  onChange: (lastDay: string | null) => void;
}) {
  const [mode, setMode] = useState<"cancel" | "end" | null>(null);
  const [end, setEnd] = useState(item.to);
  const extend = canExtend(item);
  // Zmeniť koniec: skrátiť sa dá viacdňová, predĺžiť len druh bez schvaľovania.
  const canEnd = canCancel(item) && item.halfMin === null && (extend || item.from < item.to);
  const asks = item.status === "approved" && item.needsApproval;
  return (
    <li className="space-y-2 border-b border-border pb-2">
      <div className="flex flex-wrap justify-between gap-x-3">
        <span>
          <span className="font-semibold">{label}</span> {rangeText(item)}
        </span>
        <span
          className={
            item.status === "rejected"
              ? "text-destructive"
              : item.status === "approved" && !item.cancelFrom
                ? "text-success"
                : "text-muted-foreground"
          }
        >
          {STATUS_ABSENCE(item)}
        </span>
      </div>
      {canCancel(item) && mode === null && (
        <div className="flex flex-wrap gap-2">
          {canEnd && (
            <Button
              size="sm"
              variant="outline"
              disabled={busy}
              onClick={() => {
                setEnd(item.to);
                setMode("end");
              }}
            >
              Zmeniť koniec
            </Button>
          )}
          <Button size="sm" variant="outline" disabled={busy} onClick={() => setMode("cancel")}>
            Zrušiť
          </Button>
        </div>
      )}
      {mode === "cancel" && (
        <div className="space-y-2">
          <p>
            Zrušiť celú neprítomnosť?
            {asks && " Zrušenie musí schváliť vedúci."}
            {item.from < today && item.from < item.to && " Zrušia sa aj dni, ktoré už prešli."}
          </p>
          <div className="flex gap-2">
            <Button
              size="sm"
              variant="destructive"
              disabled={busy}
              onClick={() => {
                setMode(null);
                onChange(null);
              }}
            >
              Áno, zrušiť
            </Button>
            <Button size="sm" variant="outline" onClick={() => setMode(null)}>
              Nie
            </Button>
          </div>
        </div>
      )}
      {mode === "end" && (
        <div className="space-y-2">
          <label className="block text-xs">
            Nový posledný deň
            <Input
              type="date"
              min={item.from}
              max={extend ? undefined : addDays(item.to, -1)}
              value={end}
              onChange={(e) => setEnd(e.target.value)}
            />
          </label>
          {asks && <p className="text-xs">Skrátenie musí schváliť vedúci.</p>}
          <div className="flex gap-2">
            <Button
              size="sm"
              disabled={
                busy || !end || end === item.to || end < item.from || (!extend && end > item.to)
              }
              onClick={() => {
                setMode(null);
                onChange(end);
              }}
            >
              Uložiť
            </Button>
            <Button size="sm" variant="outline" onClick={() => setMode(null)}>
              Späť
            </Button>
          </div>
        </div>
      )}
    </li>
  );
}
