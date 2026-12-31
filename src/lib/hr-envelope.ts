// Šifrovaný obal dávky `.dochsx` a súbor s verejným kľúčom `.dochsk` (kontrakt 1.11.0, contract/README.md; referencia
// contract/tools/envelope.mjs, zhodu stráži contract/tests/envelope.contract.test.ts). Čistý modul nad WebCrypto pre prehliadač aj server.
// Súkromný kľúč aplikácie má len server (hr-envelope.server.ts); prehliadač overí podpis a obsah dešifruje jednorazovým kľúčom.
import { sha256Bytes, toBase64, fromBase64, utf8 } from "./hr-batch";

type Bytes = Uint8Array<ArrayBuffer>;
export const ENVELOPE_MAGIC = "#DOCHS-OBAL;1";
export const KEY_MAGIC = "#DOCHS-KLUC;1";
export const MAX_RECIPIENTS = 5;
const MAX_HEADER = 8192;
const MAX_PLAIN = 50 * 1024 * 1024;
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const SHA = /^[0-9a-f]{64}$/;
const STREAM = /^[A-Z0-9]{1,12}$/;
const B64_384 = /^[A-Za-z0-9+/]{512}$/;
const ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
const SPKI_HEAD = "308201a2300d06092a864886f70d01010105000382018f003082018a0282018100";
const SPKI_TAIL = "0203010001";
export const OAEP = { name: "RSA-OAEP", hash: "SHA-256" } as const;
export const PSS = { name: "RSA-PSS", hash: "SHA-256" } as const;
const SIGN = { name: "RSA-PSS", saltLength: 32 } as const;

export class EnvelopeError extends Error {}
const bad = (text: string): never => {
  throw new EnvelopeError(text);
};
const DAMAGED = "Súbor je poškodený alebo neúplný. Stiahnite a preneste ho znova.";
const hex = (b: Uint8Array) => Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
const unhex = (s: string): Bytes => Uint8Array.from(s.match(/../g) ?? [], (x) => parseInt(x, 16));
function concat(...parts: Uint8Array[]): Bytes {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
}
/** Kanonický base64, inak chyba. */
function b64(s: string): Bytes {
  let b: Bytes;
  try {
    b = fromBase64(s);
  } catch {
    return bad(DAMAGED);
  }
  return toBase64(b) === s ? b : bad(DAMAGED);
}
const startsWith = (raw: Uint8Array, text: string) =>
  utf8(text).every((c, i) => raw[i] === c) && raw.length >= text.length;
export const isEnvelope = (raw: Uint8Array) => startsWith(raw, "#DOCHS-OBAL;");

function spki(text: string): Bytes {
  const b = b64(text);
  const h = hex(b);
  if (b.length !== 422 || !h.startsWith(SPKI_HEAD) || !h.endsWith(SPKI_TAIL) || b[33]! < 128)
    bad("Kľúč nemá očakávaný tvar (RSA 3072).");
  return b;
}

function parseLines(raw: Bytes, magic: string) {
  const mark = utf8("\nsignature=");
  const max = Math.min(raw.length, MAX_HEADER) - mark.length;
  let at = -1;
  for (let i = 0; i <= max && at < 0; i++) if (mark.every((c, k) => raw[i + k] === c)) at = i;
  const end = at + mark.length + 512;
  if (at < 0 || raw[end] !== 10) bad(DAMAGED);
  const head = raw.slice(0, at + 1);
  if (head.some((x) => x !== 10 && (x < 32 || x > 126))) bad(DAMAGED);
  const signature = new TextDecoder().decode(raw.subarray(at + mark.length, end));
  if (!startsWith(raw, `${magic}\n`) || !B64_384.test(signature)) bad(DAMAGED);
  const rows = new TextDecoder()
    .decode(head)
    .split("\n")
    .slice(1, -1)
    .map((r): [string, string] => {
      const p = r.indexOf("=");
      return p < 0 ? [r, ""] : [r.slice(0, p), r.slice(p + 1)];
    });
  return { rows, head, signature: b64(signature), body: raw.slice(end + 1) };
}
function fields<K extends string>(rows: [string, string][], names: K[]): Record<K, string> {
  if (rows.length !== names.length || rows.some(([k], i) => k !== names[i])) bad(DAMAGED);
  return Object.fromEntries(rows) as Record<K, string>;
}

