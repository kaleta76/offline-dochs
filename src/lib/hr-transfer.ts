// Prenos dávok s HR Accessom v Správe (migrácia 0047). Databáza prideľuje poradie, určuje mesiace a rozhoduje o prijatí;
// tu sa dávka zostaví z doterajších exportov a rozloží sa dávka z HR. Všetko beží pod prihlásením správcu.
import { z } from "zod";
import { supabase } from "@/integrations/supabase/client";
import { checkAccessConfig, parseImportResult } from "./access-config";
import {
  batchFileName,
  batchJson,
  buildBatch,
  CLIENT_VOIDS_FILE,
  fromBase64,
  parseBatch,
  sha256Bytes,
  toBase64,
  utf8,
  type BatchFile,
  type BatchHead,
  type ParsedBatch,
} from "./hr-batch";
import { hrImportSchema } from "./hr-data";
import {
  decryptEnvelope,
  isEnvelope,
  parseKeyFile,
  verifyEnvelope,
  type KeyFile,
} from "./hr-envelope";
import { hrSealBatch, hrServerKey, hrUnwrapKey } from "./hr-envelope.functions";
import { isMissingFunction } from "./rpc-helpers";
import { buildClientVoidsCsv, clientVoidsSchema } from "./void-export";

export interface TransferClient {
  rpc(
    fn: string,
    args?: Record<string, unknown>,
  ): PromiseLike<{ data: unknown; error: { message: string; code?: string | null } | null }>;
}
const db = supabase as unknown as TransferClient;

/** Databáza ešte nemá migráciu 0047. */
export class TransferUnavailable extends Error {}

async function call(
  client: TransferClient,
  fn: string,
  args: Record<string, unknown> = {},
): Promise<unknown> {
  const { data, error } = await client.rpc(fn, args);
  if (!error) return data;
  if (isMissingFunction(error))
    throw new TransferUnavailable(
      "Databáza ešte nevie prenášať dávky. Najprv treba spustiť migráciu 0047.",
    );
  if (/statement timeout|canceling statement/i.test(error.message))
    throw new Error("Spracovanie trvalo príliš dlho a databáza ho prerušila. Nič sa nezapísalo.");
  throw new Error(error.message);
}
function check<T>(schema: z.ZodType<T>, data: unknown): T {
  const r = schema.safeParse(data);
  if (!r.success) throw new Error("Neočakávaná odpoveď databázy, nič sa nepovažuje za zapísané.");
  return r.data;
}

const int = z.number().int();
const resultSchema = z
  .looseObject({
    result: z.string(),
    new: int.optional(),
    known: int.optional(),
    waiting: int.optional(),
    failed: int.optional(),
    reason: z.string().optional(),
  })
  .nullable();
const peerKeySchema = z.object({
  sign_id: z.string(),
  enc_id: z.string(),
  sign_key: z.string(),
  enc_key: z.string(),
  fingerprint: z.string(),
  added_at: z.string(),
  revoked_at: z.string().nullable(),
});
const overviewSchema = z.object({
  /** Od migrácie 0049; bez nej sa šifrovanie neponúka. */
  organization_id: z.string().optional(),
  streams: z.array(
    z.object({
      stream: z.string(),
      enabled: z.boolean(),
      from_month: z.string(),
      restored: z.boolean(),
      resend_all: z.boolean(),
      peer_seen_at: z.string().nullable(),
      pending_receipts: int,
      overdue: int,
      encrypted: z.boolean().default(false),
      keys: z.array(peerKeySchema).default([]),
    }),
  ),
  kiosks: z.array(
    z.object({
      id: z.string(),
      label: z.string().nullable(),
      last_contact: z.string().nullable(),
      waiting: int.nullable(),
    }),
  ),
  batches: z.array(
    z.object({
      stream: z.string(),
      direction: z.enum(["SRV_HR", "HR_SRV"]),
      batch_id: z.string(),
      seq: int,
      created_at: z.string(),
      state: z.enum(["PREPARED", "SENT", "RECEIVED", "PROCESSED", "REJECTED", "SUPERSEDED"]),
      sent_at: z.string().nullable(),
      done_at: z.string().nullable(),
      result: resultSchema,
      downloadable: z.boolean(),
      months: z.array(z.object({ month: z.string(), final: z.boolean() })),
      code: z.string().nullable(),
      overdue: z.boolean(),
    }),
  ),
});
export type TransferOverview = z.infer<typeof overviewSchema>;
export type TransferBatch = TransferOverview["batches"][number];
export type TransferStream = TransferOverview["streams"][number];

