// Kontraktový test 1.11.0: šifrovaný obal dávky (contract/tools/envelope.mjs). Súkromné kľúče sa v repozitári nedržia, vznikajú tu pri každom behu.
import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { beforeAll, describe, expect, it } from "vitest";
// @ts-expect-error referencia je čistý JavaScript bez typov
import * as env from "../tools/envelope.mjs";
import * as app from "../../src/lib/hr-envelope";

const dir = join(dirname(fileURLToPath(import.meta.url)), "..", "examples");
const read = (name: string) => new Uint8Array(readFileSync(join(dir, name)));
const ORG = "0b6f2f0e-5a7e-4b8e-9a43-2c1d5e7a9f01";
const OTHER = "0b6f2f0e-5a7e-4b8e-9a43-2c1d5e7a9f02";
const at = "2026-12-01T05:30:00Z";
const meta = {
  envelope_id: "e0000000-0000-4000-8000-000000000001",
  organization_id: ORG,
  stream: "HR1",
  direction: "SRV_HR",
};
const plain = read("batch_srv_hr_example.dochs");

async function party(side: string, org = ORG, stream = "HR1") {
  const keys = await env.newKeys();
  const file = await env.buildKeyFile({ organization_id: org, side, stream, created_at: at }, keys);
  return {
    file,
    ...(await env.parseKeyFile(file)),
    signKey: keys.sign.privateKey,
    decKey: keys.enc.privateKey,
  };
}
type Party = Awaited<ReturnType<typeof party>>;
let srv: Party, hr1: Party, hr2: Party, stranger: Party;

