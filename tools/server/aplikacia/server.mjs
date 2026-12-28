// Spusti zostavenu aplikaciu (dist/) na vlastnom serveri bez Cloudflare a bez dalsich balikov.
// Staticke subory (dist/client) podava sam, vsetko ostatne preda funkcii fetch zo zostavenia
// (dist/server/index.mjs, predvolba lovable-fetch-bundle).
// Pocuva len na 127.0.0.1: pred nim stoji tunel cloudflared, od ktoreho preberie X-Forwarded-*.
import { createServer } from "node:http";
import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import { dirname, extname, join, resolve, sep } from "node:path";
import { Readable, Transform } from "node:stream";
import { pipeline } from "node:stream/promises";
import { fileURLToPath, pathToFileURL } from "node:url";

const TYPES = {
  ".html": "text/html; charset=utf-8",
  ".js": "text/javascript; charset=utf-8",
  ".mjs": "text/javascript; charset=utf-8",
  ".css": "text/css; charset=utf-8",
  ".json": "application/json; charset=utf-8",
  ".webmanifest": "application/manifest+json; charset=utf-8",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".ico": "image/x-icon",
  ".woff2": "font/woff2",
  ".woff": "font/woff",
  ".txt": "text/plain; charset=utf-8",
  ".map": "application/json; charset=utf-8",
};
// Tieto subory sa musia pri kazdej zmene stiahnut znova: inak by zariadenie ostalo na starej verzii.
const NO_CACHE = new Set(["/sw.js", "/_shell.html", "/manifest.webmanifest"]);
// Cudzia stranka nesmie aplikaciu ani kiosk vlozit do ramca; adresa sa neposiela na ine servery.
const SECURITY_HEADERS = {
  "content-security-policy": "frame-ancestors 'self'",
  "x-frame-options": "SAMEORIGIN",
  "referrer-policy": "strict-origin-when-cross-origin",
  "x-content-type-options": "nosniff",
};
const MAX_BODY = 10 * 1024 * 1024;

function cacheControl(pathname) {
  if (NO_CACHE.has(pathname)) return "no-cache";
  if (pathname.startsWith("/assets/")) return "public, max-age=31536000, immutable";
  return "public, max-age=86400";
}

function requestUrl(req) {
  const first = (v) =>
    String(v ?? "")
      .split(",")[0]
      .trim();
  const proto = first(req.headers["x-forwarded-proto"]) === "https" ? "https" : "http";
  const hostRaw = first(req.headers["x-forwarded-host"]) || first(req.headers.host);
  const host = /^[a-z0-9.-]+(:\d{1,5})?$/i.test(hostRaw) ? hostRaw : "localhost";
  return new URL(req.url ?? "/", `${proto}://${host}`);
}

// Vrati cestu k suboru v clientDir alebo undefined (neexistuje, je to priecinok, alebo mimo priecinka).
async function staticFile(clientDir, pathname) {
  let rel;
  try {
    rel = decodeURIComponent(pathname);
  } catch {
    return undefined;
  }
  if (rel === "/" || rel.includes("\0") || rel.includes("\\")) return undefined;
  const file = resolve(join(clientDir, rel));
  if (!file.startsWith(clientDir + sep)) return undefined;
  try {
    const info = await stat(file);
    return info.isFile() ? { file, info } : undefined;
  } catch {
    return undefined;
  }
}

