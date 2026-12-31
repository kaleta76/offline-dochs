import { useRef, useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { Button } from "@/components/ui/button";
import { HR_MAX_FILE_BYTES, importHrData, parseHrFile, type HrImportResult } from "@/lib/hr-data";

/**
 * Údaje z HR (kontrakt 1.9.0, migrácie 0040, 0045 a 0046): správca nahrá dochs_closures.json, pozrie náhľad a prijme ho. Súbor kontroluje databáza
 * a prijme ho celý alebo vôbec. Obsahuje dni PN, preto obrazovka po prijatí pripomenie, že ho treba zmazať.
 */
export function HrDataImport() {
  const qc = useQueryClient();
  const fileRef = useRef<HTMLInputElement>(null);
  const seq = useRef(0); // platí len naposledy vybraný súbor
  const [doc, setDoc] = useState<unknown>(null);
  const [result, setResult] = useState<HrImportResult | null>(null);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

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

  const onFile = (file: File | undefined) => {
    setDoc(null);
    setResult(null);
    if (!file) {
      seq.current += 1;
      setBusy(false);
      setError(null);
      return;
    }
    void run(async (current) => {
      if (file.size > HR_MAX_FILE_BYTES) throw new Error("Súbor je príliš veľký (najviac 20 MB).");
      const parsed = parseHrFile(await file.text());
      if ("error" in parsed) throw new Error(parsed.error);
      const preview = await importHrData(parsed.doc, true);
      if (!current()) return;
      setDoc(parsed.doc);
      setResult(preview);
    });
  };
  const accept = () =>
    void run(async () => {
      const done = await importHrData(doc, false);
      setDoc(null);
      setResult(done);
      if (fileRef.current) fileRef.current.value = "";
      for (const key of ["month", "team"]) void qc.invalidateQueries({ queryKey: [key] });
    });

  const a = result?.absences;
  const c = result?.client_punches;
  const o = result?.overtime_orders;
  const h = result?.hr_days;
  const changes =
    !!result &&
    result.closed +
      result.reopened +
      (a ? a.new + a.changed + a.removed : 0) +
      (c ? c.new + c.removed : 0) +
      (o ? o.new + o.removed + (o.fresh ? 1 : 0) : 0) +
      (h ? h.new + h.changed + h.removed : 0) >
      0;
  return (
    <section className="space-y-3 rounded-sm border-2 border-foreground bg-card p-4">
      <h2 className="text-sm font-bold uppercase tracking-widest">Údaje z HR</h2>
      <p className="text-xs text-muted-foreground">
        Nahrajte súbor <span className="num">dochs_closures.json</span> z HR Accessu (karta 7, Údaje
        pre aplikáciu): uzavreté mesiace, dovolenky, PN a podobné dni zadané v HR, razenia z klienta
        v Accesse, príkazy na nadčas a dni upravené v HR. Po výbere sa ukáže náhľad, zapíše sa až po
        prijatí.
      </p>
      <div className="flex flex-wrap items-center gap-3">
        <input
          ref={fileRef}
          type="file"
          accept=".json,application/json"
          aria-label="Súbor údajov z HR (.json)"
          disabled={busy}
          onChange={(e) => onFile(e.target.files?.[0])}
        />
        <Button disabled={busy || result?.status !== "preview" || !changes} onClick={accept}>
          Prijať údaje
        </Button>
      </div>
      {busy && <p role="status">Pracujem…</p>}
      {error && (
        <p role="alert" className="text-sm text-destructive">
          {error}
        </p>
      )}
      {result && (
        <div className="space-y-1 text-sm" data-testid="hr-result">
          <p className="font-bold">
            {result.status === "imported"
              ? "Údaje z HR sú prijaté."
              : changes
                ? "Náhľad: čo sa zmení"
                : "Náhľad: súbor neprináša nič nové."}
          </p>
          <HrImportDetails result={result} />
          {result.status === "imported" && (
            <p role="status" className="font-semibold">
              Súbor teraz zmažte z počítača. Obsahuje dni PN, čo je údaj o zdraví.
            </p>
          )}
        </div>
      )}
    </section>
  );
}

/** Čo súbor z HR zmení alebo zmenil; používa ho aj prijatie dávky (HrTransfer). */
export function HrImportDetails({ result }: { result: HrImportResult }) {
  const a = result.absences;
  const c = result.client_punches;
  const o = result.overtime_orders;
  const h = result.hr_days;
  return (
    <ul className="list-disc space-y-1 pl-5">
      <li>
        Uzavreté mesiace zamestnancov: {result.closed}
        {result.reopened > 0 && <>, znova otvorené: {result.reopened}</>}
        {result.closures_unchanged > 0 && <>, bez zmeny: {result.closures_unchanged}</>}
      </li>
      {a &&
        (a.older ? (
          <li className="text-warning-foreground">
            Neprítomnosti sa nepreberú: už sú prijaté z novšieho súboru.
          </li>
        ) : (
          <li>
            Dni neprítomností ({a.from} až {a.to}): nové {a.new}, zmenené {a.changed}, zrušené{" "}
            {a.removed}
          </li>
        ))}
      {c &&
        (c.older ? (
          <li className="text-warning-foreground">
            Razenia z klienta sa nepreberú: už sú prijaté z novšieho súboru.
          </li>
        ) : (
          <li>
            Razenia z klienta ({c.from} až {c.to}): nové {c.new}, zrušené {c.removed}
          </li>
        ))}
      {o &&
        (o.older ? (
          <li className="text-warning-foreground">
            Príkazy na nadčas sa nepreberú: už sú prijaté z novšieho súboru.
          </li>
        ) : (
          <li>
            Dni s príkazom na nadčas ({o.from} až {o.to}): nové {o.new}, zrušené {o.removed}
          </li>
        ))}
      {h &&
        (h.older ? (
          <li className="text-warning-foreground">
            Dni upravené v HR sa nepreberú: už sú prijaté z novšieho súboru.
          </li>
        ) : (
          <li>
            Dni upravené v HR ({h.from} až {h.to}): nové {h.new}, zmenené {h.changed}, vrátené{" "}
            {h.removed}
          </li>
        ))}
      {result.outside > 0 && (
        <li className="font-semibold text-warning-foreground">
          Razenia, ktoré HR v uzavretých mesiacoch nezarátalo: {result.outside}. V mesiaci
          zamestnanca majú označenie „mimo uzávierky“.
        </li>
      )}
      {result.unknown_count > 0 && (
        <li>
          Osobné čísla bez účtu v aplikácii (preskočia sa): {result.unknown_count}
          {result.unknown.length > 0 && <span className="num"> – {result.unknown.join(", ")}</span>}
        </li>
      )}
    </ul>
  );
}
