import { useCallback, useEffect, useRef, useState, useSyncExternalStore } from "react";
import { Button } from "@/components/ui/button";
import { Keypad } from "@/components/KioskPin";
import { RejectedList } from "@/components/KioskRejected";
import {
  KIOSK_PIN_RE,
  kioskApprovalDecide,
  kioskApprovalList,
  kioskApprovalLogin,
  type KioskApprovalItem,
  type KioskApprovalResult,
  type KioskRpc,
} from "@/lib/kiosk-api";
import {
  discardParkedKioskPunch,
  getKioskQueueStatus,
  listKioskQueue,
  subscribeKioskQueue,
  type KioskQueueItem,
} from "@/lib/kiosk-queue";
import { rangeText } from "@/lib/absence";
import { isUnattendedRejected } from "@/lib/kiosk-rejected";
import { useKioskIdle } from "@/lib/use-kiosk-idle";

/**
 * Schvaľovanie žiadostí tímu na kiosku (migrácia 0037): vedúci alebo jeho zástupca priloží kartu a zadá kiosk PIN. O tom, kto smie
 * rozhodnúť, rozhoduje len databáza. PIN sa po odoslaní hneď zahodí; vstupenka (5 minút) žije len v pamäti tejto obrazovky a zanikne
 * odchodom, nečinnosťou alebo priložením inej karty.
 */

export const APPROVAL_IDLE_MS = 45_000;
const RESULT_MS = 8_000;

const MSG_NET = "Spojenie so serverom zlyhalo. Skúste to znova.";
const MSG_EXPIRED = "Prihlásenie na schvaľovanie vypršalo. Zadajte PIN znova.";
const MSG_RESULT: Record<Exclude<KioskApprovalResult, "ok" | "expired">, string> = {
  gone: "Túto žiadosť už niekto vybavil.",
  not_allowed: "Túto žiadosť nemôžete rozhodnúť.",
  closed_month: "Mesiac je uzavretý, žiadosť sa nedá schváliť.",
  failed: "Žiadosť sa nepodarilo vybaviť. Otvorte ju v aplikácii alebo sa obráťte na správcu.",
  bad_request: "Žiadosť sa nepodarilo vybaviť. Obráťte sa na správcu.",
};

const whenOf = (iso: string) =>
  new Date(iso).toLocaleString("sk-SK", {
    weekday: "short",
    day: "numeric",
    month: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });

interface Props {
  deviceKey: string;
  fp: string;
  sapId: string;
  labelFor: (code: string, direction: "IN" | "OUT") => string;
  onBack: () => void;
  onExit: () => void;
  rpc?: KioskRpc | undefined;
}

