import { useEffect, useState } from "react";
import { Button } from "@/components/ui/button";
import {
  ASIDE_DIR,
  askPermission,
  folderSupported,
  forgetFolder,
  loadFolder,
  pickFolder,
  runFolder,
  saveFolder,
  setAside,
  type Folder,
  type FolderRun,
} from "@/lib/hr-folder";
import { acceptFile, createBatch, loadTransfer, type TransferStream } from "@/lib/hr-transfer";
import { exportPunches } from "@/lib/punch-export.functions";
import { exportVoids } from "@/lib/void-export.functions";

const LINE: Record<string, string> = {
  processed: "prijatá",
  already: "už bola prijatá skôr",
  superseded: "nepoužitá, novšia už bola prijatá",
  rejected: `odmietnutá, súbor je odložený v priečinku ${ASIDE_DIR}`,
  receipts: "potvrdenia od HR",
};
const thisMonth = () =>
  new Date().toLocaleDateString("sv-SE", { timeZone: "Europe/Bratislava" }).slice(0, 7);

/** Prenos na jedno stlačenie cez priečinok v počítači (Chrome a Edge vo Windows). Inde ostáva výber a sťahovanie súborov. */
export function HrTransferFolder({
  stream,
  organizationId,
  disabled,
  onDecide,
  onDone,
}: {
  stream: TransferStream;
  organizationId: string;
  disabled: boolean;
  onDecide: (file: File) => void;
  onDone: () => void;
}) {
  const [folder, setFolder] = useState<Folder | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [run, setRun] = useState<FolderRun | null>(null);
  const supported = folderSupported();
  useEffect(() => {
    let live = true;
    if (supported)
      loadFolder(organizationId).then(
        (f) => live && setFolder(f),
        () => undefined, // pamäť prehliadača je nedostupná: priečinok sa vyberie znova
      );
    return () => {
      live = false;
    };
  }, [organizationId, supported]);
  if (!supported) return null;

  async function work(text: string, job: () => Promise<void>) {
    setBusy(text);
    setError(null);
    try {
      await job();
    } catch (e) {
      setError(e instanceof Error ? e.message : "Prenos sa nepodaril.");
    } finally {
      setBusy(null);
      onDone();
    }
  }
  const choose = () =>
    work("Čakám na výber priečinka…", async () => {
      const dir = await pickFolder();
      if (!dir) return;
      await saveFolder(organizationId, dir);
      setRun(null);
      setFolder(dir);
    });
  const transfer = (dir: Folder) =>
    work("Prenášam…", async () => {
      setRun(null);
      await askPermission(dir);
      const r = await runFolder(dir, {
        accept: (file) => acceptFile(file, stream, organizationId, thisMonth()),
        create: async () => {
          // prijatá dávka mohla odhaliť obnovu servera zo zálohy; vtedy sa nová nevytvára
          const now = (await loadTransfer()).streams.find((s) => s.stream === stream.stream);
          if (!now || now.restored) return null;
          return createBatch(
            (ym) => exportPunches({ data: ym }),
            (ym) => exportVoids({ data: ym }),
            setBusy,
            now.encrypted,
          );
        },
        onProgress: setBusy,
      });
      setRun(r);
      if (r.stopped && !r.stopped.error) onDecide(r.stopped.file);
    });

  const off = disabled || busy !== null;
  const link = "h-auto p-0 text-xs";
  return (
    <div
      className="space-y-2 rounded-sm border-2 border-foreground p-3 text-sm"
      data-testid="hr-folder"
    >
      <h3 className="font-bold">Prenos na jedno stlačenie</h3>
      {!folder ? (
        <>
          <p className="text-xs text-muted-foreground">
            Vyberte priečinok aplikácie na prenos, v ktorom sú „prijate“ a „odoslat“. Aplikácia
            potom dávky z HR prijme a svoju uloží sama.
          </p>
          <Button variant="outline" disabled={off} onClick={() => void choose()}>
            Vybrať priečinok
          </Button>
        </>
      ) : (
        <>
          <Button disabled={off || stream.restored} onClick={() => void transfer(folder)}>
            Vybaviť prenos s HR
          </Button>
          <p className="flex flex-wrap gap-3 text-xs text-muted-foreground">
            Priečinok: {folder.name}
            <Button variant="link" className={link} disabled={off} onClick={() => void choose()}>
              Zmeniť
            </Button>
            <Button
              variant="link"
              className={link}
              disabled={off}
              onClick={() =>
                void work("Ruším…", async () => {
                  await forgetFolder(organizationId);
                  setFolder(null);
                  setRun(null);
                })
              }
            >
              Nepoužívať priečinok
            </Button>
          </p>
        </>
      )}
      {busy && <p role="status">{busy}</p>}
      {error && (
        <p role="alert" className="text-destructive">
          {error}
        </p>
      )}
      {run && folder && (
        <div className="space-y-1" role={run.stopped ? "alert" : "status"}>
          {run.accepted.length === 0 && !run.stopped && <p>Z HR neprišlo nič nové.</p>}
          <ul className="list-disc pl-5">
            {run.accepted.map(({ name, result }) => (
              <li key={name}>
                {name}: {LINE[result.status] ?? result.status}
                {result.status === "processed" &&
                  `, nové: ${result.result?.new ?? 0}, bez účtu v aplikácii: ${result.result?.failed ?? 0}`}
              </li>
            ))}
          </ul>
          {run.stopped && (
            <>
              <p className="font-semibold">
                {run.stopped.error
                  ? `${run.stopped.file.name}: ${run.stopped.error}`
                  : `${run.stopped.file.name}: treba vaše rozhodnutie, súbor je otvorený nižšie v časti 2. Potom stlačte Vybaviť prenos s HR znova.`}
              </p>
              <p className="text-xs">
                Prenos sa tu zastavil, súbor ostal v priečinku a dávka pre HR sa nevytvorila.
              </p>
              {run.stopped.error && (
                <Button
                  size="sm"
                  variant="outline"
                  disabled={off}
                  onClick={() => {
                    const { file } = run.stopped!;
                    void work("Odkladám…", async () => {
                      await askPermission(folder);
                      await setAside(folder, file);
                      setRun(null);
                    });
                  }}
                >
                  Odložiť súbor
                </Button>
              )}
            </>
          )}
          {run.written && <p>Dávka pre HR je uložená v priečinku odoslat.</p>}
          {run.waiting && (
            <p className="font-semibold">
              V priečinku odoslat ešte čaká predošlá dávka, nová sa preto nevytvorila. Overte, či
              beží prenos súborov.
            </p>
          )}
          {!run.stopped && !run.written && !run.waiting && (
            <p>Dávka pre HR sa nevytvorila, pozrite upozornenie hore.</p>
          )}
        </div>
      )}
    </div>
  );
}
