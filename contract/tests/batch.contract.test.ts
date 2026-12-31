// Kontraktový test 1.10.0: aplikácia rozloží zlaté dávky a zostaví z nich bajt po bajte to isté (contract/tools/verify_batch.py).
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vitest";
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
  type BatchHead,
} from "../../src/lib/hr-batch";
import { buildClientVoidsCsv, clientVoidsSchema } from "../../src/lib/void-export";

const dir = join(dirname(fileURLToPath(import.meta.url)), "..", "examples");
const read = (name: string) => new Uint8Array(readFileSync(join(dir, name)));
const SRV = "batch_srv_hr_example.dochs";
const HR = "batch_hr_srv_example.dochs";
const REC = "batch_receipt_example.dochs";
const CLIENT = "batch_srv_hr_client_voids_example.dochs";

describe("dávka s HR – kontrakt 1.10.0", () => {
  it.each([SRV, CLIENT, HR, REC])("%s: rozloženie a zostavenie dá tie isté bajty", async (name) => {
    const raw = read(name);
    const b = await parseBatch(raw);
    expect(toBase64(await buildBatch(b.head, b.files))).toBe(toBase64(raw));
    expect(toBase64(fromBase64(toBase64(raw)))).toBe(toBase64(raw));
    expect(b.sha256).toBe(await sha256Bytes(raw));
  });
  it("vložené súbory sú nezmenené a potvrdenie patrí k dávke", async () => {
    const srv = await parseBatch(read(SRV));
    const hr = await parseBatch(read(HR));
    expect(srv.files.map((f) => f.name)).toEqual(["punches_202611.csv", "voids_202611.csv"]);
    expect(toBase64(srv.files[0]!.bytes)).toBe(toBase64(read("punches_example.csv")));
    expect(hr.head.receipts[0]).toMatchObject({ sha256: srv.sha256, result: "PROCESSED", new: 7 });
    expect(hr.head.last_processed?.batch_id).toBe(srv.head.batch_id);
    expect(batchJson(hr.files, "dochs_closures.json")).toHaveProperty("closures_version");
    expect(batchJson(srv.files, "dochs_closures.json")).toBeNull();
    expect(batchFileName(srv.head)).toBe("davka_HR1_SRV_HR_000012_ba7c0000.dochs");
    expect(batchFileName((await parseBatch(read(REC))).head)).toBe(
      "potvrdenie_HR1_HR_SRV_ba7c0002.dochs",
    );
  });
  it("zneplatnenia razení z klienta: aplikácia dá presne zlatý súbor a v dávke je najviac raz", async () => {
    const golden = read("client_voids_example.csv");
    const rows = new TextDecoder()
      .decode(golden)
      .split("\r\n")
      .slice(1, -2)
      .map((l) => l.split(";").map((x) => x.replace(/"/g, "")))
      .map(([, organization_id, personnel_number, at, code, direction, voided_at]) => ({
        organization_id,
        personnel_number,
        at,
        code,
        direction,
        voided_at,
      }));
    expect(rows).toHaveLength(2);
    expect(toBase64(utf8(await buildClientVoidsCsv(clientVoidsSchema.parse(rows))))).toBe(
      toBase64(golden),
    );
    const { head, files } = await parseBatch(read(CLIENT));
    expect(files.map((f) => f.name)).toEqual([CLIENT_VOIDS_FILE]);
    const srv = await parseBatch(read(SRV));
    await expect(
      parseBatch(await buildBatch(head, [...srv.files, ...files])),
    ).resolves.toBeTruthy();
    await expect(parseBatch(await buildBatch(head, [...files, ...files]))).rejects.toThrow(
      "Hlavička",
    );
  });
  it("zmenený, chýbajúci alebo pridaný bajt sa zistí", async () => {
    for (const name of [SRV, REC]) {
      const raw = read(name);
      for (let i = 0; i < raw.length; i += 13) {
        const changed = raw.slice();
        changed[i] = changed[i]! ^ 1;
        await expect(parseBatch(changed), `${name} ${i}`).rejects.toThrow();
        await expect(parseBatch(raw.slice(0, i)), `${name} ${i}`).rejects.toThrow();
      }
      await expect(parseBatch(new Uint8Array([...raw, 10]))).rejects.toThrow("poškodený");
    }
  });
  it("neplatná hlavička sa odmietne aj so správnym odtlačkom", async () => {
    const { head, files } = await parseBatch(read(SRV));
    const build = async (h: Partial<BatchHead>, f = files) =>
      parseBatch(await buildBatch({ ...head, ...h }, f));
    const receipt = {
      batch_id: head.generation,
      sha256: "a".repeat(64),
      result: "PROCESSED" as const,
      at: head.created_at,
      new: 1,
      known: 0,
      waiting: 0,
      failed: 0,
      reason: "-",
    };
    await expect(build({ receipts: [receipt] })).resolves.toBeTruthy();
    const wrong: [Partial<BatchHead>, typeof files?][] = [
      [{ seq: 0 }],
      [{ stream: "../X" }],
      [{ batch_id: "x" }],
      [{ created_at: "2026-02-30T00:00:00Z" }],
      [{ direction: "HR_SRV" }],
      [{ kind: "RECEIPT", seq: 0 }],
      [{ last_processed: { generation: head.generation, seq: 0, batch_id: head.batch_id } }],
      [{ receipts: [receipt, receipt] }],
      [{ receipts: [{ ...receipt, reason: "CONTENT" }] }],
      [{ receipts: [{ ...receipt, result: "RECEIVED" }] }],
      [{}, []],
      [{}, files.slice(0, 1)],
      [{}, [{ name: "punches_20261130_2030.csv", bytes: utf8("x") }]],
    ];
    for (const [h, f] of wrong)
      await expect(build(h, f), JSON.stringify(h)).rejects.toThrow("Hlavička");
  });
  it("cudzí súbor a novšia verzia majú vlastné vysvetlenie", async () => {
    await expect(parseBatch(read("punches_example.csv"))).rejects.toThrow("nie je dávka");
    await expect(parseBatch(utf8("#DOCHS-DAVKA;2\n"))).rejects.toThrow("aktualizovať aplikáciu");
  });
});
