# Zmeny klienta na razenie (DochadzkaKlient.accdb)

## Balík 1.2.2

- **Vypnutie počítača s otvoreným klientom** (`kl_06_Okno`): keď pri nedostupnom serveri čakali razenia, klient pri vypínaní skúšal odosielať a ukázal správu, a Windows hlásil, že bráni reštartu (skúška 1. 1. 2027). Pri takom zatvorení sa už na nič nečaká. Razenia ostávajú na disku a odošlú sa pri ďalšom spustení. Tlačidlo Koniec sa nemení, na čakajúce razenia upozorní.
- Súbor razenia, konfigurácia ani Môj mesiac sa nemenia.
- **Neoverené v Accesse.**

## Balík 1.2.1

- **Odchod z nadčasu** (`kl_05_Razenie`): kto prišiel len na nadčas (napríklad v sobotu), nedostane pri odchode otázku, že nemá zapísaný príchod. Otázka po inom prerušení bez príchodu ostáva.
- Súbor razenia, konfigurácia ani Môj mesiac sa nemenia.
- **Neoverené v Accesse.**

## Balík 1.2.0

- **Môj mesiac** (`kl_09_Mesiac`): text po otvorení nie je označený, dlhý deň pokračuje odsadene pod stĺpcom Priebeh dňa. Pri skončenom mesiaci už nepíše „do konca mesiaca zostáva“, ale koľko chýba. Ukáže aj nadčas použitý na chýbajúci fond (od HR 2.38.0).
- Číta aj prehľady zo staršieho HR. Razenie, súbor razenia ani konfigurácia sa nemenia.
- **Neoverené v Accesse.**

## Balík 1.1.0

- **Môj mesiac** (nový `kl_09_Mesiac`, tlačidlo nad zoznamom Dnes): aktuálny a predošlý mesiac po dňoch, odpracované, saldo, koľko zostáva odpracovať a dni, ktoré treba doriešiť s HR. Klient nič nepočíta, ukazuje prehľad, ktorý pripravila HR (od HR 2.36.0). Okno píše, po ktorý deň údaje sú. Pri nedostupnom serveri ukáže poslednú uloženú kópiu.
- Každý číta len svoj priečinok na serveri, práva nastaví `tools/fileserver/Nastav-Moj-Mesiac.ps1`. Klient navyše neukáže súbor s iným osobným číslom.
- **Opakované tlačidlo prerušenia** (`kl_05_Razenie` 1.2.0): kto je na obede a klikne znova na Obed, dostane otázku, či sa vrátil do práce. Áno zapíše návrat, Nie nezapíše nič. Platí pre všetky prerušenia okrem nadčasu.
- Súbor razenia ani konfigurácia sa nemenia. So starším HR tlačidlo len oznámi, že prehľad ešte nie je.
- **Neoverené v Accesse.**

## Balík 1.0.9

- **Fronta** (`kl_03_Fronta` 1.0.1): razenie, ktoré má na serveri nedopísaný súbor z predošlého pokusu, už nezdrží ostatné. Samo čaká, kým HR nedopísaný súbor pri príjme nepresunie.
- **Spúšťač** (`Spusti-Dochadzku.cmd`): skopírovaný klient sa vymení, až keď jeho SHA-256 sedí s `verzia.txt`. Inak ostane stará verzia a skúsi sa to pri ďalšom spustení. Ak počítač odtlačok zistiť nevie, správa sa ako predtým a zapíše to do `spustac.log`.
- **Nový spúšťač sa na počítače nedostane sám.** Na každom treba raz spustiť `Vytvor-Odkaz.cmd` zo servera. Dovtedy funguje starý spúšťač bez kontroly.
- **Zostavovač**: keď Access neskončí alebo sa databáza nedá zatvoriť, skončí s kódom 9, nič nepublikuje a nezapíše `verzia.txt`. Zapisuje aj návratový kód Accessu.
- **Overené v Accesse 29. 12. 2026** (`win_access`): 5 zostavení bez pádu, aktualizácia z 1.0.8, zmenený `sha256` vo `verzia.txt`, nedopísaný súbor v prijem a ďalšie razenia.

## Balík 1.0.8

- Zoznam „Dnes“ má najnovšie razenie hore (`kl_06_Okno` 1.0.4). Predtým bolo pri viac než šiestich razeniach posledné vidno až po posunutí. Razenie, súbor razenia ani konfigurácia sa nemenia.
- **Neoverené v Accesse.** Skúška: tri razenia za sebou, posledné musí byť v prvom riadku.

## Balík 1.0.7

- **Nadčas**: po tlačidle Nadčas okno píše „Nadčas od …“ (predtým „Prerušenie: Nadčas od …“) a tlačidlo Príchod sa nepremenuje na „Návrat do práce“ (`kl_04_Konfig` 1.2.0, `kl_05_Razenie` 1.1.0). Kód nadčasu je v konfigurácii ako `nadcas=KOD`, píše ho HR od 2.22.1. So staršou konfiguráciou sa klient správa ako 1.0.6. Súbor razenia sa nemení.
- **Overené v Accesse 28. 12. 2026** (samotest 152 OK, aj so starou konfiguráciou). Postup: v HR 2.22.1 uložiť konfiguráciu klienta, spustiť samotest, raziť Príchod a Nadčas.

## Balík 1.0.6

