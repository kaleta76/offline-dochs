// Prenos dávok s HR Accessom v Správe (migrácia 0047). Databáza prideľuje poradie, určuje mesiace a rozhoduje o prijatí;
// tu sa dávka zostaví z doterajších exportov a rozloží sa dávka z HR. Všetko beží pod prihlásením správcu.
import { z } from "zod";
import { supabase } from "@/integrations/supabase/client";
import {
  batchFileName,
  batchJson,
  buildBatch,
  fromBase64,
  sha256Bytes,
  toBase64,
  utf8,
  type BatchFile,
  type BatchHead,
  type ParsedBatch,
} from "./hr-batch";
import { hrImportSchema } from "./hr-data";
import { isMissingFunction } from "./rpc-helpers";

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
const overviewSchema = z.object({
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

/** Vytvorí dávku pre HR, uloží ju a vydá na stiahnutie. Kým sa neuloží celá, nikde nie je ako platná. */
export async function createBatch(
  punches: MonthExport,
  voids: MonthExport,
  onProgress: (text: string) => void = () => undefined,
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
  const bytes = await buildBatch(h, files);
  onProgress("Ukladám dávku…");
  await call(client, "hr_batch_store", {
    _batch: h.batch_id,
    _content: toBase64(bytes),
    _sha: await sha256Bytes(bytes),
  });
  return downloadBatch(h.batch_id, client);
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
