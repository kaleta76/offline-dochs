# Čítačka bezkontaktných kariet (NFC) pre terminál

Stav k 8. 12. 2026: **skúška čítačky** (panel v Správe ukáže číslo priloženej karty). Razenie kartou, väzba karty na zamestnanca a režim kiosk **ešte nie sú** (pozri „Čo ďalej“).

## Prečo je potrebný „most“

Terminál je PWA v prehliadači a prehliadač čítačku PC/SC (napr. Trust Ceto 24736, ACR122U) nevidí:

- Web NFC funguje len na Androide, nie vo Windows ani Linuxe.
- WebUSB a WebHID s čítačkou, ktorú už ovláda systém (ovládač CCID), nefungujú; čítačka navyše nie je klávesnica ani HID.

Preto na počítači s čítačkou beží malý program **most** (`tools/citacka/citacka-most.ps1`). Číta číslo karty (UID) cez Windows a posiela ho stránke terminálu cez WebSocket na `ws://127.0.0.1:8765/` (len ten istý počítač). Stránka (`src/lib/card-reader.ts`, panel `src/components/CardReaderTest.tsx`) každú správu overí a číslo ukáže.

Čítačka, ktorá sa správa ako klávesnica (napíše číslo karty a Enter), most nepotrebuje, ale číslo vtedy príde ako text do poľa a jeho tvar určuje čítačka (desiatkovo alebo hexadecimálne, obrátené poradie bajtov), bez správ „karta odložená“ a bez stavu čítačky.

## Bezpečnosť

- **UID nie je tajný.** Dá sa prečítať aj skopírovať (kartu s rovnakým číslom možno napodobiť). Samo číslo karty preto nikdy nesmie dokazovať totožnosť; pri razení má karta platiť spolu s PIN-om alebo na zaregistrovanom zariadení. Karty s náhodným UID (niektoré telefóny) sa pri každom priložení hlásia iným číslom a na tento účel nepôjdu.
- Most počúva **len na 127.0.0.1**, kontroluje hlavičku `Host` (proti presmerovaniu DNS) a prijme spojenie len zo stránky z povoleného zoznamu (`-Povolene`, predvolene `https://offline-dochs.lovable.app`). Posiela **len UID, ATR a názov čítačky**, nič neprijíma. Na zmenu adresy terminálu (vlastný server, adresa `https://….ts.net` cez Tailscale) treba pridať parameter, napr. `Spusti-citacku.cmd -Povolene https://offline-dochs.lovable.app,https://server.tailnet.ts.net` (viac adries oddelených čiarkou, bez medzery).
- Terminál číslo karty **neukladá, neodosiela a nelogujeme ho**. Panel ho len ukáže a pamätá si poslednú päticu v pamäti stránky do obnovenia. Pre `localStorage` ide len o port a príznak „zapnuté“.
- Chrome a Edge od verzie 147 pýtajú pri prvom spojení stránky s vlastným počítačom (aj cez WebSocket) **povolenie „zariadenia v lokálnej sieti“ (loopback)**. Panel preto nepripája samo bez kliknutia; po povolení sa po obnovení stránky pripojí samo, ak ste ho zapli. V riadenom prostredí to môže blokovať politika prehliadača.
- Most nepotrebuje práva správcu ani nič neinštaluje. Spúšťač používa `-ExecutionPolicy Bypass` len pre svoj proces.

## Postup na počítači s čítačkou (Windows 10/11)

Potrebné sú súbory z priečinka `tools/citacka/`: `citacka-most.ps1`, `Spusti-citacku.cmd`, `Diagnostika-citacky.cmd` a voliteľne `Spusti-citacku-s-cislom.cmd` (do jedného priečinka). Čítačka musí byť zapojená.

