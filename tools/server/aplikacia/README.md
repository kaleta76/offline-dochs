# Aplikácia na vlastnom serveri

Zostaví aplikáciu (terminál a dochádzka) a spustí ju v Dockeri na vlastnom serveri. Na Lovable sa nič nemení:
bežné zostavenie (`bun run build`) a súbory v `src/` ostávajú rovnaké.

| Súbor | Čo robí |
|---|---|
| `priprav-env.sh` | Vytvorí `~/aplikacia.env` (práva 600) z kľúčov v `~/supabase-project/.env`. Kľúče nevypisuje. Existujúci súbor neprepíše. |
| `spusti.sh` | Zostaví obraz, spustí kontajner `offline-dochs-app` na `127.0.0.1:3000` a skontroluje odpoveď. Opakované spustenie = aktualizácia. |
| `Dockerfile` | Zostavenie s adresou a verejným kľúčom z `~/aplikacia.env`; zlyhá, ak v zostavení ostane adresa pôvodného servera z `.env`. |
| `server.mjs` | Malý server bez ďalších balíkov: podáva súbory z `dist/client` a ostatné odovzdá aplikácii. Počúva len na `127.0.0.1`. |
| `test_server.mjs` | Testy servera: `node --test tools/server/aplikacia/test_server.mjs` (nie sú v CI). |

## Postup

```sh
sh tools/server/aplikacia/priprav-env.sh 7057051.xyz
sh tools/server/aplikacia/spusti.sh
```

Potom v tuneli Cloudflare pridať trasu `app.DOMENA` (bez cesty) na `http://127.0.0.1:3000`.

## Poznámky

- Tajný kľúč služby (`SUPABASE_SERVICE_ROLE_KEY`) ide do kontajnera až pri spustení, do zostavenia ani do prehliadača sa nedostane.
- Kontajner beží len na čítanie (`--read-only`), bez práv (`--cap-drop ALL`) a ako používateľ `node`.
- Zostavenie používa `LOVABLE_SANDBOX=1` a `LOVABLE_NITRO_PRESET=lovable-fetch-bundle` z balíka `@lovable.dev/vite-tanstack-config`. Po jeho aktualizácii zostavenie znova overiť.
- Zostavenie končí skúškou `node tools/pwa/skus-offline-sw.mjs dist/client`: service worker musí mať `_shell.html` v uložených súboroch a bez siete vybaviť navigáciu shellom (štart po úplnom vypnutí). Pri chybe zostavenie zlyhá.