- **Doplnené 28. 12. 2026:** hlavička modulu `kl_00_Spolocne` je 1.0.6 (bola 1.0.5) a manifest je upravený. Kód klienta sa nemení, netreba ho znova rozosielať.
- **Zostavovač, 28. 12. 2026:** overí, že Access každý modul naozaj uložil, inak skončí s kódom 8. Klient sa nemení.
- Klient sa v okne, v protokole a v súbore razenia hlási správnou verziou. Balík 1.0.5 sa hlásil ako 1.0.4 (`kl_00_Spolocne` 1.0.5). Iné správanie sa nemení.
- **Neoverené v Accesse.**

## Balík 1.0.5

- Otázka pri odchode bez príchodu hovorí, že ide o razenia tohto klienta a že razenia z kiosku klient nevidí (`kl_05_Razenie` 1.0.2). Správanie sa nemení.
- **Neoverené v Accesse.**

## Balík 1.0.4

- **Tlačidlá s ľubovoľným kódom od HR.** Klient mal pevný zoznam ôsmich kódov a tlačidlá Obed (`LUNCH`) a vlastné kódy HR (napr. `NEPLATENE_2`) potichu vynechal, hoci kiosk ich ukázal. Teraz platí každý kód správneho tvaru (veľké písmená, číslice, podčiarkovník, najviac 20 znakov), o platnosti rozhoduje HR. `kl_02_Protokol` 1.1.0, `kl_04_Konfig` 1.1.0.
- Zmena konfigurácie počas behu sa zapíše do `klient.log` (pozorovanie P3 z Behu 2).
- Samotest (`kl_08_Samotest` 1.0.3) má vektory pre vlastné kódy.
- **Najprv nasaďte HR 2.19.0.** Starší príjem by nové kódy odmietol.
- Balík 1.0.3 prešiel 1. 12. 2026 skúškou vo Windows a v Accesse (testovacia doména, 14 položiek, `claude/vysledky-testov-na-vm-2026-12-01.md` v projekte); poznámky „neoverené“ nižšie sú stav v čase vydania.
- **Overené mimo Accessu:** `kontrola_vba.py`, `test_klient_protokol.py`, `test_klient_zhoda.py`. **Neoverené v Accesse:** zmeny 1.0.4. Skúška: samotest `ZLE 0`; po `GenerujKonfiguraciuKlienta` je v klientovi do 11 minút tlačidlo Obed a vlastný kód, razenie prejde príjmom v HR.

## Balík 1.0.3

Opravy z testov agenta vo VM `win_access` (26. 11. 2026, klient 1.0.2; nálezy N2, N4, N5, N6, N9). **Nič z toho sa tu nedalo spustiť v Accesse ani v `cmd`** (je tu len Python): platí „neoverené“, skúšobný postup je nižšie.

### Čo sa zmenilo

- **N5: razenie sa po posune hodín dozadu už nezahodí potichu.** Ochrana pred dvojklikom sa nastavovala na „teraz + 5 s“ v miestnom čase; po posune hodín dozadu (ručná oprava času, zmena pásma na západ) trvala o celý posun dlhšie (pri −9 h až 9 hodín) a `ZapisRazenie` ju kontroloval pred kontrolou pásma, takže razenie skončilo bez správy a bez záznamu. Teraz nová čistá funkcia `KoniecBlokovania` zruší ochranu, ak je jej koniec ďalej než okno ochrany (5 s + 1 s rezerva); razenie potom prejde kontrolou pásma a dostane správu a záznam v logu (`WARN` „Hodiny počítača sa posunuli dozadu, ochrana pred dvojklikom sa zrušila“, potom `ERROR` o pásme). Tlačidlá v okne sa odblokujú rovnako (`BlokovaneDo()` vracia upravenú hodnotu). Skutočný dvojklik do 5 s po zapísanom razení ostáva zablokovaný. `kl_05_Razenie` (1.0.1).
- **N4: klient sa otvára priamo cez `MSACCESS.EXE`.** `Spusti-Dochadzku.cmd` namiesto `start "" súbor.accdb` (asociácia súboru, DDE; pri inom bežiacom Accesse na tej istej ploche zlyhal) spúšťa `MSACCESS.EXE /NOSTARTUP "<accdb>"`. Cesta sa berie z hodnoty `Path` v `HKLM\SOFTWARE\Microsoft\Office\<16.0|15.0|14.0>\Access\InstallRoot` (aj `WOW6432Node`) a skontroluje sa, že `MSACCESS.EXE` tam je; inak sa použije pôvodné `start` ako záloha. Do `spustac.log` sa zapíše, ktorý spôsob sa použil. Príčina N4 nie je potvrdená (pozri `claude/kontrola-dokazov-b7-t-26-11-2026.md`): priame spustenie agentovi fungovalo vždy, ale podmienka vzniku chyby sa nepotvrdila. **Zmenený spúšťač sa k zamestnancom dostane opätovným spustením `Vytvor-Odkaz.cmd`.**
- **N6: `Vytvor-Odkaz.cmd /tiho`.** S argumentom `/tiho` skript nečaká na kláves (`pause`) ani pri chybe; návratový kód ostáva 0 alebo 1. Bez argumentu sa správa ako doteraz.
- **N9: poznámka o `zaklad.txt`.** `Spusti-Dochadzku.cmd <základ>` zapíše argument trvalo do `zaklad.txt`, takže odkaz potom mieri na tento základ. Správanie sa nezmenilo (je to zámer pre presun servera), len je opísané v hlavičke spúšťača a v `README.md`.
- **N2: správa „čaká na odoslanie“ po doručení.** Keď časovač okna doručí čakajúce razenia a fronta je prázdna, správa „Zapísané 07:31, čaká na odoslanie“ sa prepíše na „Zapísané a odoslané 07:31“ (čistá funkcia `SpravaPoOdoslani`, `kl_06_Okno` 1.0.3).
- Verzia klienta v okne a v `.rzn` je 1.0.3 (`VERZIA_KLIENTA`, `kl_00_Spolocne` 1.0.3). Samotest (`kl_08_Samotest` 1.0.2) má nové vektory: `OverBlokovanie` (7) a 2 kontroly správy po doručení; `tools/klient_protokol.py` má zrkadlo `koniec_blokovania` a `tools/test_klient_zhoda.py` ich porovnáva.

