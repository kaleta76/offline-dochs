// Súkromné kľúče aplikácie na dávky s HR (kontrakt 1.11.0): serverové tajomstvá HR_SIGN_PRIVATE_KEY a HR_ENC_PRIVATE_KEY
// (RSA 3072, PKCS#8 DER v base64; vytvorí ich tools/server/aplikacia/kluce-davky.sh). Nikdy sa nezapisujú do databázy, logov ani odpovedí.
// Tento súbor je len pre server (`*.server.ts`).
import {
  fromBase64,
  parseBatch,
  buildBatch,
  sha256Bytes,
  toBase64,
  type BatchHead,
} from "./hr-batch";
import { buildKeyFile, fingerprintOf, OAEP, PSS, seal, type PeerKey } from "./hr-envelope";

export interface ServerKeys extends PeerKey {
  signKey: CryptoKey;
  decryptKey: CryptoKey;
}

async function load(value: string, alg: typeof OAEP | typeof PSS, use: "sign" | "decrypt") {
  const der = fromBase64(value.trim());
  const key = await crypto.subtle.importKey("pkcs8", der, alg, false, [use]);
  // exportovateľná kópia slúži len na odvodenie verejnej časti
  const copy = await crypto.subtle.importKey("pkcs8", der, alg, true, [use]);
  const jwk = await crypto.subtle.exportKey("jwk", copy);
  if (!jwk.n || !jwk.e) throw new Error("kľúč nie je RSA");
  const pub = await crypto.subtle.importKey(
    "jwk",
    { kty: "RSA", n: jwk.n, e: jwk.e, ext: true },
    alg,
    true,
    [use === "sign" ? "verify" : "encrypt"],
  );
  const spki = new Uint8Array(await crypto.subtle.exportKey("spki", pub));
  if (spki.length !== 422) throw new Error("kľúč nie je RSA 3072");
  return { key, spki: toBase64(spki), id: await sha256Bytes(spki) };
}

let cache: { raw: string; keys: ServerKeys } | null = null;
/** Kľúče z prostredia. Bez nich alebo s neplatnými vráti null; hodnota sa nikdy neloguje. */
export async function loadServerKeys(
  sign: string | undefined = process.env["HR_SIGN_PRIVATE_KEY"],
  enc: string | undefined = process.env["HR_ENC_PRIVATE_KEY"],
): Promise<ServerKeys | null> {
  if (!sign?.trim() || !enc?.trim()) return null;
  const raw = `${sign}|${enc}`;
  if (cache?.raw === raw) return cache.keys;
  try {
    const s = await load(sign, PSS, "sign");
    const e = await load(enc, OAEP, "decrypt");
    if (s.id === e.id) throw new Error("kľúče musia byť rôzne");
    const keys: ServerKeys = {
      signKey: s.key,
      decryptKey: e.key,
      sign_id: s.id,
      sign_key: s.spki,
      enc_id: e.id,
      enc_key: e.spki,
    };
    cache = { raw, keys };
    return keys;
  } catch {
    console.error("[hr-envelope] HR_SIGN_PRIVATE_KEY alebo HR_ENC_PRIVATE_KEY nie je platný kľúč.");
    return null;
  }
}

/** Volanie databázy s právami prihláseného správcu; databáza rozhodne, či ním je. */
export type AdminRpc = (fn: string, args?: Record<string, unknown>) => Promise<unknown>;
interface Overview {
  organization_id?: string;
  streams: {
    stream: string;
    enabled: boolean;
    encrypted?: boolean;
    keys?: (PeerKey & { revoked_at: string | null })[];
  }[];
}

export const NO_SERVER_KEYS =
  "Server nemá kľúče na šifrovanie dávok. Vytvorí ich správca servera skriptom tools/server/aplikacia/kluce-davky.sh.";

async function context(rpc: AdminRpc) {
  const o = (await rpc("hr_transfer_overview")) as Overview;
  const stream = o.streams.find((s) => s.stream === "HR1" && s.enabled);
  if (!o.organization_id || !stream) throw new Error("Prenos dávok s HR nie je zapnutý.");
  return { org: o.organization_id, stream };
}
async function needKeys(keys: ServerKeys | null) {
  if (!keys) throw new Error(NO_SERVER_KEYS);
  return keys;
}

/** Verejný kľúč aplikácie pre HR Access; bez kľúčov na serveri null. */
export async function publicKeyCore(rpc: AdminRpc, keys: ServerKeys | null) {
  const { org } = await context(rpc);
  if (!keys) return null;
  const k = {
    organization_id: org,
    side: "SRV" as const,
    stream: "HR1",
    sign_key: keys.sign_key,
    enc_key: keys.enc_key,
  };
  const file = await buildKeyFile(k, `${new Date().toISOString().slice(0, 19)}Z`, keys.signKey);
  return { file: toBase64(file), fingerprint: await fingerprintOf(k) };
}

/** Zabalí uloženú dávku (batchId) alebo čerstvé potvrdenia (null). Obsah neprichádza z prehliadača, číta ho server z databázy. */
export async function sealCore(rpc: AdminRpc, loaded: ServerKeys | null, batchId: string | null) {
  const keys = await needKeys(loaded);
  const { org, stream } = await context(rpc);
  const recipients = (stream.keys ?? []).filter((k) => !k.revoked_at);
  if (!recipients.length) throw new Error("Nie je pridaný žiadny platný kľúč HR.");
  let plain: Uint8Array<ArrayBuffer>;
  if (batchId) {
    const d = (await rpc("hr_batch_download", { _batch: batchId })) as {
      content: string;
      sha256: string;
    };
    plain = fromBase64(d.content);
    if ((await sha256Bytes(plain)) !== d.sha256)
      throw new Error("Uložená dávka je poškodená. Vytvorte novú.");
  } else {
    plain = await buildBatch(
      (await rpc("hr_receipt_prepare", { _stream: "HR1" })) as BatchHead,
      [],
    );
  }
  const { head } = await parseBatch(plain);
  if (head.organization_id !== org || head.stream !== "HR1" || head.direction !== "SRV_HR")
    throw new Error("Dávka nepatrí tejto organizácii.");
  const out = await seal(
    plain,
    { organization_id: org, stream: "HR1", direction: "SRV_HR" },
    keys,
    recipients,
  );
  return { name: out.name, content: toBase64(out.bytes) };
}

/** Rozbalí jednorazový kľúč obsahu. Podpis obalu overil prehliadač pred volaním; samotný obsah na server nejde. */
export async function unwrapCore(
  rpc: AdminRpc,
  loaded: ServerKeys | null,
  recipients: { enc_id: string; wrapped: string }[],
) {
  const keys = await needKeys(loaded);
  await context(rpc);
  const mine = recipients.find((r) => r.enc_id === keys.enc_id);
  if (!mine)
    throw new Error(
      "Súbor je zašifrovaný pre iný kľúč aplikácie. V HR Accesse načítajte aktuálny kľúč aplikácie a vytvorte dávku znova.",
    );
  try {
    const cek = await crypto.subtle.decrypt(
      { name: "RSA-OAEP" },
      keys.decryptKey,
      fromBase64(mine.wrapped),
    );
    return { cek: toBase64(new Uint8Array(cek)) };
  } catch {
    throw new Error("Súbor sa nepodarilo dešifrovať. Preneste ho znova.");
  }
}