1. **Diagnostika** (prvé spustenie): spustite `Diagnostika-citacky.cmd` a do 60 s priložte kartu MIFARE/NFC (13,56 MHz; karty 125 kHz čítačka nečíta). Výpis má ukázať čítačku, ATR a `UID: …`. Záver „čítačka vydáva číslo karty (UID)“ znamená, že most bude fungovať. Pri inom výsledku pošlite celý výpis (obsahuje číslo skúšobnej karty).
2. **Most:** spustite `Spusti-citacku.cmd`. Okno nechajte otvorené (neklikajte doň myšou: označenie textu most pozastaví, pomôže Enter). Bez čítačky sa dá spojenie vyskúšať príkazom `powershell -ExecutionPolicy Bypass -File citacka-most.ps1 -Simulacia`: most každé 3 s priloží a odloží skúšobnú kartu.
3. **Terminál:** v Správe otvorte kartu Servis (adresa `/admin?servis=1`), panel **Čítačka kariet (skúška)** → „Pripojiť k mostu“. Ak prehliadač spýta povolenie na zariadenia v lokálnej sieti, povoľte ho. Priložte kartu: ukáže sa číslo v tvare `04:A1:B2:C3`.

Číslo karty sa v okne mosta predvolene ukáže skrátene (`UID …1390`), aby sa celé nedostalo do výpisov, ktoré sa posielajú ďalej. Na skúšku v okne ukáže celé číslo `Spusti-citacku-s-cislom.cmd` (rovnaké ako `Spusti-citacku.cmd -UkazUid`). Číslo sa nikam neukladá ani neposiela, len sa vypíše do okna. Terminál ukazuje celé číslo vždy v paneli skúšky.

Iný port: `Spusti-citacku.cmd -Port 8766` a rovnaký port v paneli.

## Keď to nejde

| Príznak | Príčina a riešenie |
| --- | --- |
| Diagnostika: „Čítačky: žiadna“ | Čítačka nie je zapojená alebo ju Windows nepozná (Správca zariadení → Čítačky čipových kariet). Skontrolujte službu „Smart Card“ (`services.msc`). |
| „karta sa nezistila“ | Karta nie je 13,56 MHz (MIFARE, NTAG, DESFire) alebo leží mimo stredu čítačky. |
| „karta sa zistila, ale číslo sa neprečítalo (SW …)“ | Čítačka nepodporuje štandardný príkaz `FF CA 00 00 00`. Pošlite výpis, pridá sa príkaz podľa typu čítačky. |
| Panel: „Most neodpovedá“ | Most nebeží, iný port, alebo prehliadač spojenie zablokoval (ikona pri adrese → nastavenia stránky → povoliť lokálnu sieť / vlastné zariadenia). Test: adresa `http://127.0.0.1:8765/` v prehliadači má ukázať „citacka-most … beží“. |
| Okno mosta: „Spojenie odmietnuté: stránka … nie je povolená“ | Adresa terminálu nie je v `-Povolene` (napr. vlastný server). |
| „Server sa nepodarilo spustiť na porte“ | Port používa iný program (iný `-Port`), alebo chýba oprávnenie: raz v príkazovom riadku správcu `netsh http add urlacl url=http://127.0.0.1:8765/ user=%USERNAME%`. |
| Skript sa nespustí („spúšťanie skriptov je zakázané“) | Spúšťajte cez `Spusti-citacku.cmd` (vlastný proces s `Bypass`); politika spoločnosti to môže zakázať. |
| Pri chybe kompilácie vložených funkcií (`Add-Type`) | Pošlite výpis; skript je písaný pre Windows PowerShell 5.1. |

## Protokol (verzia 1)

Most posiela textové správy JSON; každá má `"v":1` a `"type"`. Stránka neplatnú správu zahodí. Overenie a testy: `src/lib/card-reader.ts`, `card-reader.test.ts`.