describe("šifrovaný obal – kontrakt 1.11.0", () => {
  beforeAll(async () => {
    [srv, hr1, hr2, stranger] = await Promise.all([
      party("SRV"),
      party("HR"),
      party("HR"),
      party("HR"),
    ]);
  }, 60_000);

  it("obaja ľudia z HR otvoria ten istý obal a dostanú pôvodné bajty, cudzí nie", async () => {
    const raw = await env.seal(plain, meta, srv, [hr1, hr2]);
    for (const p of [hr1, hr2])
      expect(env.toB64((await env.open(raw, [srv], p)).plain)).toBe(env.toB64(plain));
    await expect(env.open(raw, [srv], stranger)).rejects.toThrow("nie je určený");
    const text = new TextDecoder("latin1").decode(raw);
    expect(text).not.toContain("punches_");
    expect(text).not.toContain("batch_id");
  });
  it("každý zmenený, chýbajúci alebo pridaný bajt sa odhalí pred dešifrovaním", async () => {
    const raw = await env.seal(plain, meta, srv, [hr1]);
    for (let i = 0; i < raw.length; i += 41) {
      const bad = raw.slice();
      bad[i] ^= 1;
      await expect(env.verify(bad, [srv]), String(i)).rejects.toThrow();
    }
    await expect(env.verify(raw.slice(0, -1), [srv])).rejects.toThrow("neúplný");
    await expect(env.verify(env.concat(raw, new Uint8Array([0])), [srv])).rejects.toThrow("navyše");
  });
  it("cudzí podpis, iná organizácia, inštancia ani opačný smer neprejde", async () => {
    await expect(env.verify(await env.seal(plain, meta, stranger, [hr1]), [srv])).rejects.toThrow(
      "neznámy kľúč",
    );
    await expect(
      env.verify(await env.seal(plain, { ...meta, organization_id: OTHER }, srv, [hr1]), [srv]),
    ).rejects.toThrow("neznámy kľúč");
    await expect(
      env.verify(await env.seal(plain, { ...meta, stream: "HR2" }, srv, [hr1]), [srv]),
    ).rejects.toThrow("neznámy kľúč");
    await expect(
      env.verify(await env.seal(plain, { ...meta, direction: "HR_SRV" }, srv, [hr1]), [srv]),
    ).rejects.toThrow("neznámy kľúč");
    // podpis vymenený za vlastný, aj keď sa útočník vydáva za server
    const forged = await env.seal(
      plain,
      meta,
      { sign_id: srv.sign_id, signKey: stranger.signKey },
      [hr1],
    );
    await expect(env.verify(forged, [srv])).rejects.toThrow("podpis obalu nesedí");
  });
  it("súbor s kľúčom: odtlačok sa mení s každou hodnotou a zmena sa odhalí", async () => {
    expect(srv.fingerprint).toMatch(/^([0-9A-HJKMNP-TV-Z]{4}-){3}[0-9A-HJKMNP-TV-Z]{4}$/);
    expect(new Set([srv, hr1, hr2, stranger].map((p) => p.fingerprint)).size).toBe(4);
    for (let i = 0; i < srv.file.length; i += 23) {
      const bad = srv.file.slice();
      bad[i] ^= 1;
      await expect(env.parseKeyFile(bad), String(i)).rejects.toThrow();
    }
  });
  it("aplikácia a referencia si navzájom rozumejú", async () => {
    const expected = { organization_id: ORG, stream: "HR1", direction: "SRV_HR" as const };
    expect(await app.parseKeyFile(srv.file)).toMatchObject({
      fingerprint: srv.fingerprint,
      sign_id: srv.sign_id,
      enc_id: srv.enc_id,
    });
    const mine = await app.seal(plain, expected, srv, [hr1, hr2]);
    expect(env.toB64((await env.open(mine.bytes, [srv], hr2)).plain)).toBe(env.toB64(plain));
    const e = await app.verifyEnvelope(await env.seal(plain, meta, srv, [hr1]), expected, [srv]);
    const cek = await crypto.subtle.decrypt(
      { name: "RSA-OAEP" },
      hr1.decKey,
      env.fromB64(e.recipients[0]!.wrapped),
    );
    expect(env.toB64(await app.decryptEnvelope(e, new Uint8Array(cek)))).toBe(env.toB64(plain));
    const file = await app.buildKeyFile(srv, at, srv.signKey);
    expect((await env.parseKeyFile(file)).fingerprint).toBe(srv.fingerprint);
    const golden = await app.parseKeyFile(read("key_srv_example.dochsk"));
    await app.verifyEnvelope(read("envelope_srv_hr_example.dochsx"), expected, [golden]);
  });
  it("aplikácia odmietne každú zmenu, cudzí kľúč, inú organizáciu aj opačný smer", async () => {
    const expected = { organization_id: ORG, stream: "HR1", direction: "SRV_HR" as const };
    const raw = await env.seal(plain, meta, srv, [hr1]);
    for (let i = 0; i < raw.length; i += 41) {
      const bad = raw.slice();
      bad[i] ^= 1;
      await expect(app.verifyEnvelope(bad, expected, [srv]), String(i)).rejects.toThrow();
    }
    for (let i = 0; i < srv.file.length; i += 23) {
      const bad = srv.file.slice();
      bad[i] ^= 1;
      await expect(app.parseKeyFile(bad), String(i)).rejects.toThrow();
    }
    await expect(app.verifyEnvelope(raw, expected, [stranger])).rejects.toThrow("nie je pridaný");
    await expect(
      app.verifyEnvelope(raw, { ...expected, organization_id: OTHER }, [srv]),
    ).rejects.toThrow("inej organizácii");
    await expect(
      app.verifyEnvelope(raw, { ...expected, direction: "HR_SRV" }, [srv]),
    ).rejects.toThrow("dávka pre HR");
  });
  it("zlatý obal sedí so zlatým kľúčom", async () => {
    const key = await env.parseKeyFile(read("key_srv_example.dochsk"));
    const v = await env.verify(read("envelope_srv_hr_example.dochsx"), [key]);
    expect(v).toMatchObject({ direction: "SRV_HR", stream: "HR1", size: String(plain.length) });
    expect(v.recipients).toHaveLength(2);
    expect(env.fileName(v.envelope_id)).toBe("prenos_e0000000.dochsx");
  });
});
