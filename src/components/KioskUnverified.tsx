import { useEffect, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import {
  kioskUnverifiedAct,
  type KioskIdentity,
  type KioskRpc,
  type KioskUnverifiedActResult,
  type KioskUnverifiedItem,
} from "@/lib/kiosk-api";
import { MSG_UNVERIFIED, UNVERIFIED_IDLE_MS, whenText } from "@/lib/kiosk-unverified";
import { DEFAULT_TERMINAL_ACTIONS } from "@/lib/terminal-actions";

/**
 * Nepotvrdené razenia (migrácia 0028): PIN zadaný na kiosku bez siete server dodatočne neprijal (zlý PIN, zlé číslo alebo
 * nepovolené razenie). Server nepovie prečo; zamestnanec po prihlásení uvidí len čas a druh razenia a môže:
 *   * požiadať o doplnenie: vznikne žiadosť o opravu, ktorú schváli vedúci (nič sa nezapíše samo),
 *   * zahodiť ho („nebolo moje“): napríklad keď niekto skúšal cudzie číslo.
 * Zoznam sa zobrazuje len po preukázaní karty alebo PIN-om (server to overuje pri každom volaní).
 */

const MSG_NET = "Spojenie so serverom zlyhalo. Skúste znova.";

/** Bez konfigurácie z Accessu: názov z pevného menu, inak samotný kód. */
const actionLabel = (code: string, dir: string) =>
  DEFAULT_TERMINAL_ACTIONS.find((a) => a.code === code && a.dir === dir)?.label ?? code;

interface Props {
  deviceKey: string;
  identity: KioskIdentity;
  sapId: string;
  items: KioskUnverifiedItem[];
  /** Návrat na obrazovku zamestnanca so zostávajúcimi položkami. */
  onBack: (remaining: KioskUnverifiedItem[]) => void;
  onExit: () => void;
  rpc?: KioskRpc;
  /** Názov razenia (z konfigurácie z Accessu); bez neho názov z pevného menu, inak kód. */
  labelFor?: (code: string, direction: string) => string;
}

export function KioskUnverified({
  deviceKey,
  identity,
  sapId,
  items,
  onBack,
  onExit,
  rpc,
  labelFor = actionLabel,
}: Props) {
  const [list, setList] = useState(items);
  const [busy, setBusy] = useState(false);
  const [confirmId, setConfirmId] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const mounted = useRef(true);
  useEffect(() => {
    mounted.current = true;
    return () => {
      mounted.current = false;
    };
  }, []);
  const exitRef = useRef(onExit);
  useEffect(() => {
    exitRef.current = onExit;
  }, [onExit]);

  const [touched, setTouched] = useState(0);
  useEffect(() => {
    if (busy) return;
    const t = setTimeout(() => exitRef.current(), UNVERIFIED_IDLE_MS);
    return () => clearTimeout(t);
  }, [touched, busy]);

  async function act(item: KioskUnverifiedItem, action: "request" | "dismiss") {
    if (busy) return;
    setBusy(true);
    setNotice(null);
    setConfirmId(null);
    try {
      const res = await kioskUnverifiedAct(deviceKey, identity, item.id, action, rpc);
      if (!mounted.current) return;
      if (!res.ok) {
        setNotice(MSG_NET);
        return;
      }
      const r = res.value;
      // Položka zmizne zo zoznamu aj vtedy, keď už bola vybavená (duplicate) alebo už neexistuje (not_found).
      if (r === "ok" || r === "duplicate" || r === "not_found")
        setList((l) => l.filter((x) => x.id !== item.id));
      setNotice(
        r === "ok"
          ? action === "request"
            ? "Žiadosť je odoslaná. Doplnenie schváli vedúci."
            : "Zahodené."
          : MSG_UNVERIFIED[r],
      );
    } finally {
      if (mounted.current) {
        setBusy(false);
        setTouched((n) => n + 1);
      }
    }
  }

  return (
    <div className="w-full max-w-3xl space-y-4" data-testid="unverified" data-count={list.length}>
      <p className="text-3xl font-black">Nepotvrdené razenia</p>
      <p className="text-base text-muted-foreground">
        Osobné číslo <span className="num font-bold">{sapId}</span>. Tieto razenia zadané bez
        spojenia server neprijal. Ak sú vaše, požiadajte o doplnenie: schváli ich vedúci.
      </p>
      {notice && (
        <p role="status" className="text-lg font-bold" data-testid="unverified-notice">
          {notice}
        </p>
      )}
      {list.length === 0 ? (
        <p className="text-xl font-semibold" data-testid="unverified-empty">
          Nemáte žiadne nepotvrdené razenia.
        </p>
      ) : (
        <ul className="space-y-3">
          {list.map((item) => (
            <li
              key={item.id}
              className="space-y-2 border-2 border-foreground p-3 text-left"
              data-testid="unverified-item"
            >
              <div className="text-2xl font-black">
                {labelFor(item.code, item.direction)}{" "}
                <span className="num">{whenText(item.clientTime)}</span>
              </div>
              {confirmId === item.id ? (
                <div className="flex flex-wrap items-center gap-3">
                  <span className="text-base font-bold">Naozaj zahodiť?</span>
                  <Button disabled={busy} onClick={() => void act(item, "dismiss")}>
                    Áno, zahodiť
                  </Button>
                  <Button variant="outline" disabled={busy} onClick={() => setConfirmId(null)}>
                    Nie
                  </Button>
                </div>
              ) : (
                <div className="flex flex-wrap items-center gap-3">
                  {item.canRequest ? (
                    <Button size="lg" disabled={busy} onClick={() => void act(item, "request")}>
                      Požiadať o doplnenie
                    </Button>
                  ) : (
                    <span className="text-base text-muted-foreground">
                      Doplniť sa nedá (staré razenie alebo uzavretý mesiac). Obráťte sa na správcu.
                    </span>
                  )}
                  <Button
                    variant="outline"
                    disabled={busy}
                    onClick={() => {
                      setConfirmId(item.id);
                      setTouched((n) => n + 1);
                    }}
                  >
                    Nebolo moje (zahodiť)
                  </Button>
                </div>
              )}
            </li>
          ))}
        </ul>
      )}
      <div className="flex flex-wrap justify-center gap-3">
        <Button size="lg" variant="outline" disabled={busy} onClick={() => onBack(list)}>
          Späť
        </Button>
        <Button variant="ghost" disabled={busy} onClick={onExit}>
          Hotovo
        </Button>
      </div>
    </div>
  );
}