export const loadTransfer = async (client = db) =>
  check(overviewSchema, await call(client, "hr_transfer_overview"));
export const setTransfer = (enabled: boolean, from: string | null, client = db) =>
  call(client, "hr_transfer_set", { _enabled: enabled, _from: from ? `${from}-01` : null });
export const newGeneration = (client = db) =>
  call(client, "hr_transfer_new_generation", { _stream: "HR1", _confirm: true });

const headSchema = z.object({
  kind: z.enum(["BATCH", "RECEIPT"]),
  organization_id: z.string(),
  stream: z.string(),
  direction: z.literal("SRV_HR"),
  generation: z.string(),
  seq: int,
  batch_id: z.string(),
  created_at: z.string(),
  last_processed: z.object({ generation: z.string(), seq: int, batch_id: z.string() }).nullable(),
  sources: z.array(
    z.object({
      device_id: z.string(),
      last_contact: z.string().nullable(),
      waiting: int.nullable(),
    }),
  ),
  receipts: z.array(
    z.object({
      batch_id: z.string(),
      sha256: z.string(),
      result: z.enum(["RECEIVED", "PROCESSED", "REJECTED", "SUPERSEDED"]),
      at: z.string(),
      new: int,
      known: int,
      waiting: int,
      failed: int,
      reason: z.string(),
    }),
  ),
  months: z.array(z.string().regex(/^\d{4}-\d{2}$/)).optional(),
});

export interface Download {
  name: string;
  bytes: Uint8Array<ArrayBuffer>;
}
/** Jeden mesiac doterajších exportov; vracia aj prázdny súbor (len hlavička a pätička). */
export type MonthExport = (ym: {
  year: number;
  month: number;
}) => Promise<{ filename: string; csv: string }>;

/** Schválené zneplatnenia razení z klienta, ktoré HR ešte neurobila; server bez migrácie 0052 ich nemá. */
async function loadClientVoids(client: TransferClient) {
  const { data, error } = await client.rpc("client_void_export");
  if (error && isMissingFunction(error)) return [];
  if (error) throw new Error(error.message);
  return check(clientVoidsSchema, data);
}

/** Vytvorí dávku pre HR, uloží ju a vydá na stiahnutie. Kým sa neuloží celá, nikde nie je ako platná. */
export async function createBatch(
  punches: MonthExport,
  voids: MonthExport,
  onProgress: (text: string) => void = () => undefined,
  encrypted = false,
  client = db,
): Promise<Download> {
  const h = check(headSchema, await call(client, "hr_batch_prepare", { _stream: "HR1" }));
  const files: BatchFile[] = [];
  for (const ym of h.months ?? []) {
    onProgress(`Pripravujem ${Number(ym.slice(5))}/${ym.slice(0, 4)}…`);
    const at = { year: Number(ym.slice(0, 4)), month: Number(ym.slice(5)) };
    for (const part of [await punches(at), await voids(at)])
      files.push({ name: part.filename, bytes: utf8(part.csv) });
  }
  const clientVoids = await loadClientVoids(client);
  if (clientVoids.length > 0)
    files.push({ name: CLIENT_VOIDS_FILE, bytes: utf8(await buildClientVoidsCsv(clientVoids)) });
  const bytes = await buildBatch(h, files);
  onProgress("Ukladám dávku…");
  await call(client, "hr_batch_store", {
    _batch: h.batch_id,
    _content: toBase64(bytes),
    _sha: await sha256Bytes(bytes),
  });
  return encrypted ? sealedBatch(h.batch_id) : downloadBatch(h.batch_id, client);
}