| `type` | Polia | Kedy |
| --- | --- | --- |
| `hello` | `bridge`, `version` | po pripojení stránky |
| `status` | `readers` (zoznam názvov), `card` (leží karta) | po pripojení a pri zmene čítačiek alebo karty |
| `card` | `uid` (4, 7 alebo 10 bajtov, veľké hex), `atr`, `reader` | karta priložená |
| `removed` | – | karta odložená |
| `error` | `message` | napr. služba kariet nebeží, číslo sa neprečítalo |
| `ping` | – | každých 5 s; ak stránka 15 s nič nedostane, spojenie obnoví |

Nová verzia protokolu = nové `v`; staršia stránka novú správu ticho zahodí.

## Čo ďalej (zatiaľ neurobené)

- **Kiosk na Linuxe** (HP 705 Mini, Chromium v režime kiosk): PowerShell most tam nejde. Pripraví sa druhý most (Python, `pyscard`, služba `pcscd`) s rovnakým protokolom a rovnakým panelom. Pri ACR122U treba na Linuxe vypnúť moduly jadra `pn533` a `pn533_usb`, inak čítačku drží jadro. Alternatíva: čítačka, ktorá sa správa ako klávesnica (netreba most, treba overiť formát čísla).
- **Režim kiosk v termináli:** dnes má každý zamestnanec vlastný účet a zariadenie. Kiosk je spoločné zariadenie, ktoré razí za viacerých, preto treba určiť: ako sa zamestnanec identifikuje (karta a PIN), kde sa uloží väzba karta → osobné číslo SAP (nie meno, pozri pravidlá v `AGENTS.md`; číslo karty uložiť ako odtlačok), ako sa zapíše razenie za iného zamestnanca (pravidlá RLS, overenie zariadenia, fronta bez prihlásenia) a čo uvidí človek po razení. Mení to databázu (migrácia) a pravidlá, preto len po rozhodnutí vlastníčky.
- **Zámer (8. 12. 2026):** kiosk pre zamestnancov; vedúci schvaľujú na vlastných mobiloch (PWA, NFC netreba); dáta do Accessu sťahuje samostatná stanica HR (HP 705) a skript ich posiela e-mailom (čo presne sa posiela, ešte nie je určené).
- **Kombinácia zdrojov (8. 12. 2026):** v inej budove by razil kiosk s terminálom (4G a Tailscale), inde klient v Accesse. Do HR Accessu už dnes idú oba zdroje rovnakou cestou (`TerminalInbox`, razenia z klienta s `ExterneID` `KL-<id>`, razenia z terminálu s vlastným `client_uuid`), takže kombinácia je možná bez zmeny výpočtu. **Otvorené je len doručenie dát z terminálu do HR Accessu** (HR Access je vo vnútornej sieti, terminál mimo): stiahnutie exportu razení (`punches_RRRRMM.csv` s pätičkou SHA-256) skriptom na stanici HR a doručenie e-mailom alebo zdieľaným priečinkom. Treba rozhodnúť, kde skript beží, čím sa prihlasuje (účet len na export) a čo sa posiela e-mailom (súbor s osobnými číslami a časmi je osobný údaj). Návrh sa pripraví samostatne.
- Test v labe: čítačka a notebook v sieti na portoch 5 až 10 Zyxelu (VLAN 1) potrebujú pre terminál na `offline-dochs.lovable.app` internet cez ALIX.

## Čo je overené

- Klient a panel: testy (`src/lib/card-reader.test.ts`, `src/components/CardReaderTest.test.tsx`) a skúška proti skutočnému WebSocket serveru v Node.
- Skript mosta: **len kontrola syntaxe** (PowerShell a vložený C#); v prostredí vývoja sa nespúšťal (nie je Windows ani čítačka). Prvé spustenie na ntb preto začína diagnostikou. Nespustené/neoverené: kompilácia C# vo Windows PowerShell 5.1, `HttpListener` bez práv správcu na 127.0.0.1, príkaz `FF CA 00 00 00` s Trust Ceto, povolenie loopback v skutočnom Chrome/Edge.
