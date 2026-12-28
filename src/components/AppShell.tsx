import { personnelLabel } from "@/lib/personnel";
import { Link, Outlet, useNavigate } from "@tanstack/react-router";
import { useQueryClient } from "@tanstack/react-query";
import { Clock, CalendarDays, Users, Settings, LogOut, Wifi, WifiOff, CloudUpload, Smartphone } from "lucide-react";
import { supabase } from "@/integrations/supabase/client";
import { useAuth } from "@/lib/auth";
import { discardParked, SYNC_FAILED_MESSAGE, syncNow, useQueue } from "@/lib/offline-queue";
import { RejectedPunchNotice } from "@/components/RejectedPunchNotice";
import { signOutForInactivity, signedInAtOf, useIdleSignOut } from "@/lib/idle-timeout";
import { backendHost, isNetworkError } from "@/lib/connection";
import { useHasTeam } from "@/lib/team-access";
import { usePhoneLoginOffered } from "@/lib/phone-login";
import { approvalCountText, useApprovalCount } from "@/lib/approval-count";

export function AppShell() {
  const { roles, profile, session, organization, meError, refetchMe } = useAuth();
  const { items, online, syncFailed, parked } = useQueue(session?.user.id);
  const qc = useQueryClient();
  const navigate = useNavigate();
  const isAdmin = roles.includes("admin");
  // Zástupca vedúceho (migrácia 0032) nemusí mať rolu manažér, a predsa má vidieť „Môj tím“: ak nie je vedúci ani správca, spýtame sa
  // databázy, či mu ukáže niekoho z tímu (pozri src/lib/team-access.ts). Offline alebo pri chybe sa ponuka len neukáže.
  const isRoleMgr = roles.includes("manager") || isAdmin;
  const hasTeam = useHasTeam(supabase, session?.user.id, !isRoleMgr && online);
  const isMgr = isRoleMgr || hasTeam.data === true;
  // „Kiosk“ (prihlásenie mobilom, migrácia 0038) sa ukáže len tomu, komu ho databáza ponúkne.
  const phoneLogin = usePhoneLoginOffered(session?.user.id, online);
  // Koľko žiadostí čaká na prihláseného (migrácia 0043); 0 = značka sa neukáže.
  const toDecide = useApprovalCount(session?.user.id, isMgr && online);
  const pending = items.length;
  const showSyncNotice = pending > 0 && (syncFailed || !online);

  // Odhlásenie po nečinnosti (predvolene 12 hodín, v Správe sa dá nastaviť pre zariadenie); fronta razení v zariadení (IndexedDB) ostáva nedotknutá.
  useIdleSignOut({
    enabled: !!session,
    signedInAt: signedInAtOf(session),
    onExpire: () => {
      void (async () => {
        await qc.cancelQueries();
        qc.clear();
        await signOutForInactivity(session?.user.id);
        navigate({ to: "/auth", replace: true });
      })();
    },
  });

  async function signOut() {
    await qc.cancelQueries();
    qc.clear();
    localStorage.removeItem("me-cache");
    if (session?.user.id) localStorage.removeItem(`me-cache:${session.user.id}`);
    await supabase.auth.signOut();
    navigate({ to: "/auth", replace: true });
  }

  const nav = [
    { to: "/terminal", label: "Terminál", icon: Clock, show: true },
    { to: "/mesiac", label: "Môj mesiac", icon: CalendarDays, show: true },
    { to: "/kiosk-telefon", label: "Kiosk", icon: Smartphone, show: phoneLogin.data === true },
    { to: "/tim", label: "Môj tím", icon: Users, show: isMgr },
    { to: "/admin", label: "Správa", icon: Settings, show: isAdmin },
  ] as const;

  return (
    <div className="min-h-screen bg-background">
      <div
        className={`no-print flex flex-wrap items-center justify-center gap-2 px-4 py-1.5 text-xs font-semibold uppercase tracking-wider ${
          online ? (pending ? "bg-warning text-warning-foreground" : "bg-success text-success-foreground") : "bg-destructive text-destructive-foreground"
        }`}
      >
        {online ? <Wifi className="h-3.5 w-3.5" /> : <WifiOff className="h-3.5 w-3.5" />}
        {online
          ? "Online"
          : showSyncNotice
            ? "Offline"
            : "Offline – záznamy sa ukladajú v zariadení"}
        {pending > 0 && (
          <span className="flex items-center gap-1">
            <CloudUpload className="h-3.5 w-3.5" /> čaká na odoslanie: {pending}
          </span>
        )}
        {showSyncNotice && (
          <span role="status" className="normal-case tracking-normal">
            {SYNC_FAILED_MESSAGE}
          </span>
        )}
        {online && pending > 0 && (
          <button
            type="button"
            onClick={() => void syncNow()}
            className="rounded-sm border border-current px-2 py-0.5 normal-case tracking-normal underline-offset-2 hover:underline"
          >
            Odoslať teraz
          </button>
        )}
        {online && (syncFailed || parked) && (
          <Link to="/diagnostika" className="normal-case tracking-normal underline underline-offset-2">
            Diagnostika
          </Link>
        )}
      </div>
      {parked && (
        <RejectedPunchNotice
          punch={parked}
          onRetry={() => void syncNow()}
          onDiscard={(uuid) => void discardParked(uuid)}
        />
      )}
      <header className="no-print border-b-4 border-primary bg-secondary text-secondary-foreground">
        <div className="mx-auto flex max-w-6xl flex-wrap items-center gap-x-6 gap-y-2 px-4 py-2 sm:py-3">
          <div className="flex flex-1 flex-wrap items-center gap-x-2 gap-y-0.5 sm:flex-none sm:flex-col sm:items-start sm:gap-1">
            <span className="text-lg font-black uppercase tracking-tight">Dochádzka</span>
            <span className="order-last w-full break-words text-xs sm:order-none sm:w-auto sm:max-w-64 text-secondary-foreground/60">{organization?.name}</span>
            {organization?.is_test && <span className="w-fit rounded-sm bg-warning px-1.5 py-0.5 text-[10px] font-bold uppercase tracking-wider text-warning-foreground">Testovacia organizácia</span>}
          </div>
          {/* Na mobile je menu v jednom rade pod názvom (ikona nad textom), aby lišta nezabrala štvrtinu obrazovky. */}
          <nav className="order-last flex w-full gap-1 sm:order-none sm:w-auto sm:flex-1 sm:flex-wrap">
            {nav.filter((n) => n.show).map((n) => (
              <Link
                key={n.to}
                to={n.to}
                className="flex flex-1 flex-col items-center gap-0.5 whitespace-nowrap rounded-sm px-0.5 py-1.5 text-[11px] font-semibold sm:flex-none sm:flex-row sm:gap-1.5 sm:px-3 sm:text-sm text-secondary-foreground/75 hover:bg-sidebar-accent hover:text-secondary-foreground"
                activeProps={{ className: "bg-primary !text-primary-foreground hover:bg-primary" }}
              >
                {n.to === "/tim" && toDecide > 0 ? (
                  <span className="relative sm:flex sm:items-center sm:gap-1">
                    <n.icon className="h-4 w-4" />
                    <span
                      className="num absolute -top-1.5 left-2.5 min-w-4 sm:static rounded-full border border-secondary bg-destructive px-1 text-center text-[10px] font-bold leading-[14px] text-destructive-foreground"
                      title={approvalCountText(toDecide)}
                      aria-hidden="true"
                    >
                      {toDecide > 99 ? "99+" : toDecide}
                    </span>
                  </span>
                ) : (
                  <n.icon className="h-4 w-4" />
                )}
                {n.label}
                {n.to === "/tim" && toDecide > 0 && (
                  <span className="sr-only">({approvalCountText(toDecide)})</span>
                )}
              </Link>
            ))}
          </nav>
          <div className="flex items-center gap-3 text-sm">
            <span className="hidden text-secondary-foreground/80 sm:inline">{personnelLabel(profile)}</span>
            <button onClick={signOut} className="flex items-center gap-1 text-secondary-foreground/70 hover:text-secondary-foreground" aria-label="Odhlásiť">
              <LogOut className="h-4 w-4" />
            </button>
          </div>
        </div>
      </header>
      {meError && online && (
        <div role="alert" className="no-print border-b-2 border-destructive bg-card px-4 py-2 text-sm">
          <div className="mx-auto flex max-w-6xl flex-wrap items-center gap-x-4 gap-y-1">
            <span>
              {isNetworkError(meError)
                ? <>Údaje o účte sa nepodarilo načítať, preto môžu chýbať ponuky (napríklad Správa). Prehliadač sa nevie spojiť s databázou <strong className="num">{backendHost(import.meta.env['VITE_SUPABASE_URL']) || "aplikácie"}</strong>. Skontrolujte pripojenie; v práci môže túto adresu blokovať firewall alebo proxy.</>
                : <>Údaje o účte sa nepodarilo načítať ({meError}), preto môžu chýbať ponuky (napríklad Správa).</>}
            </span>
            <button type="button" onClick={refetchMe} className="font-bold underline underline-offset-4">Skúsiť znova</button>
            <Link to="/diagnostika" className="font-bold underline underline-offset-4">Diagnostika</Link>
          </div>
        </div>
      )}
      <main className="mx-auto max-w-6xl px-4 py-6">
        <Outlet />
      </main>
    </div>
  );
}
