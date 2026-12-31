import { useState, type FormEvent } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { MonthPicker } from "@/components/MonthTable";
import { SETTINGS_QUERY_KEY } from "@/components/SettingsVersions";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import {
  addOvertimeButton,
  cancelOvertimeOrder,
  createOvertimeOrder,
  loadOvertimeOrders,
  OrdersUnavailable,
} from "@/lib/overtime-orders";
import { personnelLabel } from "@/lib/personnel";

const KEY = "overtime-orders";
const skDay = (iso: string) => {
  const [y, m, d] = iso.split("-").map(Number);
  return `${d}. ${m}. ${y}`;
};
const period = (from: string, to: string) =>
  from === to ? skDay(from) : `${skDay(from)} – ${skDay(to)}`;

/** Príkazy na nadčas pre organizáciu, ktorá v danom mesiaci nemá príkazy z HR Accessu (migrácia 0048). Len pre správcu. */
export function OvertimeOrders({ people }: { people: { id: string; sap_id: string | null }[] }) {
  const qc = useQueryClient();
  const now = new Date();
  const [ym, setYm] = useState({ y: now.getFullYear(), m: now.getMonth() + 1 });
  const month = `${ym.y}-${String(ym.m).padStart(2, "0")}-01`;
  const [user, setUser] = useState("");
  const [from, setFrom] = useState("");
  const [to, setTo] = useState("");
  const [number, setNumber] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ text: string; error: boolean } | null>(null);
  const list = useQuery({
    queryKey: [KEY, month],
    queryFn: () => loadOvertimeOrders(month),
    retry: (n, e) => !(e instanceof OrdersUnavailable) && n < 2,
  });
  const sorted = [...people].sort((a, b) =>
    personnelLabel(a).localeCompare(personnelLabel(b), "sk", { numeric: true }),
  );
  const label = (id: string) => {
    const p = people.find((x) => x.id === id);
    return p ? personnelLabel(p) : `neaktívny · ${id.slice(0, 8)}`;
  };

  const run = async (work: () => Promise<string>) => {
    setBusy(true);
    setMessage(null);
    try {
      setMessage({ text: await work(), error: false });
    } catch (e) {
      setMessage({ text: e instanceof Error ? e.message : String(e), error: true });
    } finally {
      void qc.invalidateQueries({ queryKey: [KEY] });
      void qc.invalidateQueries({ queryKey: ["month"] });
      setBusy(false);
    }
  };
  const submit = (e: FormEvent) => {
    e.preventDefault();
    void run(async () => {
      const end = to || from;
      await createOvertimeOrder({ userId: user, from, to: end, number });
      setFrom("");
      setTo("");
      setNumber("");
      return `Príkaz pre ${label(user)} na ${period(from, end)} je zadaný.`;
    });
  };

  const data = list.data;
  return (
    <section className="rounded-sm border-2 border-foreground bg-card p-4">
      <h2 className="mb-3 text-sm font-bold uppercase tracking-widest">Príkazy na nadčas</h2>
      <div className="flex flex-wrap items-center gap-3">
        <MonthPicker ym={ym} onChange={setYm} />
      </div>
      <p className="mt-2 text-xs text-muted-foreground">
        Pre mesiace, v ktorých príkazy neposiela HR. V deň s príkazom sa nadčas počíta celý a je
        mimo salda. Bez príkazu je to bežná práca. Príplatky ani náhradné voľno aplikácia nepočíta.
      </p>
      {list.isPending && <p className="mt-3 text-sm text-muted-foreground">Načítavam…</p>}
      {list.error && (
        <p role="alert" className="mt-3 text-sm text-destructive">
          {list.error.message}
        </p>
      )}
      {data && !data.allowed && (
        <p className="mt-3 text-sm">
          O príkazoch na nadčas v tomto mesiaci rozhoduje HR. Zadajte ich v HR Accesse.
        </p>
      )}
      {data?.allowed && !data.button && (
        <div className="mt-3 rounded-sm border border-warning bg-muted p-3 text-sm">
          <p>
            Zamestnanci v tomto mesiaci nemajú tlačidlo Nadčas, takže nadčas nemajú ako označiť.
          </p>
          <Button
            type="button"
            variant="outline"
            className="mt-2"
            disabled={busy}
            onClick={() =>
              void run(async () => {
                await addOvertimeButton(month);
                void qc.invalidateQueries({ queryKey: [SETTINGS_QUERY_KEY] });
                void qc.invalidateQueries({ queryKey: ["terminal-buttons"] });
                return `Tlačidlo Nadčas je v nastaveniach od ${ym.m}/${ym.y}.`;
              })
            }
          >
            Pridať tlačidlo od {ym.m}/{ym.y}
          </Button>
        </div>
      )}
      {data?.allowed && (
        <form className="mt-3 flex flex-wrap items-end gap-3" onSubmit={submit}>
          <label className="text-sm">
            Zamestnanec
            <select
              className="block h-9 rounded-sm border border-input bg-background px-2"
              required
              value={user}
              onChange={(e) => setUser(e.target.value)}
            >
              <option value="">Vyberte</option>
              {sorted.map((p) => (
                <option key={p.id} value={p.id}>
                  {personnelLabel(p)}
                </option>
              ))}
            </select>
          </label>
          <label className="text-sm">
            Od
            <Input type="date" required value={from} onChange={(e) => setFrom(e.target.value)} />
          </label>
          <label className="text-sm">
            Do (nepovinné)
            <Input
              type="date"
              min={from || undefined}
              value={to}
              onChange={(e) => setTo(e.target.value)}
            />
          </label>
          <label className="text-sm">
            Číslo príkazu (nepovinné)
            <Input maxLength={40} value={number} onChange={(e) => setNumber(e.target.value)} />
          </label>
          <Button type="submit" disabled={busy}>
            Zadať príkaz
          </Button>
        </form>
      )}
      {message && (
        <p
          role={message.error ? "alert" : "status"}
          className={`mt-3 text-sm ${message.error ? "text-destructive" : ""}`}
        >
          {message.text}
        </p>
      )}
      {data && data.orders.length > 0 && (
        <ul className="mt-3 divide-y divide-border text-sm">
          {data.orders.map((o) => (
            <li key={o.id} className="flex flex-wrap items-center gap-x-3 gap-y-1 py-2">
              <span className={o.cancelled_at ? "text-muted-foreground line-through" : ""}>
                <span className="num font-semibold">{label(o.user_id)}</span>{" "}
                <span className="num">{period(o.from, o.to)}</span>
                {o.number && ` · č. ${o.number}`}
              </span>
              {o.cancelled_at ? (
                <span className="text-muted-foreground">zrušený</span>
              ) : !data.allowed ? (
                <span className="text-muted-foreground">neplatí, rozhoduje HR</span>
              ) : (
                <Button
                  type="button"
                  size="sm"
                  variant="outline"
                  disabled={busy}
                  aria-label={`Zrušiť príkaz ${label(o.user_id)} ${period(o.from, o.to)}`}
                  onClick={() => {
                    if (!window.confirm("Zrušiť príkaz? Nadčas sa potom ráta ako bežná práca."))
                      return;
                    void run(async () =>
                      (await cancelOvertimeOrder(o.id))
                        ? "Príkaz je skrátený. Dni v uzavretom mesiaci v ňom ostali."
                        : "Príkaz je zrušený.",
                    );
                  }}
                >
                  Zrušiť
                </Button>
              )}
            </li>
          ))}
        </ul>
      )}
      {data?.allowed && data.orders.length === 0 && (
        <p className="mt-3 text-sm text-muted-foreground">V tomto mesiaci nie je žiadny príkaz.</p>
      )}
    </section>
  );
}
