import { useEffect, useRef, useState, type FormEvent } from "react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { HrImportDetails } from "@/components/HrDataImport";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { describeImportResult, formatMonth, parseImportResult } from "@/lib/access-config";
import { HrEncryption } from "@/components/HrEncryption";
import { HrTransferFolder } from "@/components/HrTransferFolder";
import { BATCH_MAX_BYTES, type ParsedBatch } from "@/lib/hr-batch";
import {
  acceptBatch,
  checkBatchConfig,
  configNeedsConsent,
  confirmBatch,
  createBatch,
  createReceipt,
  downloadBatch,
  loadTransfer,
  newGeneration,
  readIncoming,
  rejectBatch,
  sealedBatch,
  setTransfer,
  type AcceptResult,
  type Download,
  type TransferBatch,
  type TransferStream,
} from "@/lib/hr-transfer";
import { exportPunches } from "@/lib/punch-export.functions";
import { exportVoids } from "@/lib/void-export.functions";

const KEY = ["hr-transfer"];
const time = (iso: string | null) =>
  iso
    ? new Date(iso).toLocaleString("sk-SK", {
        timeZone: "Europe/Bratislava",
        day: "numeric",
        month: "numeric",
        year: "numeric",
        hour: "2-digit",
        minute: "2-digit",
      })
    : "nikdy";
/** „RRRR-MM“ v Europe/Bratislava, posunuté o `back` mesiacov dozadu. */
const monthKey = (back = 0) => {
  const [y, m] = new Date()
    .toLocaleDateString("sv-SE", { timeZone: "Europe/Bratislava" })
    .split("-")
    .map(Number) as [number, number];
  return new Date(Date.UTC(y, m - 1 - back, 1)).toISOString().slice(0, 7);
};

const OUT_STATE: Record<TransferBatch["state"], string> = {
  PREPARED: "pripravená, nestiahnutá",
  SENT: "stiahnutá, čaká na potvrdenie",
  RECEIVED: "prevzatá, HR ju ešte nespracovala",
  PROCESSED: "spracovaná v HR",
  REJECTED: "HR ju odmietla",
  SUPERSEDED: "nahradená novšou",
};
const IN_STATE: Record<TransferBatch["state"], string> = {
  ...OUT_STATE,
  PROCESSED: "prijatá",
  REJECTED: "odmietnutá",
  SUPERSEDED: "nepoužitá, novšia už bola prijatá",
};
const REASON: Record<string, string> = {
  DAMAGED: "súbor sa cestou poškodil, stiahnite a preneste ho znova",
  WRONG_ORGANIZATION: "patrí inej organizácii",
  WRONG_STREAM: "patrí inej databáze HR",
  UNKNOWN_PROTOCOL: "druhá strana má staršiu verziu",
  GENERATION: "je zo starej databázy pred obnovou zo zálohy",
  DUPLICATE_SEQ: "dávka s týmto číslom už bola a mala iný obsah",
  CONTENT: "obsah sa nedal použiť",
  INTERNAL: "chyba na druhej strane",
};
const reason = (r: string | null | undefined) => (r && r !== "-" ? (REASON[r] ?? r) : "");

function save({ name, bytes }: Download) {
  const url = URL.createObjectURL(new Blob([bytes], { type: "application/octet-stream" }));
  const link = document.createElement("a");
  link.href = url;
  link.download = name;
  link.click();
  URL.revokeObjectURL(url);
}

/**
 * Prenos dávok s HR Accessom (kontrakt 1.10.0, migrácia 0047): jedna dávka namiesto jednotlivých súborov, s potvrdením na oboch stranách.
 * Je to doplnok: kým ho správca nezapne, platí doterajší export a import súborov.
 */
