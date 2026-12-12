// Skúška vygenerovaného service workera (dist/client/sw.js) bez prehliadača.
// Použitie: node tools/pwa/skus-offline-sw.mjs [priecinok]   (predvolene dist/client)
//
// Worker sa spustí v izolovanom kontexte s jednoduchými náhradami Cache API a fetch.
// Overuje to, na čom stojí štart aplikácie bez siete:
//   1. skript sa načíta bez chyby (aj v sľuboch, kde ju workbox skrýva),
//   2. po inštalácii je `_shell.html` v uložených súboroch,
//   3. bez siete sa navigácia na stránky aplikácie vybaví uloženým shellom,
//   4. so sieťou sa navigácia berie zo siete (shell nezastaví novú verziu),
//   5. dopyty na údaje (nenavigačné) worker nechytá.
// Vypíše prvú zlyhanú kontrolu a skončí s kódom 1. Nič nezapisuje.
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const dir = path.resolve(process.argv[2] ?? "dist/client");
const origin = "https://aplikacia.test";
const SHELL = "<!doctype html><title>shell</title>";
const problems = [];
process.on("unhandledRejection", (e) =>
  problems.push(`chyba vo workeri: ${e?.name}: ${String(e?.message ?? e).slice(0, 200)}`),
);

const store = new Map();
const cacheOf = (name) => {
  if (!store.has(name)) store.set(name, new Map());
  const m = store.get(name);
  const keyOf = (r) => (typeof r === "string" ? new URL(r, origin).href : r.url);
  return {
    match: async (r) => m.get(keyOf(r))?.clone(),
    put: async (r, res) => void m.set(keyOf(r), res),
    keys: async () => [...m.keys()].map((url) => ({ url })),
    delete: async (r) => m.delete(keyOf(r)),
  };
};

let online = true;
const fetched = [];
const sandbox = {
  console,
  URL,
  Request,
  Response,
  Headers,
  setTimeout,
  clearTimeout,
  Promise,
  location: new URL(`${origin}/sw.js`),
  registration: { scope: `${origin}/` },
  clients: { claim: async () => {}, matchAll: async () => [] },
  skipWaiting: async () => {},
  indexedDB: {},
  FetchEvent: class FetchEvent {},
  ExtendableEvent: class ExtendableEvent {},
  caches: {
    open: async (n) => cacheOf(n),
    keys: async () => [...store.keys()],
    delete: async (n) => store.delete(n),
    match: async () => undefined,
    has: async (n) => store.has(n),
  },
  fetch: async (input) => {
    const url = typeof input === "string" ? input : input.url;
    fetched.push(url);
    if (!online) throw new TypeError("Failed to fetch");
    return new Response(
      new URL(url).pathname === "/_shell.html" ? SHELL : `sieť ${new URL(url).pathname}`,
      { status: 200 },
    );
  },
};
const listeners = {};
sandbox.addEventListener = (t, f) => void (listeners[t] ||= []).push(f);
sandbox.self = sandbox;
sandbox.importScripts = (u) => {
  const f = path.join(dir, new URL(u, `${origin}/`).pathname.slice(1));
  vm.runInContext(fs.readFileSync(f, "utf8"), ctx, { filename: f });
};
const ctx = vm.createContext(sandbox);

const finish = () => {
  if (problems.length) {
    console.error(`CHYBA: ${problems[0]}`);
    process.exit(1);
  }
  console.log(
    "sw.js: štart bez siete overený (shell v uložených súboroch, navigácia bez siete, dopyty na údaje sa nechytajú)",
  );
  process.exit(0);
};
const check = (name, fn) =>
  Promise.resolve()
    .then(fn)
    .catch((e) => problems.push(`${name}: ${e.message.split("\n")[0]}`));
const lifecycle = async (type) => {
  const waits = [];
  for (const f of listeners[type] ?? []) f({ type, waitUntil: (p) => waits.push(p) });
  await Promise.all(waits);
};
const navigate = async (pathname) => {
  const request = {
    url: origin + pathname,
    method: "GET",
    mode: "navigate",
    headers: new Headers(),
    clone() {
      return this;
    },
  };
  let promise = null;
  for (const f of listeners.fetch ?? []) {
    f({ type: "fetch", request, respondWith: (p) => (promise ??= p), waitUntil: () => {} });
    if (promise) break;
  }
  return promise ? await promise : null;
};

await check("načítanie skriptu", async () => {
  vm.runInContext(fs.readFileSync(path.join(dir, "sw.js"), "utf8"), ctx, { filename: "sw.js" });
  await new Promise((r) => setTimeout(r, 200));
  assert.ok(
    listeners.install?.length && listeners.fetch?.length,
    "worker nezaregistroval install a fetch",
  );
});
await check("inštalácia", async () => {
  await lifecycle("install");
  assert.ok(
    fetched.some((u) => u.endsWith("/_shell.html")),
    "_shell.html nie je v uložených súboroch (precache)",
  );
  await lifecycle("activate");
});
await check("štart bez siete", async () => {
  online = false;
  for (const p of ["/", "/terminal", "/auth", "/mesiac", "/tim", "/admin", "/vykaz/abc"]) {
    const res = await navigate(p);
    assert.ok(res, `navigácia na ${p} bez siete nie je vybavená workerom`);
    assert.equal(await res.text(), SHELL, `navigácia na ${p} bez siete nevrátila shell`);
  }
});
await check("navigácia so sieťou", async () => {
  online = true;
  const res = await navigate("/terminal");
  assert.ok(
    res && (await res.text()).startsWith("sieť"),
    "so sieťou sa má navigácia vybaviť zo siete",
  );
});
await check("dopyty na údaje", async () => {
  const request = {
    url: `${origin}/rest/v1/punches`,
    method: "POST",
    mode: "cors",
    headers: new Headers(),
    clone() {
      return this;
    },
  };
  let handled = false;
  for (const f of listeners.fetch ?? [])
    f({ type: "fetch", request, respondWith: () => (handled = true), waitUntil: () => {} });
  assert.ok(!handled, "worker nesmie chytať dopyty na údaje");
});
finish();