export function createAppServer({ clientDir, handler }) {
  const root = resolve(clientDir);

  async function serveStatic(req, res, url) {
    const hit = await staticFile(root, url.pathname);
    if (!hit) return false;
    const etag = `W/"${hit.info.size.toString(16)}-${Math.floor(hit.info.mtimeMs).toString(16)}"`;
    const headers = {
      "content-type": TYPES[extname(hit.file).toLowerCase()] ?? "application/octet-stream",
      "cache-control": cacheControl(url.pathname),
      etag,
      ...SECURITY_HEADERS,
    };
    if (req.headers["if-none-match"] === etag) {
      res.writeHead(304, headers).end();
      return true;
    }
    res.writeHead(200, { ...headers, "content-length": hit.info.size });
    if (req.method === "HEAD") {
      res.end();
      return true;
    }
    await pipeline(createReadStream(hit.file), res);
    return true;
  }

  async function serveApp(req, res, url) {
    const tooBig = () => {
      if (res.headersSent) return void res.destroy();
      res
        .writeHead(413, { "content-type": "text/plain; charset=utf-8", connection: "close" })
        .end("Prilis velka poziadavka");
    };
    const length = Number(req.headers["content-length"] ?? 0);
    if (length > MAX_BODY) return tooBig();
    const headers = new Headers();
    for (const [k, v] of Object.entries(req.headers))
      if (v !== undefined) headers.set(k, Array.isArray(v) ? v.join(", ") : v);
    const hasBody = req.method !== "GET" && req.method !== "HEAD";
    const abort = new AbortController();
    res.on("close", () => {
      if (!res.writableFinished) abort.abort();
    });
    // Telo posielane po castiach nema content-length: velkost sa pocita aj pri citani.
    let size = 0;
    let over = false;
    const body = hasBody
      ? req.pipe(
          new Transform({
            transform(chunk, _enc, done) {
              size += chunk.length;
              if (size <= MAX_BODY) return done(null, chunk);
              over = true;
              done(new Error("Prilis velka poziadavka"));
            },
          }),
        )
      : null;
    body?.on("error", () => undefined);
    const request = new Request(url, {
      method: req.method,
      headers,
      signal: abort.signal,
      ...(body ? { body: Readable.toWeb(body), duplex: "half" } : {}),
    });
    let response;
    try {
      response = await handler(request);
    } catch (error) {
      if (over) return tooBig();
      throw error;
    }
    if (over) return tooBig();
    const out = [];
    response.headers.forEach((value, key) => {
      if (key !== "set-cookie") out.push([key, value]);
    });
    for (const cookie of response.headers.getSetCookie()) out.push(["set-cookie", cookie]);
    for (const [key, value] of Object.entries(SECURITY_HEADERS))
      if (!response.headers.has(key)) out.push([key, value]);
    res.writeHead(response.status, out);
    if (req.method === "HEAD" || !response.body) {
      res.end();
      return;
    }
    await pipeline(Readable.fromWeb(response.body), res);
  }

  const server = createServer(async (req, res) => {
    try {
      const url = requestUrl(req);
      if (url.pathname === "/_zdravie") {
        res
          .writeHead(200, {
            "content-type": "text/plain; charset=utf-8",
            "cache-control": "no-store",
          })
          .end("ok");
        return;
      }
      if ((req.method === "GET" || req.method === "HEAD") && (await serveStatic(req, res, url)))
        return;
      await serveApp(req, res, url);
    } catch (error) {
      // Odpojeny klient nie je chyba servera.
      if (error?.code !== "ERR_STREAM_PREMATURE_CLOSE" && error?.name !== "AbortError")
        console.error(error);
      if (!res.headersSent)
        res
          .writeHead(500, { "content-type": "text/plain; charset=utf-8" })
          .end("Interna chyba servera");
      else res.destroy();
    }
  });
  // Tunel drzi spojenia dlhsie nez predvolenych 5 s: kratsi limit by davali nahodne chyby 502.
  server.keepAliveTimeout = 65_000;
  server.headersTimeout = 66_000;
  return server;
}

async function main() {
  const here = dirname(fileURLToPath(import.meta.url));
  const dist = resolve(process.env.DIST_DIR ?? join(here, "dist"));
  const entry = await import(pathToFileURL(join(dist, "server", "index.mjs")).href);
  const handler = entry.default?.fetch?.bind(entry.default);
  if (typeof handler !== "function")
    throw new Error(
      "dist/server/index.mjs nema funkciu fetch (zostavenie nebolo urobene s predvolbou lovable-fetch-bundle)",
    );
  const host = process.env.HOST ?? "127.0.0.1";
  const port = Number(process.env.PORT ?? 3000);
  const server = createAppServer({ clientDir: join(dist, "client"), handler });
  server.listen(port, host, () => console.log(`Aplikacia pocuva na http://${host}:${port}`));
  const stop = () => {
    server.close(() => process.exit(0));
    server.closeIdleConnections();
    setTimeout(() => process.exit(0), 10_000).unref();
  };
  process.on("SIGTERM", stop);
  process.on("SIGINT", stop);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    console.error(error);
    process.exit(1);
  });
}
