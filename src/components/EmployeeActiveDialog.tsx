import { useEffect, useState } from "react";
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
import {
  describeActiveError,
  describeActiveReason,
  describeSideEffects,
  loadActiveSummary,
  setEmployeeActive,
  type ActiveSummary,
} from "@/lib/employee-active";

// Deaktivácia a aktivácia účtu zamestnanca (migrácia 0030). Okno najprv načíta zhrnutie z databázy (nič nemení), potom buď vysvetlí,
// prečo sa stav zmeniť nedá, alebo popíše, čo zmena urobí. Nič sa nemaže a zmena sa dá kedykoľvek vrátiť, preto stačí jedno potvrdenie.

type Phase =
  { kind: "loading" } | { kind: "error"; text: string } | { kind: "ready"; summary: ActiveSummary };

export interface EmployeeActiveDialogProps {
  /** Účet, ktorého stav sa mení, alebo null (okno je zatvorené). */
  target: { id: string; label: string } | null;
  onClose: () => void;
  /** Volá sa po úspešnej zmene (obnovenie zoznamov). */
  onChanged: () => void;
  rpc?: KioskRpc;
}

export function EmployeeActiveDialog({
  target,
  onClose,
  onChanged,
  rpc,
}: EmployeeActiveDialogProps) {
  const [phase, setPhase] = useState<Phase>({ kind: "loading" });
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const targetId = target?.id ?? null;

  useEffect(() => {
    setFailure(null);
    setBusy(false);
    if (targetId === null) return;
    let cancelled = false;
    setPhase({ kind: "loading" });
    void loadActiveSummary(targetId, rpc).then((res) => {
      if (cancelled) return;
      setPhase(
        res.ok
          ? { kind: "ready", summary: res.value }
          : { kind: "error", text: describeActiveError(res.error, false) },
      );
    });
    return () => {
      cancelled = true;
    };
  }, [targetId, rpc]);

  async function confirm(summary: ActiveSummary) {
    if (targetId === null || busy) return;
    setBusy(true);
    setFailure(null);
    // Zmena na opačný stav, ako je teraz: aktívneho deaktivuje, neaktívneho aktivuje.
    const res = await setEmployeeActive(targetId, !summary.active, rpc);
    setBusy(false);
    if (res.ok) {
      onChanged();
      onClose();
      return;
    }
    setFailure(describeActiveError(res.error, true));
  }

  const summary = phase.kind === "ready" ? phase.summary : null;
  const deactivating = summary ? summary.active : true;
  const sideEffects = summary && summary.active ? describeSideEffects(summary.counts) : [];

  return (
    <AlertDialog
      open={target !== null}
      onOpenChange={(open) => {
        if (!open && !busy) onClose();
      }}
    >
      <AlertDialogContent>
        <AlertDialogHeader>
          <AlertDialogTitle>
            {summary && !summary.active ? "Aktivovať" : "Deaktivovať"} účet {target?.label}?
          </AlertDialogTitle>
          <AlertDialogDescription asChild>
            <div className="space-y-2 text-sm">
              {phase.kind === "loading" && <p role="status">Kontrolujem stav účtu…</p>}
              {phase.kind === "error" && (
                <p role="alert" className="font-semibold text-destructive">
                  {phase.text}
                </p>
              )}
              {summary && !summary.allowed && (
                <>
                  <p className="font-semibold">Stav tohto účtu sa teraz zmeniť nedá:</p>
                  <ul className="list-disc pl-5">
                    {summary.reasons.map((r) => (
                      <li key={r}>{describeActiveReason(r)}</li>
                    ))}
                  </ul>
                </>
              )}
              {summary && summary.allowed && deactivating && (
                <>
                  <p>
                    Zamestnanec sa už nebude môcť prihlásiť do aplikácie a nebude môcť robiť nové
                    razenia (kartou, PIN-om ani z aplikácie). Razenia, opravy, uzávierky a výkazy
                    ostávajú nezmenené.
                  </p>
                  <p>
                    Razenie, ktoré kiosk zapísal pred deaktiváciou a odošle ho neskôr, sa ešte
                    prijme. Deaktivácia sa dá kedykoľvek vrátiť tlačidlom Aktivovať.
                  </p>
                  {sideEffects.length > 0 && (
                    <ul className="list-disc pl-5">
                      {sideEffects.map((t) => (
                        <li key={t}>{t}</li>
                      ))}
                    </ul>
                  )}
                </>
              )}
              {summary && summary.allowed && !deactivating && (
                <p>
                  Zamestnanec sa bude môcť znova prihlásiť a robiť razenia. Karta, PIN aj doterajšie
                  záznamy sú nezmenené.
                </p>
              )}
              {failure && (
                <p role="alert" className="font-semibold text-destructive">
                  {failure}
                </p>
              )}
            </div>
          </AlertDialogDescription>
        </AlertDialogHeader>
        <AlertDialogFooter>
          <Button type="button" variant="outline" disabled={busy} onClick={onClose}>
            {summary && summary.allowed && !failure ? "Zrušiť" : "Zavrieť"}
          </Button>
          {summary && summary.allowed && (
            <Button
              type="button"
              variant={deactivating ? "destructive" : "default"}
              disabled={busy}
              onClick={() => void confirm(summary)}
            >
              {failure ? "Skúsiť znova: " : ""}
              {deactivating ? "Deaktivovať" : "Aktivovať"}
            </Button>
          )}
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  );
}