export function HrTransfer() {
  const qc = useQueryClient();
  const q = useQuery({ queryKey: KEY, queryFn: () => loadTransfer(), retry: false });
  const [busy, setBusy] = useState<string | null>(null);
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(null);
  const [from, setFrom] = useState(monthKey());
  // súbor z priečinka, o ktorom musí rozhodnúť správca; otvorí sa v časti 2
  const [handed, setHanded] = useState<{ file: File; n: number } | null>(null);

  async function run(text: string, work: () => Promise<string | null>) {
    setBusy(text);
    setMessage(null);
    try {
      const done = await work();
      if (done) setMessage({ ok: true, text: done });
    } catch (e) {
      setMessage({ ok: false, text: e instanceof Error ? e.message : "Prenos sa nepodaril." });
    } finally {
      setBusy(null);
      void qc.invalidateQueries({ queryKey: KEY });
    }
  }

  const refresh = () => {
    for (const key of [KEY, ["month"], ["team"], ["terminal-buttons"], ["settings-versions"]])
      void qc.invalidateQueries({ queryKey: key });
  };
  const stream = q.data?.streams.find((s) => s.stream === "HR1");
  const on = !!stream?.enabled;
  const batches = q.data?.batches ?? [];
  return (
    <section className="space-y-4 rounded-sm border-2 border-foreground bg-card p-4">
      <h2 className="text-sm font-bold uppercase tracking-widest">Prenos s HR (dávky)</h2>
      {q.isPending && <p role="status">Načítavam…</p>}
      {q.error && (
        <p className="text-sm text-muted-foreground">
          {q.error instanceof Error ? q.error.message : "Prenos sa nepodarilo načítať."}
        </p>
      )}
      {q.data && !on && (
        <div className="space-y-3 text-sm">
          <p className="text-xs text-muted-foreground">
            Dávka je jeden súbor so všetkým, čo HR ešte nemá. HR jej prevzatie potvrdí, takže viete,
            či sa nič nestratilo. Zapnite ju, až keď ju vie prijať aj HR Access. Jednotlivé súbory
            sa dajú prenášať ďalej.
          </p>
          <div className="flex flex-wrap items-center gap-3">
            <label className="inline-flex items-center gap-2">
              Posielať od mesiaca
              <Input
                type="month"
                className="num w-44"
                value={from}
                min={monthKey(36)}
                max={monthKey()}
                onChange={(e) => setFrom(e.target.value)}
              />
            </label>
            <Button
              disabled={busy !== null || !/^\d{4}-\d{2}$/.test(from)}
              onClick={() =>
                void run("Zapínam…", async () => {
                  await setTransfer(true, from);
                  return "Prenos dávok je zapnutý.";
                })
              }
            >
              Zapnúť prenos dávok
            </Button>
          </div>
        </div>
      )}

      {q.data && on && stream && (
        <>
          {stream.overdue > 0 && (
            <p
              role="alert"
              className="rounded-sm border-2 border-destructive p-3 text-sm font-semibold"
            >
              HR viac než 3 dni nepotvrdila dávky: {stream.overdue}. Overte, či ich v HR Accesse
              prijali, a zadajte kód potvrdenia, alebo dávku preneste znova. Dovtedy v HR chýbajúce
              razenia ručne nedopĺňajte.
            </p>
          )}
          {stream.restored && (
            <div
              role="alert"
              className="space-y-2 rounded-sm border-2 border-destructive p-3 text-sm"
            >
              <p className="font-semibold">
                HR pozná dávky, ktoré tento server nemá. Server bol zrejme obnovený zo zálohy.
              </p>
              <p>
                Razenia prijaté po zálohe na serveri chýbajú, v HR môžu byť. Najprv to preverte.
                Potom začne nové číslovanie a pošle sa všetko odznova; HR ho musí potvrdiť.
              </p>
              <Button
                variant="outline"
                disabled={busy !== null}
                onClick={() =>
                  confirm("Začať nové číslovanie dávok? HR bude musieť potvrdiť nový server.") &&
                  void run("Mením číslovanie…", async () => {
                    await newGeneration();
                    return "Nové číslovanie platí. Ďalšia dávka ponesie všetky mesiace.";
                  })
                }
              >
                Začať nové číslovanie
              </Button>
            </div>
          )}

          {q.data.organization_id && (
            <HrTransferFolder
              stream={stream}
              organizationId={q.data.organization_id}
              disabled={busy !== null}
              onDecide={(file) => setHanded((h) => ({ file, n: (h?.n ?? 0) + 1 }))}
              onDone={refresh}
            />
          )}

          <div className="space-y-2">
            <h3 className="text-sm font-bold">1. Dávka pre HR</h3>
            <div className="flex flex-wrap gap-3">
              <Button
                disabled={busy !== null || stream.restored}
                onClick={() =>
                  void run("Pripravujem…", async () => {
                    const file = await createBatch(
                      (ym) => exportPunches({ data: ym }),
                      (ym) => exportVoids({ data: ym }),
                      setBusy,
                      stream.encrypted,
                    );
                    save(file);
                    return `Stiahnutá dávka ${file.name}. Prijmite ju v HR Accesse a súbor potom zmažte.`;
                  })
                }
              >
                Vytvoriť a stiahnuť dávku
              </Button>
              {stream.pending_receipts > 0 && (
                <Button
                  variant="outline"
                  disabled={busy !== null}
                  onClick={() =>
                    void run("Pripravujem…", async () => {
                      const file = stream.encrypted
                        ? await sealedBatch(null)
                        : await createReceipt();
                      save(file);
                      return `Stiahnuté potvrdenie ${file.name}.`;
                    })
                  }
                >
                  Stiahnuť len potvrdenia ({stream.pending_receipts})
                </Button>
              )}
            </div>
            {stream.resend_all && (
              <p className="text-xs">
                Ďalšia dávka ponesie všetky mesiace od {formatMonth(stream.from_month)}, lebo HR ich
                možno nemá.
              </p>
            )}
            <Kiosks kiosks={q.data.kiosks} />
          </div>

          <Incoming
            key={handed?.n ?? 0}
            stream={stream}
            organizationId={q.data.organization_id}
            initial={handed?.file}
            onDone={refresh}
          />

          <div className="space-y-2">
            <h3 className="text-sm font-bold">3. Posledné dávky</h3>
            {batches.length === 0 && (
              <p className="text-sm text-muted-foreground">Zatiaľ žiadna.</p>
            )}
            <ul className="divide-y divide-border text-sm">
              {batches.map((b) => (
                <BatchRow
                  key={`${b.direction}${b.batch_id}`}
                  b={b}
                  busy={busy !== null}
                  onDownload={() =>
                    void run("Sťahujem…", async () => {
                      save(
                        await (stream.encrypted
                          ? sealedBatch(b.batch_id)
                          : downloadBatch(b.batch_id)),
                      );
                      return `Dávka č. ${b.seq} je stiahnutá znova, je to presne tá istá.`;
                    })
                  }
                  onCode={(code) =>
                    void run("Overujem kód…", async () => {
                      const state = await confirmBatch(b.batch_id, code);
                      return `Dávka č. ${b.seq}: ${OUT_STATE[state as TransferBatch["state"]] ?? state}.`;
                    })
                  }
                />
              ))}
            </ul>
          </div>
          {q.data.organization_id && (
            <HrEncryption
              stream={stream}
              organizationId={q.data.organization_id}
              onChange={() => void qc.invalidateQueries({ queryKey: KEY })}
            />
          )}
          <Button
            variant="link"
            className="h-auto p-0 text-xs"
            disabled={busy !== null}
            onClick={() =>
              confirm("Vypnúť prenos dávok? Jednotlivé súbory sa dajú prenášať ďalej.") &&
              void run("Vypínam…", async () => {
                await setTransfer(false, null);
                return "Prenos dávok je vypnutý.";
              })
            }
          >
            Vypnúť prenos dávok
          </Button>
        </>
      )}
      {busy && <p role="status">{busy}</p>}
      {message && (
        <p
          role={message.ok ? "status" : "alert"}
          className={`text-sm ${message.ok ? "" : "text-destructive"}`}
        >
          {message.text}
        </p>
      )}
    </section>
  );
}