### Zámerne nezmenené

- **N7 (odmietnuté razenie má `Overenie = verified` v tabuľke `KlientRazenia`)** je v module HR `mod_22_KlientRazenia` (balík HR), nie v klientovi. Oprava patrí do vydania HR balíka.
- N8 (zoznam „Dnes“ ukazuje starší názov tlačidla) je zámer.

### Overené (mimo Accessu)

- `tools/kontrola_vba.py --adresar access/klient/moduly`: 0 chýb. `tools/over_access_balik.py --koren access/klient`: balík 1.0.3. `tools/test_klient_zhoda.py` (vrátane nových vektorov a kontroly, že `ZapisRazenie` volá zrušenie ochrany pred holým porovnaním `Now < mBlokovaneDo`), `tools/test_klient_protokol.py`: prechádzajú.
- Súbory `.cmd` sú ASCII s CRLF. **`cmd` sa tu nespúšťal**: nové časti `Spusti-Dochadzku.cmd` (`:NajdiAccess`, `:CitajInstallRoot`) a `/tiho` v `Vytvor-Odkaz.cmd` boli prejdené len očami.

### Skúška v Accesse (zopakovať po zostavení, najlepšie agentom vo VM)

1. Po zostavení samotest hlási `ZLE 0` a v `log\samotest.txt` sú riadky „ochrana pred dvojklikom …“ a „správa po doručení fronty …“.
2. **N5 (A13):** zapísať razenie, hneď nato prepnúť pásmo na západ (napr. UTC−9) a stlačiť tlačidlo znova do 5 s: okno ukáže „Hodiny počítača nie sú v časovom pásme Bratislava, razenie sa nezapísalo.“, v `klient.log` je `WARN` o posune dozadu a `ERROR` o pásme; tlačidlá nezostanú zablokované. Pásmo vrátiť. Dvojklik v správnom pásme do 5 s ďalej nezapíše druhé razenie.
3. **N4 (A12):** na tej istej ploche nechať bežať Access pod prvým kontom a spustiť odkaz pod druhým: klient sa otvorí; v `spustac.log` je „spustam …MSACCESS.EXE“. Vyskúšať aj počítač bez nájdenej cesty (v teste premenovať kľúč `InstallRoot`): v `spustac.log` je „MSACCESS.EXE sa nenasiel“ a klient sa otvorí cez asociáciu. Po každom `KlientKoniec` sledovať 60 s procesy `MSACCESS` a zapísať, kedy zmiznú.
4. **N2:** pri nedostupnom serveri zapísať razenie (správa „čaká na odoslanie“), server sprístupniť; do minúty (riadny tik) sa správa zmení na „Zapísané a odoslané hh:mm“.
5. **N6:** `Vytvor-Odkaz.cmd /tiho` sa na konci nezastaví.

## Balík 1.0.2

Tri drobnosti z prvej skúšky balíka 1.0.1 v skutočnom Accesse (20. 11. 2026, súkromný počítač, testovacie dáta). Skúška potvrdila opravy D1 až D4 v rozsahu opísanom v README; tu sú len zistené drobnosti.

### Čo sa zmenilo

- **Kratšia správa o priečinku.** Pri nevytvorenom lokálnom priečinku okno ukazovalo skrátené „... priečinok C:...“ (názov priečinka sa stratil). Teraz správa začína názvom priečinka (`Chýba priečinok log: C:\...`), takže je viditeľný aj v skrátenej správe, celá cesta ostáva v bubline. `kl_00_Spolocne` (1.0.2).
- **Diagnostika tlačidla Koniec.** `KlientKoniec` zapíše do logu „Tlačidlo Koniec stlačené.“ hneď na začiatku. Pri skúške sa klik myšou na Koniec raz neprejavil, kým Enter zafungoval; príčina nie je známa a naslepo sa nemenila. Ak sa to zopakuje, log ukáže, či udalosť do klienta prišla. `kl_06_Okno` (1.0.2).
- **Zostavovač zapisuje stav `AccessVBOM`.** Po zostavení sa do protokolu zapíše, či sa nastavenie „Dôverovať prístupu k objektovému modelu projektu VBA“ vrátilo na pôvodnú hodnotu alebo sa odstránilo; ak sa nevrátilo úplne, je to varovanie. `Instaluj-Klienta.ps1` (mimo balíka modulov, bez verzie).
- Verzia klienta v okne a v `.rzn` je 1.0.2 (`VERZIA_KLIENTA`).

