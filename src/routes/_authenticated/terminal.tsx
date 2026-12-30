import { personnelLabel } from "@/lib/personnel";
import { createFileRoute, Link } from "@tanstack/react-router";
import { useEffect, useRef, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import {
  LogIn,
  LogOut,
  Stethoscope,
  Briefcase,
  Coffee,
  Users,
  CheckCircle2,
  CloudOff,
  Utensils,
  Home,
  CircleEllipsis,
  Footprints,
} from "lucide-react";
import { supabase } from "@/integrations/supabase/client";
import { useAuth } from "@/lib/auth";
import { enqueue, useQueue } from "@/lib/offline-queue";
import { recordActivity } from "@/lib/idle-timeout";
import { Button } from "@/components/ui/button";
import { DeviceRegistration } from "@/components/DeviceRegistration";
import { dayKey, hm, labelOf } from "@/lib/month";
import { buildTodayList, lastActiveEntry } from "@/lib/today-list";
import { useTerminalConfig } from "@/lib/use-terminal-actions";
import { isNoAttendance, useNoAttendance } from "@/lib/no-attendance";
import { useAppPunch } from "@/lib/use-app-punch";
import { usePhoneLoginOffered } from "@/lib/phone-login";
import {
  fullDayCodes,
  needsApprovalCodes,
  terminalActions,
  type TerminalAction,
  type TerminalIcon,
} from "@/lib/terminal-actions";
import { OVERTIME_HINT } from "@/lib/engine";

/** After a punch, all punch buttons stay disabled this long to prevent an accidental double click. */
export const PUNCH_COOLDOWN_MS = 1500;

export const Route = createFileRoute("/_authenticated/terminal")({
  head: () => ({
    meta: [
      { title: "Terminál – Dochádzka" },
      { name: "description", content: "Záznam príchodu, odchodu a prerušení." },
      { property: "og:title", content: "Terminál – Dochádzka" },
      { property: "og:description", content: "Záznam príchodu, odchodu a prerušení." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  component: Terminal,
});

const ICONS: Record<TerminalIcon, typeof LogIn> = {
  in: LogIn,
  out: LogOut,
  doctor: Stethoscope,
  family: Users,
  trip: Briefcase,
  errand: Footprints,
  private: Coffee,
  lunch: Utensils,
  home: Home,
  other: CircleEllipsis,
};

function Terminal() {
  const { session, profile } = useAuth();
  const { items, online } = useQueue(session?.user.id);
  const terminalConfig = useTerminalConfig(session?.user.id, profile?.organization_id, online);
  // Voľba „razenie z aplikácie“ po zamestnancoch (migrácia 0027). Vypnutá = tlačidlá razenia sa neukážu a zariadenie sa neregistruje;
  // razenie, ktoré už je vo fronte zariadenia, sa odošle ako doteraz. Neznáma voľba (bez spojenia a bez uloženej hodnoty) razenie nezakazuje.
  const appPunch = useAppPunch(session?.user.id, online);
  // Účet, ktorý neeviduje dochádzku (migrácia 0050), nerazí nikde; bez spojenia sa to nevie a razenie by odmietol server.
  const noAttendanceList = useNoAttendance(session?.user.id, online);
  const date = new Date();
  const noAttendance = isNoAttendance(noAttendanceList.data, session?.user.id, {
    y: date.getFullYear(),
    m: date.getMonth() + 1,
  });
  const punchDenied = appPunch.state === "denied" || noAttendance;
  // Kto nerazí v aplikácii, môže sa na kiosku prihlásiť mobilom (migrácia 0038), ak to správca zapol.
  const phoneLogin = usePhoneLoginOffered(session?.user.id, online && punchDenied);
  const actions = terminalActions(terminalConfig);
  const fullDay = fullDayCodes(terminalConfig);
  const approval = needsApprovalCodes(terminalConfig);
  const actionLabel = (code: string, dir: string) =>
    actions.find((a) => a.code === code && a.dir === dir)?.label ?? labelOf(code, dir);
  const [busy, setBusy] = useState(false);
  // Synchronný zámok: dva kliky v tom istom okamihu nesmú vytvoriť dve razenia.
  const locked = useRef(false);
  const [pressed, setPressed] = useState<string | null>(null);
  const [saveError, setSaveError] = useState<string | null>(null);
  const [now, setNow] = useState<Date | null>(null);
  const [confirm, setConfirm] = useState<{ label: string; time: Date; queued: boolean } | null>(
    null,
  );
  const uid = session?.user.id;

  useEffect(() => {
    setNow(new Date());
    const iv = setInterval(() => setNow(new Date()), 1000);
    return () => clearInterval(iv);
  }, []);
  useEffect(() => {
    if (!confirm) return;
    const t = setTimeout(() => setConfirm(null), 3000);
    return () => clearTimeout(t);
  }, [confirm]);

  const today = useQuery({
    queryKey: ["today", uid, items.length],
    enabled: !!uid && online,
    queryFn: async () => {
      if (!uid) return [];
      const start = new Date();
      start.setHours(0, 0, 0, 0);
      const { data, error } = await supabase
        .from("punches")
        .select("client_uuid, code, direction, client_time, drift_minutes, voided_at")
        .eq("user_id", uid)
        .gte("client_time", start.toISOString())
        .order("client_time")
        .order("id");
      if (error) throw error;
      return data;
    },
  });

  useEffect(() => {
    if (!pressed) return;
    const t = setTimeout(() => {
      locked.current = false;
      setPressed(null);
    }, PUNCH_COOLDOWN_MS);
    return () => clearTimeout(t);
  }, [pressed]);

  async function punch(a: TerminalAction) {
    if (!uid || locked.current || punchDenied) return;
    locked.current = true;
    setPressed(`${a.code}:${a.dir}`);
    setBusy(true);
    setSaveError(null);
    recordActivity(Date.now(), undefined, true);
    try {
      // Zápis do lokálnej fronty prebehne okamžite; razenie sa nikdy potichu nezahodí.
      const item = await enqueue({ user_id: uid, code: a.code, direction: a.dir });
      setConfirm({ label: a.label, time: new Date(item.client_time), queued: true });
    } catch {
      setSaveError("Záznam sa nepodarilo uložiť. Skúste znova; nezatvárajte aplikáciu.");
    } finally {
      setBusy(false);
    }
  }

  const todayKey = dayKey(new Date());
  const list = buildTodayList(
    today.data ?? [],
    items,
    (time) => dayKey(time) === todayKey,
    now ?? new Date(),
  );
  // Stav „Na pracovisku“ určuje posledné platné razenie; zneplatnené sa nepočíta.
  // Koniec neprítomnosti na pol dňa (0039) nie je príchod do práce.
  const last = lastActiveEntry(list.filter((e) => !(fullDay.has(e.code) && e.dir === "IN")));
  const atWork = last ? last.dir === "IN" : false;
  // Celodenná absencia je iba upozornenie; terminál stav schválenia nepozná a razenie prijme.
  const fullDayToday = (today.data ?? []).find(
    (p) => !p.voided_at && fullDay.has(p.code) && dayKey(new Date(p.client_time)) === todayKey,
  );

  if (confirm) {
    return (
      <div className="flex min-h-[60vh] flex-col items-center justify-center gap-4 text-center">
        {confirm.queued ? (
          <CloudOff className="h-20 w-20 text-warning" />
        ) : (
          <CheckCircle2 className="h-20 w-20 text-success" />
        )}
        <div className="text-4xl font-black uppercase">{confirm.label}</div>
        <div className="num text-6xl font-bold">{hm(confirm.time)}</div>
        <div className="text-muted-foreground">
          {confirm.queued
            ? online
              ? "Uložené v zariadení – čaká na potvrdenie serverom."
              : "Uložené v zariadení – odošle sa po pripojení."
            : "Zaznamenané."}
        </div>
      </div>
    );
  }

  return (
    <div className="grid gap-8 lg:grid-cols-[1fr_320px]">
      <section>
        {uid && appPunch.state !== "denied" && !appPunch.pending && (
          <DeviceRegistration userId={uid} online={online} />
        )}
        <div className="mb-6 flex flex-wrap items-end justify-between gap-4 border-b-2 border-foreground pb-4">
          <div>
            <div className="text-sm font-semibold uppercase tracking-widest text-muted-foreground">
              Prihlásený
            </div>
            <div className="text-2xl font-black">{personnelLabel(profile)}</div>
            <div
              className={`mt-1 inline-block rounded-sm px-2 py-0.5 text-xs font-bold uppercase ${atWork ? "bg-success text-success-foreground" : "bg-muted text-muted-foreground"}`}
            >
              {atWork
                ? "Na pracovisku"
                : last
                  ? `Mimo – ${actionLabel(last.code, last.dir)}`
                  : "Dnes bez záznamu"}
            </div>
          </div>
          <div className="text-right">
            <div className="num text-5xl font-bold leading-none sm:text-6xl">
              {now ? now.toLocaleTimeString("sk-SK") : "--:--:--"}
            </div>
            <div className="text-sm text-muted-foreground">
              {now?.toLocaleDateString("sk-SK", { weekday: "long", day: "numeric", month: "long" })}
            </div>
          </div>
        </div>
        {fullDayToday && !punchDenied && (
          <p
            role="alert"
            className="mb-4 rounded-sm border-2 border-warning bg-muted px-3 py-2 text-sm font-semibold"
          >
            Dnes máte zapísanú neprítomnosť (
            {actionLabel(fullDayToday.code, fullDayToday.direction)}). Razenie sa prijme, o dni
            rozhodne dochádzkový systém.
          </p>
        )}
        {noAttendance ? (
          <div
            role="status"
            className="rounded-sm border-2 border-foreground bg-card p-6 text-lg font-semibold"
          >
            <p className="text-2xl font-black uppercase">Dochádzku neevidujete</p>
            <p className="mt-2">Na schvaľovanie slúži Môj tím alebo karta a PIN na kiosku.</p>
          </div>
        ) : punchDenied ? (
          <div
            role="status"
            className="rounded-sm border-2 border-foreground bg-card p-6 text-lg font-semibold"
          >
            <p className="text-2xl font-black uppercase">Razenie z aplikácie je vypnuté</p>
            <p className="mt-2">Razte na kiosku alebo v klientovi na počítači.</p>
            {phoneLogin.data === true && (
              <Button asChild size="lg" className="mt-3">
                <Link to="/kiosk-telefon">Prihlásiť sa na kiosku mobilom</Link>
              </Button>
            )}
            <p className="mt-2 text-base font-normal text-muted-foreground">
              Zabudnuté alebo chybné razenie môžete doplniť žiadosťou v časti Môj mesiac.
            </p>
          </div>
        ) : (
          <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">
            {actions.map((a, i) => {
              const id = `${a.code}:${a.dir}`;
              const isPressed = pressed === id;
              const Icon = isPressed ? CheckCircle2 : ICONS[a.icon];
              const cls =
                a.icon === "in"
                  ? "bg-success text-success-foreground"
                  : a.icon === "out"
                    ? "bg-secondary text-secondary-foreground"
                    : "bg-card text-foreground border-2 border-foreground";
              return (
                <Button
                  key={id}
                  disabled={busy || !!pressed || !uid}
                  aria-label={a.overtime ? `${a.label}, ${OVERTIME_HINT}` : a.label}
                  aria-busy={isPressed || undefined}
                  onClick={() => punch(a)}
                  className={`h-auto min-h-40 min-w-0 flex flex-col items-center justify-center gap-2 rounded-sm px-3 py-8 text-xl font-black uppercase whitespace-normal shadow-[4px_4px_0_0_var(--foreground)] transition active:translate-x-1 active:translate-y-1 active:shadow-none ${cls} ${i < 2 ? "sm:py-12" : ""} ${isPressed ? "translate-x-1 translate-y-1 shadow-none ring-4 ring-ring" : ""}`}
                >
                  <Icon className="h-9 w-9 shrink-0" />
                  <span className="w-full break-words">{a.label}</span>
                  {a.overtime && (
                    <span className="text-sm font-bold normal-case">{OVERTIME_HINT}</span>
                  )}
                  {isPressed && (
                    <span role="status" className="text-sm font-bold normal-case">
                      Zaevidované
                    </span>
                  )}
                </Button>
              );
            })}
          </div>
        )}
        {saveError && (
          <p role="alert" className="mt-3 text-destructive">
            {saveError}
          </p>
        )}
      </section>
      <aside className="rounded-sm border-2 border-foreground bg-card p-4">
        <h2 className="mb-3 text-sm font-bold uppercase tracking-widest">Dnešné záznamy</h2>
        {list.length === 0 && <p className="text-sm text-muted-foreground">Zatiaľ nič.</p>}
        <ul className="space-y-1.5">
          {list.map((p) => (
            <li
              key={p.id}
              className="flex items-center justify-between gap-2 border-b border-border pb-1.5 text-sm"
            >
              <span
                className={
                  p.voided ? "font-semibold text-muted-foreground line-through" : "font-semibold"
                }
                title={p.voided ? "Razenie je zneplatnené a nepočíta sa" : undefined}
              >
                {actionLabel(p.code, p.dir)}
              </span>
              <span className="flex items-center gap-2">
                {p.voided && (
                  <span className="rounded-sm border border-border px-1.5 text-[10px] font-bold uppercase text-muted-foreground">
                    zneplatnené
                  </span>
                )}
                {p.pending && (
                  <span className="rounded-sm bg-warning px-1.5 text-[10px] font-bold uppercase text-warning-foreground">
                    čaká
                  </span>
                )}
                {approval.has(p.code) && (
                  <span
                    className="rounded-sm border border-warning px-1.5 text-[10px] font-bold uppercase text-warning-foreground"
                    title="Toto prerušenie schvaľuje vedúci; terminál stav schválenia nepozná."
                  >
                    vyžaduje schválenie
                  </span>
                )}
                <span className={p.voided ? "num text-muted-foreground line-through" : "num"}>
                  {hm(p.time)}
                </span>
              </span>
              {p.error && <span className="w-full text-xs text-destructive">{p.error}</span>}
            </li>
          ))}
        </ul>
      </aside>
    </div>
  );
}
