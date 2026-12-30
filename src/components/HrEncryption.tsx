import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import type { KeyFile } from "@/lib/hr-envelope";
import {
  addHrKey,
  readHrKey,
  revokeHrKey,
  serverKey,
  setEncryption,
  type Download,
  type TransferStream,
} from "@/lib/hr-transfer";

const day = (iso: string) =>
  new Date(iso).toLocaleDateString("sk-SK", { timeZone: "Europe/Bratislava" });

function save({ name, bytes }: Download) {
  const url = URL.createObjectURL(new Blob([bytes], { type: "application/octet-stream" }));
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.click();
  URL.revokeObjectURL(url);
}

/** Šifrovanie dávok s HR (kontrakt 1.11.0, migrácia 0049): výmena verejných kľúčov a zapnutie. */
export function HrEncryption({
  stream,
  organizationId,
  onChange,
}: {
  stream: TransferStream;
  organizationId: string;
  onChange: () => void;
}) {
  const own = useQuery({
    queryKey: ["hr-server-key", organizationId],
    queryFn: serverKey,
    retry: false,
    staleTime: Infinity,
  });
  const [picked, setPicked] = useState<KeyFile | null>(null);
  const [compared, setCompared] = useState(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(null);
  const active = stream.keys.filter((k) => !k.revoked_at);

  async function run(work: () => Promise<string | null>) {
    setBusy(true);
    setMessage(null);
    try {
      const text = await work();
      if (text) setMessage({ ok: true, text });
    } catch (e) {
      setMessage({ ok: false, text: e instanceof Error ? e.message : "Nepodarilo sa to." });
    } finally {
      setBusy(false);
      onChange();
    }
  }

  return (
    <details className="space-y-3 text-sm" data-testid="hr-encryption">
      <summary className="cursor-pointer font-bold">
        4. Šifrovanie: {stream.encrypted ? "zapnuté" : "vypnuté"}
      </summary>
      <p className="text-xs text-muted-foreground">
        Zašifrovanú dávku otvorí len druhá strana a zmenenú alebo podvrhnutú odmietne. Treba ho, keď
        dávky chodia cez OneDrive alebo e-mail. Kľúče sa vymenia raz.
      </p>

      <div className="space-y-1">
        <p className="font-semibold">Kľúč aplikácie pre HR Access</p>
        {own.isPending && <p role="status">Načítavam…</p>}
        {own.error && (
          <p role="alert" className="text-destructive">
            {own.error instanceof Error ? own.error.message : "Kľúč sa nepodarilo načítať."}
          </p>
        )}
        {own.data === null && (
          <p role="alert">
            Server ešte nemá kľúče. Správca servera ich vytvorí skriptom
            tools/server/aplikacia/kluce-davky.sh a reštartuje aplikáciu.
          </p>
        )}
        {own.data && (
          <>
            <p>
              Odtlačok: <strong className="num">{own.data.fingerprint}</strong>
            </p>
            <Button size="sm" variant="outline" onClick={() => own.data && save(own.data)}>
              Stiahnuť kľúč aplikácie
            </Button>
            <p className="text-xs">
              Načítajte ho v HR Accesse. Musí tam ukázať rovnaký odtlačok, porovnajte ho osobne
              alebo telefónom.
            </p>
          </>
        )}
      </div>

      <div className="space-y-2">
        <p className="font-semibold">Kľúče ľudí z HR</p>
        {active.length === 0 && <p className="text-muted-foreground">Zatiaľ žiadny.</p>}
        <ul className="divide-y divide-border">
          {active.map((k) => (
            <li key={k.sign_id} className="flex flex-wrap items-center gap-3 py-2">
              <span>
                <strong className="num">{k.fingerprint}</strong>, pridaný {day(k.added_at)}
              </span>
              <Button
                size="sm"
                variant="outline"
                disabled={busy}
                aria-label={`Zrušiť kľúč ${k.fingerprint}`}
                onClick={() =>
                  confirm(
                    `Zrušiť kľúč ${k.fingerprint}? Jeho majiteľ už neotvorí ďalšie dávky a dávky, ktoré vytvorí, sa neprijmú.`,
                  ) &&
                  void run(async () => {
                    await revokeHrKey(k.sign_id);
                    return "Kľúč je zrušený.";
                  })
                }
              >
                Zrušiť
              </Button>
            </li>
          ))}
        </ul>
        <label className="block">
          Pridať kľúč z HR Accessu (.dochsk)
          <input
            type="file"
            accept=".dochsk"
            className="mt-1 block"
            disabled={busy}
            onChange={(e) => {
              const file = e.target.files?.[0];
              e.target.value = "";
              setPicked(null);
              setCompared(false);
              if (!file) return;
              void run(async () => {
                if (file.size > 8192) throw new Error("Toto nie je súbor s kľúčom.");
                setPicked(
                  await readHrKey(new Uint8Array(await file.arrayBuffer()), organizationId),
                );
                return null;
              });
            }}
          />
        </label>
        {picked && (
          <div className="space-y-2 rounded-sm border-2 border-foreground p-3">
            <p>
              Odtlačok kľúča: <strong className="num text-lg">{picked.fingerprint}</strong>
            </p>
            <label className="flex items-start gap-2">
              <input
                type="checkbox"
                className="mt-1"
                checked={compared}
                onChange={(e) => setCompared(e.target.checked)}
              />
              <span>
                Človek z HR mi osobne alebo telefónom potvrdil, že má na obrazovke rovnaký odtlačok.
              </span>
            </label>
            <Button
              size="sm"
              disabled={busy || !compared}
              onClick={() =>
                void run(async () => {
                  await addHrKey(picked);
                  setPicked(null);
                  setCompared(false);
                  return "Kľúč je pridaný.";
                })
              }
            >
              Pridať kľúč
            </Button>
          </div>
        )}
      </div>

      {stream.encrypted ? (
        <Button
          variant="outline"
          size="sm"
          disabled={busy}
          onClick={() =>
            confirm(
              "Vypnúť šifrovanie? Dávky sa potom smú prenášať len priamo, nie cez OneDrive ani e-mail. Vypnite ho aj v HR Accesse.",
            ) &&
            void run(async () => {
              await setEncryption(false);
              return "Šifrovanie je vypnuté.";
            })
          }
        >
          Vypnúť šifrovanie
        </Button>
      ) : (
        <div className="space-y-1">
          <Button
            size="sm"
            disabled={busy || !own.data || active.length === 0}
            onClick={() =>
              confirm(
                "Zapnúť šifrovanie? Nešifrované dávky z HR sa potom neprijmú. Zapnite ho aj v HR Accesse.",
              ) &&
              void run(async () => {
                await setEncryption(true);
                return "Šifrovanie je zapnuté. Všetky ďalšie dávky sú zašifrované.";
              })
            }
          >
            Zapnúť šifrovanie
          </Button>
          <p className="text-xs">
            Dá sa zapnúť, keď má server kľúče a je pridaný aspoň jeden kľúč z HR.
          </p>
        </div>
      )}
      {message && (
        <p role={message.ok ? "status" : "alert"} className={message.ok ? "" : "text-destructive"}>
          {message.text}
        </p>
      )}
    </details>
  );
}
