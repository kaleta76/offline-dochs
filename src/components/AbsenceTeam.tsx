import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { AbsencePanel } from "@/components/AbsencePanel";
import { Button } from "@/components/ui/button";
import { supabase } from "@/integrations/supabase/client";
import {
  addDays,
  dayText,
  decideAbsence,
  loadAbsencesToDecide,
  rangeText,
  type AbsenceToDecide,
} from "@/lib/absence";
import { explainDenied } from "@/lib/approval-error";
import { personnelLabel } from "@/lib/personnel";

const taskText = (a: AbsenceToDecide) =>
  a.task === "absence"
    ? "žiada"
    : a.task === "absence_ack"
      ? "na vedomie"
      : a.cancelFrom && a.cancelFrom > a.from
        ? `skrátiť, posledný deň ${dayText(addDays(a.cancelFrom, -1))}`
        : "zrušiť celú";

/** Neprítomnosti tímu, ktoré čakajú na vedúceho (migrácia 0039). Bez migrácie sa nič neukáže. O práve rozhoduje databáza. */
export function AbsenceRequests({
  uid,
  withOwn,
  labelFor,
}: {
  uid: string;
  /** Ukázať aj vlastné žiadosti: správca, alebo zástupca vedúceho, ktorý dochádzku neeviduje. */
  withOwn: boolean;
  labelFor: (code: string, direction: string) => string;
}) {
  const qc = useQueryClient();
  const list = useQuery({
    queryKey: ["absences-to-decide", uid, withOwn],
    queryFn: async () => {
      const rows = await loadAbsencesToDecide(withOwn ? null : uid);
      const ids = [...new Set(rows.map((r) => r.userId))];
      const { data } = ids.length
        ? await supabase.from("profiles").select("id, sap_id").in("id", ids)
        : { data: [] };
      const names = new Map((data ?? []).map((p) => [p.id, personnelLabel(p)]));
      return rows.map((r) => ({ ...r, name: names.get(r.userId) ?? "?" }));
    },
  });
  const decide = useMutation({
    mutationFn: ({ a, ok }: { a: AbsenceToDecide; ok: boolean }) => decideAbsence(a.task, a.id, ok),
    onSuccess: () => qc.invalidateQueries(),
    onError: (e: Error) => alert(explainDenied(e.message, "decision")),
  });

  return (
    <section>
      <h2 className="mb-2 text-sm font-bold uppercase tracking-widest">Dovolenky a PN</h2>
      {list.isError && (
        <p role="alert" className="text-sm text-destructive">
          Žiadosti sa nepodarilo načítať.
        </p>
      )}
      {list.data?.length === 0 && (
        <p className="text-sm text-muted-foreground">Žiadne čakajúce žiadosti.</p>
      )}
      <ul className="space-y-2">
        {(list.data ?? []).map((a) => (
          <li
            key={a.id}
            className="flex flex-wrap items-center gap-3 rounded-sm border-2 border-foreground bg-card px-3 py-2 text-sm"
          >
            <span className="font-bold">{a.name}</span>
            <span className="flex-1">
              {labelFor(a.code, "OUT")} · {rangeText(a)}{" "}
              <span className="text-muted-foreground">({taskText(a)})</span>
            </span>
            {a.task === "absence_ack" ? (
              <Button
                size="sm"
                disabled={decide.isPending}
                onClick={() => decide.mutate({ a, ok: true })}
              >
                Beriem na vedomie
              </Button>
            ) : (
              <>
                <Button
                  size="sm"
                  disabled={decide.isPending}
                  onClick={() => decide.mutate({ a, ok: true })}
                >
                  {a.task === "absence" ? "Schváliť" : "Schváliť zrušenie"}
                </Button>
                <Button
                  size="sm"
                  variant="outline"
                  disabled={decide.isPending}
                  onClick={() => decide.mutate({ a, ok: false })}
                >
                  Zamietnuť
                </Button>
              </>
            )}
          </li>
        ))}
      </ul>
    </section>
  );
}

/** Vedúci alebo zástupca zapíše PN za zamestnanca, ktorý to sám nemôže. */
export function AbsenceForEmployee({
  people,
}: {
  people: { id: string; sap_id: string | null; department: string | null }[];
}) {
  const [userId, setUserId] = useState("");
  if (people.length === 0) return null;
  return (
    <section className="max-w-md space-y-3">
      <label className="block text-sm font-bold uppercase tracking-widest">
        PN za zamestnanca
        <select
          className="mt-2 block h-9 w-full rounded-sm border border-input bg-background px-2 text-sm font-normal normal-case tracking-normal"
          value={userId}
          onChange={(e) => setUserId(e.target.value)}
        >
          <option value="">Vyberte zamestnanca</option>
          {people.map((p) => (
            <option key={p.id} value={p.id}>
              {personnelLabel(p)}
              {p.department ? ` · ${p.department}` : ""}
            </option>
          ))}
        </select>
      </label>
      {userId && <AbsencePanel key={userId} userId={userId} self={false} />}
    </section>
  );
}
