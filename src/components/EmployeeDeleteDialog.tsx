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
import { Input } from "@/components/ui/input";
import type { KioskRpc } from "@/lib/kiosk-api";
import {
  confirmationMatches,
  deleteEmployee,
  describeDeleteError,
  describeDeletion,
  describeReason,
  loadDeleteSummary,
  type DeleteSummary,
} from "@/lib/employee-delete";

// Zmazanie účtu zamestnanca bez razení (migrácia 0029). Okno najprv načíta zhrnutie z databázy (nič nemení), potom buď vysvetlí, prečo sa účet
// zmazať nedá, alebo vyžiada napísanie osobného čísla. Mazanie je nevratné a po chybe spojenia sa samo nezopakuje.

type Phase =
  { kind: "loading" } | { kind: "error"; text: string } | { kind: "ready"; summary: DeleteSummary };

export interface EmployeeDeleteDialogProps {
  /** Účet na zmazanie, alebo null (okno je zatvorené). */
  target: { id: string; label: string } | null;
  onClose: () => void;
  /** Volá sa po úspešnom zmazaní (obnovenie zoznamov). */
  onDeleted: () => void;
  rpc?: KioskRpc;
}

export function EmployeeDeleteDialog({
  target,
  onClose,
  onDeleted,
  rpc,
}: EmployeeDeleteDialogProps) {
  const [phase, setPhase] = useState<Phase>({ kind: "loading" });
  const [typed, setTyped] = useState("");
  const [busy, setBusy] = useState(false);
  const [failure, setFailure] = useState<string | null>(null);
  const targetId = target?.id ?? null;

  useEffect(() => {
    setTyped("");
    setFailure(null);
    setBusy(false);
    if (targetId === null) return;
    let cancelled = false;
    setPhase({ kind: "loading" });
    void loadDeleteSummary(targetId, rpc).then((res) => {
      if (cancelled) return;
      setPhase(
        res.ok
          ? { kind: "ready", summary: res.value }
          : { kind: "error", text: describeDeleteError(res.error, false) },
      );
    });
    return () => {
      cancelled = true;
    };
  }, [targetId, rpc]);

  async function confirmDelete(summary: DeleteSummary) {
    if (targetId === null || busy || !confirmationMatches(summary.confirmWith, typed)) return;
    setBusy(true);
    setFailure(null);
    const res = await deleteEmployee(targetId, typed.trim(), rpc);
    setBusy(false);
    if (res.ok) {
      onDeleted();
      onClose();
      return;
    }
    setFailure(describeDeleteError(res.error, true));
  }

  const summary = phase.kind === "ready" ? phase.summary : null;
  const what = summary ? describeDeletion(summary.counts) : "";

  return (
    <AlertDialog
      open={target !== null}
      onOpenChange={(open) => {
        if (!open && !busy) onClose();
      }}
    >
      <AlertDialogContent>
        <AlertDialogHeader>
          <AlertDialogTitle>Zmazať účet {target?.label}?</AlertDialogTitle>
          <AlertDialogDescription asChild>
            <div className="space-y-2 text-sm">
              {phase.kind === "loading" && <p role="status">Kontrolujem, či sa účet dá zmazať…</p>}
              {phase.kind === "error" && (
                <p role="alert" className="font-semibold text-destructive">
                  {phase.text}
                </p>
              )}
              {summary && !summary.allowed && (
                <>
                  <p className="font-semibold">Tento účet sa zmazať nedá:</p>
                  <ul className="list-disc pl-5">
                    {summary.reasons.map((r) => (
                      <li key={r}>{describeReason(r)}</li>
                    ))}
                  </ul>
                </>
              )}
              {summary && summary.allowed && (
                <>
                  <p>
                    Natrvalo sa zmaže prihlasovací účet a osobný profil zamestnanca
                    {what ? `, vrátane: ${what}` : ""}, jeho kiosk PIN a nastavenia. Nedá sa to
                    vrátiť (len obnovou zo zálohy).
                  </p>
                  <p>
                    Zamestnanec nemá žiadne razenie, takže záznamy dochádzky sa nemenia. História
                    zmien (audit) ostáva.
                  </p>
                  <label className="block">
                    <span className="mb-1 block font-semibold">
                      Na potvrdenie napíšte osobné číslo zamestnanca
                    </span>
                    <Input
                      value={typed}
                      onChange={(e) => setTyped(e.target.value)}
                      inputMode="numeric"
                      autoComplete="off"
                      disabled={busy}
                      aria-label="Osobné číslo na potvrdenie zmazania"
                    />
                  </label>
                </>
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
          {summary && summary.allowed && !failure && (
            <Button
              type="button"
              variant="destructive"
              disabled={busy || !confirmationMatches(summary.confirmWith, typed)}
              onClick={() => void confirmDelete(summary)}
            >
              Zmazať natrvalo
            </Button>
          )}
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  );
}