/** Kiosk sa hlási každých 5 minút; po 15 minútach ticha jeho posledný počet už nič nehovorí. */
const silent = (iso: string | null) => !iso || Date.now() - Date.parse(iso) > 15 * 60_000;

function Kiosks({
  kiosks,
}: {
  kiosks: {
    id: string;
    label: string | null;
    last_contact: string | null;
    waiting: number | null;
  }[];
}) {
  if (!kiosks.length) return null;
  return (
    <div className="text-xs">
      <p className="text-muted-foreground">
        Mesiac má v HR záverečnú dávku, až keď sa po jeho konci ohlásia všetky kiosky a nemajú
        neodoslané razenia. Nepoužívaný kiosk zrušte.
      </p>
      <ul className="mt-1 list-disc pl-5">
        {kiosks.map((k) => (
          <li
            key={k.id}
            className={
              k.waiting || silent(k.last_contact) ? "font-semibold text-warning-foreground" : ""
            }
          >
            {k.label ?? "kiosk"}: ohlásil sa {time(k.last_contact)},{" "}
            {k.waiting === null
              ? "počet neodoslaných razení nehlási (obnovte stránku kiosku)"
              : silent(k.last_contact)
                ? `odvtedy sa neozval, neodoslané razenia nevieme (vtedy ${k.waiting})`
                : `neodoslané razenia: ${k.waiting}`}
          </li>
        ))}
      </ul>
    </div>
  );
}

