// Spustenie: node --test tools/server/aplikacia/test_server.mjs
// Skusa server bez zostavenia: staticke subory, ochranu pred unikom z priecinka a odovzdanie funkcii fetch.
import assert from "node:assert/strict";
import { mkdtemp, mkdir, writeFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { createAppServer } from "./server.mjs";

let dir, server, base;
const seen = [];

before(async () => {
  dir = await mkdtemp(join(tmpdir(), "aplikacia-"));
  const client = join(dir, "client");
  await mkdir(join(client, "assets"), { recursive: true });
  await writeFile(join(client, "sw.js"), "// sw");
  await writeFile(join(client, "_shell.html"), "<html>shell</html>");
  await writeFile(join(client, "assets", "app-abc.js"), "console.log(1)");
  await writeFile(join(dir, "tajne.txt"), "tajne");
  const handler = async (request) => {
    const url = new URL(request.url);
    seen.push({
      method: request.method,
      url: request.url,
      body: request.method === "POST" ? await request.text() : "",
      host: request.headers.get("host"),
    });
    if (url.pathname === "/chyba") throw new Error("zamerna chyba");
    if (url.pathname === "/cookies") {
      const h = new Headers({ "content-type": "text/plain" });
      h.append("set-cookie", "a=1; Path=/");
      h.append("set-cookie", "b=2; Path=/");
      return new Response("ok", { headers: h });
    }
    return new Response(`app:${url.pathname}`, {
      status: url.pathname === "/neexistuje" ? 404 : 200,
    });
  };
  server = createAppServer({ clientDir: client, handler });
  await new Promise((r) => server.listen(0, "127.0.0.1", r));
  base = `http://127.0.0.1:${server.address().port}`;
});

after(async () => {
  server.closeAllConnections();
  await new Promise((r) => server.close(r));
  await rm(dir, { recursive: true, force: true });
});

test("staticke subory: typ a vyrovnavacia pamat", async () => {
  const sw = await fetch(`${base}/sw.js`);
  assert.equal(sw.status, 200);
  assert.match(sw.headers.get("content-type"), /javascript/);
  assert.equal(sw.headers.get("cache-control"), "no-cache");
  const asset = await fetch(`${base}/assets/app-abc.js`);
  assert.equal(asset.headers.get("cache-control"), "public, max-age=31536000, immutable");
  assert.equal((await fetch(`${base}/_shell.html`)).headers.get("cache-control"), "no-cache");
});

test("ETag: druha poziadavka dostane 304", async () => {
  const first = await fetch(`${base}/sw.js`);
  const again = await fetch(`${base}/sw.js`, {
    headers: { "if-none-match": first.headers.get("etag") },
  });
  assert.equal(again.status, 304);
});

test("HEAD nema telo", async () => {
  const r = await fetch(`${base}/sw.js`, { method: "HEAD" });
  assert.equal(r.status, 200);
  assert.equal(await r.text(), "");
});

test("ochrana pred unikom z priecinka", async () => {
  for (const p of [
    "/%2e%2e/tajne.txt",
    "/..%2ftajne.txt",
    "/assets/%2e%2e/%2e%2e/tajne.txt",
    "/%5c..%5ctajne.txt",
    "/%00",
  ]) {
    const r = await fetch(`${base}${p}`);
    assert.notEqual(await r.text(), "tajne", p);
  }
  const raw = await new Promise((resolve) => {
    import("node:net").then(({ connect }) => {
      const s = connect(server.address().port, "127.0.0.1", () =>
        s.write("GET /../tajne.txt HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n"),
      );
      let data = "";
      s.on("data", (c) => (data += c));
      s.on("close", () => resolve(data));
    });
  });
  assert.ok(!raw.includes("tajne\n") && !raw.endsWith("tajne"), "surova cesta s ..");
});

test("ostatne ide funkcii fetch, s adresou z X-Forwarded-*", async () => {
  seen.length = 0;
  const r = await fetch(`${base}/terminal?x=1`, {
    headers: { "x-forwarded-proto": "https", "x-forwarded-host": "app.example.test" },
  });
  assert.equal(await r.text(), "app:/terminal");
  assert.equal(seen[0].url, "https://app.example.test/terminal?x=1");
});

test("neplatna hlavicka hostitela sa nepouzije", async () => {
  seen.length = 0;
  await fetch(`${base}/x`, { headers: { "x-forwarded-host": "zly host/../" } });
  assert.equal(new URL(seen[0].url).host, "localhost");
});

test("POST odovzda telo", async () => {
  seen.length = 0;
  const r = await fetch(`${base}/_serverFn/x`, {
    method: "POST",
    body: JSON.stringify({ a: "č" }),
    headers: { "content-type": "application/json" },
  });
  assert.equal(r.status, 200);
  assert.deepEqual(
    seen.map((s) => [s.method, s.body]),
    [["POST", '{"a":"č"}']],
  );
});

test("viac hlaviciek Set-Cookie ostane zachovanych", async () => {
  const r = await fetch(`${base}/cookies`);
  assert.deepEqual(r.headers.getSetCookie(), ["a=1; Path=/", "b=2; Path=/"]);
});

test("stav 404 z aplikacie sa neprepise", async () => {
  assert.equal((await fetch(`${base}/neexistuje`)).status, 404);
});

test("prilis velke telo sa odmietne (413)", async () => {
  const { connect } = await import("node:net");
  const odpoved = await new Promise((resolve) => {
    const s = connect(server.address().port, "127.0.0.1", () =>
      s.write(
        `POST /x HTTP/1.1\r\nHost: x\r\nContent-Length: ${11 * 1024 * 1024}\r\nConnection: close\r\n\r\n`,
      ),
    );
    let data = "";
    s.on("data", (c) => (data += c));
    s.on("close", () => resolve(data));
  });
  assert.match(odpoved, /^HTTP\/1\.1 413 /);
});

test("prilis velke telo posielane po castiach sa odmietne (413)", async () => {
  const { request } = await import("node:http");
  const stav = await new Promise((resolve, reject) => {
    const r = request(`${base}/api`, { method: "POST" }, (odp) => {
      odp.resume();
      resolve(odp.statusCode);
    });
    r.on("error", reject);
    for (let i = 0; i < 11; i++) r.write(Buffer.alloc(1024 * 1024));
    r.end();
  });
  assert.equal(stav, 413);
});

test("chyba v aplikacii da 500 a server dalej bezi", async () => {
  const origError = console.error;
  console.error = () => {};
  try {
    const bad = await fetch(`${base}/chyba`);
    assert.equal(bad.status, 500);
  } finally {
    console.error = origError;
  }
  assert.equal((await fetch(`${base}/_zdravie`)).status, 200);
});

test("bezpecnostne hlavicky: staticke subory aj aplikacia", async () => {
  for (const path of ["/_shell.html", "/kiosk", "/cookies"]) {
    const res = await fetch(`${base}${path}`);
    assert.equal(res.headers.get("content-security-policy"), "frame-ancestors 'self'", path);
    assert.equal(res.headers.get("x-frame-options"), "SAMEORIGIN", path);
    assert.equal(res.headers.get("x-content-type-options"), "nosniff", path);
  }
  assert.equal((await fetch(`${base}/cookies`)).headers.getSetCookie().length, 2);
});
