import { useEffect, useMemo, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import {
  kioskFunctionMissing,
  kioskVoidRequest,
  type KioskIdentity,
  type KioskRpc,
  type KioskVoidResult,
} from "@/lib/kiosk-api";
import {
  KIOSK_MONTH_IDLE_MS,
  KIOSK_REQUEST_RESULT_MS,
  MSG_MONTH_MISSING,
  MSG_NET,
  MSG_VOID,
  VOID_REASONS,
  VOID_SUCCESS,
} from "@/lib/kiosk-month";
import { useKioskIdle } from "@/lib/use-kiosk-idle";

/**
 * Zneplatnenie vlastného razenia z kiosku (migrácia 0031): zamestnanec v Môj mesiac vyberie razenie (napr. dvojité), dôvod zo zoznamu
 * a odošle žiadosť. Razenie ostane zapísané a počíta sa, kým žiadosť neschváli vedúci. Server pustí len vlastné razenie, najviac
 * 14 dní staré a mimo uzavretého mesiaca.
 */

interface Props {
  deviceKey: string;
  identity: KioskIdentity;
  sapId: string;
  punch: { id: number; label: string; time: Date };
  onBack: () => void;
  onDone: () => void;
  onExit: () => void;
  rpc?: KioskRpc | undefined;
  now?: (() => Date) | undefined;
}

const pad = (n: number) => String(n).padStart(2, "0");

export function KioskVoid({
  deviceKey,
  identity,
  sapId,
  punch,
  onBack,
  onDone,
  onExit,
  rpc,
  now,
}: Props) {
  const clock = useMemo(() => now ?? (() => new Date()), [now]);
  const [reason, setReason] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const [result, setResult] = useState<KioskVoidResult | null>(null);

  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);
  const { touch } = useKioskIdle({
    onExit,
    idleMs: KIOSK_MONTH_IDLE_MS,
    resultMs: KIOSK_REQUEST_RESULT_MS,
    busy,
    showingResult: result !== null,
  });

  const t = clock();
  const sameDay =
    punch.time.getFullYear() === t.getFullYear() &&
    punch.time.getMonth() === t.getMonth() &&
    punch.time.getDate() === t.getDate();
  const when = `${sameDay ? "dnes" : `${punch.time.getDate()}.${punch.time.getMonth() + 1}.`} o ${pad(punch.time.getHours())}:${pad(punch.time.getMinutes())}`;

  async function send() {
    if (busy || !reason) return;
    setBusy(true);
    setNotice(null);
    try {
      const res = await kioskVoidRequest(deviceKey, identity, punch.id, reason, rpc);
      if (!mounted.current) return;
      if (!res.ok) {
        setNotice(kioskFunctionMissing(res.error) ? MSG_MONTH_MISSING : MSG_NET);
        return;
      }
      setResult(res.value);
    } finally {
      if (mounted.current) {
        setBusy(false);
        touch();
      }
    }
  }

  if (result) {
    const success = VOID_SUCCESS.has(result);
    return (
      <div className="w-full max-w-2xl space-y-5" data-testid="void" data-state="result">
        <p
          role="status"
          className={`text-3xl font-black ${success ? "" : "text-destructive"}`}
          data-testid="void-result"
        >
          {MSG_VOID[result]}
        </p>
        <div className="flex flex-wrap justify-center gap-3">
          <Button size="lg" variant="outline" onClick={onDone}>
            Môj mesiac
          </Button>
          <Button size="lg" onClick={onExit}>
            Hotovo
          </Button>
        </div>
      </div>
    );
  }

  return (
    <div
      className="w-full max-w-3xl space-y-4"
      data-testid="void"
      data-state={reason ? "confirm" : "reason"}
    >
      <p className="text-3xl font-black">Zneplatniť razenie</p>
      <p className="text-base text-muted-foreground">
        Osobné číslo <span className="num font-bold">{sapId}</span>. Razenie ostane zapísané a
        počíta sa, kým žiadosť neschváli vedúci.
      </p>
      <p className="text-2xl font-bold" data-testid="void-summary">
        {punch.label}, {when}
      </p>
      {notice && (
        <p role="alert" className="text-lg font-bold text-destructive" data-testid="void-notice">
          {notice}
        </p>
      )}

      {!reason && (
        <>
          <p className="text-2xl font-bold">Dôvod</p>
          <div className="grid gap-3 sm:grid-cols-2">
            {VOID_REASONS.map((r) => (
              <Button
                key={r}
                variant="outline"
                className="h-auto min-h-20 whitespace-normal text-xl font-bold"
                onClick={() => {
                  setReason(r);
                  setNotice(null);
                  touch();
                }}
              >
                {r}
              </Button>
            ))}
          </div>
        </>
      )}

      {reason && (
        <>
          <p className="text-lg">Dôvod: {reason}</p>
          {busy && (
            <p role="status" className="text-lg font-semibold">
              Odosielam…
            </p>
          )}
          <div className="flex flex-wrap justify-center gap-3">
            <Button size="lg" disabled={busy} onClick={() => void send()}>
              Odoslať žiadosť
            </Button>
            <Button
              size="lg"
              variant="outline"
              disabled={busy}
              onClick={() => {
                setReason(null);
                setNotice(null);
                touch();
              }}
            >
              Iný dôvod
            </Button>
          </div>
        </>
      )}

      <div className="flex justify-center">
        <Button variant="outline" disabled={busy} onClick={onBack}>
          Zrušiť
        </Button>
      </div>
    </div>
  );
}
