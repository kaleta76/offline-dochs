// Priečinok na prenos dávok v počítači správcu: vnútri `prijate` (z HR) a `odoslat` (pre HR), rovnako ako v HR Accesse a v Kanal.ps1.
// Prehliadač si povolenie na priečinok pamätá v IndexedDB; súbory mimo neho aplikácia nevidí. Vie to Chrome a Edge vo Windows.
import { BATCH_MAX_BYTES } from "./hr-batch";
import type { AcceptResult, Download } from "./hr-transfer";

export const IN_DIR = "prijate";
export const OUT_DIR = "odoslat";
export const ASIDE_DIR = "nepouzite";
export const FOLDER_DB = "dochadzka-prenos";

interface FileHandle {
  kind: "file";
  name: string;
  getFile(): Promise<File>;
  createWritable(): Promise<{
    write(data: Uint8Array<ArrayBuffer>): Promise<void>;
    close(): Promise<void>;
  }>;
}
export interface Folder {
  kind: "directory";
  name: string;
  values(): AsyncIterable<FileHandle | Folder>;
  getDirectoryHandle(name: string, o?: { create?: boolean }): Promise<Folder>;
  getFileHandle(name: string, o?: { create?: boolean }): Promise<FileHandle>;
  removeEntry(name: string): Promise<void>;
  requestPermission?(o: { mode: "readwrite" }): Promise<string>;
}
type Picker = (o: { id: string; mode: "readwrite" }) => Promise<Folder>;
const picker = () =>
  typeof window === "undefined"
    ? undefined
    : (window as unknown as { showDirectoryPicker?: Picker }).showDirectoryPicker;

export const folderSupported = () => !!picker() && typeof indexedDB !== "undefined";

async function sub(dir: Folder, name: string): Promise<Folder> {
  try {
    return await dir.getDirectoryHandle(name);
  } catch {
    throw new Error(
      `V priečinku „${dir.name}“ chýba podpriečinok „${name}“, alebo sa nedá otvoriť. Vyberte priečinok, v ktorom sú „${IN_DIR}“ a „${OUT_DIR}“.`,
    );
  }
}

/** Opýta sa na priečinok; null = správca výber zrušil. */
export async function pickFolder(): Promise<Folder | null> {
  let dir: Folder;
  try {
    dir = await picker()!.call(window, { id: "dochs-prenos", mode: "readwrite" });
  } catch (e) {
    if (e instanceof DOMException && e.name === "AbortError") return null;
    throw e;
  }
  await sub(dir, IN_DIR);
  await sub(dir, OUT_DIR);
  return dir;
}

function store<T>(mode: IDBTransactionMode, work: (s: IDBObjectStore) => IDBRequest<T>) {
  return new Promise<T>((resolve, reject) => {
    const open = indexedDB.open(FOLDER_DB, 1);
    open.onupgradeneeded = () => open.result.createObjectStore("folder");
    open.onerror = () => reject(open.error);
    open.onsuccess = () => {
      const t = open.result.transaction("folder", mode);
      const r = work(t.objectStore("folder"));
      t.oncomplete = () => resolve(r.result);
      t.onerror = t.onabort = () => reject(t.error);
      t.addEventListener("complete", () => open.result.close());
    };
  });
}
/** Priečinok si pamätá tento prehliadač, osobitne pre každú organizáciu. */
export const loadFolder = async (organizationId: string) =>
  (await store<Folder | undefined>("readonly", (s) => s.get(organizationId))) ?? null;
export const saveFolder = (organizationId: string, dir: Folder) =>
  store("readwrite", (s) => s.put(dir, organizationId));
export const forgetFolder = (organizationId: string) =>
  store("readwrite", (s) => s.delete(organizationId));

async function files(dir: Folder): Promise<File[]> {
  const found: File[] = [];
  for await (const e of dir.values())
    if (e.kind === "file" && /\.dochsx?$/i.test(e.name)) found.push(await e.getFile());
  return found.sort((a, b) => a.lastModified - b.lastModified || a.name.localeCompare(b.name));
}

export interface FolderDeps {
  /** Overí a prijme jeden súbor; `decide` = potrebuje rozhodnutie správcu, nič sa nezapísalo. */
  accept(file: File): Promise<AcceptResult | "decide">;
  /** Vytvorí dávku pre HR (nesie aj potvrdenia); null = teraz sa nedá. */
  create(): Promise<Download | null>;
  onProgress(text: string): void;
}
export interface FolderRun {
  accepted: { name: string; result: AcceptResult }[];
  /** Súbor, pri ktorom sa beh zastavil. */
  stopped: { file: File; error: string | null } | null;
  /** Názov dávky uloženej do `odoslat`. */
  written: string | null;
  /** V `odoslat` ešte čaká predošlá dávka, nová sa preto nevytvorila. */
  waiting: boolean;
}

export async function askPermission(dir: Folder) {
  if (dir.requestPermission && (await dir.requestPermission({ mode: "readwrite" })) !== "granted")
    throw new Error("Prehliadač nemá povolený prístup k priečinku. Skúste to znova a povoľte ho.");
}

/** Odloží súbor, ktorý sa nedá použiť, aby nebrzdil ďalšie. Nič sa nemaže bez kópie. */
export async function setAside(dir: Folder, file: File) {
  const from = await sub(dir, IN_DIR);
  const target = await from.getDirectoryHandle(ASIDE_DIR, { create: true });
  await write(target, file.name, new Uint8Array(await file.arrayBuffer()));
  await from.removeEntry(file.name);
}
async function write(dir: Folder, name: string, bytes: Uint8Array<ArrayBuffer>) {
  const w = await (await dir.getFileHandle(name, { create: true })).createWritable();
  await w.write(bytes);
  await w.close();
}

/**
 * Celý prenos na jedno stlačenie: prijme všetko z `prijate` od najstaršieho, potom uloží dávku pre HR do `odoslat`.
 * Vybavený súbor sa zmaže (sú v ňom dni PN). Pri chybe alebo rozhodnutí správcu sa beh zastaví a súbor ostane, kde bol.
 */
export async function runFolder(dir: Folder, deps: FolderDeps): Promise<FolderRun> {
  const run: FolderRun = { accepted: [], stopped: null, written: null, waiting: false };
  const inDir = await sub(dir, IN_DIR);
  const outDir = await sub(dir, OUT_DIR);
  for (const file of await files(inDir)) {
    deps.onProgress(`Prijímam ${file.name}…`);
    let result: AcceptResult | "decide";
    try {
      if (file.size > BATCH_MAX_BYTES) throw new Error("Súbor je príliš veľký (najviac 50 MB).");
      result = await deps.accept(file);
    } catch (e) {
      const error = e instanceof Error ? e.message : "Súbor sa nepodarilo prijať.";
      return { ...run, stopped: { file, error } };
    }
    if (result === "decide") return { ...run, stopped: { file, error: null } };
    run.accepted.push({ name: file.name, result });
    if (result.status === "rejected") await setAside(dir, file);
    else await inDir.removeEntry(file.name);
  }
  if ((await files(outDir)).length > 0) return { ...run, waiting: true };
  const batch = await deps.create();
  if (batch) {
    await write(outDir, batch.name, batch.bytes);
    run.written = batch.name;
  }
  return run;
}
