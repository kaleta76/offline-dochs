# Dochádzka – hybridný dochádzkový systém

Náhrada starej dochádzkovej aplikácie (Ordata, dáta v DBF, zastaraná knižnica). Skladá sa z častí, ktoré sa dajú použiť samostatne aj spolu:

| Časť | Na čo je | Kde beží |
|---|---|---|
| **HR Access** (`access/`) | mená, úväzky, pravidlá, výpočet, kontrola, výkazy na podpis, uzávierka | lokálne, Microsoft Access |
| **Klient v Accesse** (`access/klient/`) | razenie zamestnanca na počítači, prehľad Môj mesiac | počítač zamestnanca a súborový server |
| **Terminál** (`src/`) | razenie v prehliadači a na mobile aj bez siete, žiadosti o opravu, schvaľovanie | webová aplikácia, vlastný server alebo Lovable |
| **Kiosk** (`tools/kiosk/`) | spoločné zariadenie na karty NFC a PIN | počítač s dotykovou obrazovkou |

**Záväzný je vždy HR Access.** Terminál a kiosk nepoznajú mená, len osobné čísla alebo náhradné čísla, ktorých prevod ostáva v HR Accesse.

## Stav (január 2027)

| Časť | Verzia | Stav |
|---|---|---|
| HR Access | 2.39.9 | pripravený na skúšobnú prevádzku; overený v skutočnom Accesse vo Windows s vymyslenými údajmi vrátane mesiaca so 100 ľuďmi |
| Klient v Accesse | 1.2.2 | pripravený na skúšobnú prevádzku spolu s HR Accessom; overený v doméne vrátane výpadku servera a reštartu počítača |
| Terminál | bez čísla verzie, databáza po migráciu 0053 | prototyp, ďalší vývoj podľa záujmu |
| Kiosk | bez čísla verzie | prototyp vyskúšaný na jednom zariadení |

**Neoverené:** 32-bitový Access, databáza HR na sieťovom priečinku, dlhšia ostrá prevádzka, nezávislá bezpečnostná kontrola. Nasadenie terminálu alebo kiosku so skutočnými údajmi musí najprv posúdiť organizácia, ktorá ho prevádzkuje.

Pripravuje sa žiadosť o opravu dochádzky priamo v klientovi v Accesse. Zmeny po verziách: [`access/CHANGELOG.md`](access/CHANGELOG.md), [`access/klient/CHANGELOG.md`](access/klient/CHANGELOG.md), [`contract/CHANGELOG.md`](contract/CHANGELOG.md).

**Ukážka prototypu terminálu:** <https://offline-dochs.lovable.app>

## Ako to funguje

```
 KLIENT V ACCESSE ──► súborový server ─────────────►  HR ACCESS (lokálne)
  razenie, čaká aj bez servera     razenia             • mená, úväzky, pravidlá
  Môj mesiac ◄──── prehľad len pre daného človeka ◄──  • výpočet a kontrola
                                                       • výkaz, podpis, uzávierka
 TERMINÁL, KIOSK ──► databáza ──► súbory podľa ────►   • záloha
  razenie aj bez siete             kontraktu
  opravy, schvaľovanie ◄──── neprítomnosti, príkazy, uzávierky
```

Kombinácie: len klient, len terminál alebo kiosk, alebo všetko naraz. Zdroj razení sa nastavuje v HR Accesse vždy od prvého dňa mesiaca.

Zásady:

1. **Razenie sa nestratí.** Najprv sa uloží v zariadení, odošle sa hneď, ako je spojenie.
2. **Razenie sa nemaže.** Oprava je nový záznam s tým, kto ju urobil, duplicita sa zneplatní.
3. **Prenos sa dá zopakovať.** To isté razenie sa nezapočíta dvakrát a súbory majú kontrolný súčet.
4. **Mená neopúšťajú HR Access**, terminál pracuje len s číslami.
5. **Uzavretý mesiac sa nemení** bez znovuotvorenia s dôvodom.

## Čo jednotlivé časti robia

**HR Access:** zamestnanci a úväzky, pracovné fondy a pravidlá platné od mesiaca, sviatky, príkazy na nadčas a konto voľna, neprítomnosti, denný prenos razení, kontrola dní, návrhy opráv, editor dňa, záznam o dochádzke na podpis, uzávierka a jej kontrola, automatická záloha, doplnenie údajov z Active Directory, import zo starého systému (DBF).