### Dodatok k zostavovaču (21. 11. 2026): `AccessVBOM` po zostavení

Skúška 21. 11. potvrdila, že po zostavení ostáva v registri `AccessVBOM=1` (`HKCU\Software\Microsoft\Office\16.0\Access\Security`), hoci protokol zostavenia o 10:07 napísal „odstránené (pred zostavením nebolo nastavené)“ a hodnota pred zostavením nebola nastavená. Pri kontrole o 10:41 (Access zatvorený) bola hodnota 1. Najpravdepodobnejšie ju Access zapísal znova pri dobiehaní po `Quit()`, keď ju zostavovač už odstránil. Príčina sa nepotvrdila, preto zostavovač teraz:

- po zatvorení Accessu počká (najviac 20 s), kým skončia procesy `MSACCESS`, ktoré spustil (`Wait-AccessKoniec`),
- hodnotu vráti a ešte 3 s sleduje; ak sa zmení, vráti ju znova a zapíše varovanie „zapísal ho Access pri ukončení“ (`Restore-VbomPristup`),
- do protokolu zapíše výsledok (OK alebo varovanie) ako doteraz.

Zmena je len v `Instaluj-Klienta.ps1` (mimo balíka modulov; verzia balíka sa nemení). Rovnaký vzor má aj `access/Instaluj-Dochadzku.ps1` (inštalátor HR); tam sa zatiaľ nič nezmenilo. Skúška: pred zostavením hodnotu `AccessVBOM` odstrániť, zostaviť a hodnotu čítať ihneď, po 10 s a po 40 s; pri zhode nesmie byť nastavená ani raz.

### Overené (mimo Accessu)

- Lint a testy rovnako ako pri 1.0.1 (pozri vyššie), `over_access_balik.py` pre balík 1.0.2. **Zmena v `Instaluj-Klienta.ps1` sa tu nedala spustiť ani syntakticky skontrolovať v PowerShelli** (je tu len Python); skontrolovaný bol len zápis a vyváženie zátvoriek. Pri najbližšom zostavení treba v protokole nájsť nový riadok o `AccessVBOM`.

### Skúška v Accesse (zopakovať po zostavení)

1. V protokole zostavenia je riadok „Nastavenie AccessVBOM vrátené ... alebo odstránené“.
2. Odpojiť priečinok `log` (v lokálnom priečinku klienta ho nahradiť súborom `log`): správa v okne začína „Chýba priečinok log:“.
3. Po stlačení Koniec je v `log\klient.log` riadok „Tlačidlo Koniec stlačené.“.

## Balík 1.0.1

Opravy z nezávislej kontroly balíka 1.0.0 (D1 až D4 a drobnosti) a z prvej skúšky v Accesse 17. 11. 2026. **Nič z toho sa tu nedalo spustiť**: platí rovnaké „neoverené“ ako pri 1.0.0, skúšobný postup nižšie sa len rozšíril (kroky 2, 5 a 7).

### Čo sa zmenilo