export function KioskApprovals({ deviceKey, fp, sapId, labelFor, onBack, onExit, rpc }: Props) {
  const [pin, setPin] = useState("");
  const [session, setSession] = useState<string | null>(null);
  const [items, setItems] = useState<KioskApprovalItem[] | null>(null);
  const [total, setTotal] = useState(0);
  /** Vybrané rozhodnutie čaká na potvrdenie (dotyk vedľa by inak nevratne rozhodol). */
  const [chosen, setChosen] = useState<{ item: KioskApprovalItem; approve: boolean } | null>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState<{ kind: "ok" | "error"; text: string } | null>(null);

  /** Odmietnuté razenia uložené v tomto kiosku, ktoré si nikto nevie vybaviť sám; ukážu sa až po PIN-e. */
  const queue = useSyncExternalStore(subscribeKioskQueue, getKioskQueueStatus, getKioskQueueStatus);
  const [rejected, setRejected] = useState<KioskQueueItem[]>([]);
  useEffect(() => {
    let current = true;
    void (session !== null && queue.parked > 0 ? listKioskQueue() : Promise.resolve([]))
      .then((all) => {
        if (current) setRejected(all.filter((i) => isUnattendedRejected(i)));
      })
      .catch(() => undefined);
    return () => {
      current = false;
    };
  }, [queue, session]);

  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);
  const { touch } = useKioskIdle({
    onExit,
    idleMs: APPROVAL_IDLE_MS,
    resultMs: RESULT_MS,
    busy,
    showingResult: items !== null && items.length === 0 && rejected.length === 0,
  });
  const error = (text: string) => setNotice({ kind: "error", text });

  const expire = useCallback(() => {
    setSession(null);
    setItems(null);
    setChosen(null);
    setNotice({ kind: "error", text: MSG_EXPIRED });
  }, []);

  const load = async (s: string) => {
    const res = await kioskApprovalList(deviceKey, fp, s, rpc);
    if (!mounted.current) return;
    if (!res.ok) return error(MSG_NET);
    if (res.value.result === "expired") return expire();
    setItems(res.value.items);
    setTotal(res.value.total);
  };

  const run = async (work: () => Promise<void>) => {
    if (busy) return;
    setBusy(true);
    setNotice(null);
    try {
      await work();
    } finally {
      if (mounted.current) {
        setBusy(false);
        touch();
      }
    }
  };

  const login = () =>
    run(async () => {
      const sent = pin;
      setPin("");
      const res = await kioskApprovalLogin(deviceKey, fp, sent, rpc);
      if (!mounted.current) return;
      if (!res.ok) return error(MSG_NET);
      const r = res.value;
      if (r.result === "ok") {
        setSession(r.session);
        await load(r.session);
      } else if (r.result === "no_pin") {
        error("Nemáte nastavený kiosk PIN. Najprv si ho nastavte.");
      } else if (r.result === "bad_pin") {
        error("PIN nesedí alebo je dočasne zablokovaný.");
      } else {
        error("Na schvaľovanie nemáte oprávnenie.");
      }
    });

  const decide = () =>
    run(async () => {
      if (!chosen || !session) return;
      const { item, approve } = chosen;
      const res = await kioskApprovalDecide(deviceKey, fp, session, item, approve, rpc);
      if (!mounted.current) return;
      setChosen(null);
      if (!res.ok) {
        // Nevieme, či server rozhodol: zoznam sa načíta znova a ukáže skutočný stav.
        await load(session);
        if (mounted.current) error("Spojenie zlyhalo. Skontrolujte, či žiadosť ešte čaká.");
        return;
      }
      if (res.value === "expired") return expire();
      await load(session);
      if (!mounted.current) return;
      if (res.value === "ok")
        setNotice({
          kind: "ok",
          text:
            item.kind === "absence_ack"
              ? "Neprítomnosť je vzatá na vedomie."
              : approve
                ? "Žiadosť je schválená."
                : "Žiadosť je zamietnutá.",
        });
      else error(MSG_RESULT[res.value]);
    });

  const discard = (item: KioskQueueItem) =>
    run(async () => {
      try {
        await discardParkedKioskPunch(item.client_uuid);
        if (mounted.current) setNotice({ kind: "ok", text: "Odmietnuté razenie je zahodené." });
      } catch {
        if (mounted.current) error("Zmenu sa nepodarilo uložiť v kiosku. Skúste znova.");
      }
    });

  const nameOf = (i: KioskApprovalItem) =>
    i.kind === "void"
      ? `Zneplatniť razenie: ${labelFor(i.code, i.direction)}`
      : i.kind === "correction"
        ? `Doplniť razenie: ${labelFor(i.code, i.direction)}`
        : i.kind === "absence_cancel"
          ? `Zrušiť schválenú neprítomnosť: ${labelFor(i.code, i.direction)}`
          : i.kind === "absence_ack"
            ? `Na vedomie: ${labelFor(i.code, i.direction)}`
            : `Neprítomnosť: ${labelFor(i.code, i.direction)}`;
  const whenItem = (i: KioskApprovalItem) => (i.days ? rangeText(i.days) : whenOf(i.atTime));

  const noticeLine = notice && (
    <p
      role={notice.kind === "ok" ? "status" : "alert"}
      data-testid="approval-notice"
      className={`text-xl font-bold ${notice.kind === "ok" ? "" : "text-destructive"}`}
    >
      {notice.text}
    </p>
  );

  if (session === null) {
    return (
      <div className="w-full max-w-2xl space-y-4" data-testid="approvals" data-state="pin">
        <p className="text-3xl font-black">Schvaľovanie: zadajte PIN</p>
        <p className="text-base text-muted-foreground">
          Osobné číslo <span className="num font-bold">{sapId}</span>
        </p>
        <div
          className="num mx-auto min-h-16 max-w-sm border-2 border-foreground px-4 py-3 text-5xl font-black tracking-widest"
          data-testid="approval-pin"
          aria-label="Zadané číslice (skryté)"
        >
          {"•".repeat(pin.length) || " "}
        </div>
        {noticeLine}
        <Keypad
          disabled={busy}
          okDisabled={!KIOSK_PIN_RE.test(pin)}
          onDigit={(d) => {
            if (pin.length < 8) setPin(pin + d);
            touch();
          }}
          onBackspace={() => {
            setPin(pin.slice(0, -1));
            touch();
          }}
          onOk={() => void login()}
        />
        <Button variant="outline" disabled={busy} onClick={onBack}>
          Späť
        </Button>
      </div>
    );
  }

  if (chosen) {
    const { item, approve } = chosen;
    return (
      <div className="w-full max-w-2xl space-y-5" data-testid="approvals" data-state="confirm">
        <p className="text-3xl font-black">
          {item.kind === "absence_ack"
            ? "Vziať na vedomie?"
            : approve
              ? "Schváliť žiadosť?"
              : "Zamietnuť žiadosť?"}
        </p>
        <p className="num text-4xl font-black">{item.sapId ?? "bez čísla"}</p>
        <p className="text-2xl font-bold">
          {nameOf(item)}, {whenItem(item)}
        </p>
        {!item.days && <p className="break-words text-lg">Dôvod: {item.reason || "neuvedený"}</p>}
        <div className="flex flex-wrap justify-center gap-3">
          <Button
            size="lg"
            variant={approve ? "default" : "destructive"}
            disabled={busy}
            onClick={() => void decide()}
          >
            {item.kind === "absence_ack"
              ? "Beriem na vedomie"
              : approve
                ? "Áno, schváliť"
                : "Áno, zamietnuť"}
          </Button>
          <Button
            size="lg"
            variant="outline"
            disabled={busy}
            onClick={() => {
              setChosen(null);
              touch();
            }}
          >
            Späť na zoznam
          </Button>
        </div>
      </div>
    );
  }

  return (
    <div className="w-full max-w-4xl space-y-4" data-testid="approvals" data-state="list">
      <p className="text-3xl font-black">Žiadosti na schválenie{items ? `: ${total}` : ""}</p>
      {noticeLine}
      {busy && <p role="status">Pracujem…</p>}
      {items === null && !busy && (
        <Button onClick={() => void run(() => load(session))}>Načítať znova</Button>
      )}
      {items?.length === 0 && <p className="text-xl">Žiadna žiadosť nečaká.</p>}
      {items && items.length > 0 && (
        <ul
          className="max-h-[55vh] space-y-3 overflow-y-auto text-left"
          onScroll={touch}
          data-testid="approval-items"
        >
          {items.map((i) => (
            <li
              key={`${i.kind}-${i.id}`}
              className="flex items-center justify-between gap-4 border-2 border-foreground p-3"
            >
              <div className="min-w-0">
                <p className="text-xl font-bold">
                  <span className="num">{i.sapId ?? "bez čísla"}</span> · {whenItem(i)}
                </p>
                <p className="text-lg">{nameOf(i)}</p>
                <p className="truncate text-base text-muted-foreground">{i.reason}</p>
              </div>
              <div className="flex shrink-0 gap-2">
                <Button
                  size="lg"
                  disabled={busy}
                  onClick={() => {
                    setChosen({ item: i, approve: true });
                    setNotice(null);
                    touch();
                  }}
                >
                  {i.kind === "absence_ack" ? "Na vedomie" : "Schváliť"}
                </Button>
                {i.kind !== "absence_ack" && (
                  <Button
                    size="lg"
                    variant="outline"
                    disabled={busy}
                    onClick={() => {
                      setChosen({ item: i, approve: false });
                      setNotice(null);
                      touch();
                    }}
                  >
                    Zamietnuť
                  </Button>
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
      {items && total > items.length && (
        <p className="text-base text-muted-foreground">
          Zobrazených je prvých {items.length}. Ďalšie sa ukážu po vybavení týchto.
        </p>
      )}
      {rejected.length > 0 && (
        <div className="space-y-2" data-testid="rejected-admin">
          <p className="text-2xl font-black">
            Odmietnuté razenia v tomto kiosku: {rejected.length}
          </p>
          <p className="text-base text-muted-foreground">
            Zamestnanec si ich na kiosku nevybaví. Ak razenie v dochádzke chýba, doplňte ho v
            aplikácii a tu ho zahoďte.
          </p>
          <RejectedList
            items={rejected}
            labelFor={labelFor}
            busy={busy}
            onTouch={touch}
            onDiscard={(i) => void discard(i)}
          />
        </div>
      )}
      <Button size="lg" variant="outline" disabled={busy} onClick={onExit}>
        Hotovo
      </Button>
    </div>
  );
}
