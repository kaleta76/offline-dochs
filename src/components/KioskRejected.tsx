import { useEffect, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { kioskCorrectionRequest, type KioskIdentity, type KioskRpc } from "@/lib/kiosk-api";
import { MSG_CORRECTION, MSG_NET } from "@/lib/kiosk-month";
import { discardParkedKioskPunch, isPinItem, type KioskQueueItem } from "@/lib/kiosk-queue";
import { canRequestRejected, rejectionReason } from "@/lib/kiosk-rejected";
import { UNVERIFIED_IDLE_MS, whenText } from "@/lib/kiosk-unverified";
import { useKioskIdle } from "@/lib/use-kiosk-idle";

const MSG_STORAGE = "Zmenu sa nepodarilo uložiť v kiosku. Skúste znova.";
const REASON = "Razenie z kiosku, ktoré server neprijal";

interface ListProps {
  items: KioskQueueItem[];
  labelFor: (code: string, direction: "IN" | "OUT") => string;
  busy: boolean;
  onTouch: () => void;
  onDiscard: (item: KioskQueueItem) => void;
  /** Len vlastné razenia zamestnanca: žiadosť o doplnenie. Schvaľovateľ môže razenie iba zahodiť. */
  onRequest?: (item: KioskQueueItem) => void;
}

/** Zoznam odmietnutých razení; zahodenie treba vždy potvrdiť druhým dotykom. */
export function RejectedList({ items, labelFor, busy, onTouch, onDiscard, onRequest }: ListProps) {
  const [confirmId, setConfirmId] = useState<string | null>(null);
  const ask = (id: string | null) => {
    setConfirmId(id);
    onTouch();
  };
  return (
    <ul className="max-h-[55vh] space-y-3 overflow-y-auto" onScroll={onTouch}>
      {items.map((item) => (
        <li
          key={item.client_uuid}
          className="space-y-2 border-2 border-foreground p-3 text-left"
          data-testid="rejected-item"
        >
          <div className="text-2xl font-black">
            {labelFor(item.code, item.direction)}{" "}
            <span className="num">{whenText(item.client_time)}</span>
          </div>
          <p className="text-base">
            {!onRequest && (
              <>
                Osobné číslo:{" "}
                <span className="num font-bold">
                  {(!isPinItem(item) && item.sap_id) || "neznáme"}
                </span>
                {" · "}
              </>
            )}
            Dôvod: {rejectionReason(item)}
          </p>
          {confirmId === item.client_uuid ? (
            <div className="flex flex-wrap items-center gap-3">
              <span className="text-base font-bold">Naozaj zahodiť? Nedá sa to vrátiť.</span>
              <Button disabled={busy} onClick={() => onDiscard(item)}>
                Áno, zahodiť
              </Button>
              <Button variant="outline" disabled={busy} onClick={() => ask(null)}>
                Nie
              </Button>
            </div>
          ) : (
            <div className="flex flex-wrap items-center gap-3">
              {onRequest &&
                (canRequestRejected(item) ? (
                  <Button size="lg" disabled={busy} onClick={() => onRequest(item)}>
                    Požiadať o doplnenie
                  </Button>
                ) : (
                  <span className="text-base text-muted-foreground">
                    Razenie je príliš staré, doplní ho správca.
                  </span>
                ))}
              <Button variant="outline" disabled={busy} onClick={() => ask(item.client_uuid)}>
                Zahodiť
              </Button>
            </div>
          )}
        </li>
      ))}
    </ul>
  );
}

interface Props {
  deviceKey: string;
  identity: KioskIdentity;
  sapId: string;
  items: KioskQueueItem[];
  labelFor: (code: string, direction: "IN" | "OUT") => string;
  onBack: () => void;
  onExit: () => void;
  rpc?: KioskRpc | undefined;
}

/**
 * Vlastné razenia, ktoré server odmietol. Zamestnanec (prihlásený kartou, PIN-om alebo mobilom) požiada o doplnenie, ktoré schváli
 * vedúci, alebo razenie zahodí. Z kiosku zmizne až po prijatej žiadosti alebo potvrdenom zahodení.
 */
export function KioskRejected({
  deviceKey,
  identity,
  sapId,
  items,
  labelFor,
  onBack,
  onExit,
  rpc,
}: Props) {
  const [list, setList] = useState(items);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);
  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);
  const { touch } = useKioskIdle({
    onExit,
    idleMs: UNVERIFIED_IDLE_MS,
    resultMs: UNVERIFIED_IDLE_MS,
    busy,
    showingResult: false,
  });

  async function run(work: () => Promise<string>) {
    if (busy) return;
    setBusy(true);
    setNotice(null);
    let text: string;
    try {
      text = await work();
    } catch {
      text = MSG_STORAGE;
    }
    if (!mounted.current) return;
    setNotice(text);
    setBusy(false);
    touch();
  }
  const remove = async (item: KioskQueueItem) => {
    await discardParkedKioskPunch(item.client_uuid);
    if (mounted.current) setList((l) => l.filter((x) => x.client_uuid !== item.client_uuid));
  };
  const request = (item: KioskQueueItem) =>
    run(async () => {
      const res = await kioskCorrectionRequest(
        deviceKey,
        identity,
        [{ code: item.code, direction: item.direction, atTime: item.client_time }],
        REASON,
        rpc,
      );
      if (!res.ok) return MSG_NET;
      // `duplicate`: rovnaká žiadosť už čaká (napr. odpoveď na prvý pokus sa stratila).
      if (res.value === "ok" || res.value === "duplicate") await remove(item);
      return MSG_CORRECTION[res.value];
    });
  const discard = (item: KioskQueueItem) =>
    run(async () => {
      await remove(item);
      return "Zahodené.";
    });

  return (
    <div className="w-full max-w-3xl space-y-4" data-testid="rejected">
      <p className="text-3xl font-black">Odmietnuté razenia</p>
      <p className="text-base text-muted-foreground">
        Osobné číslo <span className="num font-bold">{sapId}</span>. Tieto razenia server neprijal a
        v dochádzke chýbajú. Požiadajte o doplnenie, schváli ho vedúci.
      </p>
      {notice && (
        <p role="status" className="text-lg font-bold" data-testid="rejected-notice">
          {notice}
        </p>
      )}
      {list.length === 0 ? (
        <p className="text-xl font-semibold">Nemáte žiadne odmietnuté razenia.</p>
      ) : (
        <RejectedList
          items={list}
          labelFor={labelFor}
          busy={busy}
          onTouch={touch}
          onRequest={(i) => void request(i)}
          onDiscard={(i) => void discard(i)}
        />
      )}
      <div className="flex flex-wrap justify-center gap-3">
        <Button size="lg" variant="outline" disabled={busy} onClick={onBack}>
          Späť
        </Button>
        <Button variant="ghost" disabled={busy} onClick={onExit}>
          Hotovo
        </Button>
      </div>
    </div>
  );
}
