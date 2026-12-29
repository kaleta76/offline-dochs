import { useRef, useState } from "react";
import { Keypad } from "@/components/KioskPin";
import { Button } from "@/components/ui/button";
import {
  SERVICE_PIN_RE,
  callKioskService,
  type KioskServiceStatus,
  type ServiceAction,
} from "@/lib/kiosk-service";
import { useKioskIdle } from "@/lib/use-kiosk-idle";

export const SERVICE_HOLD_MS = 5_000;
const IDLE_MS = 60_000;

/** Nadpis kiosku: podržanie na 5 sekúnd otvorí servisnú obrazovku. Bez náznaku pre zamestnancov. */
export function ServiceTitle({ onOpen }: { onOpen: () => void }) {
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const stop = () => {
    if (timer.current) clearTimeout(timer.current);
    timer.current = null;
  };
  return (
    <h1
      className="touch-none select-none text-2xl font-black uppercase tracking-wide"
      onPointerDown={() => {
        stop();
        timer.current = setTimeout(onOpen, SERVICE_HOLD_MS);
      }}
      onPointerUp={stop}
      onPointerLeave={stop}
      onPointerCancel={stop}
      onContextMenu={(e) => e.preventDefault()}
    >
      Dochádzka
    </h1>
  );
}

const yesNo = (v: boolean | null): string => (v === null ? "nezistené" : v ? "áno" : "nie");
const uptime = (min: number | null): string =>
  min === null ? "nezistené" : `${Math.floor(min / 60)} h ${min % 60} min`;

/** Servisná obrazovka: servisný PIN, stav kiosku, načítanie stránky a reštart. Fronty ani spárovania sa nedotýka. */
export function KioskService({
  pending,
  serverReachable,
  onClose,
  reload = () => window.location.reload(),
}: {
  pending: number;
  serverReachable: boolean | null;
  onClose: () => void;
  reload?: () => void;
}) {
  const [pin, setPin] = useState("");
  const [status, setStatus] = useState<KioskServiceStatus | null>(null);
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [missing, setMissing] = useState(false);
  const [message, setMessage] = useState<string | null>(null);
  const [confirm, setConfirm] = useState<"okno" | "pocitac" | null>(null);
  useKioskIdle({ onExit: onClose, idleMs: IDLE_MS, resultMs: IDLE_MS, busy, showingResult: false });

  const run = async (action: ServiceAction) => {
    setBusy(true);
    setMessage(null);
    setConfirm(null);
    const reply = await callKioskService(pin, action);
    setBusy(false);
    if (reply.kind === "ok") {
      if (action === "stav") {
        setStatus(reply.status);
        setOpen(true);
      } else
        setMessage(action === "okno" ? "Okno kiosku sa reštartuje…" : "Počítač sa reštartuje…");
      return;
    }
    if (reply.kind === "unavailable") {
      setMissing(true);
      setMessage(
        "Servisná služba na tomto kiosku nie je alebo neodpovedá. Reštart urobte vypínačom.",
      );
      return;
    }
    setPin("");
    setOpen(false);
    setMessage(
      reply.kind === "bad_pin"
        ? "Nesprávny servisný PIN."
        : reply.kind === "locked"
          ? `Priveľa chýb. Servisný PIN je zamknutý ešte ${reply.minutes} min.`
          : "Servisný PIN sa nepodarilo overiť.",
    );
  };

  return (
    <div
      role="dialog"
      aria-label="Servis kiosku"
      className="fixed inset-0 z-50 flex flex-col items-center justify-center gap-5 overflow-y-auto bg-background p-6 text-center"
    >
      <p className="text-3xl font-black">Servis kiosku</p>
      {!open && !missing && (
        <>
          <p className="text-lg text-muted-foreground">Zadajte servisný PIN.</p>
          <div aria-label="Zadané číslice" className="num h-10 text-4xl font-black">
            {"•".repeat(pin.length)}
          </div>
          <Keypad
            onDigit={(d) => setPin((p) => (p.length < 12 ? p + d : p))}
            onBackspace={() => setPin((p) => p.slice(0, -1))}
            onOk={() => void run("stav")}
            okDisabled={!SERVICE_PIN_RE.test(pin)}
            disabled={busy}
          />
        </>
      )}
      {open && (
        <>
          <dl
            className="grid grid-cols-2 gap-x-6 gap-y-1 text-left text-lg"
            data-testid="service-status"
          >
            <dt>Čaká na odoslanie</dt>
            <dd className="num font-bold">{pending}</dd>
            <dt>Server odpovedá</dt>
            <dd className="font-bold">{yesNo(serverReachable)}</dd>
            <dt>Siete</dt>
            <dd className="num font-bold">{status?.networks.join(", ") || "žiadna"}</dd>
            <dt>Internet cez</dt>
            <dd className="num font-bold">{status?.defaultVia ?? "žiadna"}</dd>
            <dt>Čas zosúladený</dt>
            <dd className="font-bold">{yesNo(status?.clockSynced ?? null)}</dd>
            <dt>Voľný disk</dt>
            <dd className="num font-bold">
              {status?.diskFreePct == null ? "nezistené" : `${status.diskFreePct} %`}
            </dd>
            <dt>Počítač beží</dt>
            <dd className="num font-bold">{uptime(status?.uptimeMin ?? null)}</dd>
          </dl>
          {confirm ? (
            <div className="flex flex-wrap items-center justify-center gap-3">
              <span className="text-lg font-bold">
                {confirm === "okno" ? "Reštartovať okno kiosku?" : "Reštartovať celý počítač?"}
              </span>
              <Button className="h-16 text-xl" disabled={busy} onClick={() => void run(confirm)}>
                Áno, reštartovať
              </Button>
              <Button
                variant="outline"
                className="h-16 text-xl"
                disabled={busy}
                onClick={() => setConfirm(null)}
              >
                Nie
              </Button>
            </div>
          ) : (
            <div className="flex flex-wrap justify-center gap-3">
              <Button className="h-16 text-xl" disabled={busy} onClick={reload}>
                Načítať znova
              </Button>
              <Button className="h-16 text-xl" disabled={busy} onClick={() => setConfirm("okno")}>
                Reštartovať okno
              </Button>
              <Button
                className="h-16 text-xl"
                disabled={busy}
                onClick={() => setConfirm("pocitac")}
              >
                Reštartovať počítač
              </Button>
            </div>
          )}
          <p className="text-base text-muted-foreground">
            Čakajúce razenia ostávajú uložené v kiosku.
          </p>
        </>
      )}
      {message && (
        <p role="alert" className="text-xl font-bold">
          {message}
        </p>
      )}
      {missing && (
        <Button className="h-16 text-xl" onClick={reload}>
          Načítať znova
        </Button>
      )}
      <Button variant="outline" className="h-14 text-lg" onClick={onClose}>
        Zavrieť
      </Button>
    </div>
  );
}
