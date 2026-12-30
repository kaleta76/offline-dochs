import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { backupStatus, changeServerAlert, loadServerAlert } from "@/lib/server-alert";

const KEY = ["server-alert"];
const when = (iso: string) =>
  new Date(iso).toLocaleString("sk-SK", {
    day: "numeric",
    month: "numeric",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });

/** Upozornenie na zálohu servera: adresa správcu, skúšobný mail a posledná kontrola (migrácia 0051). */
export function ServerAlert() {
  const qc = useQueryClient();
  const [draft, setDraft] = useState<string | null>(null);
  const q = useQuery({
    queryKey: KEY,
    queryFn: () => loadServerAlert(),
    retry: false,
    refetchInterval: (x) => (x.state.data?.test_waiting ? 30_000 : false),
  });
  const change = useMutation({
    mutationFn: (v: string) => changeServerAlert(v),
    onSuccess: () => {
      setDraft(null);
      return qc.invalidateQueries({ queryKey: KEY });
    },
  });
  const a = q.data;
  if (q.isPending || a === null) return null;
  const saved = a?.email ?? "";
  const value = draft ?? saved;
  const status = a ? backupStatus(a) : null;

  return (
    <section
      className="rounded-sm border-2 border-foreground bg-card p-4"
      aria-label="Upozornenie na zálohu"
    >
      <h2 className="mb-3 text-sm font-bold uppercase tracking-widest">Upozornenie na zálohu</h2>
      {q.isError && (
        <p role="alert" className="text-sm text-destructive">
          {q.error.message}
        </p>
      )}
      {a && status && (
        <div className="space-y-2 text-sm">
          <p className={status.ok ? "font-semibold" : "font-semibold text-destructive"}>
            {status.text}
            {a.backup_at && ` Posledná záloha: ${when(a.backup_at)}.`}
          </p>
          <form
            className="flex flex-wrap items-center gap-2"
            onSubmit={(e) => {
              e.preventDefault();
              change.mutate(value.trim());
            }}
          >
            <Input
              type="email"
              className="max-w-xs"
              aria-label="E-mail na upozornenia"
              placeholder="E-mail na upozornenia"
              value={value}
              onChange={(e) => setDraft(e.target.value)}
            />
            <Button type="submit" size="sm" disabled={change.isPending || value.trim() === saved}>
              Uložiť
            </Button>
            <Button
              type="button"
              size="sm"
              variant="outline"
              disabled={change.isPending || !saved || draft !== null || a.test_waiting}
              onClick={() => change.mutate("test")}
            >
              Poslať skúšobný mail
            </Button>
          </form>
          {change.isError && (
            <p role="alert" className="text-destructive">
              {change.error.message}
            </p>
          )}
          {a.test_waiting && <p role="status">Skúšobný mail odíde do 5 minút.</p>}
          {a.failed_at && (
            <p role="alert" className="text-destructive">
              Mail {when(a.failed_at)} neodišiel. Skontrolujte nastavenie pošty na serveri.
            </p>
          )}
          {a.sent_at && !a.failed_at && <p>Posledný mail odišiel {when(a.sent_at)}.</p>}
          <p className="text-xs text-muted-foreground">
            Mail príde pri zlyhanej alebo chýbajúcej zálohe, plnom disku a výpadku databázy.
            Neobsahuje osobné údaje. Prázdna adresa upozornenia vypne.
          </p>
        </div>
      )}
    </section>
  );
}