- **D1: klient sa otvorí aj pri výpadku servera.** `Vytvor-Odkaz.cmd` teraz skopíruje `Spusti-Dochadzku.cmd` do `%LOCALAPPDATA%\DochadzkaKlient\`, zapíše tam `zaklad.txt` (cesta k serveru) a odkazy (plocha aj Po spustení) mieria na **lokálnu kópiu**. Lokálna kópia berie základ zo `zaklad.txt` a klienta zo `<základ>\klient`; ak `zaklad.txt` chýba, ukáže pokyn spustiť raz `Vytvor-Odkaz.cmd` zo servera. Spúšťač spustený priamo zo servera (a s argumentom na skúšku) funguje ako doteraz. Vedľajší prínos: lokálny `.cmd` nevyvolá varovanie o neoverenom vydavateľovi zo sieťovej cesty. **Zmenený spúšťač sa k zamestnancom dostane opätovným spustením `Vytvor-Odkaz.cmd`** (zriedka; staré odkazy na server fungujú ďalej).
- **D2: dôveryhodné umiestnenie aj na čistom profile.** Spúšťač už nevyžaduje, aby v `HKCU` existoval kľúč Accessu (nemá ho používateľ, ktorý Access ešte nespustil): verzia Office sa berie aj z `HKLM\SOFTWARE\Microsoft\Office\<verzia>\Access\InstallRoot` (aj `WOW6432Node`); ak sa nenájde žiadna, pridá sa kľúč pre 16.0. Zápis ostáva len do `HKCU`.
- **D3: cesta so zátvorkou.** Zápisy a hlásenia so zakladom sú mimo blokov `if ( ... )` (skoky `goto` na návestia), takže cesta ako `C:\dochadzka (test)` spúšťač nerozbije. Zakázané ostáva `&`, `^`, `!`.
- **D4: orezané správy v okne.** Základné chybové texty sú kratšie (`CHYBA_OC`, `CHYBA_UCET`, `CHYBA_PC`, `SPRAVA_BEZ_ZAKLADU`, najviac 60 znakov); správa dlhšia než 60 znakov sa ukáže menším písmom (9), dlhšia než 76 znakov sa skráti na „...“ a celý text je v bubline po nastavení myši (`ControlTipText`). Nové čisté funkcie `VelkostPismaSpravy` a `TextSpravyPreOkno` overuje samotest.
- **Zatvorenie okna inak než tlačidlom Koniec** (Ctrl+F4 a pod.) robí posledný pokus o odoslanie a upozorní na čakajúce razenia, rovnako ako tlačidlo Koniec (špecifikácia §6.5).
- **Drobnosti.** Chýbajúci `verzia.txt` na serveri už nespôsobí kopírovanie `.accdb` pri každom štarte (lokálny klient sa nechá); `spustac.log` sa nad 200 kB odloží do `spustac.old`; `Vytvor-Odkaz.cmd` odmietne spustenie z lokálneho priečinka (zlá cesta k serveru); odstránená nepoužitá premenná `lKopia`. Verzia klienta v okne a v `.rzn` je 1.0.1.

### Zámerne nezmenené

- **D5 (prázdny text Príchod v blokovanom stave)** sa pri druhom spustení nezopakoval; nechané na pozorovanie, nie opravované naslepo. Ak sa objaví, podozrenie je prepisovanie `btnPrichod.Caption` pri každom tiku.
- Etapa 3 (prehľad mesiaca v klientovi) nie je súčasťou tejto opravy.

### Overené (mimo Accessu)

- Lint `kontrola_vba.py` (klient aj HR): 0 chýb. `over_access_balik.py --koren access/klient`: balík 1.0.1, 9 modulov. Testy `test_klient_protokol`, `test_klient_zhoda`, `test_kontrola_vba`, `test_over_access_balik`: prechádzajú.
- Súbory `.cmd` sú ASCII s CRLF. Logika spúšťača a odkazu sa prešla očami (štruktúra skokov, návestia, blokové zátvorky); `cmd` sa tu nespúšťal.

### Do skúšobného postupu navyše

- Krok 2: zapísať, či Access hlásil blokovaný obsah (D2), a skúsiť aj na čistom profile.
- Krok 5: **odpojiť server (alebo premenovať `klient\` na serveri) a spustiť odkaz na ploche**: klient sa musí otvoriť a razenie sa uloží lokálne (D1). Skúsiť aj cestu so zátvorkou, napr. `Spusti-Dochadzku.cmd "C:\dochadzka (test)"` (D3).
- Krok 7: zavrieť okno inak než tlačidlom Koniec pri čakajúcom razení a skontrolovať upozornenie.

## Balík 1.0.0

Prvé vydanie klienta na razenie: malý samostatný súbor Accessu `DochadzkaKlient.accdb` na pracovnom počítači zamestnanca. Zamestnanec klikne Príchod, Odchod alebo tlačidlo prerušenia, klient razenie zapíše najprv do lokálneho záznamu a potom ako súbor `.rzn` (protokol v1) do `prijem\` na serveri, odkiaľ ho HR prevezme príjmom z balíka 2.18.x. Návrh, protokol a práva na priečinky: `docs/KLIENT-ACCESS.md`. Postup pre zamestnanca: `PRIRUCKA.md`, pre správcu: `README.md`.

**Stav: hotové okrem overenia v skutočnom Accesse (etapa 2, míľniky M1 až M3).** Nič z VBA, PowerShellu ani `.cmd` sa tu nedalo spustiť; skúšobný postup je nižšie.

### Čo balík obsahuje

- `moduly/kl_00` až `kl_08`: spoločné funkcie, identita (Windows a AD), protokol `.rzn`, fronta a odosielanie, konfigurácia tlačidiel, razenie, okno `frmKlient`, štart, samotest.
- `Spusti-Dochadzku.cmd` (spúšťač na počítači zamestnanca), `Vytvor-Odkaz.cmd` (odkaz na ploche a v Po spustení), `Instaluj-Klienta.ps1` + `.cmd` (zostavovač pre správcu), `manifest.json`, `testy/klient_konfig_vzor.txt`.
- Nástroje a testy mimo balíka: `access/tools/zostav_balik.py --koren`, `tools/over_access_balik.py --koren`, `tools/klient_protokol.py` (referencia a zrkadlá), `tools/test_klient_zhoda.py`, kroky v CI.

### Overené (mimo Accessu)

- Lint `python3 -I tools/kontrola_vba.py --adresar access/klient/moduly`: 0 chýb, 0 varovaní. Lint balíka HR: 0 chýb.
- `python3 -I tools/over_access_balik.py --koren access/klient`: balík 1.0.0, 9 modulov, kontrolné súčty sedia. Balík HR (2.18.1) nezmenený.
- `tools/test_klient_zhoda.py`: zlaté vektory v `kl_08_Samotest.bas` sa bajt po bajte zhodujú s `klient_protokol.zostav` a prejdú `rozober`; zlé vzory dávajú rovnaké kódy chýb ako `zle_vzory()`; tabuľka chýb odoslania (vektory aj vetvy `Select Case` v `kl_03_Fronta`), počítadlo neúspechov, stav dňa, otázky pred razením a rozbor konfigurácie sa zhodujú s Pythonom; zmena vektora bez zmeny pravidla test zhodí.
- `tools/test_klient_protokol.py`, `tools/test_over_access_balik.py`, `tools/test_kontrola_vba.py` a ostatné testy v `tools/` a `contract/` prechádzajú; CI je zelené.
- ZIP inštalátora HR (`git archive HEAD:access`) neobsahuje `klient/` (`access/.gitattributes`: `klient export-ignore`).
- Súbory `Spusti-Dochadzku.cmd`, `Vytvor-Odkaz.cmd`, `Instaluj-Klienta.cmd` sú ASCII s CRLF; `Instaluj-Klienta.ps1` je UTF-8 s BOM (ako inštalátor HR).

### Neoverené v skutočnom Accesse a vo Windows

**Všetok kód VBA.** Nebol skompilovaný ani spustený. Test zhody overuje len to, že vektory vo VBA a pravidlá v Pythone tvrdia to isté, nie že VBA kód počíta správne; to ukáže až `SamoTestKlienta` v Accesse. Osobitne neoverené:

- **Zostavovač `Instaluj-Klienta.ps1`** (COM Access, import modulov, kompilácia, makro AutoExec, samotest) a **spúšťač `Spusti-Dochadzku.cmd`** (UNC cesty, `chcp 65001`, výmena `.accdb`, `reg add` do dôveryhodných umiestnení) sa nespúšťali; PowerShell nebol k dispozícii ani na kontrolu syntaxe.
- **Okno `frmKlient`**: `CreateForm` a `CreateControl`, udalosti `=Funkcia()`, zablokovanie a odblokovanie tlačidiel časovačom, `CloseButton = False`, skrytie pásu kariet a navigačného panela.
- Volania Windows (`GetSystemTime`, `CoCreateGuid`) v 32- aj 64-bitovom Office, čítanie osobného čísla z AD, zámok inštancie (`klient.lock`), čísla chýb pri zápise do `prijem\` so skutočnými právami na serveri, správanie pri nedostupnej sieti.

### Rozhodnutia implementácie (kde zadanie nechalo voľbu alebo sa od odporúčania odchyľujem)

- **Čas razenia**: UTC sa číta zo systému (`GetSystemTime`, nie WMI: nezávisí od služby, ktorá býva pomalá alebo vypnutá) a miestny čas sa odvodí ako UTC + posun zaokrúhlený na minúty. Dve samostatné čítania hodín (`Now` a UTC) by sa na hranici sekundy mohli líšiť o sekundu a razenie by neprešlo kontrolou 3600/7200 s.
- **ID razenia**: `CoCreateGuid` (ole32); `Scriptlet.TypeLib` je len záloha, lebo po aktualizácii Office z roku 2017 často hlási chybu 70.
- **Čas po otázke**: ak sa klient pred razením pýta (opakované razenie, odchod bez príchodu), čas razenia je okamih potvrdenia, nie kliknutia (inak by sa líšil od času vzniku súboru na serveri).
- **Blokovanie tlačidiel 5 s** sa počíta od zápisu razenia; počas spracovania chráni príznak súbehu. Okno (M2) podľa `BlokovaneDo()` tlačidlá vypne.
- **Klient zapisuje len** `WORK/IN`, `WORK/OUT` a `KOD/OUT`; koniec prerušenia je vždy `WORK/IN` (protokol pripúšťa aj `KOD/IN`, klient ho nepoužíva, stav dňa mu rozumie).
- **Poškodený súbor vo fronte** (neprejde kontrolou protokolu) sa premenuje na `<názov>.zle`, ostane vo fronte a zaloguje sa; neodošle sa a neblokuje ostatné. Súbor, ktorý sa nedá prečítať, sa nepremenúva a skúsi sa znova.
- **Nedopísaný súbor na serveri**: ak zápis zlyhá až po vytvorení súboru, poznačí sa to súborom `<názov>.ciastocne`; ďalšia chyba 58 sa potom neberie ako doručenie (HR nedopísaný súbor pri príjme presunie do `chybne\` a ďalší pokus prejde).
- **Počítadlo neúspechov** (upozornenie po 5): zvyšuje ho `PRISTUP` (70) a `INA`, nuluje doručenie; nedostupný server ho nemení.
- **Kópia v `odoslane\`** pri chybe 58 (doručené skôr) obsahuje text aktuálneho pokusu; čo presne je na serveri, klient nevie prečítať.
- **Konfigurácia**: tlačidlá sú v poradí riadkov súboru (pole `poradie` musí byť 1 až 4 číslice, inak sa riadok preskočí); ten istý kód môže mať viac tlačidiel; neznáma hodnota `odchod_bez_dovodu` je chybný riadok a platí `OBED`.
- **Testovací režim**: pri lokálnej ceste a platnom `oc_test` sa AD vôbec nepýta.
- **Log** `klient.log` je v kódovaní Windows (zápis `Print #`), `samotest.txt` v UTF-8.
- **Balík HR**: `access/klient` je vylúčený zo ZIP-u inštalátora HR cez `export-ignore`.
- **Okno**: formulár `frmKlient` vzniká raz pri zostavení (`kl_07_Spustenie.PripravKlienta`), udalosti sú výrazy `=Funkcia()` na verejné funkcie štandardného modulu (bez triedy formulára). Tlačidlo najprv zablokuje tlačidlá, `ZapisRazenie` zapíše, okno sa prekreslí („Zapísané hh:mm (odosielam…)“, `DoEvents`) a až potom `DorucRazenie` urobí jediný pokus o server. Odblokovanie robí krátky tik časovača okna podľa `BlokovaneDo()`.
- **Časovač počas razenia**: kým beží razenie z tlačidla, tik časovača nič nerobí (príznak v `kl_06_Okno`), takže práve zapísané razenie nemôže odísť s `odlozene=1`. Súbeh s odosielaním z časovača ďalej chráni `mOdosielam` v `kl_03_Fronta`.
- **Koniec**: tlačidlo Koniec skúsi ešte raz odoslať čakajúce razenia, upozorní na tie, ktoré zostali, uvoľní zámok a ukončí Access. Zatvorenie okna inak (napr. Ctrl+F4) klienta tiež ukončí, aby nebežal bez okna so zámkom inštancie. Tlačidlo Zavrieť okna je vypnuté (`CloseButton = False`).
- **Zámok inštancie**: `klient.lock` sa otvorí na výhradný zápis po celý čas behu; chyba 70 = klient už beží (druhá inštancia to oznámi a skončí). Iná chyba pri zámku sa zaloguje a klient beží ďalej (razenia majú vlastné `id`, súbeh nič nezdvojí).
- **Skrytie panelov**: pás kariet a navigačný panel sa skrývajú pri každom štarte (`DoCmd.ShowToolbar`, `NavigateTo` + `acCmdWindowHide`, ako v konzole HR); nič sa netrvalo nezamyká a správca otvorí klienta so Shiftom.
- **Namapovaná sieťová jednotka** (poznámka z kontroly M1): `JeLokalnaCesta` pozná aj `Z:\` cez `FileSystemObject.GetDrive(...).DriveType`; sieťová jednotka sa berie ako sieťová cesta (testovací režim sa nepovolí). Ak sa typ jednotky nepodarí zistiť, cesta sa berie ako sieťová. V ostrej prevádzke sa aj tak odporúča UNC cesta.
- **Spúšťač**: zapisuje `zaklad.txt` po `chcp 65001` (UTF-8 bez BOM; klient číta UTF-8 aj ASCII); cesta zakladu nesmie obsahovať `&`, `^` ani `!`. `.accdb` sa kopíruje pod názvom `.new` a premenuje sa až po úspešnom skopírovaní, `verzia.txt` sa kopíruje ako posledný (zlyhá výmena = ostáva stará verzia, nič sa nehlási). Dôveryhodné umiestnenie sa zapisuje len do `HKCU` (bez práv správcu), len ak existuje kľúč Accessu danej verzie; `Path` s koncovým `\\` v príkaze `reg add`. Spúšťač píše stručný `spustac.log` (bez mien).
- **Zostavovač**: zostavuje vždy nový súbor (doterajší sa premenuje na `DochadzkaKlient_stary_<čas>.accdb`), po kompilácii vytvorí formulár, spustí samotest (pri ZLE končí s kódom 6) a až potom vytvorí makro AutoExec (`Spusti()`), aby sa počas zostavovania nič nespustilo samo. `verzia.txt` (`klient=<verzia>`, `sha256=<SHA-256 súboru>`) sa počíta po zatvorení Accessu. Pri `-Publikuj` ide najprv `.accdb` pod dočasným názvom (kontrola SHA-256), potom spúšťače a `verzia.txt` až nakoniec. Protokol zostavenia nezapisuje používateľské meno z cesty profilu.
- **`ZapisAsciiNovy`** (len lokálne súbory) prepíše existujúci cieľ; názov je zavádzajúci, správanie pre lokálny záznam je správne, preto sa nepremenúvalo.
- **Otázky pred razením** (`MsgBox`) zastavia kód, kým používateľ neodpovie; časovač okna počas toho nebeží a ďalšie razenie chráni príznak `mRazim`.

### Neoverené / otvorené

- Skutočné práva na serveri a čísla chýb pri pokuse o prepísanie existujúceho súboru (tabuľka v `kl_03_Fronta` je podľa zadania, klient loguje presné číslo chyby).
- Zamrznutie okna počas pokusu o nedostupný server (časový limit SMB) sa akceptuje; zapísané razenie je vtedy už v lokálnom zázname.
- Politika makier (GPO) môže zablokovať dôveryhodné umiestnenie; správca ho potom nastaví politikou. Pri mazaní profilu (VDI, `%LOCALAPPDATA%`) sa stratí aj fronta a záznam razení.
- `.accde` a podpis kódu sa nerobili (možné spevnenie, pozri `README.md`).
- Etapa 3 (prehľad vlastného mesiaca) nie je v tomto balíku.

### Skúšobný postup (na jednom počítači s Accessom, bez servera)

**Príprava.** Kópia databázy HR, v nej testovací zamestnanec `9000001` s `LoginAD` = váš Windows účet (zistíte ho príkazom `echo %USERNAME%`; postup ako v balíku 2.18.0, krok 1). Karta 7, „Klient na razenie v Accesse: nastaviť priečinok…“, zadajte `C:\dochadzka-test` (vzniknú `prijem`, `konfiguracia`, `spracovane`, `chybne` a `konfiguracia\klient_konfig.txt`). V tabuľke `NastaveniaSystemu` nastavte `KlientAjDnesne` = `1` a `KlientKontrolaVlastnika` = `UPOZORNIT`.

1. **Zostavenie.** V repozitári `access\klient\Instaluj-Klienta.cmd -Vystup C:\dochadzka-test\klient` (najprv môžete s `-IbaOtestuj`). Očakávané: „Kompilácia prebehla bez chyby“, „Samotest klienta: ZLE 0“, makro AutoExec vytvorené, „Zostavenie dokončené“; v `C:\dochadzka-test\klient` je `DochadzkaKlient.accdb`, `verzia.txt` (dva riadky `klient=1.0.0` a `sha256=...`), `Spusti-Dochadzku.cmd`, `Vytvor-Odkaz.cmd` a protokol `instalacia_klient_*.log`. Ak kompilácia hlási chybu, Access ostane otvorený na riadku s chybou: pošlite názov modulu, riadok a text.
2. **Spustenie.** `mkdir "%LOCALAPPDATA%\DochadzkaKlient"` a `echo oc_test=9000001> "%LOCALAPPDATA%\DochadzkaKlient\test.ini"`. Potom `C:\dochadzka-test\klient\Spusti-Dochadzku.cmd C:\dochadzka-test`. Očakávané: okno „Dochádzka – razenie“, oranžový pruh „TESTOVACÍ REŽIM“, „Osobné číslo 9000001 · účet <váš účet>“, tlačidlá prerušení zodpovedajú `klient_konfig.txt`, stav „Dnes ešte bez razenia“. Zapíšte, či Access hlásil blokovaný obsah (spúšťač mal pridať dôveryhodné umiestnenie; `%LOCALAPPDATA%\DochadzkaKlient\spustac.log`).
3. **Razenie.** Príchod, Odchod (obed), Príchod, Lekár, Návrat do práce, Odchod. V `C:\dochadzka-test\prijem` je 6 súborov `RRRRMMDD-HHMMSS_<id>.rzn`, v okne zoznam „Dnes“ so šiestimi razeniami „odoslané“. Jeden súbor otvorte (ASCII, `#END` na konci, `odlozene=0`) a všetky skontrolujte: `python3 -I tools/klient_protokol.py over C:\dochadzka-test\prijem\*.rzn`. Odchod bez príchodu a rýchle opakovanie rovnakého razenia sa majú pýtať Áno/Nie.
4. **Príjem v HR.** Karta 7, „Prijať razenia z klientov“, najprv nanečisto, potom naozaj: 6 prijatých, v `DochadzkaImport` v správnom poradí (príchod, obed, návrat, lekár, návrat, odchod), v `KlientRazenia` vlastník = váš účet.
5. **Výpadok.** Premenujte `C:\dochadzka-test\prijem` na `prijem_x` a razte Príchod: okno hlási „Zapísané hh:mm, čaká na odoslanie“, dolu „Čaká na odoslanie: 1 (server nedostupný)“, súbor je v `%LOCALAPPDATA%\DochadzkaKlient\razenia\fronta`. Vráťte názov `prijem`: do minúty sa razenie odošle a súbor v `prijem` má `odlozene=1`. Zapíšte číslo chyby z `log\klient.log`.
6. **Opakovanie.** Skopírujte hotový súbor zo `spracovane` späť do `prijem`: HR ho vyhlási za duplicitu a nevloží druhýkrát.
7. **Aktualizácia.** Zatvorte klienta tlačidlom Koniec. V `kl_00_Spolocne.bas` zmeňte `VERZIA_KLIENTA` na `"1.0.1"`, potom `python3 -I access/tools/zostav_balik.py --koren access/klient --bump kl_00_Spolocne --balik 1.0.1`, zostavte s `-Vystup C:\dochadzka-test\klient` a spustite spúšťač: v okne je „klient v1.0.1“ a razenia v `razenia\odoslane` ostali. Zmenu potom vráťte (`git checkout access/klient`).
8. **Zlý čas.** V nastaveniach Windows zmeňte časové pásmo na iné než Bratislava, razte: nesmie sa zapísať nič a okno povie „Hodiny počítača nie sú v časovom pásme Bratislava, razenie sa nezapísalo.“ Pásmo vráťte.
9. **Samotest a druhá inštancia.** V okne priamych príkazov klienta (Ctrl+G, otvorený so Shiftom) `? kl_08_Samotest.SamoTestKlienta()` vráti `0`. Pri bežiacom klientovi spustite spúšťač znova: druhá inštancia povie „Klient už beží“.
10. **Skutočný server (neskôr).** V `\\server\dochadzka\prijem` s účtom zamestnanca: vytvorenie súboru áno; zápis do už existujúceho súboru nie (zapíšte číslo chyby z `klient.log`); zoznam a čítanie cudzích súborov nie; vlastník súboru = účet zamestnanca. Výsledok pošlite, podľa neho sa upraví tabuľka mapovania chýb.
11. **Upratanie.** `rmdir /s /q C:\dochadzka-test`, `rmdir /s /q "%LOCALAPPDATA%\DochadzkaKlient"`, `reg delete "HKCU\Software\Microsoft\Office\16.0\Access\Security\Trusted Locations\DochadzkaKlient" /f` (verziu Office upravte), v HR kópii `?mod_19_TerminalImport.OdstranTestoveData()` a ručne riadky `TerminalInbox` s `KL-%` a tabuľku `KlientRazenia` (ako v 2.18.0).

Na vyhodnotenie pošlite: protokol zostavenia, `log\klient.log`, `log\samotest.txt`, `spustac.log` a text chýb, ktoré Access zobrazil.