**Klient v Accesse:** príchod, odchod, obed, prerušenia a nadčas podľa nastavenia HR, čakanie pri výpadku servera, Môj mesiac, samočinná aktualizácia zo servera. Zamestnanca pozná podľa účtu vo Windows.

**Terminál:** inštalovateľná webová aplikácia (PWA) s razením bez siete, overenie zariadení, Môj mesiac, žiadosti o opravu a zneplatnenie, Môj tím so schvaľovaním a zástupcom, správa organizácie, prenos organizácie na iný server, prenos dávok s HR Accessom vrátane šifrovania.

**Kiosk:** razenie kartou NFC alebo PIN-om aj bez siete, Môj mesiac, žiadosti a schvaľovanie, zamknutý režim.

Modul pre snímače SKE cez sériový port vo verejnom repozitári nie je.

## Štruktúra repozitára

| Cesta | Obsah |
|---|---|
| `access/` | HR Access: inštalátor, moduly VBA, testy |
| `access/klient/` | klient na razenie, zostavenie a zverejnenie |
| `src/` | terminál: React a TanStack Start, výpočet `src/lib/engine.ts` |
| `contract/` | kontrakt terminál ⇄ Access (verzia 1, doplnky do 1.12): popis, vzorové súbory, testy. Mení sa len so súhlasom vlastníka |
| `docs/migracie/` | migrácie databázy terminálu, kontroly pred a po, návrat. Spúšťa ich vlastník ručne |
| `drizzle/migrations/` | prvé migrácie 0000 až 0006 z Lovable |
| `tools/fileserver/` | priečinky a práva na serveri s Windows |
| `tools/kiosk/`, `tools/citacka/` | inštalácia kiosku, most pre čítačku kariet |
| `tools/server/` | vlastný server: databáza, aplikácia, zálohy, upozornenia |
| `tools/davky/` | prenos dávok medzi terminálom a HR Accessom |
| `docs/` | príručky, architektúra, postupy |
| `AGENTS.md`, `prompts/` | pravidlá pre agentov (Claude, Lovable) |

## Inštalácia

- **HR Access a klient:** [`access/README.md`](access/README.md), [`access/klient/README.md`](access/klient/README.md) a [`tools/fileserver/README.md`](tools/fileserver/README.md). Treba Windows, plnú verziu Accessu a súborový server s Windows. Terminál ani internet na to netreba.
- **Terminál na vlastnom serveri:** [`tools/server/aplikacia/README.md`](tools/server/aplikacia/README.md).
- **Kiosk:** [`docs/KIOSK-ZAMKNUTIE.md`](docs/KIOSK-ZAMKNUTIE.md) a [`docs/CITACKA-KARIET.md`](docs/CITACKA-KARIET.md).

## Vývoj a testy

