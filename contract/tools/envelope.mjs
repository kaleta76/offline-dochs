#!/usr/bin/env node
// Referencia šifrovaného obalu dávky (*.dochsx) a súboru s verejným kľúčom (*.dochsk), kontrakt 1.11.0. Len WebCrypto, žiadne knižnice.
//
//   node envelope.mjs over OBAL.dochsx KLUC-ODOSIELATELA.dochsk    overí tvar a podpis obalu (na čítanie obsahu treba súkromný kľúč príjemcu)
//   node envelope.mjs kluc KLUC.dochsk                             overí súbor s kľúčom a vypíše odtlačok na porovnanie človekom
//
// Popis formátu je v contract/README.md. Rovnaké funkcie používajú testy (contract/tests/envelope.contract.test.ts).
const subtle = globalThis.crypto.subtle;
const enc = new TextEncoder();
export const MAGIC = "#DOCHS-OBAL;1";
export const KEY_MAGIC = "#DOCHS-KLUC;1";
export const MAX_RECIPIENTS = 5;
export const MAX_PLAIN = 50 * 1024 * 1024;
const MAX_HEADER = 8192;
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const SHA = /^[0-9a-f]{64}$/;
const STREAM = /^[A-Z0-9]{1,12}$/;
const B64_384 = /^[A-Za-z0-9+/]{512}$/;
const UTC = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ$/;
const ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
// verejný kľúč je vždy RSA 3072 s exponentom 65537, preto má SPKI pevný začiatok aj koniec
const SPKI_HEAD = "308201a2300d06092a864886f70d01010105000382018f003082018a0282018100";
const SPKI_TAIL = "0203010001";
const OAEP = { name: "RSA-OAEP", hash: "SHA-256" };
const PSS = { name: "RSA-PSS", hash: "SHA-256" };
const SIGN = { name: "RSA-PSS", saltLength: 32 };
const RSA = { modulusLength: 3072, publicExponent: new Uint8Array([1, 0, 1]) };

export const hex = (b) => Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
const unhex = (s) => Uint8Array.from(s.match(/../g) ?? [], (x) => parseInt(x, 16));
export const toB64 = (b) => {
  let s = "";
  for (let i = 0; i < b.length; i += 32768) s += String.fromCharCode(...b.subarray(i, i + 32768));
  return btoa(s);
};
/** Kanonický base64, inak chyba: jeden obal nesmie mať viac platných zápisov. */
export const fromB64 = (s) => {
  const b = Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
  if (toB64(b) !== s) throw new Error("neplatný base64");
  return b;
};
export const concat = (...p) => {
  const out = new Uint8Array(p.reduce((n, x) => n + x.length, 0));
  let o = 0;
  for (const x of p) {
    out.set(x, o);
    o += x.length;
  }
  return out;
};
export const sha256 = async (b) => new Uint8Array(await subtle.digest("SHA-256", b));
const validTime = (s) =>
  UTC.test(s) && !Number.isNaN(Date.parse(s)) && new Date(s).toISOString().slice(0, 19) + "Z" === s;

function spki(b64) {
  const b = fromB64(b64);
  const h = hex(b);
  if (b.length !== 422 || !h.startsWith(SPKI_HEAD) || !h.endsWith(SPKI_TAIL) || b[33] < 128)
    throw new Error("kľúč nie je RSA 3072 s exponentom 65537");
  return b;
}

/** Rozloží textovú hlavičku: riadok s verziou a riadky kľúč=hodnota ukončené LF, posledný je `signature`. */
function lines(raw, magic) {
  const mark = enc.encode("\nsignature=");
  const max = Math.min(raw.length, MAX_HEADER);
  let at = -1;
  for (let i = 0; i + mark.length <= max && at < 0; i++)
    if (mark.every((c, k) => raw[i + k] === c)) at = i;
  const first = enc.encode(magic + "\n");
  if (!first.every((c, i) => raw[i] === c))
    throw new Error("súbor nemá očakávaný prvý riadok " + magic);
  if (at < 0) throw new Error("hlavička je neúplná");
  const end = at + mark.length + 512;
  if (raw[end] !== 10) throw new Error("podpis má nesprávnu dĺžku");
  const head = raw.subarray(0, at + 1);
  if (head.some((b) => b !== 10 && (b < 32 || b > 126)))
    throw new Error("hlavička smie mať len ASCII a LF");
  const sig = new TextDecoder().decode(raw.subarray(at + mark.length, end));
  if (!B64_384.test(sig)) throw new Error("podpis nie je base64 z 384 bajtov");
  const rows = new TextDecoder()
    .decode(head)
    .split("\n")
    .slice(1, -1)
    .map((r) => {
      const p = r.indexOf("=");
      return p < 0 ? [r, ""] : [r.slice(0, p), r.slice(p + 1)];
    });
  return { rows, head, signature: fromB64(sig), body: raw.subarray(end + 1) };
}

