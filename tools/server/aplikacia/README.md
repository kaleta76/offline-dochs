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
| `kluc-offline-pin.sh` | Vygeneruje súkromný kľúč `KIOSK_PIN_PRIVATE_KEY` pre PIN na kiosku bez siete (RSA 2048). Zapíše ho do súboru s právami 600 (so `--env` aj do `~/aplikacia.env`), vypíše len odtlačok verejného kľúča a nič neprepíše. Test: `bash tools/server/test_kluc_offline_pin.sh`. |

## Postup

```sh
sh tools/server/aplikacia/priprav-env.sh example.com
sh tools/server/aplikacia/spusti.sh
```

Potom v tuneli Cloudflare pridať trasu `app.DOMENA` (bez cesty) na `http://127.0.0.1:3000`.

## Kľúč pre PIN na kiosku bez siete

Súkromný kľúč `KIOSK_PIN_PRIVATE_KEY` je serverové tajomstvo: dešifruje PIN-y, ktoré kiosk uložil zapečatené, kým nemal spojenie (migrácia 0028, serverová funkcia aplikácie). **Jeden kľúč na jeden server** (vlastný server, Lovable, dev-linux majú každý svoj). Kľúč sa nedostane do Gitu, chatu, projektu ani do databázy a jej záloh; zálohuje sa len na šifrované DVD s ostatnými kľúčmi. Bez neho sa PIN-y z offline fronty nedajú overiť.

```sh
sh tools/server/aplikacia/kluc-offline-pin.sh --env     # vlastný server: pripíše riadok do ~/aplikacia.env, kópia ide do ~/kiosk-pin-kluc.txt
sh tools/server/aplikacia/kluc-offline-pin.sh --odtlacok ~/aplikacia.env   # porovnanie odtlačku (kópia na DVD, Lovable)
```

Pre Lovable sa skript spustí na inom počítači bez `--env`, hodnota za `KIOSK_PIN_PRIVATE_KEY=` sa vloží do Lovable ako tajomstvo (Secrets) a súbor sa po zálohe na DVD zmaže (`shred -u`). Po zmene `~/aplikacia.env` treba aplikáciu znova spustiť (`spusti.sh`).

## Poznámky

- Tajný kľúč služby (`SUPABASE_SERVICE_ROLE_KEY`) ide do kontajnera až pri spustení, do zostavenia ani do prehliadača sa nedostane.
- Kontajner beží len na čítanie (`--read-only`), bez práv (`--cap-drop ALL`) a ako používateľ `node`.
- Zostavenie používa `LOVABLE_SANDBOX=1` a `LOVABLE_NITRO_PRESET=lovable-fetch-bundle` z balíka `@lovable.dev/vite-tanstack-config`. Po jeho aktualizácii zostavenie znova overiť.
- Zostavenie končí skúškou `node tools/pwa/skus-offline-sw.mjs dist/client`: service worker musí mať `_shell.html` v uložených súboroch a bez siete vybaviť navigáciu shellom (štart po úplnom vypnutí). Pri chybe zostavenie zlyhá.

## Kľúče na šifrované dávky s HR (kontrakt 1.11.0)
`sh tools/server/aplikacia/kluce-davky.sh` pripíše do `~/aplikacia.env` tajomstvá `HR_SIGN_PRIVATE_KEY` a `HR_ENC_PRIVATE_KEY`, potom treba aplikáciu znova spustiť (`spusti.sh`). Na dev-linuxe je súbor `~/offline-dochs/.env.local`.
Každý server má vlastné kľúče. Nevypisujú sa a netreba ich zálohovať: po strate sa vytvoria nové (`--nove`) a ľudia v HR si znova načítajú kľúč aplikácie. Verejnú časť a odtlačok ukáže Správa, „Prenos s HR“, „Šifrovanie“.
