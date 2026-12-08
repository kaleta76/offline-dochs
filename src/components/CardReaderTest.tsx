import { useCallback, useEffect, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import {
  BRIDGE_DEFAULT_PORT,
  BRIDGE_ENABLED_KEY,
  BRIDGE_PORT_KEY,
  CardReaderClient,
  bridgeUrl,
  formatUid,
  initialSnapshot,
  parsePort,
  type ReaderSnapshot,
} from "@/lib/card-reader";

const box = "rounded-sm border-2 border-foreground bg-card p-4";

const CONNECTION_LABEL: Record<ReaderSnapshot["connection"], string> = {
  off: "Nepripojené",
  connecting: "Pripájam…",
  connected: "Pripojené k mostu",
  lost: "Most neodpovedá, skúšam znova…",
};

const read = (key: string): string | null => {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
};
const write = (key: string, value: string | null) => {
  try {
    if (value === null) localStorage.removeItem(key);
    else localStorage.setItem(key, value);
  } catch {
    /* súkromný režim: len sa nezapamätá */
  }
};

/** Prehliadač pri prvom spojení na vlastný počítač pýta povolenie; po povolení sa dá pripájať aj bez kliknutia. */
async function loopbackAlreadyAllowed(): Promise<boolean> {
  try {
    const status = await navigator.permissions.query({
      name: "loopback-network" as PermissionName,
    });
    return status.state === "granted";
  } catch {
    return false;
  }
}

/**
 * Skúška čítačky bezkontaktných kariet (NFC). Ukáže, že lokálny most (tools/citacka/citacka-most.ps1) beží, ktorú čítačku vidí
 * a aké číslo (UID) má priložená karta. Nič neukladá, neodosiela ani nerazí a kartu neviaže na zamestnanca.
 * Podrobnosti: docs/CITACKA-KARIET.md, protokol a overenie správ: src/lib/card-reader.ts.
 */
export function CardReaderTest() {
  const [snapshot, setSnapshot] = useState<ReaderSnapshot>(initialSnapshot);
  const [portText, setPortText] = useState(
    () => read(BRIDGE_PORT_KEY) ?? String(BRIDGE_DEFAULT_PORT),
  );
  const [portError, setPortError] = useState<string | null>(null);
  const clientRef = useRef<CardReaderClient | null>(null);

  const start = useCallback((port: number) => {
    clientRef.current?.disconnect();
    const client = new CardReaderClient({ port, onChange: setSnapshot });
    clientRef.current = client;
    client.connect();
  }, []);

  const stop = useCallback(() => {
    clientRef.current?.disconnect();
    clientRef.current = null;
  }, []);

  // Po obnovení stránky sa pripojí samo, ale len ak to používateľ zapol a prehliadač už spojenie povolil
  // (inak by sa povolenie vypýtalo bez kliknutia).
  useEffect(() => {
    let cancelled = false;
    const port = parsePort(read(BRIDGE_PORT_KEY) ?? BRIDGE_DEFAULT_PORT);
    if (read(BRIDGE_ENABLED_KEY) === "1" && port !== null) {
      void loopbackAlreadyAllowed().then((ok) => {
        if (ok && !cancelled) start(port);
      });
    }
    return () => {
      cancelled = true;
      stop();
    };
  }, [start, stop]);

  const connect = () => {
    const port = parsePort(portText);
    if (port === null) {
      setPortError("Port musí byť číslo od 1024 do 65535.");
      return;
    }
    setPortError(null);
    write(BRIDGE_PORT_KEY, String(port));
    write(BRIDGE_ENABLED_KEY, "1");
    start(port);
  };

  const disconnect = () => {
    write(BRIDGE_ENABLED_KEY, null);
    stop();
  };

  const active = snapshot.connection !== "off";
  const [card] = snapshot.cards;

  return (
    <section className={box} aria-labelledby="card-reader-title">
      <h2 id="card-reader-title" className="mb-2 text-sm font-black uppercase tracking-wide">
        Čítačka kariet (skúška)
      </h2>
      <p className="mb-3 max-w-3xl text-xs text-muted-foreground">
        Ukáže číslo karty (UID) z čítačky NFC pripojenej k tomuto počítaču. Nič sa neukladá,
        neodosiela ani nerazí a karta sa so zamestnancom nespája. Číslo karty nie je tajné, preto
        samo nikdy nebude dokazovať, kto je kto.
      </p>

      <div className="flex flex-wrap items-end gap-3">
        <label className="text-xs font-bold">
          Port mosta
          <input
            className="mt-1 block h-9 w-24 rounded-sm border border-input bg-background px-2 num"
            inputMode="numeric"
            value={portText}
            disabled={active}
            onChange={(e) => setPortText(e.target.value)}
            aria-label="Port mosta"
          />
        </label>
        {active ? (
          <Button variant="outline" onClick={disconnect}>
            Odpojiť
          </Button>
        ) : (
          <Button onClick={connect}>Pripojiť k mostu</Button>
        )}
        <span role="status" className="text-sm font-bold">
          {CONNECTION_LABEL[snapshot.connection]}
          {snapshot.bridgeVersion ? ` (verzia ${snapshot.bridgeVersion})` : ""}
        </span>
      </div>
      {portError && (
        <p role="alert" className="mt-2 text-xs font-bold text-destructive">
          {portError}
        </p>
      )}

      {snapshot.connection === "lost" && (
        <p className="mt-3 max-w-3xl text-xs">
          Na tomto počítači musí bežať most: spustite{" "}
          <span className="num font-bold">tools\citacka\citacka-most.ps1</span> (návod v{" "}
          <span className="num">docs/CITACKA-KARIET.md</span>). Ak prehliadač pri prvom pripojení
          spýta povolenie na prístup k zariadeniam v lokálnej sieti, povoľte ho; spojenie ide len na
          tento počítač ({bridgeUrl(parsePort(portText) ?? BRIDGE_DEFAULT_PORT)}).
        </p>
      )}

      {snapshot.connection === "connected" && (
        <div className="mt-4 space-y-3">
          <div className="text-sm">
            <span className="font-bold">Čítačky: </span>
            {snapshot.readers.length > 0
              ? snapshot.readers.join(", ")
              : "žiadna (pripojte čítačku k počítaču)"}
          </div>
          {snapshot.bridgeError && (
            <p role="alert" className="text-sm font-bold text-destructive">
              Most hlási: {snapshot.bridgeError}
            </p>
          )}
          <div className="rounded-sm border border-foreground p-3">
            <div className="text-xs font-bold uppercase text-muted-foreground">
              {snapshot.cardPresent ? "Karta je priložená" : "Priložte kartu"}
            </div>
            <div data-testid="card-uid" className="num mt-1 text-2xl font-black">
              {card ? formatUid(card.uid) : "—"}
            </div>
            {card && (
              <div className="mt-1 text-xs text-muted-foreground">
                {new Date(card.at).toLocaleTimeString("sk-SK")}
                {card.reader ? ` · ${card.reader}` : ""}
                {card.atr ? ` · ATR ${card.atr}` : ""}
              </div>
            )}
          </div>
          {snapshot.cards.length > 1 && (
            <ul className="text-xs" aria-label="Predchádzajúce karty">
              {snapshot.cards.slice(1).map((c) => (
                <li key={`${c.at}-${c.uid}`} className="num">
                  {new Date(c.at).toLocaleTimeString("sk-SK")} · {formatUid(c.uid)}
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
    </section>
  );
}