/** Zašifrovaná uložená dávka (null = len potvrdenia). Obal je zakaždým iný, dávka vnútri tá istá. */
export async function sealedBatch(batchId: string | null): Promise<Download> {
  const r = await hrSealBatch({ data: { batch: batchId } });
  return { name: r.name, bytes: fromBase64(r.content) };
}

/** Vždy tie isté bajty; prvé stiahnutie dávku označí ako odoslanú. */
export async function downloadBatch(batchId: string, client = db): Promise<Download> {
  const d = check(
    z.object({
      stream: z.string(),
      seq: int,
      batch_id: z.string(),
      sha256: z.string(),
      content: z.string(),
    }),
    await call(client, "hr_batch_download", { _batch: batchId }),
  );
  const bytes = fromBase64(d.content);
  if ((await sha256Bytes(bytes)) !== d.sha256)
    throw new Error("Dávka sa nestiahla celá. Skúste to znova.");
  return { name: batchFileName({ ...d, kind: "BATCH", direction: "SRV_HR" }), bytes };
}

export async function createReceipt(client = db): Promise<Download> {
  const h: BatchHead = check(
    headSchema,
    await call(client, "hr_receipt_prepare", { _stream: "HR1" }),
  );
  return { name: batchFileName(h), bytes: await buildBatch(h, []) };
}

export const confirmBatch = async (batchId: string, code: string, client = db) =>
  check(z.string(), await call(client, "hr_batch_confirm", { _batch: batchId, _code: code }));

const acceptSchema = z.object({
  status: z.enum([
    "preview",
    "processed",
    "already",
    "superseded",
    "rejected",
    "generation",
    "receipts",
  ]),
  reason: z.string().nullish(),
  closures: hrImportSchema.nullish(),
  config: z.unknown().optional(),
  receipts: int.nullish(),
  result: resultSchema.optional(),
  code: z.string().nullish(),
});
export type AcceptResult = z.infer<typeof acceptSchema>;

export interface AcceptOptions {
  dryRun: boolean;
  /** Od ktorého mesiaca („RRRR-MM“) platia nastavenia z dávky. */
  configFrom?: string | null;
  /** Správca potvrdil, že databáza HR má nové označenie. */
  newGeneration?: boolean;
}

export async function acceptBatch(
  b: ParsedBatch,
  o: AcceptOptions,
  client = db,
): Promise<AcceptResult> {
  return check(
    acceptSchema,
    await call(client, "hr_batch_accept", {
      _head: b.head,
      _sha: b.sha256,
      _closures: batchJson(b.files, "dochs_closures.json"),
      _config: batchJson(b.files, "dochs_config.json"),
      _dry_run: o.dryRun,
      _config_from: o.configFrom ? `${o.configFrom}-01` : null,
      _new_generation: o.newGeneration ?? false,
    }),
  );
}
export const rejectBatch = async (b: ParsedBatch, client = db) =>
  check(
    acceptSchema,
    await call(client, "hr_batch_reject", { _head: b.head, _sha: b.sha256, _reason: "CONTENT" }),
  );

// ------------------------------------------------------------------ šifrovanie (kontrakt 1.11.0, migrácia 0049)
export interface ServerKey extends Download {
  fingerprint: string;
}
/** Verejný kľúč aplikácie pre HR Access; null, keď ho server nemá. */
export async function serverKey(): Promise<ServerKey | null> {
  const r = await hrServerKey();
  if (!r) return null;
  return { name: "aplikacia_HR1.dochsk", bytes: fromBase64(r.file), fingerprint: r.fingerprint };
}
/** Overí súbor s kľúčom z HR; pridá sa až po porovnaní odtlačku. */
export async function readHrKey(bytes: Download["bytes"], organizationId: string) {
  const k = await parseKeyFile(bytes);
  if (k.side !== "HR")
    throw new Error("Toto je kľúč aplikácie. Vyberte kľúč, ktorý vytvoril HR Access.");
  if (k.organization_id !== organizationId || k.stream !== "HR1")
    throw new Error("Kľúč patrí inej organizácii alebo inej databáze HR.");
  return k;
}
export const addHrKey = async (k: KeyFile, client = db) => {
  const f = check(
    z.string(),
    await call(client, "hr_key_add", {
      _stream: k.stream,
      _sign_key: k.sign_key,
      _enc_key: k.enc_key,
    }),
  );
  if (f !== k.fingerprint) throw new Error("Databáza spočítala iný odtlačok. Kľúč zrušte.");
};
export const revokeHrKey = (signId: string, client = db) =>
  call(client, "hr_key_revoke", { _stream: "HR1", _sign_id: signId });