function fields(rows, names) {
  if (rows.length !== names.length || rows.some(([k], i) => k !== names[i]))
    throw new Error("hlavička nemá presne určené kľúče v určenom poradí");
  return Object.fromEntries(rows);
}

// ------------------------------------------------------------------ kľúče
/** Nová dvojica párov (podpis a šifrovanie). */
export async function newKeys(extractable = false) {
  return {
    sign: await subtle.generateKey({ ...PSS, ...RSA }, extractable, ["sign", "verify"]),
    enc: await subtle.generateKey({ ...OAEP, ...RSA }, extractable, ["encrypt", "decrypt"]),
  };
}

/** Súbor s verejnými kľúčmi jednej strany, podpísaný jej podpisovým kľúčom (dôkaz, že ho má). side: SRV alebo HR. */
export async function buildKeyFile({ organization_id, side, stream, created_at }, keys) {
  const s = toB64(new Uint8Array(await subtle.exportKey("spki", keys.sign.publicKey)));
  const e = toB64(new Uint8Array(await subtle.exportKey("spki", keys.enc.publicKey)));
  const head = enc.encode(
    `${KEY_MAGIC}\norganization_id=${organization_id}\nside=${side}\nstream=${stream}\ncreated_at=${created_at}\nsign_key=${s}\nenc_key=${e}\n`,
  );
  const sig = new Uint8Array(await subtle.sign(SIGN, keys.sign.privateKey, head));
  return concat(head, enc.encode(`signature=${toB64(sig)}\n`));
}

export async function parseKeyFile(raw) {
  const { rows, head, signature, body } = lines(raw, KEY_MAGIC);
  if (body.length) throw new Error("za podpisom sú údaje navyše");
  const f = fields(rows, [
    "organization_id",
    "side",
    "stream",
    "created_at",
    "sign_key",
    "enc_key",
  ]);
  if (
    !UUID.test(f.organization_id) ||
    !["SRV", "HR"].includes(f.side) ||
    !STREAM.test(f.stream) ||
    !validTime(f.created_at)
  )
    throw new Error("neplatná organizácia, strana, inštancia alebo čas");
  if (f.sign_key === f.enc_key) throw new Error("kľúč na podpis a na šifrovanie musia byť rôzne");
  const [s, e] = [spki(f.sign_key), spki(f.enc_key)];
  const verify = await subtle.importKey("spki", s, PSS, true, ["verify"]);
  if (!(await subtle.verify(SIGN, verify, signature, head)))
    throw new Error("podpis súboru s kľúčom nesedí");
  const d = await sha256(
    enc.encode(
      `DOCHS-KLUC|1|${f.organization_id}|${f.side}|${f.stream}|${f.sign_key}|${f.enc_key}`,
    ),
  );
  const code = Array.from(d.subarray(0, 16), (b) => ALPHABET[b % 32]).join("");
  return {
    ...f,
    sign_id: hex(await sha256(s)),
    enc_id: hex(await sha256(e)),
    verify,
    encrypt: await subtle.importKey("spki", e, OAEP, true, ["encrypt"]),
    fingerprint: code.match(/.{4}/g).join("-"),
  };
}

// ------------------------------------------------------------------ obal
/** Zašifruje celý súbor .dochs pre všetkých príjemcov a podpíše. meta = {envelope_id, organization_id, stream, direction}. */
export async function seal(plain, meta, sender, recipients) {
  if (!plain.length || plain.length > MAX_PLAIN)
    throw new Error("dávka je prázdna alebo väčšia než 50 MB");
  if (!recipients.length || recipients.length > MAX_RECIPIENTS)
    throw new Error(`príjemcov musí byť 1 až ${MAX_RECIPIENTS}`);
  const cek = crypto.getRandomValues(new Uint8Array(32));
  const nonce = crypto.getRandomValues(new Uint8Array(12));
  let text = `${MAGIC}\nenvelope_id=${meta.envelope_id}\norganization_id=${meta.organization_id}\nstream=${meta.stream}\ndirection=${meta.direction}\nsigner=${sender.sign_id}\n`;
  for (const r of [...recipients].sort((a, b) => (a.enc_id < b.enc_id ? -1 : 1)))
    text += `recipient=${r.enc_id};${toB64(new Uint8Array(await subtle.encrypt({ name: "RSA-OAEP" }, r.encrypt, cek)))}\n`;
  const head = enc.encode(`${text}nonce=${hex(nonce)}\nsize=${plain.length}\n`);
  const key = await subtle.importKey("raw", cek, "AES-GCM", false, ["encrypt"]);
  const body = new Uint8Array(
    await subtle.encrypt(
      { name: "AES-GCM", iv: nonce, additionalData: head, tagLength: 128 },
      key,
      plain,
    ),
  );
  const sig = new Uint8Array(await subtle.sign(SIGN, sender.signKey, concat(head, body)));
  return concat(head, enc.encode(`signature=${toB64(sig)}\n`), body);
}