function BatchRow({
  b,
  busy,
  onDownload,
  onCode,
}: {
  b: TransferBatch;
  busy: boolean;
  onDownload: () => void;
  onCode: (code: string) => void;
}) {
  const [code, setCode] = useState("");
  const out = b.direction === "SRV_HR";
  const open = out && ["PREPARED", "SENT", "RECEIVED", "REJECTED"].includes(b.state);
  const submit = (e: FormEvent) => {
    e.preventDefault();
    onCode(code);
    setCode("");
  };
  return (
    <li className="space-y-1 py-2" data-testid="hr-batch">
      <p className={b.overdue ? "font-semibold text-destructive" : ""}>
        <strong>
          {out ? "Pre HR" : "Z HR"} č. {b.seq}
        </strong>{" "}
        ({time(b.created_at)}): {(out ? OUT_STATE : IN_STATE)[b.state]}
        {b.state === "REJECTED" && reason(b.result?.reason) && `, ${reason(b.result?.reason)}`}
      </p>
      {b.months.length > 0 && (
        <p className="text-xs text-muted-foreground">
          Mesiace:{" "}
          {b.months.map((m) => formatMonth(m.month) + (m.final ? " (záverečná)" : "")).join(", ")}
        </p>
      )}
      {b.state === "PROCESSED" && b.result?.new !== undefined && (
        <p className="text-xs text-muted-foreground">
          Nové: {b.result.new}, už známe: {b.result.known ?? 0}
          {!!b.result.waiting && `, čakajúce: ${b.result.waiting}`}
          {!!b.result.failed && `, bez zamestnanca alebo chybné: ${b.result.failed}`}
        </p>
      )}
      {b.code && (
        <p className="text-xs">
          Kód potvrdenia pre HR: <strong className="num text-sm">{b.code}</strong>
        </p>
      )}
      {open && (
        <form onSubmit={submit} className="flex flex-wrap items-center gap-2">
          {b.downloadable && (
            <Button type="button" size="sm" variant="outline" disabled={busy} onClick={onDownload}>
              {b.state === "PREPARED" ? "Stiahnuť" : "Stiahnuť znova"}
            </Button>
          )}
          <Input
            aria-label={`Kód potvrdenia z HR pre dávku č. ${b.seq}`}
            placeholder="kód z HR"
            className="num h-9 w-36 uppercase"
            maxLength={20}
            value={code}
            onChange={(e) => setCode(e.target.value)}
          />
          <Button
            type="submit"
            size="sm"
            variant="outline"
            disabled={busy || code.replace(/[\s-]/g, "").length !== 10}
          >
            Potvrdiť kódom
          </Button>
        </form>
      )}
    </li>
  );
}

