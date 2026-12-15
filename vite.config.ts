// @lovable.dev/vite-tanstack-config already includes the following — do NOT add them manually
// or the app will break with duplicate plugins:
//   - TanStack devtools (dev-only, first), tanstackStart, viteReact, tailwindcss, tsConfigPaths,
//     nitro (build-only using cloudflare as a default target), VITE_* env injection, @ path alias,
//     React/TanStack dedupe, error logger plugins, and sandbox detection (port/host/strictPort).
// You can pass additional config via defineConfig({ vite: { ... }, etc... }) if needed.
import { defineConfig } from "@lovable.dev/vite-tanstack-config";
import { VitePWA } from "vite-plugin-pwa";

// The prerendered shell is written after the worker is generated in the real build, so a glob
// cannot find it. It is listed explicitly instead; the revision changes with every build.
const shellRevision = Date.now().toString(36);

const pwa = VitePWA({
  strategies: 'generateSW',
  filename: 'sw.js',
  outDir: 'dist/client',
  injectRegister: null,
  registerType: 'autoUpdate',
  manifest: false,
  devOptions: { enabled: false },
  workbox: {
    globDirectory: 'dist/client',
    globPatterns: ['**/*.{js,css,woff,woff2,ico,png,webmanifest}'],
    additionalManifestEntries: [{ url: '_shell.html', revision: shellRevision }],
    maximumFileSizeToCacheInBytes: 8 * 1024 * 1024,
    // NetworkFirst navigation below falls back to the precached public shell.
    // No catch-all NavigationRoute: it would intercept online navigations first.
    // vite-plugin-pwa adds one bound to a non-existent index.html unless this is null; that call
    // throws inside the worker and stops the navigation route below from being registered.
    navigateFallback: null,
    cleanupOutdatedCaches: true,
    runtimeCaching: [{
      urlPattern: ({ request, url }) => request.mode === 'navigate' && url.origin === self.location.origin && /^\/(?:$|terminal\/?$|auth\/?$|mesiac\/?$|tim\/?$|admin\/?$|kiosk\/?$|vykaz\/)/.test(url.pathname),
      handler: 'NetworkFirst',
      options: {
        cacheName: 'dochadzka-navigation', networkTimeoutSeconds: 4, precacheFallback: { fallbackURL: '/_shell.html' }, cacheableResponse: { statuses: [200] }, expiration: { maxEntries: 15, maxAgeSeconds: 7 * 86400 },
        // NetworkFirst falls back to the cache only when the fetch fails. When the network works but the server does not
        // (Cloudflare tunnel up, origin down: HTTP 530 "Error 1033", also 502/503/504/521/522), the error page arrives as a
        // normal response and would be shown instead of the app. A 5xx navigation response is therefore treated as a failed fetch.
        // generateSW serialises this function into sw.js, so it must not use anything from this file.
        plugins: [{ fetchDidSucceed: async ({ response }: { response: Response }) => { if (response.status >= 500) throw new Error('HTTP ' + response.status); return response; } }],
      },
    }],
  },
});
// Start prerenders after the client bundle closes: generate the worker after all
// environments finish so its precache includes the actual shell and route chunks.
const pwaBuild = pwa.find(plugin => plugin.name === 'vite-plugin-pwa:build');
if (pwaBuild) delete pwaBuild.closeBundle;

export default defineConfig({
  tanstackStart: {
    // Redirect TanStack Start's bundled server entry to src/server.ts (our SSR error wrapper).
    // nitro/vite builds from this
    server: { entry: "server" },
    spa: { enabled: true },
    prerender: { enabled: true, autoStaticPathsDiscovery: false },
    pages: [],
  },
  vite: { plugins: [...pwa, {
    name: 'dochadzka:offline-after-prerender',
    apply: 'build',
    buildApp: { order: 'post', async handler() {
      const api = pwa.find(plugin => plugin.name === 'vite-plugin-pwa')?.api;
      await api?.generateSW();
    } },
  }] },
});
