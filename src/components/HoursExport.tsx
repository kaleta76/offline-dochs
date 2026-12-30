import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { z } from "zod";
import { MonthPicker } from "@/components/MonthTable";
import { SETTINGS_QUERY_KEY } from "@/components/SettingsVersions";
import { Button } from "@/components/ui/button";
import { supabase } from "@/integrations/supabase/client";
import { loadMonth, MONTHS } from "@/lib/month";
import { isNoAttendance, loadNoAttendance } from "@/lib/no-attendance";
import { personnelNumberSchema } from "@/lib/personnel";
import { loadSettingsForMonth } from "@/lib/settings-model";

const codeMapSchema = z.array(z.object({ code: z.string(), interruption: z.number() }));

interface Person {
  id: string;
  sap_id: string | null;
  department?: string | null;
}

/** Súbor .xlsx s hodinami podľa druhu za všetkých zamestnancov. Nie je to súbor pre SAP; záväzné čísla má HR Access, ak ho organizácia používa. */
export function HoursExport({
  people,
  loading,
  failed,
  organizationId,
}: {
  people: Person[];
  loading: boolean;
  failed: boolean;
  organizationId: string | undefined;
}) {
  const now = new Date();
  const [ym, setYm] = useState({ y: now.getFullYear(), m: now.getMonth() + 1 });
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const month = `${ym.y}-${String(ym.m).padStart(2, "0")}`;
  const settings = useQuery({
    queryKey: [SETTINGS_QUERY_KEY, "month", organizationId, month],
    enabled: !!organizationId,
    queryFn: () => loadSettingsForMonth({ y: ym.y, m: ym.m }),
  });

  const download = async () => {
    setBusy(true);
    setError(null);
    try {
      const periods = await loadNoAttendance();
      const counted = people.filter((p) => !isNoAttendance(periods, p.id, ym));
      if (counted.some((p) => !personnelNumberSchema.safeParse(p.sap_id).success))
        throw new Error("Najprv doplňte platné osobné čísla všetkým zamestnancom.");
      const { data: codes, error: codesError } = await supabase
        .from("organization_codes")
        .select("*")
        .order("sort");
      if (codesError) throw new Error("Názvy druhov sa nepodarilo načítať. Skúste to znova.");
      const byCode = new Map((codes ?? []).map((c) => [c.code, c]));
      // kód z HR alebo doplnený kód má v číselníku namiesto názvu len sám seba; názov má prerušenie v nastaveniach mesiaca
      const config = (await loadSettingsForMonth({ y: ym.y, m: ym.m })).config;
      const map = codeMapSchema.safeParse(config["terminal_code_map"]);
      const named = new Map(
        (map.success ? map.data : []).map((t) => [
          t.code,
          config.interruptions.find((i) => i.code === t.interruption)?.name,
        ]),
      );
      const label = (code: string) => {
        const name = byCode.get(code)?.name;
        return (name !== code && name) || named.get(code) || code;
      };
      const ExcelJS = (await import("exceljs")).default;
      const wb = new ExcelJS.Workbook();
      const ws = wb.addWorksheet(`${MONTHS[ym.m - 1]} ${ym.y}`);
      ws.columns = [
        { header: "Osobné číslo", key: "person", width: 16 },
        { header: "Stredisko", key: "department", width: 16 },
        { header: "Kód", key: "code", width: 12 },
        { header: "Názov", key: "label", width: 30 },
        { header: "Hodiny", key: "hours", width: 10 },
        { header: "Uzavreté", key: "closed", width: 10 },
      ];
      ws.getRow(1).font = { bold: true };
      for (const p of counted) {
        const m = await loadMonth(p.id, ym.y, ym.m);
        for (const [code, min] of Object.entries(m.byCode)) {
          const c = byCode.get(code);
          ws.addRow({
            person: p.sap_id ?? "",
            department: p.department ?? "",
            code: c?.sap_code ?? code,
            label: label(code),
            hours: Math.round((min / 60) * 100) / 100,
            closed: m.hrClosed ? "v HR" : m.closedAt ? "áno" : "NIE",
          });
        }
      }
      const url = URL.createObjectURL(
        new Blob([await wb.xlsx.writeBuffer()], {
          type: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        }),
      );
      const a = document.createElement("a");
      a.href = url;
      a.download = `Hodiny_${month.replace("-", "_")}.xlsx`;
      a.click();
      URL.revokeObjectURL(url);
    } catch (e) {
      setError(e instanceof Error ? e.message : "Súbor sa nepodarilo vytvoriť.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <section className="rounded-sm border-2 border-foreground bg-card p-4">
      <h2 className="mb-3 text-sm font-bold uppercase tracking-widest">Hodiny za mesiac (.xlsx)</h2>
      <div className="flex flex-wrap items-center gap-3">
        <MonthPicker ym={ym} onChange={setYm} />
        <Button onClick={() => void download()} disabled={busy || loading || failed}>
          {busy ? "Pripravujem…" : "Stiahnuť .xlsx"}
        </Button>
      </div>
      <p className="mt-2 text-xs text-muted-foreground">
        Hodiny každého zamestnanca podľa druhu, nadčas s príkazom samostatne. Pre organizácie bez HR
        Accessu. Nie je to súbor na nahratie do SAP. Príplatky ani náhradné voľno neobsahuje.
      </p>
      {settings.data?.ownedByAccess && (
        <p className="mt-2 text-sm">
          Tento mesiac patrí HR. Záväzné sú čísla v HR Accesse, súbor je len na kontrolu.
        </p>
      )}
      {error && (
        <p role="alert" className="mt-2 text-sm text-destructive">
          {error}
        </p>
      )}
    </section>
  );
}
