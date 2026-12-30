import { createFileRoute } from "@tanstack/react-router";
import { useState, useSyncExternalStore } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { useAuth } from "@/lib/auth";
import { loadMonth, ordersInfo } from "@/lib/month";
import { punchLabeler } from "@/lib/punch-labels";
import { personnelLabel } from "@/lib/personnel";
import { isNoAttendance, useNoAttendance } from "@/lib/no-attendance";
import { loadTeamProfiles, useHasTeam } from "@/lib/team-access";
import { useTerminalConfig } from "@/lib/use-terminal-actions";
import { correctionDeadlineOk, correctionTypes, needsApprovalCodes } from "@/lib/terminal-actions";
import { getDeviceKey } from "@/lib/device";
import {
  correctionErrorMessage,
  correctionSuccessMessage,
  submitCorrection,
} from "@/lib/correction-request";
import { MonthPicker, MonthTable } from "@/components/MonthTable";
import { AbsencePanel, useAbsenceTypes } from "@/components/AbsencePanel";
import { useVoidRequest } from "@/components/VoidRequest";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";

export const Route = createFileRoute("/_authenticated/mesiac")({
  head: () => ({
    meta: [
      { title: "Môj mesiac – Dochádzka" },
      { name: "description", content: "Mesačný prehľad odpracovaného času a korekcie." },
      { property: "og:title", content: "Môj mesiac – Dochádzka" },
      { property: "og:description", content: "Mesačný prehľad odpracovaného času a korekcie." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: MyMonth,
});

const STATUS: Record<string, string> = {
  pending: "čaká",
  approved: "schválená",
  rejected: "zamietnutá",
};

function subscribeOnline(onChange: () => void) {
  window.addEventListener("online", onChange);
  window.addEventListener("offline", onChange);
  return () => {
    window.removeEventListener("online", onChange);
    window.removeEventListener("offline", onChange);
  };
}

function MyMonth() {
  const { session, roles, profile } = useAuth();
  const uid = session?.user.id;
  // Projekcia konfigurácie z Accessu (tlačidlá, žiadosti, lehoty); offline sa použije cache.
  const online = useSyncExternalStore(
    subscribeOnline,
    () => navigator.onLine,
    () => true,
  );
  const terminalConfig = useTerminalConfig(uid, profile?.organization_id, online);
  // Dovolenka a PN sa žiadajú v paneli Neprítomnosť (0039); kým ho databáza nemá, ostávajú v korekcii.
  const absenceTypes = useAbsenceTypes(uid, null);
  const types = correctionTypes(terminalConfig).filter(
    (t) => !absenceTypes.data?.some((a) => a.code === t.code),
  );
  const labelFor = punchLabeler(terminalConfig);
  const deadlineDay = terminalConfig?.correctionDeadlineDay ?? 0;
  const isAdmin = roles.includes("admin");
  // Zástupca vedúceho nemusí mať rolu manažér; či má tím, povie databáza (rovnaký dopyt ako v menu, platí z pamäte).
  const hasTeam = useHasTeam(supabase, uid, !isAdmin && !roles.includes("manager"));
  const isMgr = isAdmin || roles.includes("manager") || hasTeam.data === true;
  const now = new Date();
  const [ym, setYm] = useState({ y: now.getFullYear(), m: now.getMonth() + 1 });
  const qc = useQueryClient();

  // Vedúci (správca všetkých) si môže pozrieť mesiac svojho podriadeného; zoznam je rovnaký ako v Môj tím, o prístupe rozhoduje databáza.
  const [subject, setSubject] = useState<string | null>(null);
  const people = useQuery({
    queryKey: ["month-people", uid, isAdmin],
    enabled: !!uid && isMgr,
    queryFn: async () => {
      if (!uid) throw new Error("Prihlásenie je potrebné.");
      const rows = await loadTeamProfiles(supabase, uid, isAdmin);
      return rows.filter((x) => x.id !== uid);
    },
  });
  const subjectProfile = subject
    ? ((people.data ?? []).find((x) => x.id === subject) ?? null)
    : null;
  const viewId = subjectProfile ? subjectProfile.id : uid;
  const own = viewId === uid;
  // Účet v tomto mesiaci neeviduje dochádzku (migrácia 0050): bez tabuľky, salda a žiadostí.
  const without = isNoAttendance(useNoAttendance(uid).data, viewId, ym);

  const month = useQuery({
    queryKey: ["month", viewId, ym.y, ym.m],
    enabled: !!viewId,
    queryFn: () => loadMonth(viewId!, ym.y, ym.m),
  });
  const corr = useQuery({
    queryKey: ["corr", uid],
    enabled: !!uid,
    queryFn: async () =>
      (
        await supabase
          .from("corrections")
          .select("*")
          .eq("user_id", uid!)
          .order("created_at", { ascending: false })
          .limit(20)
      ).data ?? [],
  });

  const [form, setForm] = useState({ date: "", time: "", type: "WORK:IN", reason: "" });
  const [msg, setMsg] = useState<string | null>(null);
  const submit = useMutation({
    mutationFn: async () => {
      const [code = "WORK", direction = "IN"] = form.type.split(":");
      const at = new Date(`${form.date}T${form.time || "08:00"}:00`);
      // Lehota z konfigurácie Accessu (correction_deadline_day): za predchádzajúci mesiac len do tohto dňa.
      if (!correctionDeadlineOk(at, new Date(), deadlineDay))
        throw new Error(
          `Lehota na korekciu tohto mesiaca už vypršala (do ${deadlineDay}. dňa nasledujúceho mesiaca).`,
        );
      // Kľúč zariadenia dokazuje, že žiadosť prišla z overeného zariadenia; server ho porovná a nikde neukladá.
      const key = uid ? await getDeviceKey(uid) : undefined;
      return submitCorrection(
        supabase,
        { userId: uid!, code, direction, at, reason: form.reason },
        key?.token ?? null,
      );
    },
    onSuccess: ({ outcome, reason }) => {
      setMsg(correctionSuccessMessage(outcome, reason));
      setForm({ ...form, reason: "" });
      qc.invalidateQueries({ queryKey: ["corr"] });
      // Automaticky schválená oprava vytvorí razenie: mesiac sa musí prekresliť.
      if (outcome === "approved") qc.invalidateQueries({ queryKey: ["month"] });
    },
    onError: (e: Error) => setMsg(correctionErrorMessage(e)),
  });

  // žiadosť o zneplatnenie razenia (napr. duplicitné razenie); rozhodne vedúci alebo správca
  const voidRequest = useVoidRequest(subjectProfile?.id ?? uid);

  return (
    <div className={`grid grid-cols-1 gap-8 ${own ? "lg:grid-cols-[1fr_300px]" : ""}`}>
      <section className="min-w-0">
        <div className="mb-4 flex flex-wrap items-center justify-between gap-3">
          <h1 className="text-2xl font-black uppercase">Môj mesiac</h1>
          {isMgr && (people.data ?? []).length > 0 && (
            <label className="flex items-center gap-2 text-sm">
              <span className="text-xs font-bold uppercase tracking-widest">Zamestnanec</span>
              <select
                className="h-9 rounded-sm border border-input bg-background px-2 text-sm"
                value={subjectProfile?.id ?? ""}
                onChange={(e) => setSubject(e.target.value || null)}
              >
                <option value="">Ja</option>
                {(people.data ?? []).map((x) => (
                  <option key={x.id} value={x.id}>
                    {personnelLabel(x)}
                    {x.department ? ` · ${x.department}` : ""}
                  </option>
                ))}
              </select>
            </label>
          )}
          <MonthPicker ym={ym} onChange={setYm} />
        </div>
        {!own && subjectProfile && (
          <p className="mb-3 rounded-sm bg-muted px-3 py-2 text-sm font-semibold">
            Prezeráte mesiac zamestnanca {personnelLabel(subjectProfile)}. Korekcie a uzávierku
            mesiaca riešite v Môj tím.
          </p>
        )}
        {month.data?.hrClosed && (
          <p className="mb-3 rounded-sm bg-muted px-3 py-2 text-sm font-semibold">
            Uzavreté v HR. Čísla sú konečné z HR, zmeny hláste HR.
            {month.data.hrClosed.outsideCount > 0 &&
              ` Razenia, ktoré HR nezarátalo: ${month.data.hrClosed.outsideCount}.`}
          </p>
        )}
        {month.data?.closedAt && !month.data.hrClosed && (
          <p className="mb-3 rounded-sm bg-muted px-3 py-2 text-sm font-semibold">
            Mesiac je uzavretý manažérom.
          </p>
        )}
        {without && (
          <p className="mb-3 rounded-sm bg-muted px-3 py-2 text-sm font-semibold">
            {own
              ? "Dochádzku v tomto mesiaci neevidujete."
              : "V tomto mesiaci neeviduje dochádzku."}
          </p>
        )}
        {!without && month.data && ordersInfo(month.data.ordersAt) && (
          <p className="mb-3 text-sm text-muted-foreground">{ordersInfo(month.data.ordersAt)}</p>
        )}
        {month.isLoading && <p className="text-muted-foreground">Načítavam…</p>}
        {month.error && <p className="text-destructive">Nepodarilo sa načítať (ste offline?).</p>}
        {voidRequest.panel}
        {!without && month.data && (
          <MonthTable
            data={month.data}
            onVoid={voidRequest.open}
            approvalCodes={needsApprovalCodes(terminalConfig)}
            labelFor={labelFor}
          />
        )}
      </section>
      {own && !without && (
        <aside className="space-y-6">
          {uid && <AbsencePanel userId={uid} self />}
          <form
            className="space-y-3 rounded-sm border-2 border-foreground bg-card p-4"
            onSubmit={(e) => {
              e.preventDefault();
              setMsg(null);
              submit.mutate();
            }}
          >
            <h2 className="text-sm font-bold uppercase tracking-widest">Žiadosť o korekciu</h2>
            <div className="grid grid-cols-2 gap-2">
              <Input
                type="date"
                required
                value={form.date}
                onChange={(e) => setForm({ ...form, date: e.target.value })}
                aria-label="Dátum"
              />
              <Input
                type="time"
                required
                value={form.time}
                onChange={(e) => setForm({ ...form, time: e.target.value })}
                aria-label="Čas"
              />
            </div>
            <select
              className="h-9 w-full rounded-sm border border-input bg-background px-2 text-sm"
              value={form.type}
              onChange={(e) => setForm({ ...form, type: e.target.value })}
              aria-label="Typ"
            >
              {types.map((t) => (
                <option key={`${t.code}:${t.dir}`} value={`${t.code}:${t.dir}`}>
                  {t.label}
                  {t.needsApproval ? " (na schválenie)" : ""}
                </option>
              ))}
            </select>
            {deadlineDay > 0 && (
              <p className="text-xs text-muted-foreground">
                Korekciu za predchádzajúci mesiac možno podať do {deadlineDay}. dňa v mesiaci.
              </p>
            )}
            <Textarea
              required
              minLength={3}
              maxLength={500}
              placeholder="Dôvod (napr. zabudnutý odchod)"
              value={form.reason}
              onChange={(e) => setForm({ ...form, reason: e.target.value })}
            />
            <Button type="submit" className="w-full" disabled={submit.isPending}>
              Odoslať
            </Button>
            {msg && <p className="text-sm">{msg}</p>}
          </form>
          <div>
            <h2 className="mb-2 text-sm font-bold uppercase tracking-widest">Moje žiadosti</h2>
            <ul className="space-y-1 text-sm">
              {(corr.data ?? []).map((c) => (
                <li key={c.id} className="flex justify-between border-b border-border pb-1">
                  <span>
                    {new Date(c.at_time).toLocaleString("sk-SK", {
                      day: "numeric",
                      month: "numeric",
                      hour: "2-digit",
                      minute: "2-digit",
                    })}{" "}
                    · {labelFor(c.code, c.direction)}
                  </span>
                  <span
                    className={
                      c.status === "approved"
                        ? "text-success"
                        : c.status === "rejected"
                          ? "text-destructive"
                          : "text-muted-foreground"
                    }
                  >
                    {c.auto_approved ? "schválená automaticky" : STATUS[c.status]}
                  </span>
                </li>
              ))}
            </ul>
          </div>
        </aside>
      )}
    </div>
  );
}
