import { createFileRoute, Link } from "@tanstack/react-router";
import { useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { KioskQrScanner } from "@/components/KioskQrScanner";
import { useAuth } from "@/lib/auth";
import { useQueue } from "@/lib/offline-queue";
import {
  claimPhoneLogin,
  PHONE_CODE_RE,
  PHONE_CLAIM_FAILED_MESSAGE,
  usePhoneLoginOffered,
  type PhoneClaim,
} from "@/lib/phone-login";

export const Route = createFileRoute("/_authenticated/kiosk-telefon")({
  head: () => ({
    meta: [
      { title: "Kiosk – Dochádzka" },
      { name: "description", content: "Prihlásenie na kiosku mobilom." },
    ],
  }),
  component: KioskTelefon,
});

const ERRORS: Record<Exclude<PhoneClaim["result"], "preview" | "ok">, string> = {
  invalid: "Kód neplatí alebo vypršal. Na kiosku si vypýtajte nový.",
  too_many: "Priveľa chybných pokusov. Počkajte minútu.",
  disabled: "Prihlásenie mobilom nie je zapnuté.",
  not_allowed: "Prihlásenie mobilom nie je pre váš účet dostupné.",
  bad_request: "Kód má 6 číslic.",
};

type Step =
  | { kind: "code" }
  | { kind: "confirm"; code: string; kiosk: string }
  | { kind: "done"; kiosk: string };

/** Zamestnanec potvrdí kód z kiosku. Táto stránka nikdy nerazí. */
function KioskTelefon() {
  const { session } = useAuth();
  const { online } = useQueue(session?.user.id);
  const offered = usePhoneLoginOffered(session?.user.id, online);
  const [step, setStep] = useState<Step>({ kind: "code" });
  const [code, setCode] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const locked = useRef(false);

  async function claim(value: string, confirm: boolean) {
    if (locked.current) return;
    locked.current = true;
    setBusy(true);
    setError(null);
    try {
      const res = await claimPhoneLogin(value, confirm);
      if (res.result === "preview") setStep({ kind: "confirm", code: value, kiosk: res.kiosk });
      else if (res.result === "ok") {
        setCode("");
        setStep({ kind: "done", kiosk: res.kiosk });
      } else {
        setStep({ kind: "code" });
        setError(ERRORS[res.result]);
      }
    } catch {
      setError(PHONE_CLAIM_FAILED_MESSAGE);
    } finally {
      locked.current = false;
      setBusy(false);
    }
  }

  return (
    <div className="mx-auto max-w-md space-y-5">
      <h1 className="border-b-2 border-foreground pb-3 text-2xl font-black uppercase">
        Prihlásenie na kiosku
      </h1>

      {!online ? (
        <p role="status">Bez spojenia sa mobilom prihlásiť nedá. Použite na kiosku kartu.</p>
      ) : offered.data === false ? (
        <p role="status">
          Prihlásenie mobilom nie je pre váš účet dostupné. Je určené zamestnancom s vypnutým
          razením z aplikácie, ak ho správca zapol.
        </p>
      ) : step.kind === "done" ? (
        <div className="space-y-3">
          <p role="status" className="text-lg font-bold">
            Kód je odoslaný. Na kiosku „{step.kiosk}“ počkajte na svoje osobné číslo a vyberte
            razenie.
          </p>
          <p className="text-sm text-muted-foreground">
            Ak kiosk vaše číslo neukáže, nie ste prihlásení. Skúste to znova. Mobil nič
            nezaznamenal.
          </p>
          <Button variant="outline" onClick={() => setStep({ kind: "code" })}>
            Prihlásiť sa znova
          </Button>
        </div>
      ) : step.kind === "confirm" ? (
        <div className="space-y-4">
          <p className="text-lg font-bold">Prihlásiť sa na kiosku „{step.kiosk}“?</p>
          <p className="text-sm text-muted-foreground">
            Potvrďte len vtedy, keď stojíte pri tomto kiosku. Kód od inej osoby nepotvrdzujte.
          </p>
          <div className="flex flex-wrap gap-3">
            <Button size="lg" disabled={busy} onClick={() => void claim(step.code, true)}>
              Áno, prihlásiť
            </Button>
            <Button
              size="lg"
              variant="outline"
              disabled={busy}
              onClick={() => setStep({ kind: "code" })}
            >
              Späť
            </Button>
          </div>
        </div>
      ) : (
        <div className="space-y-5">
          <p className="text-sm text-muted-foreground">
            Na kiosku ťuknite na „Prihlásiť mobilom“ a načítajte QR kód, ktorý ukáže.
          </p>
          {/* Fotoaparát sa zapína až keď databáza potvrdí nárok, aby si zbytočne nepýtal povolenie. */}
          {offered.data === true && <KioskQrScanner onCode={(value) => void claim(value, false)} />}
          <form
            className="space-y-3"
            onSubmit={(e) => {
              e.preventDefault();
              if (PHONE_CODE_RE.test(code)) void claim(code, false);
            }}
          >
            <label className="block space-y-1">
              <span className="text-sm font-semibold">Kód z kiosku (6 číslic)</span>
              <input
                value={code}
                onChange={(e) => setCode(e.target.value.replace(/\D/g, "").slice(0, 6))}
                inputMode="numeric"
                autoComplete="off"
                className="num w-full rounded-sm border-2 border-foreground bg-background px-3 py-3 text-center text-3xl font-black tracking-widest"
              />
            </label>
            <Button type="submit" size="lg" disabled={busy || !PHONE_CODE_RE.test(code)}>
              Pokračovať
            </Button>
          </form>
        </div>
      )}

      {error && (
        <p role="alert" className="font-semibold text-destructive">
          {error}
        </p>
      )}

      <p className="text-sm">
        <Link to="/terminal" className="underline underline-offset-4">
          Späť na terminál
        </Link>
      </p>
    </div>
  );
}