export const setEncryption = (on: boolean, client = db) =>
  call(client, "hr_encryption_set", { _stream: "HR1", _on: on });

/** Súbor z HR: zašifrovaný overí a otvorí, nešifrovaný pri zapnutom šifrovaní odmietne. */
export async function openIncoming(
  bytes: Download["bytes"],
  stream: Pick<TransferStream, "encrypted" | "keys">,
  organizationId: string | undefined,
): Promise<ParsedBatch> {
  if (!isEnvelope(bytes)) {
    if (stream.encrypted)
      throw new Error(
        "Šifrovanie je zapnuté, nešifrovaný súbor sa neprijíma. Zapnite šifrovanie aj v HR Accesse a dávku vytvorte znova.",
      );
    return parseBatch(bytes);
  }
  const keys = stream.keys.filter((k) => !k.revoked_at);
  if (!organizationId || !keys.length)
    throw new Error("Súbor je zašifrovaný, ale nie je pridaný žiadny platný kľúč HR.");
  const envelope = await verifyEnvelope(
    bytes,
    { organization_id: organizationId, stream: "HR1", direction: "HR_SRV" },
    keys,
  );
  const { cek } = await hrUnwrapKey({ data: { recipients: envelope.recipients } });
  const batch = await parseBatch(await decryptEnvelope(envelope, fromBase64(cek)));
  const h = batch.head;
  if (
    h.organization_id !== organizationId ||
    h.stream !== envelope.stream ||
    h.direction !== envelope.direction
  )
    throw new Error("Obsah nepatrí k obalu. Súbor sa nepoužil.");
  return batch;
}

/** Otvorí súbor z HR a odmietne dávku opačného smeru. */
export async function readIncoming(
  file: File,
  stream: Pick<TransferStream, "encrypted" | "keys">,
  organizationId: string | undefined,
): Promise<ParsedBatch> {
  const b = await openIncoming(new Uint8Array(await file.arrayBuffer()), stream, organizationId);
  if (b.head.direction !== "HR_SRV")
    throw new Error("Toto je dávka pre HR. Prijíma sa v HR Accesse, nie tu.");
  return b;
}
export function checkBatchConfig(b: ParsedBatch) {
  const config = batchJson(b.files, "dochs_config.json");
  const problems = config ? checkAccessConfig(config).errors : [];
  if (problems.length)
    throw new Error(`Nastavenia v dávke majú chyby (${problems.length}): ${problems[0]}`);
}
/** Dávka mení nastavenia výpočtu: správca musí vybrať, od ktorého mesiaca platia. */
export const configNeedsConsent = (r: AcceptResult) =>
  r.status === "preview" && parseImportResult(r.config)?.status === "preview";

/** Prijme súbor bez otázok; keď by sa bolo treba opýtať, nič nezapíše a vráti `decide`. */
export async function acceptFile(
  file: File,
  stream: Pick<TransferStream, "encrypted" | "keys">,
  organizationId: string,
  configFrom: string,
  client = db,
): Promise<AcceptResult | "decide"> {
  const b = await readIncoming(file, stream, organizationId);
  checkBatchConfig(b);
  const r = await acceptBatch(b, { dryRun: true, configFrom }, client);
  if (r.status === "generation" || configNeedsConsent(r)) return "decide";
  return acceptBatch(b, { dryRun: false, configFrom }, client);
}