// ------------------------------------------------------------------ kľúče
export interface PeerKey {
  sign_id: string;
  enc_id: string;
  sign_key: string;
  enc_key: string;
}
export interface KeyFile extends PeerKey {
  organization_id: string;
  side: "SRV" | "HR";
  stream: string;
  fingerprint: string;
}

export async function fingerprintOf(k: Omit<KeyFile, "sign_id" | "enc_id" | "fingerprint">) {
  const text = `DOCHS-KLUC|1|${k.organization_id}|${k.side}|${k.stream}|${k.sign_key}|${k.enc_key}`;
  const d = unhex(await sha256Bytes(utf8(text)));
  const s = Array.from(d.subarray(0, 16), (b) => ALPHABET[b % 32]).join("");
  return s.match(/.{4}/g)!.join("-");
}

export async function parseKeyFile(raw: Bytes): Promise<KeyFile> {
  if (!startsWith(raw, "#DOCHS-KLUC;"))
    bad("Toto nie je súbor s kľúčom. Vyberte súbor .dochsk z HR Accessu.");
  if (!startsWith(raw, `${KEY_MAGIC}\n`))
    bad("Súbor s kľúčom má novšiu verziu, než táto aplikácia pozná.");
  const { rows, head, signature, body } = parseLines(raw, KEY_MAGIC);
  const f = fields(rows, [
    "organization_id",
    "side",
    "stream",
    "created_at",
    "sign_key",
    "enc_key",
  ]);
  if (body.length || !UUID.test(f.organization_id) || !STREAM.test(f.stream)) bad(DAMAGED);
  if (f.side !== "SRV" && f.side !== "HR") return bad(DAMAGED);
  if (f.sign_key === f.enc_key) bad(DAMAGED);
  const [s, e] = [spki(f.sign_key), spki(f.enc_key)];
  const key = await crypto.subtle.importKey("spki", s, PSS, false, ["verify"]);
  if (!(await crypto.subtle.verify(SIGN, key, signature, head))) bad(DAMAGED);
  const k = {
    organization_id: f.organization_id,
    side: f.side as KeyFile["side"],
    stream: f.stream,
    sign_key: f.sign_key,
    enc_key: f.enc_key,
  };
  return {
    ...k,
    sign_id: await sha256Bytes(s),
    enc_id: await sha256Bytes(e),
    fingerprint: await fingerprintOf(k),
  };
}

export async function buildKeyFile(
  k: Pick<KeyFile, "organization_id" | "side" | "stream" | "sign_key" | "enc_key">,
  createdAt: string,
  signKey: CryptoKey,
): Promise<Bytes> {
  const head = utf8(
    `${KEY_MAGIC}\norganization_id=${k.organization_id}\nside=${k.side}\nstream=${k.stream}\ncreated_at=${createdAt}\nsign_key=${k.sign_key}\nenc_key=${k.enc_key}\n`,
  );
  const sig = new Uint8Array(await crypto.subtle.sign(SIGN, signKey, head));
  return concat(head, utf8(`signature=${toBase64(sig)}\n`));
}

// ------------------------------------------------------------------ obal
export interface EnvelopeMeta {
  organization_id: string;
  stream: string;
  direction: "SRV_HR" | "HR_SRV";
}

export async function seal(
  plain: Bytes,
  meta: EnvelopeMeta,
  sender: { sign_id: string; signKey: CryptoKey },
  recipients: Pick<PeerKey, "enc_id" | "enc_key">[],
): Promise<{ name: string; bytes: Bytes }> {
  if (!plain.length || plain.length > MAX_PLAIN) bad("Dávka je prázdna alebo príliš veľká.");
  if (!recipients.length || recipients.length > MAX_RECIPIENTS)
    bad("Dávku nie je pre koho zašifrovať.");
  const id = crypto.randomUUID();
  const cek = crypto.getRandomValues(new Uint8Array(32));
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  let text = `${ENVELOPE_MAGIC}\nenvelope_id=${id}\norganization_id=${meta.organization_id}\nstream=${meta.stream}\ndirection=${meta.direction}\nsigner=${sender.sign_id}\n`;
  for (const r of [...recipients].sort((a, b) => (a.enc_id < b.enc_id ? -1 : 1))) {
    const key = await crypto.subtle.importKey("spki", spki(r.enc_key), OAEP, false, ["encrypt"]);
    const wrapped = new Uint8Array(await crypto.subtle.encrypt({ name: OAEP.name }, key, cek));
    text += `recipient=${r.enc_id};${toBase64(wrapped)}\n`;
  }
  const head = utf8(`${text}nonce=${hex(nonce)}\nsize=${plain.length}\n`);
  const aes = await crypto.subtle.importKey("raw", cek, "AES-GCM", false, ["encrypt"]);
  const body = new Uint8Array(
    await crypto.subtle.encrypt({ name: "AES-GCM", iv: nonce, additionalData: head }, aes, plain),
  );
  const sig = new Uint8Array(await crypto.subtle.sign(SIGN, sender.signKey, concat(head, body)));
  return {
    name: `prenos_${id.slice(0, 8)}.dochsx`,
    bytes: concat(head, utf8(`signature=${toBase64(sig)}\n`), body),
  };
}