/** Dávka z HR: výber súboru, náhľad, prijatie. */
function Incoming({
  stream,
  organizationId,
  initial,
  onDone,
}: {
  stream: TransferStream;
  organizationId: string | undefined;
  initial?: File | undefined;
  onDone: () => void;
}) {
  const seq = useRef(0); // platí len naposledy vybraný súbor
  const [batch, setBatch] = useState<ParsedBatch | null>(null);
  const [name, setName] = useState("");
  const [result, setResult] = useState<AcceptResult | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [newGen, setNewGen] = useState(false);
  const [configFrom, setConfigFrom] = useState(monthKey());
  const [agreed, setAgreed] = useState(false);

  async function run(work: (current: () => boolean) => Promise<void>) {
    const mine = ++seq.current;
    const current = () => mine === seq.current;
    setBusy(true);
    setError(null);
    try {
      await work(current);
    } catch (e) {
      if (current()) setError(e instanceof Error ? e.message : "Spojenie s databázou zlyhalo.");
    } finally {
      if (current()) setBusy(false);
    }
  }
  const finish = (r: AcceptResult) => {
    setResult(r);
    setBatch(null);
    onDone();
  };
  async function preview(b: ParsedBatch, gen: boolean, from: string, current: () => boolean) {
    const options = { configFrom: from, newGeneration: gen };
    const r = await acceptBatch(b, { ...options, dryRun: true });
    if (!current()) return;
    setNewGen(gen);
    setConfigFrom(from);
    setAgreed(false);
    if (r.status === "preview" || r.status === "generation") return setResult(r);
    // Nič sa z nej nepoužije (potvrdenia, stará alebo už prijatá dávka): zapíše sa hneď, aby sa HR dozvedela výsledok.
    finish(await acceptBatch(b, { ...options, dryRun: false }));
  }
  const onFile = (file: File | undefined) => {
    setBatch(null);
    setResult(null);
    setError(null);
    if (!file) return;
    setName(file.name);
    void run(async (current) => {
      if (file.size > BATCH_MAX_BYTES) throw new Error("Súbor je príliš veľký (najviac 50 MB).");
      const parsed = await readIncoming(file, stream, organizationId);
      if (!current()) return;
      setBatch(parsed);
      checkBatchConfig(parsed);
      await preview(parsed, false, monthKey(), current);
    });
  };

  // otvorenie súboru z priečinka; komponent má pre každý taký súbor vlastný key, preto stačí raz
  const open = useRef(onFile);
  useEffect(() => {
    if (initial) open.current(initial);
  }, [initial]);

  const config = result ? parseImportResult(result.config) : null;
  const needsConsent = result !== null && configNeedsConsent(result);
  return (
    <div className="space-y-2">
      <h3 className="text-sm font-bold">2. Dávka alebo potvrdenie z HR</h3>
      <input
        type="file"
        accept=".dochs,.dochsx"
        aria-label="Dávka z HR"
        disabled={busy}
        onChange={(e) => {
          onFile(e.target.files?.[0]);
          // bez vyprázdnenia by druhý výber súboru s rovnakým názvom nič neurobil
          e.target.value = "";
        }}
      />
      {name && <p className="text-xs text-muted-foreground">Súbor: {name}</p>}
      {busy && <p role="status">Pracujem…</p>}
      {error && (
        <div role="alert" className="space-y-2 text-sm text-destructive">
          <p>{error}</p>
          {batch && batch.head.kind === "BATCH" && !result && (
            <Button
              size="sm"
              variant="outline"
              disabled={busy}
              onClick={() => void run(async () => finish(await rejectBatch(batch)))}
            >
              Odmietnuť dávku (HR sa to dozvie)
            </Button>
          )}
        </div>
      )}
      {result && (
        <div className="space-y-2 text-sm" data-testid="hr-accept">
          <p className="font-bold">{HEADLINE[result.status]}</p>
          {result.status === "rejected" && reason(result.reason) && (
            <p>Dôvod: {reason(result.reason)}.</p>
          )}
          {result.status === "receipts" && (
            <p>
              {result.receipts
                ? `Dávky, ku ktorým prišla odpoveď: ${result.receipts}.`
                : "Neboli v nich nové odpovede."}
            </p>
          )}
          {result.closures && <HrImportDetails result={result.closures} />}
          {config && <p>Nastavenia z HR: {describeImportResult(config)}</p>}
          {batch && result.status === "generation" && (
            <>
              <p>
                Stáva sa to po obnove HR zo zálohy alebo pri novej databáze. Overte v HR, že to tak
                je. Dávky zo starej databázy sa potom už neprijmú.
              </p>
              <Button
                variant="outline"
                disabled={busy}
                onClick={() => void run((current) => preview(batch, true, configFrom, current))}
              >
                Áno, je to nová databáza HR
              </Button>
            </>
          )}
          {batch && needsConsent && (
            <div className="space-y-2 rounded-sm border-2 border-foreground p-3">
              <label className="flex flex-wrap items-center gap-2">
                Nastavenia z HR platia od mesiaca
                <Input
                  type="month"
                  className="num w-44"
                  value={configFrom}
                  disabled={busy}
                  onChange={(e) => {
                    const v = e.target.value;
                    if (/^\d{4}-\d{2}$/.test(v))
                      void run((current) => preview(batch, newGen, v, current));
                  }}
                />
              </label>
              <label className="flex items-start gap-2">
                <input
                  type="checkbox"
                  className="mt-1"
                  checked={agreed}
                  onChange={(e) => setAgreed(e.target.checked)}
                />
                <span>
                  Rozumiem, že od {formatMonth(configFrom)} platia nastavenia výpočtu z HR a v
                  aplikácii sa nemenia.
                </span>
              </label>
            </div>
          )}
          {batch && result.status === "preview" && (
            <Button
              disabled={busy || (needsConsent && !agreed)}
              onClick={() =>
                void run(async () =>
                  finish(
                    await acceptBatch(batch, { dryRun: false, configFrom, newGeneration: newGen }),
                  ),
                )
              }
            >
              Prijať dávku
            </Button>
          )}
          {result.code && (
            <p className="rounded-sm border-2 border-foreground p-3">
              Kód potvrdenia pre HR: <strong className="num text-lg">{result.code}</strong>
              <br />
              <span className="text-xs">
                Odíde aj samo v ďalšej dávke. Kód prepíšte do HR Accessu, ak na ňu nechcete čakať.
              </span>
            </p>
          )}
          {result.status === "processed" && (
            <p role="status" className="font-semibold">
              Súbor teraz zmažte z počítača. Obsahuje dni PN, čo je údaj o zdraví.
            </p>
          )}
        </div>
      )}
    </div>
  );
}
const HEADLINE: Record<AcceptResult["status"], string> = {
  preview: "Náhľad: čo dávka zmení. Zatiaľ sa nič nezapísalo.",
  processed: "Dávka z HR je prijatá.",
  already: "Túto dávku ste už prijali, nič sa nezmenilo.",
  superseded: "Dávka sa nepoužila: novšia už bola prijatá.",
  rejected: "Dávka je odmietnutá, nič sa z nej nepoužilo.",
  generation: "Dávka je z inej databázy HR než doteraz.",
  receipts: "Potvrdenia z HR sú spracované.",
};
