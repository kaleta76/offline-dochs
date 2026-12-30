import { useState } from "react";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { monthStart, setNoAttendance, useNoAttendance } from "@/lib/no-attendance";
import { personnelLabel } from "@/lib/personnel";

const monthText = (iso: string) => `${Number(iso.slice(5, 7))}/${iso.slice(0, 4)}`;

/** Účty, ktoré neevidujú dochádzku (migrácia 0050). Mení ich len správca, od 1. dňa tohto alebo budúceho mesiaca. */
export function NoAttendanceSettings({
  people,
  uid,
}: {
  people: readonly { id: string; sap_id: string | null }[];
  uid: string | undefined;
}) {
  const qc = useQueryClient();
  const list = useNoAttendance(uid);
  const now = new Date();
  const next = new Date(now.getFullYear(), now.getMonth() + 1, 1);
  const months = [
    monthStart(now.getFullYear(), now.getMonth() + 1),
    monthStart(next.getFullYear(), next.getMonth() + 1),
  ];
  const [userId, setUserId] = useState("");
  const [month, setMonth] = useState(months[0] ?? "");
  const change = useMutation({
    mutationFn: (v: { id: string; on: boolean }) => setNoAttendance(v.id, v.on, month),
    onSuccess: () => {
      setUserId("");
      return qc.invalidateQueries();
    },
  });
  const label = (id: string) => personnelLabel(people.find((p) => p.id === id));
  const periods = list.data ?? [];

  return (
    <section
      className="space-y-3 border-b-2 border-foreground pb-5"
      aria-label="Neevidujú dochádzku"
    >
      <h2 className="text-sm font-bold uppercase tracking-widest">Neevidujú dochádzku</h2>
      <p className="text-sm text-muted-foreground">
        Pre toho, kto len schvaľuje. Nerazí, nemá saldo a nie je v prehľade tímu, vo výkazoch ani v
        uzávierke. Staršie razenia ostanú. Pri prísnom schvaľovaní smie jeho zástupca rozhodnúť aj
        vlastnú žiadosť, uvidíte ju vo výpise vyššie.
      </p>
      {list.isError && (
        <p role="alert" className="text-sm text-destructive">
          {list.error.message}
        </p>
      )}
      <div className="flex flex-wrap items-center gap-2 text-sm">
        <label className="flex items-center gap-2">
          Zmena platí od
          <select
            className="h-9 rounded-sm border border-input bg-background px-2"
            value={month}
            onChange={(e) => setMonth(e.target.value)}
          >
            {months.map((m) => (
              <option key={m} value={m}>
                {monthText(m)}
              </option>
            ))}
          </select>
        </label>
        <select
          className="h-9 rounded-sm border border-input bg-background px-2"
          aria-label="Zamestnanec, ktorý nebude evidovať dochádzku"
          value={userId}
          onChange={(e) => setUserId(e.target.value)}
        >
          <option value="">Vyberte zamestnanca</option>
          {people
            .filter((p) => !periods.some((x) => x.id === p.id && x.to === null))
            .map((p) => (
              <option key={p.id} value={p.id}>
                {personnelLabel(p)}
              </option>
            ))}
        </select>
        <Button
          size="sm"
          disabled={!userId || change.isPending || list.isPending}
          onClick={() => {
            if (
              window.confirm(`${label(userId)} od ${monthText(month)} nebude evidovať dochádzku?`)
            )
              change.mutate({ id: userId, on: true });
          }}
        >
          Neevidovať
        </Button>
      </div>
      {change.isError && (
        <p role="alert" className="text-sm font-semibold text-destructive">
          {change.error.message}
        </p>
      )}
      <ul className="space-y-1 text-sm">
        {periods.map((p) => (
          <li key={p.id} className="flex flex-wrap items-center gap-3">
            <span className="num font-semibold">{label(p.id)}</span>
            <span>
              od {monthText(p.from)}
              {p.to && `, znova eviduje od ${monthText(p.to)}`}
            </span>
            {p.to === null && (
              <Button
                size="sm"
                variant="outline"
                disabled={change.isPending}
                aria-label={`Znova evidovať ${label(p.id)}`}
                onClick={() => {
                  if (
                    window.confirm(`${label(p.id)} od ${monthText(month)} znova eviduje dochádzku?`)
                  )
                    change.mutate({ id: p.id, on: false });
                }}
              >
                Znova evidovať
              </Button>
            )}
          </li>
        ))}
      </ul>
    </section>
  );
}