export interface Envelope extends EnvelopeMeta {
  recipients: { enc_id: string; wrapped: string }[];
  nonce: string;
  head: Bytes;
  body: Bytes;
}

/** Tvar a podpis obalu. `expected` = čo má prísť (organizácia, inštancia, smer), `senders` = platné kľúče druhej strany. Nič nedešifruje. */
export async function verifyEnvelope(
  raw: Bytes,
  expected: EnvelopeMeta,
  senders: Pick<PeerKey, "sign_id" | "sign_key">[],
): Promise<Envelope> {
  if (!startsWith(raw, `${ENVELOPE_MAGIC}\n`))
    bad("Obal má novšiu verziu, než táto aplikácia pozná.");
  const { rows, head, signature, body } = parseLines(raw, ENVELOPE_MAGIC);
  const n = rows.filter(([k]) => k === "recipient").length;
  if (n < 1 || n > MAX_RECIPIENTS) bad(DAMAGED);
  const f = fields(rows, [
    "envelope_id",
    "organization_id",
    "stream",
    "direction",
    "signer",
    ...Array<"recipient">(n).fill("recipient"),
    "nonce",
    "size",
  ]);
  const recipients = rows
    .filter(([k]) => k === "recipient")
    .map(([, v]) => {
      const [enc_id = "", wrapped = "", ...rest] = v.split(";");
      if (!SHA.test(enc_id) || !B64_384.test(wrapped) || rest.length) bad(DAMAGED);
      return { enc_id, wrapped };
    });
  if (recipients.some((r, i) => i > 0 && recipients[i - 1]!.enc_id >= r.enc_id)) bad(DAMAGED);
  if (!UUID.test(f.envelope_id) || !SHA.test(f.signer) || !/^[0-9a-f]{24}$/.test(f.nonce))
    bad(DAMAGED);
  if (!/^[1-9]\d{0,8}$/.test(f.size) || Number(f.size) > MAX_PLAIN) bad(DAMAGED);
  if (body.length !== Number(f.size) + 16) bad(DAMAGED);
  if (f.direction !== expected.direction)
    bad(
      expected.direction === "HR_SRV"
        ? "Toto je dávka pre HR. Prijíma sa v HR Accesse, nie tu."
        : "Toto je dávka z HR.",
    );
  if (f.organization_id !== expected.organization_id || f.stream !== expected.stream)
    bad("Súbor patrí inej organizácii alebo inej databáze HR.");
  const sender = senders.find((s) => s.sign_id === f.signer);
  if (!sender)
    return bad(
      "Súbor podpísal kľúč, ktorý tu nie je pridaný alebo je zrušený. Overte v HR, kto ho vytvoril.",
    );
  const key = await crypto.subtle.importKey("spki", spki(sender.sign_key), PSS, false, ["verify"]);
  if (!(await crypto.subtle.verify(SIGN, key, signature, concat(head, body))))
    bad("Podpis súboru nesedí. Súbor sa cestou poškodil alebo ho niekto zmenil. Nepoužil sa.");
  return { ...expected, recipients, nonce: f.nonce, head, body };
}

/** Obsah overeného obalu; `cek` je jednorazový kľúč, ktorý rozbalil server. */
export async function decryptEnvelope(e: Envelope, cek: Bytes): Promise<Bytes> {
  if (cek.length !== 32) bad(DAMAGED);
  try {
    const key = await crypto.subtle.importKey("raw", cek, "AES-GCM", false, ["decrypt"]);
    const params = { name: "AES-GCM", iv: unhex(e.nonce), additionalData: e.head };
    return new Uint8Array(await crypto.subtle.decrypt(params, key, e.body));
  } catch {
    return bad(DAMAGED);
  }
}