/** Overí tvar a podpis. senders = dôveryhodné kľúče druhej strany (parseKeyFile). Nič nedešifruje. */
export async function verify(raw, senders) {
  const { rows, head, signature, body } = lines(raw, MAGIC);
  const n = rows.filter(([k]) => k === "recipient").length;
  if (n < 1 || n > MAX_RECIPIENTS) throw new Error(`príjemcov musí byť 1 až ${MAX_RECIPIENTS}`);
  const f = fields(rows, [
    "envelope_id",
    "organization_id",
    "stream",
    "direction",
    "signer",
    ...Array(n).fill("recipient"),
    "nonce",
    "size",
  ]);
  const recipients = rows.filter(([k]) => k === "recipient").map(([, v]) => v.split(";"));
  if (
    !UUID.test(f.envelope_id) ||
    !UUID.test(f.organization_id) ||
    !STREAM.test(f.stream) ||
    !["SRV_HR", "HR_SRV"].includes(f.direction) ||
    !SHA.test(f.signer)
  )
    throw new Error("neplatná hodnota v hlavičke");
  if (
    recipients.some(
      (p, i) =>
        p.length !== 2 ||
        !SHA.test(p[0]) ||
        !B64_384.test(p[1]) ||
        (i > 0 && recipients[i - 1][0] >= p[0]),
    )
  )
    throw new Error("neplatný alebo zle zoradený príjemca");
  if (
    !/^[0-9a-f]{24}$/.test(f.nonce) ||
    !/^[1-9][0-9]{0,8}$/.test(f.size) ||
    Number(f.size) > MAX_PLAIN
  )
    throw new Error("neplatný nonce alebo veľkosť");
  if (body.length !== Number(f.size) + 16) throw new Error("obal je neúplný alebo má údaje navyše");
  const side = f.direction === "SRV_HR" ? "SRV" : "HR";
  const s = senders.find(
    (x) =>
      x.sign_id === f.signer &&
      x.organization_id === f.organization_id &&
      x.stream === f.stream &&
      x.side === side,
  );
  if (!s) throw new Error("obal podpísal neznámy kľúč");
  if (!(await subtle.verify(SIGN, s.verify, signature, concat(head, body))))
    throw new Error("podpis obalu nesedí");
  return { ...f, recipients, head, body };
}

/** Overí podpis a až potom dešifruje. Hlavičku vnútornej dávky treba porovnať s obalom (organizácia, inštancia, smer). */
export async function open(raw, senders, own) {
  const v = await verify(raw, senders);
  const mine = v.recipients.find((r) => r[0] === own.enc_id);
  if (!mine) throw new Error("obal nie je určený pre tento kľúč");
  const cek = new Uint8Array(
    await subtle.decrypt({ name: "RSA-OAEP" }, own.decKey, fromB64(mine[1])),
  );
  if (cek.length !== 32) throw new Error("neplatný kľúč obsahu");
  const key = await subtle.importKey("raw", cek, "AES-GCM", false, ["decrypt"]);
  const plain = new Uint8Array(
    await subtle.decrypt(
      { name: "AES-GCM", iv: unhex(v.nonce), additionalData: v.head, tagLength: 128 },
      key,
      v.body,
    ),
  );
  return { envelope: v, plain };
}

export const fileName = (envelopeId) => `prenos_${envelopeId.slice(0, 8)}.dochsx`;

// ------------------------------------------------------------------ príkazový riadok
if (
  typeof process !== "undefined" &&
  process.argv?.[1] &&
  import.meta.url === (await import("node:url")).pathToFileURL(process.argv[1]).href
) {
  const { readFileSync } = await import("node:fs");
  const read = (p) => new Uint8Array(readFileSync(p));
  const [cmd, a, b] = process.argv.slice(2);
  try {
    if (cmd === "kluc" && a) {
      const k = await parseKeyFile(read(a));
      console.log(`OK: strana ${k.side}, inštancia ${k.stream}, odtlačok ${k.fingerprint}`);
    } else if (cmd === "over" && a && b) {
      const v = await verify(read(a), [await parseKeyFile(read(b))]);
      console.log(
        `OK: podpis sedí, smer ${v.direction}, príjemcov ${v.recipients.length}, obsah ${v.size} B`,
      );
    } else {
      console.log("Použitie: node envelope.mjs over OBAL.dochsx KLUC.dochsk | kluc KLUC.dochsk");
      process.exitCode = 1;
    }
  } catch (e) {
    console.log("CHYBA:", e.message);
    process.exitCode = 1;
  }
}
