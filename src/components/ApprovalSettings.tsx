import { useCallback, useEffect, useMemo, useState } from "react";
import { supabase } from "@/integrations/supabase/client";
import {
  AlertDialog,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { Button } from "@/components/ui/button";
import type { KioskRpc } from "@/lib/kiosk-api";
import { personnelLabel } from "@/lib/personnel";
import {
  MISSING_MIGRATION_TEXT,
  describeApprovalError,
  describeBasis,
  describeExceptionKind,
  exceptionRange,
  isMissingApproval,
  loadApprovalExceptions,
  loadApprovalSummary,
  loadDeputies,
  setDeputy,
  setStrictApproval,
  type ApprovalException,
  type ApprovalSummary,
  type DeputyMap,
  type ExceptionPeriod,
} from "@/lib/approval-settings";

// Schvaľovanie (migrácia 0032): prepínač prísneho schvaľovania, zástupcovia vedúcich a výpis záložných rozhodnutí správcu. Patrí do
// karty Servis a testovanie, lebo mení vedúcich a pravidlá schvaľovania (AGENTS.md). O tom, kto smie rozhodnúť, rozhoduje len databáza;
// tu sa len nastavuje a zobrazuje. Na serveri bez migrácie 0032 sekcia povie, že migrácia chýba, a nič nerobí.

export interface ApprovalPerson {
  id: string;
  sap_id: string | null;
  roles: readonly string[];
}

export interface ApprovalSettingsProps {
  people: readonly ApprovalPerson[];
  /** Neaktívne účty (identifikátor → okamih deaktivácie): nedajú sa nastaviť ako zástupca. */
  inactive?: ReadonlyMap<string, string> | undefined;
  rpc?: KioskRpc;
  client?: Parameters<typeof loadDeputies>[0];
}

type SummaryPhase =
  | { kind: "loading" }
  | { kind: "missing" }
  | { kind: "error"; text: string }
  | { kind: "ready"; summary: ApprovalSummary };

type ExceptionsPhase =
  | { kind: "loading" }
  | { kind: "error"; text: string }
  | { kind: "ready"; rows: ApprovalException[] };

const when = (iso: string) =>
  new Date(iso).toLocaleString("sk-SK", {
    day: "numeric",
    month: "numeric",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });

const h2 = "mb-3 text-sm font-bold uppercase tracking-widest";

function plural(n: number, one: string, few: string, many: string): string {
  if (n === 1) return one;
  if (n >= 2 && n <= 4) return few;
  return many;
}

export function ApprovalSettings({
  people,
  inactive,
  rpc,
  client = supabase,
}: ApprovalSettingsProps) {
  const [summary, setSummary] = useState<SummaryPhase>({ kind: "loading" });
  const [deputies, setDeputies] = useState<DeputyMap | null>(null);
  const [deputiesError, setDeputiesError] = useState<string | null>(null);
  const [exceptions, setExceptions] = useState<ExceptionsPhase>({ kind: "loading" });
  const [period, setPeriod] = useState<ExceptionPeriod>("this");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [failure, setFailure] = useState<string | null>(null);
  // Okno s potvrdením: zapnutie alebo vypnutie prepínača.
  const [confirming, setConfirming] = useState<"on" | "off" | null>(null);
  const [dialogFailure, setDialogFailure] = useState<string | null>(null);

  const refreshSummary = useCallback(async (): Promise<boolean> => {
    const res = await loadApprovalSummary(rpc);
    if (res.ok) {
      setSummary({ kind: "ready", summary: res.value });
      return true;
    }
    setSummary(
      isMissingApproval({ code: res.error.code, message: res.error.message })
        ? { kind: "missing" }
        : { kind: "error", text: describeApprovalError(res.error, false) },
    );
    return false;
  }, [rpc]);

  const refreshDeputies = useCallback(async () => {
    try {
      const map = await loadDeputies(client);
      setDeputies(map);
      setDeputiesError(null);
    } catch (e) {
      setDeputies(null);
      setDeputiesError(e instanceof Error ? e.message : "Zástupcov sa nepodarilo načítať.");
    }
  }, [client]);

  useEffect(() => {
    let cancelled = false;
    void (async () => {
      const ok = await refreshSummary();
      if (cancelled || !ok) return;
      await refreshDeputies();
    })();
    return () => {
      cancelled = true;
    };
  }, [refreshSummary, refreshDeputies]);

  const ready = summary.kind === "ready";
  useEffect(() => {
    if (!ready) return;
    let cancelled = false;
    setExceptions({ kind: "loading" });
    const { from, to } = exceptionRange(period);
    void loadApprovalExceptions(from, to, rpc).then((res) => {
      if (cancelled) return;
      setExceptions(
        res.ok
          ? { kind: "ready", rows: res.value }
          : { kind: "error", text: describeApprovalError(res.error, false) },
      );
    });
    return () => {
      cancelled = true;
    };
  }, [ready, period, rpc]);

  const managers = useMemo(() => people.filter((p) => p.roles.includes("manager")), [people]);
  const label = (id: string) => personnelLabel(people.find((p) => p.id === id));

  async function changeDeputy(managerId: string, deputyId: string | null) {
    if (busy) return;
    setBusy(true);
    setMessage(null);
    setFailure(null);
    const res = await setDeputy(managerId, deputyId, rpc);
    setBusy(false);
    if (res.ok) {
      setMessage(
        !res.value.changed
          ? "Zástupca už bol takto nastavený, nič sa nezmenilo."
          : deputyId === null
            ? "Zástupca bol zrušený."
            : "Zástupca bol nastavený.",
      );
    } else {
      setFailure(describeApprovalError(res.error, true));
    }
    await refreshDeputies();
    await refreshSummary();
  }

  async function confirmStrict(on: boolean) {
    if (busy) return;
    setBusy(true);
    setDialogFailure(null);
    const res = await setStrictApproval(on, rpc);
    setBusy(false);
    if (!res.ok) {
      setDialogFailure(describeApprovalError(res.error, true));
      return;
    }
    setConfirming(null);
    setFailure(null);
    setMessage(
      !res.value.changed
        ? "Stav sa nezmenil, bol už taký."
        : on
          ? "Prísne schvaľovanie je zapnuté."
          : "Prísne schvaľovanie je vypnuté.",
    );
    await refreshSummary();
  }

  const s = summary.kind === "ready" ? summary.summary : null;

  return (
    <section className="space-y-4 border-b-2 border-foreground pb-5" aria-label="Schvaľovanie">
      <h2 className={h2}>Schvaľovanie</h2>
      <p className="text-sm text-muted-foreground">
        Kto smie schváliť opravu, zneplatnenie razenia, potvrdenie neoverenia razenia a uzávierku
        mesiaca. O oprávnení rozhoduje databáza; tu sa len nastavuje zástupca vedúceho a prísne
        schvaľovanie.
      </p>

      {summary.kind === "loading" && <p role="status">Načítavam nastavenie schvaľovania…</p>}
      {summary.kind === "missing" && (
        <p role="alert" className="font-semibold text-destructive">
          {MISSING_MIGRATION_TEXT}
        </p>
      )}
      {summary.kind === "error" && (
        <div className="space-y-2">
          <p role="alert" className="font-semibold text-destructive">
            {summary.text}
          </p>
          <Button type="button" variant="outline" size="sm" onClick={() => void refreshSummary()}>
            Obnoviť
          </Button>
        </div>
      )}

      {message && (
        <p role="status" className="text-sm font-semibold">
          {message}
        </p>
      )}
      {failure && (
        <p role="alert" className="text-sm font-semibold text-destructive">
          {failure}
        </p>
      )}

      {s && (
        <>
          <div className="space-y-2 rounded-sm border-2 border-foreground bg-card p-3 text-sm">
            <p>
              <span className="font-bold">
                Prísne schvaľovanie: {s.strict ? "zapnuté" : "vypnuté"}.
              </span>{" "}
              {s.strict
                ? "Nikto neschvaľuje vlastnú žiadosť (ani správca). Správca smie rozhodnúť len ako záloha, keď vedúci ani zástupca nemajú schválené zariadenie ani aktívnu kartu, alebo zamestnanec nemá vedúceho."
                : "Schvaľuje sa ako doteraz: vedúci, jeho zástupca a správca (aj vlastnú žiadosť)."}
            </p>
            <ul className="list-disc pl-5">
              <li>
                Zamestnanci bez vedúceho: <span className="num font-bold">{s.withoutManager}</span>{" "}
                z <span className="num">{s.employees}</span>
              </li>
              <li>
                Vedúci bez zástupcu:{" "}
                <span className="num font-bold">{s.managersWithoutDeputy}</span> z{" "}
                <span className="num">{s.managers}</span>
              </li>
              <li>
                Čakajúce žiadosti: <span className="num font-bold">{s.pendingCorrections}</span>{" "}
                {plural(s.pendingCorrections, "oprava", "opravy", "opráv")},{" "}
                <span className="num font-bold">{s.pendingVoids}</span>{" "}
                {plural(s.pendingVoids, "zneplatnenie", "zneplatnenia", "zneplatnení")}
              </li>
            </ul>
            <div>
              <Button
                type="button"
                variant={s.strict ? "outline" : "default"}
                size="sm"
                disabled={busy}
                onClick={() => {
                  setDialogFailure(null);
                  setConfirming(s.strict ? "off" : "on");
                }}
              >
                {s.strict ? "Vypnúť prísne schvaľovanie…" : "Zapnúť prísne schvaľovanie…"}
              </Button>
            </div>
          </div>

          <div className="space-y-2">
            <h3 className="text-sm font-bold uppercase tracking-widest">Zástupcovia vedúcich</h3>
            <p className="text-sm text-muted-foreground">
              Zástupca vidí tím vedúceho a schvaľuje namiesto neho. Nikdy neschvaľuje vlastné
              žiadosti ani žiadosti vedúceho. Automatické schvaľovanie opráv a schvaľovanie
              zariadení ostáva vedúcemu a správcovi. Zástupca vidí v Môj tím zamestnancov
              zastupovaného vedúceho (rolu manažér na to nepotrebuje).
            </p>
            {deputiesError && (
              <p role="alert" className="text-sm font-semibold text-destructive">
                {deputiesError}
              </p>
            )}
            {managers.length === 0 && (
              <p className="text-sm text-muted-foreground">
                Nikto nemá rolu manažér. Rolu nastavíte v tabuľke zamestnancov vyššie.
              </p>
            )}
            {managers.length > 0 && deputies === null && !deputiesError && (
              <p role="status" className="text-sm">
                Načítavam zástupcov…
              </p>
            )}
            {managers.length > 0 && deputies !== null && (
              <div className="overflow-x-auto">
                <table className="w-full text-sm">
                  <thead>
                    <tr className="border-b-2 border-foreground text-left text-xs uppercase">
                      <th className="py-1">Vedúci</th>
                      <th>Zástupca</th>
                    </tr>
                  </thead>
                  <tbody>
                    {managers.map((m) => {
                      const current = deputies.get(m.id) ?? "";
                      return (
                        <tr key={m.id} className="border-b border-border align-middle">
                          <td className="py-1.5 pr-2 font-semibold">{personnelLabel(m)}</td>
                          <td>
                            <select
                              className="h-9 rounded-sm border border-input bg-background px-2"
                              aria-label={`Zástupca vedúceho ${personnelLabel(m)}`}
                              value={current}
                              disabled={busy}
                              onChange={(e) => void changeDeputy(m.id, e.target.value || null)}
                            >
                              <option value="">— žiadny —</option>
                              {people
                                .filter(
                                  (x) =>
                                    x.id !== m.id && (!inactive?.has(x.id) || x.id === current),
                                )
                                .map((x) => (
                                  <option key={x.id} value={x.id}>
                                    {personnelLabel(x)}
                                    {inactive?.has(x.id) ? " (neaktívny)" : ""}
                                  </option>
                                ))}
                            </select>
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            )}
          </div>

          <div className="space-y-2">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <h3 className="text-sm font-bold uppercase tracking-widest">
                Záložné rozhodnutia a vlastné žiadosti
              </h3>
              <select
                className="h-9 rounded-sm border border-input bg-background px-2 text-sm"
                aria-label="Obdobie záložných rozhodnutí"
                value={period}
                onChange={(e) => setPeriod(e.target.value === "previous" ? "previous" : "this")}
              >
                <option value="this">Tento mesiac</option>
                <option value="previous">Minulý mesiac</option>
              </select>
            </div>
            <p className="text-sm text-muted-foreground">
              Rozhodnutia, ktoré správca urobil ako záloha namiesto vedúceho alebo zástupcu, a
              vlastné žiadosti, ktoré si vybavil zástupca vedúceho, čo neeviduje dochádzku. Hodí sa
              prejsť ich pred mesačným prenosom do HR Accessu. Zoznam má len identifikátory
              zamestnancov (osobné čísla), nie dôvody.
            </p>
            {exceptions.kind === "loading" && <p role="status">Načítavam…</p>}
            {exceptions.kind === "error" && (
              <p role="alert" className="text-sm font-semibold text-destructive">
                {exceptions.text}
              </p>
            )}
            {exceptions.kind === "ready" && exceptions.rows.length === 0 && (
              <p className="text-sm">Žiadne také rozhodnutia v tomto období.</p>
            )}
            {exceptions.kind === "ready" && exceptions.rows.length > 0 && (
              <div className="overflow-x-auto">
                <table className="w-full text-sm">
                  <thead>
                    <tr className="border-b-2 border-foreground text-left text-xs uppercase">
                      <th className="py-1">Kedy</th>
                      <th>Čo</th>
                      <th>Zamestnanec</th>
                      <th>Rozhodol</th>
                      <th>Ako</th>
                    </tr>
                  </thead>
                  <tbody>
                    {exceptions.rows.map((r, i) => (
                      <tr key={`${r.at}-${i}`} className="border-b border-border">
                        <td className="num py-1.5 pr-2">{when(r.at)}</td>
                        <td className="pr-2">{describeExceptionKind(r.kind)}</td>
                        <td className="num pr-2">{label(r.employeeId)}</td>
                        <td className="num pr-2">{label(r.actorId)}</td>
                        <td>{describeBasis(r.basis)}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </div>
        </>
      )}

      <AlertDialog
        open={confirming !== null}
        onOpenChange={(open) => {
          if (!open && !busy) setConfirming(null);
        }}
      >
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>
              {confirming === "on" ? "Zapnúť prísne schvaľovanie?" : "Vypnúť prísne schvaľovanie?"}
            </AlertDialogTitle>
            <AlertDialogDescription asChild>
              <div className="space-y-2 text-sm">
                {confirming === "on" && s && (
                  <>
                    <p>Po zapnutí platí:</p>
                    <ul className="list-disc pl-5">
                      <li>nikto neschvaľuje vlastnú žiadosť, ani správca;</li>
                      <li>
                        správca smie rozhodnúť len ako záloha, keď vedúci ani zástupca nemajú
                        schválené zariadenie ani aktívnu kartu;
                      </li>
                      <li>každé záložné rozhodnutie sa zapíše a vypíše sa v zozname nižšie.</li>
                    </ul>
                    {s.withoutManager > 0 && (
                      <p className="font-semibold">
                        {s.withoutManager}{" "}
                        {plural(
                          s.withoutManager,
                          "zamestnanec nemá",
                          "zamestnanci nemajú",
                          "zamestnancov nemá",
                        )}{" "}
                        vedúceho: ich žiadosti bude môcť schváliť len správca ako záloha.
                      </p>
                    )}
                    {s.managersWithoutDeputy > 0 && (
                      <p>
                        {s.managersWithoutDeputy}{" "}
                        {plural(
                          s.managersWithoutDeputy,
                          "vedúci nemá",
                          "vedúci nemajú",
                          "vedúcich nemá",
                        )}{" "}
                        zástupcu.
                      </p>
                    )}
                    {s.pendingCorrections + s.pendingVoids > 0 && (
                      <p>
                        Čakajúce žiadosti ({s.pendingCorrections + s.pendingVoids}) ostanú čakať a
                        rozhodne sa o nich už podľa nových pravidiel.
                      </p>
                    )}
                  </>
                )}
                {confirming === "off" && (
                  <p>
                    Po vypnutí sa schvaľuje ako doteraz: vedúci, jeho zástupca a správca, správca aj
                    vlastnú žiadosť. Zástupcovia ostávajú nastavení.
                  </p>
                )}
                {dialogFailure && (
                  <p role="alert" className="font-semibold text-destructive">
                    {dialogFailure}
                  </p>
                )}
              </div>
            </AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <Button
              type="button"
              variant="outline"
              disabled={busy}
              onClick={() => setConfirming(null)}
            >
              Zrušiť
            </Button>
            <Button
              type="button"
              disabled={busy}
              onClick={() => void confirmStrict(confirming === "on")}
            >
              {dialogFailure ? "Skúsiť znova: " : ""}
              {confirming === "on" ? "Zapnúť" : "Vypnúť"}
            </Button>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </section>
  );
}
