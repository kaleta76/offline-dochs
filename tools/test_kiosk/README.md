# Virtuálny most čítačky pre skúšky kiosku

Nástroj len pre vývojový alebo skúšobný počítač (napr. `dev-linux` alebo VM `win_access`). Most musí bežať na tom istom počítači ako prehliadač,
v ktorom je otvorený kiosk, lebo stránka sa k nemu pripája na `127.0.0.1` (adresa stránky môže byť iná, napr. dev server na `dev-linux`). Nenahrádza skutočný most (`tools/citacka/linux/citacka_most.py`), len ho
napodobní, keď pri počítači nie je čítačka: stránka `/kiosk` sa k nemu pripojí ako k skutočnému mostu a karty „prikladá“ a „odkladá“ skúška
(napr. skript s prehliadačom) cez malé riadiace rozhranie. Do aplikácie, databázy ani kontraktu nezasahuje.

Bez cudzích knižníc (stačí Python 3 zo systému; beží na Linuxe aj vo Windows). Nič sa neukladá na disk a do záznamov sa píšu len posledné 4 znaky vymyslených UID.

## Spustenie

```bash
python3 -I tools/test_kiosk/virtualny_most.py --povolene https://ADRESA-STRANKY-KIOSKU
```

Vo Windows rovnako (`py -3 -I tools\test_kiosk\virtualny_most.py --povolene https://ADRESA-STRANKY-KIOSKU`). Most na svoje správy a kontrolu používa súbor
`tools/citacka/linux/citacka_most.py`, preto musia byť oba súbory v repozitári (alebo v kópii) na svojich miestach vzhľadom na seba. Windows nemá modul `syslog`,
ktorý tento súbor importuje, preto ho virtuálny most nahradí prázdnou náhradou (záznam ide na chybový výstup). Ukončenie vo Windows: `Ctrl+C` alebo zastavenie procesu.

- `--povolene` je adresa, z ktorej sa otvára kiosk (rovnaká ako v adresnom riadku prehliadača, bez cesty; dá sa zadať viackrát). Predvolene sú
  povolené len `https://127.0.0.1` a `https://localhost`. Adresu do repozitára nezapisuj.
- `--port` (predvolene 8765): WebSocket, na ktorý sa pripája stránka. Port 8765 musí byť voľný: skutočný most (`lab-citacka`) tam na
  vývojovom počítači nebeží; ak áno, najprv ho zastav.
- `--riadiaci-port` (predvolene 8766): riadiace rozhranie.

Oba porty počúvajú len na `127.0.0.1`. Ukončenie: `Ctrl+C` (alebo `SIGTERM` na Linuxe).

Stránka kiosku sa k mostu pripája až po kliknutí používateľa (vlastnosť prehliadača), preto skúška musí na stránke kliknúť na tlačidlo, ktoré
čítačku zapína, rovnako ako v prevádzke.

## Riadenie karty (HTTP GET, odpoveď JSON)

| Príkaz | Čo robí |
| --- | --- |
| `/tap?karta=A1` | Priloží kartu s menom (1 až 16 znakov: písmená, číslice, `_`, `-`). UID sa pri prvom použití mena náhodne vymyslí a ostane len v pamäti mosta; tá istá karta má do konca behu mosta vždy rovnaké UID. |
| `/tap?uid=04A1B2C3D4E5F6` | Priloží kartu s daným UID (8, 14 alebo 20 hexadecimálnych znakov). |
| `/remove` | Odloží kartu. |
| `/reader/off` | Čítačka „nie je pripojená“: stránka dostane odloženie karty (ak ležala), prázdny zoznam čítačiek a hlásenie. |
| `/reader/on` | Čítačka je späť. |
| `/silence/on`, `/silence/off` | Most prestane / znova začne posielať `ping` (skúška limitu 15 s v stránke). Karty sa doručujú aj počas ticha. |
| `/state` | Stav: počet pripojených stránok, čítačka, karta, posledné správy (UID len ako `…E5F6`). |

Príklad:

```bash
curl -s 'http://127.0.0.1:8766/tap?karta=A1'
curl -s 'http://127.0.0.1:8766/remove'
curl -s 'http://127.0.0.1:8766/state'
```

Chybný príkaz vráti 400, neznámy 404, priloženie pri vypnutej čítačke 409 (`ok: false`, `chyba: …`). Ak už leží karta a priloží sa
iná, most najprv pošle odloženie pôvodnej, ako skutočná čítačka.

## Čo stránke posiela

Rovnaké správy ako skutočný most (protokol verzie 1, `src/lib/card-reader.ts`, `docs/CITACKA-KARIET.md`; správy a kontrolu `Host` a `Origin`
preberá priamo z `citacka_most.py`): `hello` (most `virtualny-most`), `status`, `card`, `removed`, `error`, `ping` každých 5 s. Po pripojení
dostane stránka `hello`, `status`, prípadne ležiacu kartu a hlásenie o chýbajúcej čítačke.

## Bezpečnosť

- Len `127.0.0.1`; požiadavky s inou hlavičkou `Host` sa odmietnu (ochrana pred podvrhnutím názvu servera).
- WebSocket pustí len povolené stránky (`Origin`), ako skutočný most.
- Riadiace rozhranie neprijme žiadnu požiadavku z prehliadača (hlavičky `Origin` alebo `Sec-Fetch-Site`) ani iné metódy ako `GET`, takže ho
  nemôže ovládať žiadna otvorená stránka; ovláda sa z príkazového riadku alebo zo skúšobného skriptu (`curl`, `urllib`, Playwright `request`).
- UID kariet sú vymyslené; patrí do skúšok len s testovacou organizáciou a vymyslenými osobnými číslami. Čitateľné UID skutočnej karty
  nikdy nepatrí do súborov, záznamov ani projektu.

## Testy

```bash
python3 -I tools/test_kiosk/test_virtualny_most.py
```

Bežia aj v CI (úloha `contract`). Skúšajú podanie ruky (RFC 6455), poradie správ, výmenu a odloženie karty, výpadok čítačky, ticho bez `ping`,
odmietnutie cudzieho `Host`/`Origin` a požiadaviek z prehliadača na riadiacom porte. Ak je k dispozícii knižnica `websockets`, skúša sa aj jej klientom.

Testy sa dajú spustiť aj vo Windows (`py -3 -I tools\test_kiosk\test_virtualny_most.py`); v CI bežia len na Linuxe, test načítania bez `syslog` simuluje Windows.
Skutočný beh vo Windows zatiaľ nie je overený, preto ich tam pred prvým použitím treba spustiť.

Čo testy nepreveria: správanie skutočného prehliadača (povolenie pripojenia na lokálnu adresu v Chromiu) a samotnú stránku kiosku. To patrí do
skúšky s prehliadačom na vývojovom počítači.
