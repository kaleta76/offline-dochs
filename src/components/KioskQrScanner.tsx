import { useEffect, useRef, useState } from "react";
import { Button } from "@/components/ui/button";
import { parseKioskQr } from "@/lib/kiosk-qr";

/**
 * Čítanie QR kódu z kiosku fotoaparátom mobilu. Obraz sa spracuje len v zariadení (jsQR), nikam sa neposiela ani neukladá.
 * Fotoaparát beží len kým je táto časť na obrazovke; po prečítaní, po minúte alebo po odchode z aplikácie sa vypne.
 * Keď nie je dostupný alebo povolený, ostáva opísanie číslic.
 */

const SCAN_EVERY_MS = 150;
/** Fotoaparát sa po tomto čase vypne (batéria, zabudnutá stránka). */
export const SCAN_MAX_MS = 60_000;
/** Dlhšia strana snímky, v ktorej sa kód hľadá; väčšia len spomaľuje. */
const FRAME_MAX = 640;

type State = "starting" | "on" | "off" | "denied" | "unavailable";

const NOTE: Partial<Record<State, string>> = {
  denied:
    "Fotoaparát nie je povolený. Povoľte ho v nastaveniach mobilu alebo opíšte číslice nižšie.",
  unavailable: "Fotoaparát sa nedá použiť. Opíšte číslice nižšie.",
};

export function KioskQrScanner({ onCode }: { onCode: (code: string) => void }) {
  const [state, setState] = useState<State>("starting");
  const [foreign, setForeign] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const videoRef = useRef<HTMLVideoElement | null>(null);
  const onCodeRef = useRef(onCode);
  useEffect(() => {
    onCodeRef.current = onCode;
  }, [onCode]);

  useEffect(() => {
    let stopped = false;
    let stream: MediaStream | null = null;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const stop = (next?: State) => {
      if (stopped) return;
      stopped = true;
      clearTimeout(timer);
      stream?.getTracks().forEach((t) => t.stop());
      if (next) setState(next);
    };
    const onHide = () => {
      if (document.visibilityState === "hidden") stop("off");
    };

    const run = async () => {
      if (typeof navigator.mediaDevices?.getUserMedia !== "function") {
        stop("unavailable");
        return;
      }
      setState("starting");
      setForeign(false);
      try {
        const [media, { default: jsQR }] = await Promise.all([
          navigator.mediaDevices
            .getUserMedia({ audio: false, video: { facingMode: "environment" } })
            .then((s) => {
              // Povolenie mohlo prísť až po odchode zo stránky: fotoaparát nesmie ostať zapnutý.
              stream = s;
              if (stopped) s.getTracks().forEach((t) => t.stop());
              return s;
            }),
          import("jsqr"),
        ]);
        const video = videoRef.current;
        if (stopped || !video) return;
        video.srcObject = media;
        await video.play();
        if (stopped) return;
        setState("on");

        const canvas = document.createElement("canvas");
        const ctx = canvas.getContext("2d", { willReadFrequently: true });
        if (!ctx) {
          stop("unavailable");
          return;
        }
        const until = Date.now() + SCAN_MAX_MS;
        const scan = () => {
          if (stopped) return;
          if (Date.now() > until) {
            stop("off");
            return;
          }
          const scale = Math.min(1, FRAME_MAX / Math.max(video.videoWidth, video.videoHeight, 1));
          const w = Math.round(video.videoWidth * scale);
          const h = Math.round(video.videoHeight * scale);
          if (w > 0 && h > 0) {
            canvas.width = w;
            canvas.height = h;
            ctx.drawImage(video, 0, 0, w, h);
            const found = jsQR(ctx.getImageData(0, 0, w, h).data, w, h, {
              inversionAttempts: "dontInvert",
            });
            const code = found ? parseKioskQr(found.data) : null;
            if (code !== null) {
              stop("off");
              onCodeRef.current(code);
              return;
            }
            if (found?.data) setForeign(true);
          }
          timer = setTimeout(scan, SCAN_EVERY_MS);
        };
        scan();
      } catch (e) {
        const name = e instanceof Error || e instanceof DOMException ? e.name : "";
        stop(name === "NotAllowedError" ? "denied" : "unavailable");
      }
    };
    document.addEventListener("visibilitychange", onHide);
    void run();
    return () => {
      document.removeEventListener("visibilitychange", onHide);
      stop();
    };
  }, [attempt]);

  const live = state === "starting" || state === "on";
  return (
    <div className="space-y-2" data-testid="qr-scanner">
      <video
        ref={videoRef}
        muted
        playsInline
        aria-label="Obraz z fotoaparátu"
        className={`aspect-square w-full rounded-sm border-2 border-foreground bg-black object-cover ${live ? "" : "hidden"}`}
      />
      {live && (
        <p role="status" className="text-sm font-semibold">
          {state === "starting"
            ? "Zapínam fotoaparát…"
            : foreign
              ? "Toto nie je kód z kiosku Dochádzka."
              : "Namierte fotoaparát na QR kód na kiosku."}
        </p>
      )}
      {NOTE[state] && (
        <p role="status" className="text-sm font-semibold">
          {NOTE[state]}
        </p>
      )}
      {(state === "off" || state === "denied") && (
        <Button type="button" size="lg" onClick={() => setAttempt((n) => n + 1)}>
          Zapnúť fotoaparát
        </Button>
      )}
    </div>
  );
}
