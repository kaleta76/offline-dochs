// Dávka a potvrdenie medzi aplikáciou a HR Accessom (kontrakt 1.10.0 a doplnok 1.12.0, protokol 1, contract/README.md; rovnaké pravidlá má
// contract/tools/verify_batch.py). Čistý modul: riadková hlavička ASCII a hneď za ňou bajty súborov bez zmeny.
// Poradie, mesiace, stavy a prijatie rieši databáza (migrácia 0047, src/lib/hr-transfer.ts).

export const BATCH_MAGIC = "#DOCHS-DAVKA;1";
export const BATCH_MAX_BYTES = 50 * 1024 * 1024;
/** Schválené zneplatnenia razení z klienta v Accesse (kontrakt 1.12.0), v dávke najviac raz. */
export const CLIENT_VOIDS_FILE = "client_voids.csv";
const MAX_HEADER = 256 * 1024;
const MAX_LIST = 200;
const KEYS = [
  "kind",
  "organization_id",
  "stream",
  "direction",
  "generation",
  "seq",
  "batch_id",
  "created_at",
  "last_processed",
] as const;
const REASONS = [
  "DAMAGED",
  "WRONG_ORGANIZATION",
  "WRONG_STREAM",
  "UNKNOWN_PROTOCOL",
  "BAD_SIGNATURE",
  "GENERATION",
  "DUPLICATE_SEQ",
  "CONTENT",
  "INTERNAL",
];

export interface BatchReceipt {
  batch_id: string;
  sha256: string;
  result: "RECEIVED" | "PROCESSED" | "REJECTED" | "SUPERSEDED";
  at: string;
  new: number;
  known: number;
  waiting: number;
  failed: number;
  reason: string;
}
export interface BatchSource {
  device_id: string;
  last_contact: string | null;
  waiting: number | null;
}
export interface BatchHead {
  kind: "BATCH" | "RECEIPT";
  organization_id: string;
  stream: string;
  direction: "SRV_HR" | "HR_SRV";
  generation: string;
  seq: number;
  batch_id: string;
  created_at: string;
  last_processed: { generation: string; seq: number; batch_id: string } | null;
  sources: BatchSource[];
  receipts: BatchReceipt[];
}
export interface BatchFile {
  name: string;
  bytes: Uint8Array<ArrayBuffer>;
}

const enc = new TextEncoder();
export const utf8 = (text: string): Uint8Array<ArrayBuffer> => new Uint8Array(enc.encode(text));