Terminál používa [Bun](https://bun.sh):

```sh
bun install
bun run dev        # vývojový server
bun run test       # testy vrátane kontraktu
bun run lint
bun run build
```

Kontroly na GitHube bežia pri každom PR: kontrakt, testy a zostavenie terminálu, výpočty a balík HR Accessu, migrácie a skripty servera, hľadanie tajných hodnôt. Samotné VBA sa tam spustiť nedá, každá verzia sa preto skúša zvlášť v Accesse.

Zmeny idú do `main` len cez PR a bežné zlúčenie (merge commit). História sa neprepisuje. Do Lovable sa `main` doručuje samostatným PR do vetvy `lovable` a potom **Publish**, migrácie sa samy nespúšťajú ([`docs/LOVABLE-VETVY.md`](docs/LOVABLE-VETVY.md)).

## Dokumentácia

| Dokument | O čom |
|---|---|
| [`docs/ARCHITEKTURA.md`](docs/ARCHITEKTURA.md) | súčasti, hranice a rozhodnutia |
| [`docs/KLIENT-ACCESS.md`](docs/KLIENT-ACCESS.md), [`access/klient/PRIRUCKA.md`](access/klient/PRIRUCKA.md) | klient v Accesse: návrh a návod pre zamestnanca |
| [`docs/PRIRUCKA.md`](docs/PRIRUCKA.md) | používateľská príručka terminálu |
| [`contract/README.md`](contract/README.md) | súbory medzi terminálom a HR Accessom |
| [`docs/KONFIGURACIA-Z-ACCESSU.md`](docs/KONFIGURACIA-Z-ACCESSU.md), [`docs/VERZIE-NASTAVENI.md`](docs/VERZIE-NASTAVENI.md) | nastavenia výpočtu z HR Accessu a ich platnosť |
| [`docs/REGISTRACIA.md`](docs/REGISTRACIA.md), [`docs/OVERENIE-ZARIADENI.md`](docs/OVERENIE-ZARIADENI.md) | účty bez e-mailu, overenie zariadení |
| [`docs/ZNEPLATNENIE-RAZENI.md`](docs/ZNEPLATNENIE-RAZENI.md) | zneplatnenie razenia |
| [`docs/CITACKA-KARIET.md`](docs/CITACKA-KARIET.md), [`docs/KIOSK-SERVIS.md`](docs/KIOSK-SERVIS.md), [`docs/KIOSK-SIET.md`](docs/KIOSK-SIET.md), [`docs/KIOSK-ZAMKNUTIE.md`](docs/KIOSK-ZAMKNUTIE.md), [`docs/KIOSK-AKTUALIZACIE.md`](docs/KIOSK-AKTUALIZACIE.md), [`docs/KIOSK-ZVUK.md`](docs/KIOSK-ZVUK.md) | kiosk |
| [`docs/PRENOS-ORGANIZACIE.md`](docs/PRENOS-ORGANIZACIE.md), [`docs/ZRUSENIE-TESTOVACEJ-ORGANIZACIE.md`](docs/ZRUSENIE-TESTOVACEJ-ORGANIZACIE.md) | presun a zrušenie organizácie |
| [`docs/ZALOHA-DATABAZY.md`](docs/ZALOHA-DATABAZY.md), [`docs/ZACHRANA-A-NAVRAT.md`](docs/ZACHRANA-A-NAVRAT.md) | zálohy, obnova a návrat |
| [`docs/TESTOVANIE-S-ACCESSOM.md`](docs/TESTOVANIE-S-ACCESSOM.md) | porovnanie výpočtu terminálu a HR Accessu |
| [`docs/SPOLUPRACA.md`](docs/SPOLUPRACA.md), [`docs/VYDANIA-ACCESS.md`](docs/VYDANIA-ACCESS.md), [`docs/LOVABLE-KREDITY.md`](docs/LOVABLE-KREDITY.md) | pravidlá práce a vydávanie verzií |
| [`docs/excel-saldo/README.md`](docs/excel-saldo/README.md) | pomocný Excel na saldo |

Niektoré staršie dokumenty opisujú stav v čase, keď vznikli. Pri rozpore platí kód a zoznamy zmien.

## Bezpečnosť a súkromie

Repozitár je **verejný**. Nepatria doň mená zamestnancov, e-maily, heslá, súkromné kľúče, databázy `.accdb` ani údaje o skutočných serveroch. Súbor `.env` obsahuje len verejné hodnoty, kontrola to stráži. Testovacie osobné čísla 9000001 až 9000099 sú vymyslené.

Databáza HR, jej zálohy a súbory razení na súborovom serveri nie sú zašifrované, chránia ich práva na priečinky.

Bezpečnostnú chybu nepopisujte verejne. Cez Issues napíšte len to, že ste chybu našli, bez podrobností.

## Práva na použitie

© 2026–2027 kaleta76. **Všetky práva vyhradené.** Zdrojový kód je zverejnený na nahliadnutie. Používať, nasadiť, upravovať alebo ďalej šíriť ho možno len s predchádzajúcim písomným súhlasom autora. Knižnice tretích strán sa riadia vlastnými licenciami.

Softvér je vo vývoji a poskytuje sa bez záruky.

## Podpora a kontakt

Máte záujem o použitie vo svojej organizácii, o spoluprácu alebo ste našli chybu? Napíšte cez [Issues](https://github.com/kaleta76/offline-dochs/issues). Zápis je verejný, neuvádzajte v ňom osobné údaje, skutočné osobné čísla ani prístupové údaje.

Projekt vzniká vo voľnom čase. Podporiť ho môžete cez [PayPal](https://www.paypal.me/kaleta7). Dar nezakladá nárok na použitie, funkcie, podporu ani záruku.