export async function sha256Bytes(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const buf = await crypto.subtle.digest("SHA-256", bytes);
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function concat(parts: Uint8Array[]): Uint8Array<ArrayBuffer> {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
}

export async function buildBatch(
  h: BatchHead,
  files: BatchFile[],
): Promise<Uint8Array<ArrayBuffer>> {
  const lp = h.last_processed;
  const lines = [
    BATCH_MAGIC,
    `kind=${h.kind}`,
    `organization_id=${h.organization_id}`,
    `stream=${h.stream}`,
    `direction=${h.direction}`,
    `generation=${h.generation}`,
    `seq=${h.seq}`,
    `batch_id=${h.batch_id}`,
    `created_at=${h.created_at}`,
    `last_processed=${lp ? `${lp.generation};${lp.seq};${lp.batch_id}` : "-"}`,
    ...h.sources.map((s) => `source=${s.device_id};${s.last_contact ?? "-"};${s.waiting ?? "?"}`),
    ...h.receipts.map(
      (r) =>
        `receipt=${r.batch_id};${r.sha256};${r.result};${r.at};${r.new};${r.known};${r.waiting};${r.failed};${r.reason}`,
    ),
  ];
  for (const f of files)
    lines.push(`file=${f.name};${f.bytes.length};${await sha256Bytes(f.bytes)}`);
  const head = utf8(lines.join("\n") + "\n");
  return concat([
    head,
    utf8(`header_sha256=${await sha256Bytes(head)}\n`),
    ...files.map((f) => f.bytes),
  ]);
}

export function batchFileName(
  h: Pick<BatchHead, "kind" | "stream" | "direction" | "seq" | "batch_id">,
): string {
  const id = h.batch_id.slice(0, 8);
  return h.kind === "RECEIPT"
    ? `potvrdenie_${h.stream}_${h.direction}_${id}.dochs`
    : `davka_${h.stream}_${h.direction}_${String(h.seq).padStart(6, "0")}_${id}.dochs`;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const SHA = /^[0-9a-f]{64}$/;
const isUtc = (s: string | undefined): s is string =>
  !!s &&
  /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(s) &&
  !Number.isNaN(Date.parse(s)) &&
  new Date(s).toISOString().slice(0, 19) + "Z" === s;
const num = (s: string | undefined): number | null => {
  if (!s || !/^(0|[1-9]\d{0,9})$/.test(s)) return null;
  const n = Number(s);
  return n <= 2147483647 ? n : null;
};

export class BatchError extends Error {}
const bad = (text: string): never => {
  throw new BatchError(text);
};
const DAMAGED = "Súbor je poškodený alebo neúplný. Preneste ho znova.";

export interface ParsedBatch {
  head: BatchHead;
  files: BatchFile[];
  sha256: string;
}

/** Rozloží dávku a overí celý obal. Pri akejkoľvek chybe vyhodí BatchError a nič z obsahu sa nesmie použiť. */
export async function parseBatch(raw: Uint8Array<ArrayBuffer>): Promise<ParsedBatch> {
  if (raw.length > BATCH_MAX_BYTES) bad("Súbor je príliš veľký (najviac 50 MB).");
  const ascii = (from: number, to: number) => {
    let s = "";
    for (let i = from; i < Math.min(to, raw.length); i++) s += String.fromCharCode(raw[i]!);
    return s;
  };
  const first = ascii(0, 40).split("\n")[0]!;
  if (first !== BATCH_MAGIC)
    bad(
      first.startsWith("#DOCHS-DAVKA;")
        ? "Dávka je z novšej verzie HR Accessu. Najprv treba aktualizovať aplikáciu."
        : "Toto nie je dávka z HR. Vyberte súbor .dochs.",
    );
  const text = ascii(0, MAX_HEADER);
  const mark = text.indexOf("\nheader_sha256=");
  const end = mark < 0 ? -1 : text.indexOf("\n", mark + 1);
  if (end < 0) bad(DAMAGED);
  if (text.slice(mark + 15, end) !== (await sha256Bytes(raw.slice(0, mark + 1)))) bad(DAMAGED);
  const headText = text.slice(0, mark);
  if (!/^[\n\x20-\x7e]*$/.test(headText)) bad(DAMAGED);

  const wrong = "Hlavička dávky nemá platný tvar.";
  const lines = headText
    .split("\n")
    .slice(1)
    .map((l) => {
      const i = l.indexOf("=");
      return [i < 0 ? l : l.slice(0, i), i < 0 ? "" : l.slice(i + 1)] as const;
    });
  if (KEYS.some((k, i) => lines[i]?.[0] !== k)) bad(wrong);
  const v = Object.fromEntries(lines.slice(0, KEYS.length)) as Record<
    (typeof KEYS)[number],
    string
  >;
  const seq = num(v.seq) ?? bad(wrong);
  const okHead =
    ["BATCH", "RECEIPT"].includes(v.kind) &&
    ["SRV_HR", "HR_SRV"].includes(v.direction) &&
    /^[A-Z0-9]{1,12}$/.test(v.stream) &&
    UUID.test(v.organization_id) &&
    UUID.test(v.generation) &&
    UUID.test(v.batch_id) &&
    isUtc(v.created_at);
  if (!okHead) bad(wrong);
  let last: BatchHead["last_processed"] = null;
  if (v.last_processed !== "-") {
    const p = v.last_processed.split(";");
    const n = num(p[1]);
    if (p.length !== 3 || !UUID.test(p[0]!) || !n || !UUID.test(p[2]!)) bad(wrong);
    last = { generation: p[0]!, seq: n!, batch_id: p[2]! };
  }
  const sources: BatchSource[] = [];
  const receipts: BatchReceipt[] = [];
  const specs: { name: string; size: number; sha: string }[] = [];
  const order = ["source", "receipt", "file"];
  let stage = 0;
  for (const [key, value] of lines.slice(KEYS.length)) {
    const at = order.indexOf(key);
    if (at < stage) bad(wrong);
    stage = at;
    const p = value.split(";");
    if (key === "source") {
      const waiting = p[2] === "?" ? null : num(p[2]);
      if (
        p.length !== 3 ||
        !UUID.test(p[0]!) ||
        (p[1] !== "-" && !isUtc(p[1])) ||
        (p[2] !== "?" && waiting === null)
      )
        bad(wrong);
      sources.push({ device_id: p[0]!, last_contact: p[1] === "-" ? null : p[1]!, waiting });
    } else if (key === "receipt") {
      const [a, b, c, d] = p.slice(4, 8).map(num);
      const result = p[2] as BatchReceipt["result"];
      const known = ["RECEIVED", "PROCESSED", "REJECTED", "SUPERSEDED"].includes(result);
      if (
        p.length !== 9 ||
        !UUID.test(p[0]!) ||
        !SHA.test(p[1]!) ||
        !known ||
        !isUtc(p[3]) ||
        [a, b, c, d].some((x) => x == null) ||
        (result === "REJECTED" ? !REASONS.includes(p[8]!) : p[8] !== "-") ||
        (result !== "PROCESSED" && !!(a || b || c || d))
      )
        bad(wrong);
      receipts.push({
        batch_id: p[0]!,
        sha256: p[1]!,
        result,
        at: p[3]!,
        new: a!,
        known: b!,
        waiting: c!,
        failed: d!,
        reason: p[8]!,
      });
    } else {
      const size = num(p[1]);
      if (p.length !== 3 || size === null || !SHA.test(p[2]!)) bad(wrong);
      specs.push({ name: p[0]!, size: size!, sha: p[2]! });
    }
  }
  for (const ids of [
    sources.map((s) => s.device_id),
    receipts.map((r) => r.batch_id),
    specs.map((f) => f.name),
  ])
    if (ids.length > MAX_LIST || new Set(ids).size !== ids.length) bad(wrong);
  if (
    v.kind === "BATCH"
      ? seq === 0 || !specs.length
      : seq !== 0 || specs.length > 0 || sources.length > 0 || !receipts.length
  )
    bad(wrong);
  if (v.direction === "HR_SRV") {
    if (
      sources.length ||
      specs.some((f) => !["dochs_closures.json", "dochs_config.json"].includes(f.name))
    )
      bad(wrong);
  } else {
    const months = (kind: string) =>
      specs
        .filter((f) => f.name.startsWith(kind))
        .map((f) => f.name.slice(kind.length))
        .sort()
        .join();
    if (
      specs.some(
        (f) =>
          f.name !== CLIENT_VOIDS_FILE &&
          !/^(punches|voids)_\d{4}(0[1-9]|1[0-2])\.csv$/.test(f.name),
      ) ||
      months("punches_") !== months("voids_")
    )
      bad(wrong);
  }

  let at = end + 1;
  const files: BatchFile[] = [];
  for (const f of specs) {
    const bytes = raw.slice(at, at + f.size);
    at += f.size;
    if (bytes.length !== f.size || (await sha256Bytes(bytes)) !== f.sha) bad(DAMAGED);
    files.push({ name: f.name, bytes });
  }
  if (at !== raw.length) bad(DAMAGED);
  return {
    head: {
      kind: v.kind as BatchHead["kind"],
      organization_id: v.organization_id,
      stream: v.stream,
      direction: v.direction as BatchHead["direction"],
      generation: v.generation,
      seq,
      batch_id: v.batch_id,
      created_at: v.created_at,
      last_processed: last,
      sources,
      receipts,
    },
    files,
    sha256: await sha256Bytes(raw),
  };
}

/** Vložený súbor JSON (môže mať BOM). */
export function batchJson(files: BatchFile[], name: string): Record<string, unknown> | null {
  const f = files.find((x) => x.name === name);
  if (!f) return null;
  try {
    const doc: unknown = JSON.parse(
      new TextDecoder("utf-8", { fatal: true }).decode(f.bytes).replace(/^\uFEFF/, ""),
    );
    if (typeof doc === "object" && doc !== null && !Array.isArray(doc))
      return doc as Record<string, unknown>;
  } catch {
    /* hlási sa nižšie */
  }
  return bad(`Súbor ${name} v dávke sa nedá prečítať.`);
}

export function toBase64(bytes: Uint8Array): string {
  let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000)
    s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s);
}
export function fromBase64(text: string): Uint8Array<ArrayBuffer> {
  const s = atob(text);
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out;
}
