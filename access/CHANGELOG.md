# Dochádzka – zmeny

## Balík 2.39.9
**Opravy z generálky podľa príručiek.** Klient ostáva 1.2.2, vypočítané časy ani uzavreté mesiace sa nemenia. **V Accesse neoverené.**
- **Chýbajúci Odchod po obede:** keď sa človek z obeda vrátil (alebo mu návrat doplnil program) a už nestlačil Odchod, karta 3, uzávierka a Môj mesiac to hlásia ako „Chýba odchod“. Doteraz bol deň bez upozornenia kratší. Rovnako po návrate od lekára, keď dňu chýba čas. Odchod doplní HR v editore, program ho v tomto prípade nenavrhuje.
- **Nový zamestnanec** je v zoznamoch na kartách 4 a 6 hneď po prepnutí na kartu, databázu netreba zatvárať.
- **Výkaz nadčasov:** náhľad sa otvorí pred konzolou.
- `Instaluj.cmd -Tiho` na konci nečaká na kláves.

## Balík 2.39.8
**Opravy zo skúšky 2.39.7, karta 3.** Klient ostáva 1.2.2, vypočítané časy ani uzavreté mesiace sa nemenia. **V Accesse neoverené.**
- Po výbere zamestnanca na karte 4 už zoznamy na karte 3 neukazujú `#Deleted`; pri otvorení karty sa načítajú znova.
- Typ „Mimo času“ a popisy pravidiel prerušení sú kratšie, aby sa zmestili. Skrátený popis sa ukáže po prepočte mesiaca.

## Balík 2.39.7
**Karta 3, zoznam na ručné posúdenie.** Typ chyby je krátky a slovensky (napríklad „Chýba návrat“ namiesto orezaného „NEUKONCENE PRERUSENIE“) a dva dlhé popisy sú kratšie, aby sa zmestili. Skrátený popis sa ukáže po prepočte mesiaca. Klient ostáva 1.2.2, vypočítané časy ani uzavreté mesiace sa nemenia. **V Accesse neoverené.**

## Balík 2.39.6
**Opravy zo skúšky 2.39.5** (tá sa nenasadila). Klient ostáva 1.2.2. Vypočítané časy ani uzavreté mesiace sa nemenia. **V Accesse neoverené.**
- **Kópia databázy:** spozná sa aj kópia pod iným menom v tom istom priečinku a kópia, ktorá si ponechala čas vzniku súboru (`robocopy`). Tá istá databáza otvorená inou cestou (zdieľanie, písmeno disku), obnova a aktualizácia sa nepýtajú. Presunutá alebo premenovaná databáza sa opýta raz.
- **Karta 3:** rada pri obede bez návratu je kratšia a hlavička Osobné číslo sa zmestí.
- **Okno dňa a editor:** obed bez návratu, ktorý HR potvrdila, už neukazuje „chýba koniec prerušenia“.

## Balík 2.39.5
**Opravy pred nasadením (skúška 2.39.4 a kontrola príručiek).** Klient ostáva 1.2.2. Vypočítané časy ani uzavreté mesiace sa nemenia. **V Accesse neoverené.**
- **Môj mesiac:** keď HR potvrdí, že sa zamestnanec z obeda nevrátil, deň už nemá „CHÝBA NÁVRAT“ ani výkričník. Platí aj pre deň s naplneným fondom, rovnako ako na karte 3.
- **Kópia databázy:** program si pamätá, kde je databáza a kedy vznikol jej súbor (`DatabazaMiesto`, od prvého otvorenia touto verziou). Kópia na inom mieste sa pri otvorení opýta, skôr než čokoľvek zapíše mimo databázy. Po odpovedi Nie (predvolená) sa odpojí od priečinka razení, záloh a prenosu, takže pravej databáze neodoberie razenia, neuloží zálohu medzi ostré ani neprepíše Môj mesiac.
- **Znovu vytvoriť konzolu, Karta Import, Karta Active Directory:** konzola sa vytvorí pri ďalšom otvorení databázy a program ponúkne jej zatvorenie. Prestavba pri otvorenej konzole končila prázdnou chybou.
- **Karta 3:** rada pri zabudnutom návrate z obeda je kratšia a stĺpec širší, aby sa zmestila celá.
- **Inštalátor:** každý priečinok s databázou má vlastné dôveryhodné umiestnenie, ďalšia inštalácia už predošlý neprepíše. Databázu po inštalácii neotvára, otvorí ju používateľ dvojklikom (samočinné otvorenie ukazovalo anglické okno o zablokovanom obsahu).
- **Balík (ZIP)** obsahuje aj skripty pre súborový server, priečinok `server`.

## Balík 2.39.4
**Klient 1.2.2:** pri vypínaní počítača a nedostupnom serveri na nič nečaká. Moduly HR sú rovnaké ako v 2.39.3. **V Accesse neoverené.**

## Balík 2.39.3
**Nová databáza bez importu si pripraví predvolený fond sama.**
- Pred prvým zamestnancom (karta Nový zamestnanec alebo načítanie z domény) vznikne predvolený pracovný fond 7:30, šablóna pravidiel a kalendár. Doteraz sa na to muselo použiť tlačidlo INICIALIZOVAŤ PREDVOLENÚ KONFIGURÁCIU na karte 5, a kto naň zabudol a doplnil ho až po uzávierke, videl pri uzavretých mesiacoch hlásenie o zmenených parametroch.
- V databáze, ktorá už má fond, šablónu, kalendár, razenia alebo uzavretý mesiac, sa nič nemení. Vypočítané časy sa nemenia.
- Obsahuje aj zmeny 2.39.2. **V Accesse neoverené.**

## Balík 2.39.2
**Drobnosti zo skúšky 2.39.1.**
- **Zabudnutý návrat z obeda:** text chyby hovorí aj to, čo urobiť, keď sa zamestnanec naozaj nevrátil (označiť Odchod a stlačiť Opraviť označené, čas sa nezmení a deň je vybavený).
- **Prepnutie opráv na „všetko automaticky“** upozorní na staršie návrhy, ktoré stále čakajú na schválenie.
- **Čísla pre aplikáciu:** do počtu ľudí bez čísla sa nerátajú vyradení; nesprávne číslo sa odmietne skôr, než sa Access spýta na zmenu.
- Vypočítané časy ani uzavreté mesiace sa nemenia. Klient 1.2.1. **V Accesse neoverené.**

## Balík 2.39.1
**Opravy zo skúšky 2.39.0.**
- **Odchod stlačený namiesto návratu z obeda:** deň bez naplneného fondu, v ktorom obed končí až odchodom, je chyba na karte 3, pred uzávierkou aj v Môj mesiac. Čas program nemení, návrat doplní HR. V plnom dni alebo v dni, ktorý HR už upravila, sa nehlási.
- **Prázdny koniec prerušenia v plnom dni** sa odmietne. Prerušenie, ktoré končí v tej istej minúte ako odchod (Lekár 13:00 až 15:00 a Odchod 15:00), už nie je chyba.
- **Okno dňa a zoznam dní** nepíšu „prerušenie začaté dvakrát“, keď predošlé prerušenie ukončil odchod.
- **Lekár a iné prerušenie až do nadčasu:** ak je s ním deň nad fondom, hlási sa na kontrolu. Skracuje sa naďalej len prerušenie s voľbou „do konca smeny“.
- **Veľkosť databázy:** od 200 MB Access raz za mesiac pripomenie zhutnenie (nastavenie `VelkostUpozornitMB`, 0 = vypnuté).
- Vypočítané časy ani uzavreté mesiace sa nemenia. **V Accesse neoverené.**

## Balík 2.39.0
**Opravy zo skúšky etapy 1.**
- **Služobné voľno a potom nadčas:** prerušenie s voľbou „Pri chýbajúcom návrate ukončiť do konca smeny“, ktoré ukončil až začiatok nadčasu, Access navrhne skrátiť do naplnenia fondu (predtým trvalo až do nadčasu a zvýšilo saldo). Platia režimy opráv ako pri chýbajúcom návrate. Keď sa zamestnanec vrátil pred nadčasom tlačidlom Príchod, čas sa nemení a deň sa vypíše na kontrolu.
- **Záznam o dochádzke:** dlhý deň pokračuje na ďalšom riadku, nič sa neodreže. Súčet kladných rozdielov sa volá „Nad fond“, nie „Nadčas“ (nadčas je len ten s príkazom, riadok Uzn.nad.).
- **Pracovný deň bez razenia a bez neprítomnosti** je chyba na karte 3 aj pred uzávierkou, tiež u človeka, ktorý v mesiaci nerazil vôbec. Dnešok a pevný mesačný fond (typ 4) sa neposudzujú.
- **Okno dňa v editore:** prázdny koniec prerušenia = do naplnenia fondu. Pole „Až do dňa“ zapíše dovolenku alebo PN do viacerých pracovných dní naraz; dni s razeniami a uzavreté mesiace vynechá a vypíše.
- **Môj mesiac:** v uzavretom mesiaci má značku „opravila HR“ len deň, ktorý HR naozaj zmenila.
- **Uzávierka** pri práci viacerých ľudí naraz pokus zopakuje a chybu napíše po slovensky; počas kontroly ukazuje priebeh.
- Pravidlá výpočtu sa nemenia. Uzavreté mesiace sa nemenia. V otvorených mesiacoch môžu pribudnúť návrhy opráv a hlásené dni. **V Accesse neoverené.**

## Balík 2.38.0
**Opravy zo skúšky 2.36.0 a 2.37.0 a náhradné čísla zamestnancov pre aplikáciu.**
- **Karta zamestnanca prijme dátum `4.1.2027`** aj `4. 1. 2027`. Slovenský Windows tvar bez medzier odmietal, a tak sa nedal uložiť ani predvyplnený deň nástupu. To isté platí pre deň vyradenia. Vysvetlenie na karte už nie je orezané.
- **Chybný deň zadaný v editore** (napríklad Obed dvakrát) sa ukáže na karte 3 aj pred uzávierkou. Automaticky sa neopravuje a odpracovaný čas sa nemení.
- **Uzávierka** si pred otázkou zoznam chýb obnoví a prvé chyby vypíše s dňom.
- **Kto celý mesiac nerazil** (PN od prvého dňa), je v zozname editora aj na karte 6; v uzávierke je po vytvorení zostavy. Bez razení sa ukazujú len ľudia s účtom alebo dňom nástupu.
- **Zoznam karty 6 v mesiaci bez razení** už neskončí chybou „Circular reference“.
- **Môj mesiac:** po konci mesiaca saldo obsahuje aj nariadený nadčas použitý na chýbajúci fond, rovnako ako výkaz (okno ho ukáže od klienta 1.2.0).
- Zrozumiteľnejšie hlásenia pri zálohe a pri zamestnancoch bez priečinka na prehľad.
- **Čísla pre aplikáciu** (nové `mod_32_CislaAplikacie`, `mod_UI_CislaAplikacie`, karta 7): namiesto osobného čísla ide do aplikácie náhodné 8-miestne číslo, prevod ostane v tabuľke `TerminalMapaOsob`. Access sa pred prvým odoslaním opýta. Kto číslo nemá, toho údaje neodošle, a neznáme číslo z aplikácie nikomu nepriradí. Formát čísla, kontrakt, aplikácia ani kiosk sa nemenia. Bez aplikácie sa neprejaví.
- Vypočítané časy ani uzavreté mesiace sa nemenia. **V Accesse neoverené.**

## Balík 2.37.0
**Nový zamestnanec sa zakladá ručne a hneď, nástup a odchod počas mesiaca má správny fond.**
- **Karta zamestnanca** má polia „Pracuje od“ a „Prihlasovacie meno“. Na Active Directory netreba čakať, je len doplnkové.
- **Fond len za dni zamestnania:** dni pred nástupom a od dňa vyradenia nemajú fond, takže nevznikne mínus. Kto nastúpi až neskôr, vo výpočte starších mesiacov nie je. Prázdne „Pracuje od“ = výpočet ako doteraz. Uzavreté mesiace sa nezmenia ani po neskoršej zmene dátumov.
- **Opätovný nástup:** vrátiť do evidencie a zadať nový deň nástupu ide aj pri uzavretom mesiaci odchodu.
- **Razenia z klienta** od človeka, ktorého HR ešte nemá založeného alebo nemá prihlasovacie meno, sa neodmietnu. Počkajú a po doplnení karty sa prevezmú samy.
- **Súhrn prenosu** (nálezy z 2.35.1): najprv čo treba urobiť, staré upozornenia sa neopakujú, celý súhrn je aj v `davka_report.txt`, zrozumiteľnejšie texty. Dávku pre iný kľúč možno odložiť. Na dlho nepotvrdenú dávku Access raz denne upozorní, aj keď nie je čo preniesť.
- Obsah dávky ani klient sa nemenia. **V Accesse neoverené.**

## Balík 2.36.0
**Automatická záloha databázy a prehľad Môj mesiac pre zamestnancov s klientom v Accesse.**
- **Záloha** (nový `mod_31_Zaloha`, karta 8, Záloha databázy): kópia pri prvom otvorení v daný deň a pred uzávierkou. Kópia sa otvorí a porovná s databázou, až potom platí. Ostávajú kópie za 30 dní a posledná z každého mesiaca za 13 mesiacov. Kým nie je nastavená, Access to raz za týždeň pripomenie. Kópia nie je zašifrovaná: priečinok smie čítať len HR, OneDrive Access odmietne.
- **Môj mesiac** (nový `mod_30_MojMesiac`, klient 1.1.0): HR pre každého zapíše prehľad aktuálneho a predošlého mesiaca, po príjme razení, po úprave dňa, po uzávierke a otvorení mesiaca. Čísla sú z rovnakého výpočtu ako výkaz. Zapne ho správca servera skriptom `tools/fileserver/Nastav-Moj-Mesiac.ps1`; bez neho sa nič nezverejní.
- **To isté prerušenie začaté dvakrát** (Obed aj po návrate, zvyk zo starého systému) je chyba na ručné posúdenie, nie informácia. Uzávierka na ňu upozorní a v Môj mesiac má deň značku `!`. Odpracovaný čas program nemení, opraví ho HR v editore.
- **Karta 1 Import je predvolene skrytá**, aj po aktualizácii. Zobrazí a skryje ju tlačidlo „Karta Import“ na karte 8. Údaje, zámok importu ani čísla ostatných kariet sa nemenia.
- **Denný prenos aj bez aplikácie:** keď sa používa len klient v Accesse, Access sa pri prvom otvorení v daný deň spýta na prevzatie razení z klientov.
- Vypočítané časy, postup uzávierky ani obsah dávky sa nemenia. **V Accesse neoverené.**

## Balík 2.35.1
**Poškodená dávka už nezastaví prenos** (nálezy zo skúšky 2.35.0).
- Súbor, ktorý sa cestou poškodil alebo zmenil, sa odloží do `prijate\nepouzite` a spracujú sa ďalšie. Súbor, ktorý sa zatiaľ nedá otvoriť (chýba kľúč, je pre iný kľúč), ostane na mieste a ďalšie tiež nezdrží.
- **Jedno okno so súhrnom** aj pri viacerých súboroch. Povie počty, mesiace na prepočet a všetko, čo treba skontrolovať, aj s dňami (najviac päť, zvyšok v `davka_report.txt`).
- **Prenos dávkami:** po Nie na čakajúce veci sa otvorí ponuka (kód potvrdenia, šifrovanie, priečinok).
- Otázka na opakované poslanie sa nezobrazí, kým je na ceste novšia dávka. Na dlho nepotvrdené dávky upozorní denný súhrn.
- Pravidlá prijatia, obsah dávky ani výpočet sa nemenia. **V Accesse neoverené.**

## Balík 2.35.0
**Oprava urobená v HR sa v aplikácii ukáže po najbližšej dávke, nie až po uzávierke** (kontrakt 1.12.0).
- Deň upravený v editore dochádzky ide do aplikácie celý: všetky platné razenia bez ohľadu na pôvod, čísla dňa a zrušené razenia. Po tlačidle Pôvodný deň sa v aplikácii vráti pôvodný stav. Kto a prečo deň zmenil, sa neposiela.
- **Zneplatnenie razenia z klienta v Accesse**, ktoré schválil vedúci v aplikácii, príde v dávke. Access razenie zneplatní a deň znova spáruje, potom mesiac prepočítajte. V dni, ktorý HR ručne upravila, nezmení nič a vypíše ho na kontrolu; v uzavretom mesiaci zneplatnenie čaká na otvorenie.
- **Pred nasadením musí mať server migráciu 0052 a novú aplikáciu.** Starší server súbor s upravenými dňami odmietne celý.
- Výpočet ani uzávierka sa nemenia. **V Accesse neoverené.**

## Balík 2.34.1
**Denný prenos pri prvom otvorení databázy.** Keď je nastavený priečinok na prenos, Access sa pri prvom otvorení v daný deň spýta raz. Na Áno prevezme razenia z klientov, spracuje dávky z aplikácie, pripraví dávku pre ňu a ukáže jeden súhrn. Ukáže aj to, čo treba skontrolovať.
- Po Nie sa denná otázka v ten deň neopakuje. Pri ďalšom otvorení môže Access ponúknuť už len jednotlivé čakajúce veci. Keď nie je čo preniesť, neukáže sa nič.
- **Klient v Accesse a aplikácia bez razenia:** nové razenia z klienta sa ponúknu poslať najviac raz za deň, aby ich zamestnanec videl v Môj mesiac. V aplikácii stačí prijať poslednú dávku. „Zdroje razení“ pri tejto kombinácii nastavte na klienta **aj** aplikáciu.
- Poslanie sa ponúkne aj po zmene v editore dochádzky (oprava dňa, dovolenka, PN), najviac raz za deň, a po znovuotvorení mesiaca.
- Potvrdenie sa samostatným súborom posiela, len keď neodíde dávka.
- **Oprava 2.32.0:** ponuka pri otvorení sa neukázala, keď bol zamknutý import zo starého systému.
- Pravidlá prijatia, obsah dávky ani výpočet sa nemenia. **V Accesse neoverené.**

## Balík 2.32.0
**Prenos s aplikáciou bez hľadania súborov.** Správca raz nastaví priečinok na prenos (karta 7, Prenos dávkami, voľba 7), potom HR len potvrdzuje. Bez priečinka ostáva doterajší postup.
- **Po otvorení databázy** Access ohlási, že z aplikácie prišli údaje, a na jedno Áno ich spracuje. Vybavený súbor zmaže, potvrdenie pre aplikáciu uloží na odoslanie sám. Kód potvrdenia netreba opisovať.
- **Po uzávierke** ponúkne poslať ju do aplikácie. Mesiac aj nastavenia vyberie sám. To isté pri nových príkazoch na nadčas.
- **Tlačidlo Prenos dávkami** najprv ponúkne to, čo treba vybaviť. Keď nič nečaká, povie to; staršia ponuka je pod „ďalšie možnosti“.
- Dávka, ktorá sa nedá použiť, sa odloží do `prijate\nepouzite`. Súbor, ktorý sa nedal otvoriť alebo sa zápis prerušil, ostane na mieste a ponúkne sa znova.
- Keď databázu otvorí program (inštalátor), okná sa neukážu.
- **Pravidlá prijatia ani obsah dávky sa nemenia. V Accesse neoverené.**

## Balík 2.31.0
**Zamestnanci z AD podľa top manažéra** (karta 9, `mod_03_ADSync` 2.6.0). Keď vyplníte prihlasovacie meno top manažéra, „Načítať zamestnancov z domény“ pridá len aktívne účty jeho podriadených na všetkých úrovniach. Prázdne pole = celá doména ako doteraz.
- **Najprv náhľad:** ukáže počty a celú štruktúru zapíše do `ad-struktura.txt` vedľa databázy, vrátane účtov bez osobného čísla a neaktívnych. Do tabuľky zapisuje až po potvrdení.
- Top manažér sa nepridá. Väzba na neho pri podriadených ostáva.
- Existujúcich zamestnancov nikdy nemaže ani nevyraďuje, ani keď v strome nie sú; údaje z AD im doplní ako doteraz.
- **Overené mimo Accessu:** `tools/test_ad_strom.py` (poradie, úrovne, kruhová väzba). **Čítanie zo skutočnej domény a karta v Accesse neoverené.**

## Balík 2.30.0
**Šifrované a podpísané dávky** (kontrakt 1.11.0, karta 7, Prenos dávkami, voľba 6). Kým ich HR nezapne, prenos funguje ako doteraz. Potrebuje aplikáciu s migráciou 0049.
- **Kľúče** (nový `mod_29_Sifrovanie`): každý človek v HR má vlastný vo svojom účte Windows, súkromná časť sa nedá vyviezť a v databáze nie je. Chýbajúci kľúč sa sám nevytvorí, Access sa najprv opýta. Kľúč aplikácie sa uloží, až keď človek potvrdí odtlačok.
- **Príjem:** obal `.dochsx` sa otvorí až po overení podpisu. Podvrhnutý, zmenený alebo cudzí súbor sa odmietne a nič sa nezapíše. Pri zapnutom šifrovaní sa nešifrovaná dávka odmietne.
- **Odoslanie:** dávka aj samostatné potvrdenie odídu ako `prenos_*.dochsx`.
- **Hlášky zo skúšky kanála:** poškodený súbor bez názvu vnútorného súboru a bez kódu potvrdenia; súhrn bez názvov tabuliek.
- **Nové tabuľky** `DavkyKlucServera` (verejný kľúč aplikácie) a `DavkyKluceHR` (kto mal aký odtlačok).
- **Overené mimo Accessu:** `tools/test_sifrovanie.py` (pravidlá hlavičky, odtlačok, base64). Volania šifrovania Windows sú prevzaté zo skúšky S1 až S10 v Accesse 30. 12. 2026 (64-bitový). **Celý balík v Accesse zatiaľ neoverený, 32-bitový Access vôbec.**

## Balík 2.29.3
- **Editor dochádzky** (`mod_05_UI_AttendanceEditor` 2.9.3): deň s návratom na nadčas (obed alebo iné prerušenie, potom Nadčas a Príchod v tej istej minúte) už nehlási „prerušenie začaté dvakrát“. Výpočet bol správny aj predtým. Skutočne nedokončené prerušenie sa hlási ďalej.
- **Skúška 2.29.2 v Accesse 30. 12. 2026** (`win_access`): pravidlo aj zhoda s aplikáciou v poriadku, 0 pádov; tento nález editora bol jediný.

## Balík 2.29.2
- **Príchod a Nadčas v tej istej minúte** (`mod_19_TerminalImport` 1.10.1, `mod_08_UdalostiDna` 1.8.1): keď zamestnanec predtým nebol v práci (pred prvým príchodom, po odchode alebo počas iného prerušenia), Príchod je vždy začiatok a nadčas trvá, aj keď majú razenia opačné poradie. Opravy totiž dostávajú čísla podľa toho, v akom poradí ich vedúci schváli. Rozhodnutie majiteľky 30. 12. 2026; rovnaké pravidlo má aplikácia. Ostatné prerušenia (napríklad Lekár) sa nemenia. Dni, ktoré sú už v dochádzke, sa zmenia až pri ďalšom párovaní dňa.
- **Text pri príjme dávky** o razeniach, ktoré v dochádzke chýbajú, odkazuje na počty, nie na zoznam.
- **Skúška 2.29.1 v Accesse 30. 12. 2026** (`win_access`): K1 až K11 prešli, 0 pádov.

## Balík 2.29.1
Opravy zo skúšky 2.29.0 v Accesse 30. 12. 2026 (`win_access`): dávky, uzávierka a obnova zo zálohy prešli, 0 pádov.
- **Prijaté razenie, ktoré v dochádzke chýba** (zmazané alebo prepísané), hlási kontrola pred uzávierkou aj príjem dávky. Doteraz sa rátalo ako „už známe“. Samo sa nedopĺňa.
- **Čakajúce zneplatnenie** je v počtoch každej dávky, nielen prvej.
- **Záznamy s chybou** sú rozdelené: vo fronte, neprijaté vôbec, chýbajúce v dochádzke.
- **Nastavenia po obnove zo zálohy** sa ponúknu znova, lebo sa nevie, či ich server má.
- **Pomocník:** dlhý text Údaje pre aplikáciu je rozdelený na dva.

## Balík 2.29.0
**Prenos dávkami s aplikáciou** (kontrakt 1.10.0, karta 7, tlačidlo Prenos dávkami). Zapne sa až prijatím prvej dávky; kto dávky nepoužíva, tomu sa nič nemení a doterajší import súborov ostáva.
- **Príjem** (nový `mod_28_Davky`): jeden súbor `davka_*.dochs` nesie razenia aj zneplatnenia všetkých zmenených mesiacov. Najprv sa overí celý, až potom sa zapíše. Tá istá dávka sa nespracuje dvakrát, staršia sa nepoužije. Po páde Accessu ju stačí načítať znova.
- **Odoslanie:** jeden súbor s uzávierkami, neprítomnosťami, razeniami z klienta a príkazmi na nadčas, voliteľne aj s nastaveniami, a s potvrdeniami prijatých dávok. Potvrdiť sa dá aj samostatným súborom alebo kódom.
- **Uzávierka** (`mod_UI_Uzavierka` 1.2.0): keď chýba záverečná dávka mesiaca, vyžiada si dôvod a uloží ho do poznámky uzávierky. Uzávierku nezastaví.
- **Kontrola pred uzávierkou** (`mod_12_TerminalPriprava` 1.11.0) hlási chýbajúcu záverečnú dávku a dávky pre aplikáciu bez potvrdenia dlhšie než 3 dni.
- **Obnova zo zálohy:** Access aj server spoznajú, že druhá strana je obnovená, a pošlú všetko znova. Nové číslovanie musí potvrdiť človek.
- **Prázdny mesiac** (`mod_19_TerminalImport` 1.10.0): súbor bez razení sa odteraz zapamätá ako prijatý.
- **Pomocník** (`mod_UI_Pomocnik` 1.2.7): vyšší riadok, dlhé texty sa neodrežú po štvrtom riadku.
- **Riziká:** dávka nie je šifrovaná ani podpísaná, prenáša sa len ručne. Pri príjme sú vybalené súbory krátko v dočasnom priečinku používateľa.
- **Overené mimo Accessu**: `tools/kontrola_vba.py`, `tools/test_davky.py` (hlavička, kódy, časy a záverečná dávka zhodné s overovačom kontraktu). **Neoverené v skutočnom Accesse.**

## Balík 2.28.1
- **Nápoveda (Pomocník) sa po aktualizácii obnoví** (`mod_UI_Pomocnik` 1.2.6). Od 2.22.1 sa nové texty do existujúcej databázy nezapisovali, lebo číslo verzie textov ostalo na 1.5.1. Riadky, ktoré ste si upravili, ostanú.
- Zhodu verzií odteraz stráži `tools/kontrola_vba.py`.
- **Skúška 2.28.0 v Accesse 29. 12. 2026** (`win_access`): nastavenie zdrojov, kontrola pred uzávierkou, zlé vstupy a prepočet decembra (31 dní zhodných) prešli, 0 pádov. Nápoveda neprešla, opravuje ju tento balík.

## Balík 2.28.0
**Zdroje razení**: HR nastaví, odkiaľ sa od ktorého mesiaca razí (kiosk alebo aplikácia, klient v Accesse, oboje). Karta 7, tlačidlo Zdroje razení. Výpočet, príjem razení ani uzávierka sa nemenia.
- **Prečo:** po prechode na samotného klienta by kontrola pred uzávierkou ďalej každý mesiac pýtala súbor z terminálu.
- **Kontrola pred uzávierkou** (`mod_12_TerminalPriprava` 1.10.0): súbor z terminálu pýta, len keď sa v mesiaci z kiosku alebo aplikácie razí. Ak prišli razenia zo zdroja, ktorý má byť vypnutý, upozorní na ne; započítajú sa ako vždy.
- Bez nastavenia sa nič nemení. Zmena platí od zvoleného mesiaca, staršie mesiace majú pôvodné nastavenie.
- Konzola sa po aktualizácii vygeneruje nanovo (`mod_UI_Core` 2.9.3).
- **Overené mimo Accessu**: `tools/kontrola_vba.py`, `tools/test_kontroly_prijmu.py`. **Neoverené v skutočnom Accesse.**

## Balík 2.27.2
- **Poradie v kontrole pred uzávierkou** (`mod_12_TerminalPriprava` 1.9.1): okno ukáže len prvých 500 znakov a upozornenie na starý súbor z terminálu bolo až na konci, za zamestnancami. Teraz sú prvé veci, ktoré platia pre celý mesiac (súbor z terminálu, neprevzaté súbory klientov), potom ostatné spoločné a nakoniec zamestnanci. Obsah ani počet položiek sa nemení.
- **Skúška 2.27.1 v Accesse 29. 12. 2026** (`win_access`): zápis času súboru, názvy súborov a text kontroly prešli, 0 pádov. Poradie z 2.27.2 aj okno uzávierky sa overili v ten istý deň.

## Balík 2.27.1
Kontrola pred uzávierkou spozná starý súbor z terminálu. Výpočet, príjem razení ani uzávierka sa nemenia, upozornenie uzávierku nezastaví.
- **Predtým** sa pozerala len na čas importu. Súbor stiahnutý 28. 12. a importovaný 2. 1. prešiel bez upozornenia, hoci v ňom chýbali posledné dni.
- **Teraz** (`mod_19_TerminalImport` 1.9.0, `mod_12_TerminalPriprava` 1.9.0) sa pri importe uloží, kedy vznikol súbor za daný mesiac. Upozornenie príde, keď vznikol pred koncom mesiaca, aj keď sa to nevie. Súbor za iný mesiac sa neráta.
- Upozorní už report importu. Názov súboru treba nechať pôvodný (`punches_RRRRMM.csv`, „(1)“ od prehliadača nevadí).
- **Po aktualizácii** sa pri mesiacoch importovaných staršou verziou ukáže, že čas súboru sa nevie. Stačí importovať nový súbor, razenia sa nezdvoja.
- **Hranica:** používa sa čas súboru vo Windows. Uloženie prílohy z e-mailu ho zmení na čas uloženia a starý súbor sa vtedy nespozná. Spoľahlivý čas prinesie až sprievodka dávky.
- **Overené mimo Accessu**: `tools/kontrola_vba.py`, `tools/test_kontroly_prijmu.py` (LibreOffice Basic).

## Balík 2.27.0
Aplikácia a kiosk vedia o príkazoch na nadčas (kontrakt 1.9.0) a tri opravy karty 3. Výpočet nadčasu, výkazy ani uzávierka sa nemenia.
- **Údaje pre aplikáciu** (`mod_27_UdajePreAplikaciu` 1.2.0): súbor `dochs_closures.json` má navyše dni s platným príkazom na nadčas od zvoleného mesiaca, len osobné číslo a deň. Zrušený príkaz v ňom nie je. Časť sa pridá, len keď HR niekedy príkaz zadala.
- **Poradie nasadenia:** najprv migrácia 0046 na serveri, potom aplikácia a nakoniec tento balík. Server bez nej súbor s príkazmi odmietne celý.
- **Nezmyselné odhady** (`mod_09_AutoOprava` 1.7.0): pri príchode po konci okna práce sa navrhoval odchod po polnoci (napr. 26:54) a vo voľný deň odchod v čase príchodu, teda 0 hodín. Také dni sa už nenavrhujú, sú v zozname na ručné posúdenie. Pri najbližšej analýze neuzavretého mesiaca sa staré takéto opravy, **aj schválené**, označia ako zastarané.
- **Upozornenie na prepočet**: po schválení, zamietnutí alebo vrátení vybranej opravy okno povie, že sa zmena prejaví až po prepočte mesiaca. Ukáže sa raz za otvorenie databázy.
- **Odrezané texty** (`mod_UI_Tab_Konsolidacia` 2.5.2): počet na ručné posúdenie je pri dolnom zozname, popisy opráv sú kratšie. Už uložené opravy majú starý popis.
- **Overené mimo Accessu**: `tools/kontrola_vba.py`; odhady opráv a riadok príkazu v LibreOffice Basic (`tools/test_nepritomnosti.py`).
- **Neoverené v skutočnom Accesse.** Skúška: príkaz na viac dní a zrušený príkaz, súbor overiť cez `contract/tools/verify_closures.py`; karta 3 s príchodom o 18:54 bez odchodu a s príchodom v nedeľu bez odchodu.

## Balík 2.26.1
- **Karta 3, prázdne zoznamy** (`mod_09_AutoOprava` 1.6.2): zoznam opráv aj „Na ručné posúdenie“ boli vždy prázdne, hoci riadok nad nimi ukazoval počet. Názov stĺpca „Os. číslo“ má bodku, ktorú Access v dopyte nedovolí. Stĺpec sa volá „Osobné číslo“. Výpočet, návrhy ani ich uplatňovanie sa nemenia.
- `tools/kontrola_vba.py` takýto názov stĺpca odteraz odmietne.
- **Overené v Accesse 29. 12. 2026** (`win_access`): oba zoznamy sa plnia, filter, schválenie a zamietnutie; 0 pádov.

## Balík 2.26.0
Razenia z klienta uvidí zamestnanec v aplikácii a na kiosku (kontrakt 1.8.0). Výpočet, príjem ani uzávierka sa nemenia.
- **Údaje pre aplikáciu** (`mod_27_UdajePreAplikaciu` 1.1.0): súbor `dochs_closures.json` má navyše platné razenia z klienta od zvoleného mesiaca. Razenie, ktoré HR zneplatnila, v ňom nie je. Kto razí len v klientovi, dostane do aplikácie aj uzávierky a neprítomnosti.
- **Poradie nasadenia:** najprv migrácia 0045 na serveri, potom tento balík. Server bez nej súbor odmietne celý.
- Opravu času, ktorú HR urobí v editore, súbor nenesie: pôvodné razenie zmizne a opravené sa v aplikácii ukáže až v číslach uzavretého mesiaca.
- **Overené mimo Accessu**: `tools/kontrola_vba.py`, tvar riadku v LibreOffice Basic (`tools/test_nepritomnosti.py`).
- **Overené v Accesse 29. 12. 2026** (`win_access`): súbor, náhľad, prijatie, zneplatnenie razenia, starší súbor; 0 pádov.

## Balík 2.25.0
**Mení výpočet dňa** (nález D1 z auditu 29. 12. 2026). Rovnaká zmena je v aplikácii (`src/lib/engine.ts`), nasadiť treba oboje.
- **Druhý príchod po návrate z prerušenia** (`mod_08_UdalostiDna` 1.8.0): práca beží od návratu a deň dostane hlásenie „duplicita“ alebo „dvojitý príchod“. Predtým sa práca začala počítať až od druhého príchodu, bez hlásenia. Príklad: 7:00 príchod, obed 11:30 až 12:00, znova Príchod 13:00, odchod 15:30 dá 8:00, predtým 7:00.
- Príchod v tej istej minúte ako návrat a skutočný príchod po automaticky doplnenom návrate sa počítajú ako doteraz.
- **Otvorené mesiace**: pri prepočte sa takýmto dňom zvýši odpracovaný čas. Uzavreté mesiace sa nemenia.
- **Údaje z Ordatu** sa s novým výpočtom porovnávať nemusia, ide o nový systém (rozhodnutie majiteľky 29. 12. 2026).
- **Overené mimo Accessu**: `tools/test_nadcas.py` (skutočný `SpracujDen` v LibreOffice Basic), testy aplikácie.
- **Neoverené v skutočnom Accesse.**
- **Správa importu** (`mod_12_TerminalPriprava` 1.8.1): počet razení vyradených zamestnancov je pri prenesených razeniach, nie za chybami. Mení sa len text.

## Balík 2.24.0
Opravy z auditu pred ostrým nasadením 29. 12. 2026. Výpočet dňa, zaokrúhľovanie ani podoba uzávierky sa nemenia. Pribudnú položky v kontrole pred uzávierkou.
- **Čas razenia z terminálu** (`mod_19_TerminalImport` 1.8.0): razenie, ktoré prišlo na server o viac než 60 minút neskôr, alebo má čas viac než 5 minút dopredu, sa započíta ako doteraz, ale dostane značku na kontrolu. Hranicu mení nastavenie `TerminalOdchylkaMin` (0 = vypnuté). Dlhší výpadok siete označí aj poctivé razenia.
- **Súbor klienta z minulosti** (`mod_22_KlientRazenia` 1.3.0): súbor so starším razením, ktorý pri predošlom príjme v priečinku nebol, je neoverený, aj keď čas vytvorenia súboru sedí. Čakajúce dnešné súbory sa preto evidujú v `KlientRazenia` (stav CAKA). Platí od druhého príjmu po inštalácii.
- **Kontrola pred uzávierkou** (`mod_12_TerminalPriprava` 1.8.0) navyše vypíše: odmietnuté razenia z klienta, nepoužité zneplatnenia, razenia a zneplatnenia, ktoré prišli po uzavretí predošlého mesiaca, razenia, ktoré pribudli do dňa po ručnej úprave, razenia vyradených zamestnancov a posledný import z terminálu spred konca mesiaca. Uzavrieť sa dá aj tak, po potvrdení.
- **Vyradený zamestnanec**: jeho razenie z terminálu sa vloží ako doteraz, ale označí sa na kontrolu a správa importu ho spočíta.
- **Pád Accessu počas prenosu razení**: dni, ktoré ostali nespárované, sa dopárujú pri ďalšom prenose.
- **Inštalátor**: chyby pri zatváraní databázy a Accessu sa zapíšu do protokolu, aj návratový kód Accessu. Keď Access neskončí alebo sa databáza nedá zatvoriť, inštalátor skončí s kódom 9 (predtým hlásil úspech). Objekty editora VBA uvoľní pred zatvorením databázy. To bola príčina pádov Accessu pri ukončovaní (skúška 29. 12. 2026: s držanými objektmi 30 pádov z 30 behov, po uvoľnení 0 z 30).
- **Overené mimo Accessu**: `tools/kontrola_vba.py`, `tools/test_kontroly_prijmu.py` (LibreOffice Basic), `tools/test_instalator.ps1` (náhrada Accessu).
- **Overené v Accesse 29. 12. 2026** (`win_access`): 7 inštalácií bez pádu, kompilácia, import, kontrola pred uzávierkou, príjem od klientov, dopárovanie po nedokončenom prenose.
- **Neoverené**: kód 9 pri Accesse, ktorý neskončí (skúšané len s náhradou).

## Balík 2.23.2
Drobné opravy vzhľadu zo skúšky 2.22.1. Výpočty, tabuľky ani uzávierka sa nemenia.
- **Nadčasy mesiaca**: vysvetlenie pri nadčase bez príkazu a pri príkaze bez nadčasu je v texte len raz, dni sú za sebou. Pod zoznamom je miesto na 4 riadky; dlhší text sa skráti s odkazom na kontrolu pred uzávierkou (predtým sa odrezal po 400 znakoch uprostred vety). Rovnaký text je aj v kontrole pred uzávierkou, počet položiek sa nemení.
- **Stĺpec Upozornenie** ukazuje krátky text, napríklad „bez príkazu: 5. 5. (5:00) (+1)“; skrátený text končí tromi bodkami.
- **Pravidlá prerušení**: okno je nižšie, zmestí sa nad panel úloh aj pri mierke 150 %.
- **Editor dochádzky**: stavový riadok je kratší a má miesto na dva riadky, pri uzavretom mesiaci už nie je odrezaný. Hlavná konzola sa po inštalácii vytvorí znova.
- **Overené mimo Accessu**: `tools/kontrola_vba.py`; nové textové funkcie v LibreOffice Basic (`tools/test_nadcas.py`).
- **Neoverené v skutočnom Accesse**: vzhľad týchto štyroch miest.

## Balík 2.23.1
- **Editor dochádzky** (`mod_05_UI_AttendanceEditor` 2.9.1): deň s celodennou neprítomnosťou z aplikácie, ktorá je už započítaná, nemá „!“ a v okne dňa je „Celodenná neprítomnosť, započítaný je celý denný fond.“ (skúška 28. 12. 2026). Nezapočítaná neprítomnosť, zmiešaný deň a iné prerušenie bez návratu sa označia ako doteraz.
- `mod_09_AutoOprava` 1.6.1 iba sprístupňuje funkciu `JeCelodenne` editoru. Výpočty, tabuľky, okná ani uzávierka sa nemenia.
- Balík 2.23.0 prešiel skúškou v skutočnom Accesse 28. 12. 2026 (kompilácia, tlačidlo, súbor pre aplikáciu).
- **Neoverené v skutočnom Accesse**: táto úprava editora.

## Balík 2.23.0
Dovolenka a PN z aplikácie a údaje z HR späť do aplikácie. Schválila majiteľka 28. 12. 2026.
- **Celodenná neprítomnosť z aplikácie** (`mod_09_AutoOprava` 1.6.0): jedno razenie prerušenia s príznakom „Len celý deň“ (dovolenka, nemoc) bez návratu sa vždy započíta ako celý denný fond, pri každom režime automatických opráv. Doteraz deň v predvolenom režime čakal na schválenie s mankom. Platí to, len keď v dni nie je iný započítaný čas; zmiešaný deň ostáva na posúdenie HR. Už zamietnutá oprava ostáva zamietnutá, čakajúci návrh sa pri najbližšom prepočte uplatní.
- **Pozor pri otvorených mesiacoch**: po inštalácii sa pri prepočte zmení saldo dní, ktoré na takéto schválenie čakali. Uzavreté mesiace sa nemenia.
- **Údaje pre aplikáciu** (karta 7, `mod_27_UdajePreAplikaciu` 1.0.0): súbor `dochs_closures.json` (kontrakt 1.7.0) so všetkým od zvoleného mesiaca. Obsahuje uzavreté mesiace so súčtami, dňami a zarátanými razeniami, znova otvorené mesiace a dni celodenných druhov, ktoré v HR vznikli alebo sa zmenili. Len zamestnanci, ktorých aplikácia pozná, a len osobné čísla. Čo sa vynechalo (napríklad mesiac zmenený po uzavretí), vypíše správa.
- **Súbor obsahuje údaj o zdraví** (dni PN). Po nahratí do aplikácie sa má zmazať, neposielať e-mailom.
- **Nemoc bez schvaľovania**: predvolene ju vedúci berie len na vedomie. Platí pre nové databázy; v existujúcej sa nastavenie nemení, export konfigurácie na zapnuté schválenie upozorní (karta 5, prerušenie 11).
- **Karta 7**: nové tlačidlo je v riadku so Samočinným testom, hlavná konzola sa po inštalácii vytvorí znova.
- **Pol dňa** príde ako dvojica razení a počíta sa skutočným časom (polovica fondu). Pri dennom fonde 12 hodín a viac by polovica dosiahla hranicu celodennej prekážky (360 min) a započítal by sa celý fond; vtedy treba prerušeniu na karte 5 nastaviť vyššiu vlastnú hranicu.
- **Čo to nerobí**: aplikácia súbor zatiaľ neprijíma (ďalší krok). Tabuľky sa nemenia.
- **Overené mimo Accessu**: `tools/kontrola_vba.py`; `tools/test_nepritomnosti.py` spúšťa skutočné výpočtové funkcie v LibreOffice Basic (8 skúšok).
- **Neoverené v skutočnom Accesse**: kompilácia, tlačidlo a okno, obsah súboru z databázy (skontrolovať `contract/tools/verify_closures.py`).

## Balík 2.22.1
Opravy okien a textov zo skúšky nadčasov 28. 12. 2026. Výpočty, tabuľky ani uzávierka sa nemenia.
- **Okná širšie než obrazovka** (Nadčasy mesiaca, Príkazy, Sviatky; tlačidlo Zavrieť a krížik boli mimo). Meranie dlhých popisov okno roztiahlo na šírku textu; `mod_UI_Spolocne` 1.2.1 po meraní šírku vráti. Znova sa vytvoria aj okná Pracovné fondy, Pravidlá prerušení, Uzávierka, Karta zamestnanca a Hromadné priradenie.
- **Sviatky**: popis je kratší, posledný riadok už nezakrýva „Rok:“.
- **Nadčasy mesiaca**: širšie okno, stĺpec Upozornenie má namiesto 2000 šírku 3500 twipov.
- **Texty**: pri označenom nadčase bez príkazu sa píše, že platia bežné pravidlá a čas mimo okna práce sa nepočíta. Výkaz pri zapnutom konte voľna uvádza, že nevyčerpané voľno sa prepláca na minúty.
- **Konfigurácia klienta** má nový riadok `nadcas=KOD` (kód prerušenia č. 3) pre klienta 1.0.7; starší klient ho ignoruje. Po inštalácii treba konfiguráciu klienta uložiť znova.
- **Neoverené v skutočnom Accesse**: šírka a vzhľad všetkých uvedených okien.

## Balík 2.22.0
Konto náhradného voľna. Pravidlá schválila majiteľka 28. 12. 2026. Obsahuje aj opravu výkazu z 2.21.2.
- **Zapína sa nastavením** „Konto voľna od mesiaca“ (karta 5, Nastavenia nadčasov), predvolene prázdne. Kým je prázdne, konto sa nevedie, nič neblokuje a výkaz sa nemení. Začať môže až po poslednom uzavretom mesiaci; po uzavretí prvého mesiaca sa začiatok nedá zmeniť.
- **Okno Konto voľna** (karta 6, `mod_UI_KontoVolna` 1.0.1): zostatky zamestnancov, záznamy vybraného zamestnanca, počiatočný stav (mesiac vzniku, druh, hodiny), oprava s dôvodom a skoršie preplatenie.
- **Pravidlá** (`mod_26_KontoVolna` 1.0.0): vznik sú hodiny voľna z okna Nadčasy mesiaca, čerpanie je započítaný čas prerušenia č. 14. V mesiaci sa najprv pripíše vznik, potom odpíše čerpanie, nakoniec preplatí to, čomu uplynula lehota. Čerpá sa z najstaršieho mesiaca, v ňom sviatok, nadčas v pracovný deň, nadčas v sobotu a nedeľu.
- **Lehota**: hodiny z mesiaca M sa dajú čerpať do konca M + 2. Zvyšok sa presne na minúty preplatí vo výkaze za M + 2 (riadok „Nevyč. v.“ a rozpis s mesiacom vzniku, pôvodnou sadzbou a číslom spisu), aj zamestnancovi, ktorý v tom mesiaci nadčas nemal. Noc, sobota a nedeľa sa druhýkrát neplatia. Vyradenému zamestnancovi sa preplatí všetko v jeho poslednom mesiaci.
- **Uzávierka**: pri čerpaní nad zostatok sa mesiac neuzavrie. Zamestnancom s kontom sa mesiace uzatvárajú v poradí a otvárajú od najnovšieho. Konto vstupuje do kontrolného kódu len im, staršie uzávierky ostávajú platné.
- **Záznam o dochádzke a editor**: „NV z m.m.“ a „Prenos NV“ sú zostatky konta (predtým vždy 00:00), „Nadčas pl.“ zahŕňa aj preplatené voľno za nadčas.
- **Tabuľky** (len nové): `NVVklady`, `NVPreplatenia`, `NVMesiac`, `NVPohyby`. Import zo staršej databázy prenesie ručné záznamy; zostatky vzniknú po prepočte mesiacov od začiatku konta.
- **Čo to nerobí**: `contract/` ani klient sa nemenia, terminál o konte nevie. Výkaz náhradného voľna podľa vzoru organizácie nie je (chýba vzor).
- **Overené mimo Accessu**: `tools/kontrola_vba.py`; `tools/test_konto_volna.py` spúšťa skutočné výpočtové funkcie v LibreOffice Basic (10 skúšok vrátane oboch príkladov z plánu).
- **Overené v skutočnom Accesse 28. 12. 2026** (testovacia databáza, vymyslené údaje): aktualizácia z 2.21.1, výkaz (6 strán v oboch nastaveniach), konto, uzávierka a import; všetkých 25 bodov prešlo. Po skúške sa upravili len dva popisy v oknách Nadčasy mesiaca a Konto voľna (zasahovali do polí).
- **Neoverené**: vzhľad okien na obrazovke, výkaz s kontom a výpisom všetkých dní. Lehotu do konca mesiaca treba potvrdiť v mzdovej učtárni.

## Balík 2.21.2
- **Výkaz nadčasov** (`mod_25_NadcasVykaz` 1.0.3): pri výpise všetkých dní bola za prvou stranou prázdna (skúška 2.21.1, 9 strán namiesto 6). Strana 2 má teraz vlastnú sekciu so zlomom pred ňou, takže prázdna strana nevznikne. Ak sa súčty a podpisy pre dlhé texty nezmestia, prejdú na ďalší list celé.
- Inštalátor 2.21.1 prešiel skúškou vo Windows: `DoCmd.Save` nový modul pri aktualizácii neuloží („You can't carry out this action at the present time.“), náhradný spôsob ho uloží.
- **Neoverené v skutočnom Accesse**: nové rozloženie výkazu. Skúška: „Výkaz vypíše každý deň“ = 1, máj, tlačiť všetky troch zamestnancov = 6 strán; s hodnotou 0 tiež 6.

## Balík 2.21.1
Opravy zo skúšky 2.21.0 vo Windows (28. 12. 2026). Výpočty, tabuľky ani uzávierka sa nemenia.
- **Inštalátor, neuložené moduly.** Pri aktualizácii staršej databázy Access neuložil nové moduly (5 pri prechode z 2.19.2), pri ukončení čakal na okno „Save As“ a bez odpovede ich zahodil. Inštalátor pritom hlásil „Databáza uložená“. Teraz uloženie každého modulu overí, chybu Accessu zapíše do protokolu a skúsi náhradný spôsob (`LoadFromText`). Ak sa modul neuloží ani tak, skončí s kódom 6 a databázu vráti zo zálohy. Prečo `DoCmd.Save` zlyhal, nie je známe; text chyby ukáže protokol.
- **Zostavovač klienta** (`klient/Instaluj-Klienta.ps1`) má rovnakú kontrolu, pri neúspechu skončí s kódom 8. Klient samotný sa nemení (ostáva 1.0.6), netreba ho znova rozosielať.
- **Inštalátor, `-Cesta` s priečinkom** sa odmietne (predtým sa pracovalo o úroveň vyššie). Koreň disku sa už nepridá medzi dôveryhodné umiestnenia.
- Ak Access po inštalácii stále beží, databáza sa neotvorí a inštalátor upozorní na možné otvorené okno.
- **Výkaz nadčasov** (`mod_25_NadcasVykaz` 1.0.2): vysvetlivka pod tabuľkou má vlastný riadok a nie je odrezaná; výkaz s 31 dňami, súčtami a podpismi má výšku na jednu stranu (ak sa v niektorom dni text nezalomí); hlavičky a päty nie sú striedavo sivé.
- **Overené mimo Accessu**: `tools/kontrola_vba.py`; `tools/test_instalator.ps1` spúšťa oba inštalátory s náhradou Accessu (uloženie funguje, zlyhá, zlyhá aj náhradný spôsob, zlá cesta).
- **Neoverené v skutočnom Accesse**: náhradné uloženie modulu a vzhľad výkazu. Skúška: aktualizovať kópiu 2.19.2 na 2.21.1, nesmie sa zobraziť okno „Save As“ a protokol má mať „v databáze je všetkých 44 modulov“; vytlačiť výkaz s nastavením „Výkaz vypíše každý deň“ = 1.

## Balík 2.21.0
Nariadený nadčas, príplatky a mesačný výkaz. Pravidlá potvrdila majiteľka 28. 12. 2026.
- **Príkazy na nadčas** (karta 6, `mod_UI_Nadcas` 1.0.1): zamestnanec alebo viac zamestnancov, obdobie, číslo spisu, dôvod, prestávka. Príkaz sa nemaže, len zruší. Bez čísla spisu sa mesiac s nadčasom neuzavrie.
- **Výpočet** (`mod_24_Nadcas` 1.0.1, `mod_08_UdalostiDna` 1.7.0): zamestnanec označí čas prerušením č. 3 „Nadčas“. Bez príkazu je to bežná práca (aj orezanie oknom práce). S príkazom sa najprv plní denný fond, nadčas je len čas nad ním; z bežného salda sa vyníma.
- **Príplatky** noc, sobota a nedeľa, sviatok len s príkazom. Príplatok za sviatok patrí za celú prácu dňa s príkazom, aj keď deň nie je voľný a nadčas nevznikol (napr. 8. 5. 2026); taký deň netreba označiť tlačidlom Nadčas.
- **Nadčasy mesiaca** (karta 6): chýbajúci fond sa vyrovná z nadčasu v pracovný deň, potom zo soboty a nedele (HR môže zmeniť). HR zadá hodiny náhradného voľna, 0 = všetko preplatiť; berú sa najprv z nadčasu v pracovný deň. Voľno za prácu vo sviatok sa zadáva zvlášť a uberá z príplatku za sviatok; príplatky za noc, sobotu a nedeľu ostávajú. Voľno je hodina za hodinu. Celé hodiny až za mesiac, každý stĺpec zvlášť.
- **Výkaz** (`mod_25_NadcasVykaz` 1.0.1, zostava `rptNadcasVykaz`): A4 na šírku, jeden na osobu a mesiac, tlač všetkých naraz, strana 2 pri každom. Stĺpce pohotovosti sú prázdne na ručné doplnenie (na dopísanie do dní bez nadčasu zapnite nastavenie „Výkaz vypíše každý deň mesiaca“).
- **Nastavenia nadčasov** (karta 5): noc, prestávka cez víkend a sviatok, zaokrúhlenie, príplatky za čas použitý na fond, sadzby, názvy stĺpcov, útvar, podpisy, texty strany 2 (najviac 2000 znakov). Útvar a texty strany 2 sú prázdne, zadá ich HR.
- **Nadčas cez polnoc**: s príkazom na deň začiatku sa rozdelí o 24:00, ak je prvé razenie ďalšieho dňa odchod. Časť po polnoci patrí ďalšiemu dňu, v pracovný deň teda najprv plní jeho fond.
- **Opravené chyby**: Príchod a Nadčas v tej istej minúte už nestratia interval; Nadčas ukončený Odchodom nie je anomália (výpočet ani editor); Nadčas dlhý 6 hodín a viac sa už nepočíta ako celý denný fond (v sobotu 0).
- **Záznam o dochádzke**: „Uzn.nad.“ je uznaný nadčas (predtým súčet kladných sáld), „Nadčas pl.“ sú hodiny na preplatenie (predtým vždy 00:00), „Stav“ zahŕňa fond vyrovnaný z nadčasu. „Nadčas“ ostáva súčtom kladných denných sáld.
- **Uzávierka**: výsledok nadčasu vstupuje do kontrolného kódu mesiaca. Mesiace bez nadčasu a staršie uzávierky majú kód rovnaký. Voľby v okne Nadčasy mesiaca preto urobte pred tlačou Záznamu o dochádzke. Kontrola pred uzávierkou vypíše označený nadčas bez príkazu a príkaz bez nadčasu.
- **Tabuľky** (len nové): `NadcasPrikazy`, `NadcasDni`, `NadcasMesiac`, `NadcasNastavenia`, `NadcasVykaz`. Import zo staršej databázy prenesie príkazy, voľby a nastavenia.
- **Čo to nerobí**: `contract/` sa nemení. Terminál príkazy nepozná, preto je jeho saldo v deň s nadčasom iné ako v HR. Tlačidlo „Nadčas“ zapne HR na karte 5 pri prerušení 3 a vytvorí novú konfiguráciu. Výkaz náhradného voľna (chýba vzor) ani jeho konto s prenosom medzi mesiacmi nie sú; „NV z m.m.“ a „Prenos NV“ ostávajú 00:00.
- **Pozor**: ak zamestnanec odíde 13:00 a večer stlačí najprv Príchod a potom Nadčas, čas 13:00 až príchod sa podľa nastavenia „Odchod bez dôvodu“ berie ako obed. Pri večernom nadčase stačí stlačiť Nadčas. V editore dňa ostáva pri nadčase cez polnoc značka „!“.
- **Overené mimo Accessu**: `tools/kontrola_vba.py`; `tools/test_nadcas.py` spúšťa skutočné výpočtové funkcie z modulov v LibreOffice Basic (19 skúšok vrátane všetkých príkladov zo zadania).
- **Neoverené v skutočnom Accesse**: kompilácia, tabuľky, okná, zostava, uzávierka, import. Zaokrúhlenie začatej hodiny a prestávku treba potvrdiť v mzdovej učtárni.

## Balík 2.20.0
Sviatky po rokoch: voľný deň a príplatok sú dve oddelené vlastnosti dňa. Doteraz boli 8. 5., 1. 9., 15. 9. a 17. 11. voľné každý rok.
- **Nový modul `mod_23_Sviatky` 1.0.0**: jediné miesto, ktoré rozhoduje o sviatkoch; používa ho výpočet (`mod_08`) aj export pre terminál (`mod_12`, `mod_20`). Bez úpravy HR platí zákon č. 241/1993 Z. z. (§ 2 ods. 3 a § 4b):

  | Deň | voľný deň | príplatok |
  |---|---|---|
  | 8. 5. a 15. 9. | v roku 2026 nie, inak áno | áno |
  | 1. 9. (od 2024) a 17. 11. (od 2025) | nie | nie |
  | ostatné sviatky | áno | áno |
- **Okno Sviatky** (karta 5, tlačidlo „Sviatky...“, `mod_UI_Sviatky` 1.0.0): HR pre zvolený rok zmení obe vlastnosti, pridá deň alebo úpravu zruší. Úprava platí len pre ten rok. V mesiaci, ktorý má niekto uzavretý, sa sviatok zmeniť nedá.
- **Tabuľka `Sviatky`** dostane stĺpce `VolnyDen` a `PriplatokSviatok` (prázdne = podľa zákona, 0 = nie, 1 = áno). Existujúce riadky sa nemenia.
- **Úpravy HR sa neprepíšu**: doplnenie predvolenej konfigurácie ani import z DBF ich nemení, import zo staršej databázy ich prenesie. Po importe z DBF sa Veľkej noci zo starého číselníka priradí rok (predtým ostala voľným dňom každý rok, kým sa konfigurácia nedoplnila).
- **Kalendár zo starého systému** s písmenom S pre deň, ktorý v danom roku voľný nie je, sa počíta ako pracovný deň.
- **Uzavreté mesiace sa nemenia**: ak bol deň v uzavretom mesiaci voľný, pri prvom spustení sa preň zapíše výnimka roka „voľný deň = áno“ (v LogImportu „ostáva voľným dňom“), aby kontrola integrity nehlásila zmenu. Platí potom pre všetkých zamestnancov v tom mesiaci.
- **Export pre terminál**: sviatok, ktorý v danom roku nie je voľný, sa neposiela. Tvar súboru ani `contract/` sa nemení. Príplatok terminál nepočíta.
- **Čo treba po aktualizácii urobiť**: prepočítať neuzavreté mesiace 5, 9 a 11 (rok 2026, pri 1. 9. od 2024 a 17. 11. od 2025) a vytvoriť novú konfiguráciu pre terminál. Fond týchto mesiacov stúpne o príslušné dni, saldo sa tým zmení.
- **Overené mimo Accessu**: `tools/kontrola_vba.py`, `tools/test_sviatky.py`; funkcie zákona a Veľkej noci prešli aj spustením v LibreOffice Basic.
- **Neoverené v skutočnom Accesse**: okno Sviatky, pridanie stĺpcov, importy a zachovanie uzavretých mesiacov. Skúška na kópii databázy:
  1. Karta 5, Sviatky..., rok 2026: 8. 5. a 15. 9. „nie / áno“, 1. 9. a 17. 11. „nie / nie“; rok 2027: 8. 5. a 15. 9. „áno / áno“.
  2. Zamestnanec 9000001 s fondom 7:30: máj 2026 má 8. 5. typ PP a fond 7:30, máj 2027 má 8. 5. typ SV a fond 0.
  3. V roku 2026 nastavte 17. 11. ako voľný deň, spustite INICIALIZOVAŤ PREDVOLENÚ KONFIGURÁCIU a import kalendára z DBF: úprava ostane. „Zrušiť úpravu“ vráti zákon.
  4. Pred aktualizáciou uzavrite september 2026 skúšobnému zamestnancovi, potom aktualizujte: 1. 9. a 15. 9. 2026 ostanú voľné, kontrola integrity nehlási rozdiel a okno Sviatky v septembri zmenu odmietne.
  5. Export konfigurácie: v `holidays` nie je 2026-05-08, 2026-09-01, 2026-09-15 ani 2026-11-17, je tam 2027-05-08 a 2027-09-15.

## Balík 2.19.2
- **Import z terminálu pri diere v reťazi** (`mod_19_TerminalImport` 1.6.0): keď pri razení uprostred súboru chýba predchádzajúce razenie toho istého používateľa, import sa už nezastaví. Razenie sa prijme a označí na kontrolu, ako hovorí `contract/CHANGELOG.md` (1.0.1). Import naďalej zastaví nesediaci hash záznamu, vetvenie reťaze a odkaz na cudzí alebo neskorší záznam.
- **Kontrola pred uzávierkou** (`mod_12_TerminalPriprava` 1.5.0): vypíše aj razenia „na kontrolu“. V tabuľke `TerminalInbox` pribudne stĺpec `Kontrola` (doplní sa sám pri prvom použití).
- **Pozor:** diera znamená, že súbor nie je úplný. Pred uzávierkou overte v termináli, či chýbajúce razenie nepatrí do toho istého mesiaca.
- **Neoverené v skutočnom Accesse.** Skúška na kópii: zo súboru exportu vymažte jeden prostredný riadok jedného používateľa a upravte pätičku (`rows` a `sha256`); import hlási `SKONTROLUJTE`, razenia prijme a kontrola pred uzávierkou ich vypíše. Súbor s upraveným časom razenia sa stále zastaví.

## Balík 2.19.1
- **Vyradený zamestnanec v klientovi** (`mod_22_KlientRazenia` 1.1.1): príjem odmietne razenie, ktorého deň je v deň `VyradenyOd` alebo po ňom (dôvod `VYRADENÝ`, súbor ide do `chybne`). Doteraz ho prijal. Razenia spred vyradenia sa prijmú ako predtým. Po oprave dátumu vyradenia sa súbor dá vrátiť do `prijem`.
- **Neoverené v skutočnom Accesse.** Skúška na kópii: vyraďte skúšobného zamestnanca od dneška, v klientovi zapíšte razenie a spustite príjem s `KlientAjDnesne` = 1: odmietnuté s dôvodom `VYRADENÝ`; razenie so včerajším časom sa prijme.

## Balík 2.19.0
Hybridná prevádzka: jeden zamestnanec môže v ten istý deň raziť na kiosku (termináli) aj v klientovi na svojom počítači. Rozhodnutia majiteľky z 28. 12. 2026.
- **Párovanie celého dňa zo všetkých zdrojov** (`mod_19_TerminalImport` 1.5.0, `mod_12_TerminalPriprava` 1.4.0). Doteraz sa význam razení (obed, odchod, návrat) určoval len v rámci jednej dávky. Deň s príchodom na kiosku a odchodmi v klientovi mal preto dva príchody a dva odchody bez obeda a odpočítal sa ešte aj automatický obed: chýbalo 30 minút bez hlásenia. Teraz sa po každom príjme dotknuté dni spárujú znova zo všetkých platných razení (`PreparujDni`). Rieši to aj opravu schválenú po importe, neskoro doručené razenie a zneplatnené razenie, ktoré predtým zmenilo význam odchodu.
  - Časy razení sa nemenia, len kód razenia, prerušenie a smer (`UzivatelZmeny = 'PAROVANIE'`). Report vypíše zmenené dni; dotknuté mesiace treba prepočítať.
  - **Nemení sa** uzavretý mesiac ani deň, ktorý HR ručne upravila alebo má razenia z iného zdroja (DBF). Také dni report vypíše na kontrolu.
  - Dni prijaté staršou verziou sa samy nespárujú. Pre neuzavretý mesiac spustite v okne priamych príkazov `?mod_19_TerminalImport.PreparujMesiac(2026, 12)` a mesiac prepočítajte. Párovanie použije nastavenie „Odchod bez dôvodu“ a mapu kódov platné v čase spustenia.
- **Odložené razenia z klienta** (`mod_22_KlientRazenia` 1.1.0): údaj `odlozene=1` tvrdí len klient a súbor sa dá napísať aj ručne. Razenie, ktoré prišlo na server neskôr, než dovoľuje `KlientMaxOdchylkaMin`, sa započíta, ale ako **neoverené** s dôvodom. Predtým sa do 3 dní prijalo ako overené a bez zmienky.
- **Kontrola pred uzávierkou** (`mod_UI_Uzavierka` 1.1.0): okno uzávierky pred uzavretím vypíše neoverené razenia, razenia, ktoré sa nedostali do dochádzky, a neprevzaté súbory klientov, a vyžaduje potvrdenie. Zoznam sa uloží vedľa databázy ako `kontrola_pred_uzavierkou_RRRRMM.txt` (osobné čísla, bez mien) a potvrdenie sa zapíše do protokolu.
- **Kódy tlačidiel**: príjem z klienta prijme každý kód, ktorý je v `TerminalMapaKodov` (napr. `LUNCH`, `NEPLATENE_2`), nie len pevný zoznam ôsmich. Pole `KlientRazenia.Kod` má 20 znakov.
- Odmietnuté razenie už nemá v `KlientRazenia` vyplnené `Overenie` (nález N7).
- **Poradie nasadenia: najprv HR 2.19.0, potom klient 1.0.4.** Starší príjem by nové kódy z klienta odmietol. Klient 1.0.3 s HR 2.19.0 funguje ďalej.
- **Overené mimo Accessu**: `tools/kontrola_vba.py` 0 nálezov, `tools/test_parovanie_dna.py` (pravidlá párovania prepísané do Pythonu, zmiešané dni v ľubovoľnom poradí príjmu).
- **Neoverené v skutočnom Accesse**: nič z VBA sa nespúšťalo. Skúška na kópii databázy:
  1. Zamestnancovi importujte z terminálu Príchod 7:00 a 12:00 a z klienta Odchod 11:30 a 15:30. Deň má Príchod, Obed 11:30 až 12:00, Odchod a 8:00 práce (fond 7:30, automatický obed 30 min). Report hlási „Párovanie celého dňa“. Na inom dni zopakujte v opačnom poradí príjmu, výsledok je rovnaký.
  2. Na ďalšom takom dni najprv ručne upravte razenie v editore a potom prijmite druhý zdroj: ručná úprava ostane a report deň vypíše pod „SKONTROLUJTE“.
  3. Príchod 7:00, Odchod 15:30, Príchod 15:31; posledný zneplatnite. Po importe zneplatnení má deň odchod 15:30.
  4. Súbor `.rzn` so včerajším časom a `odlozene=1`: „neoverených 1“ s dôvodom „odložené razenie, na server prišlo o … min neskôr“.
  5. Uzávierka mesiaca so skúšobnými razeniami: zoznam sa ukáže, „Nie“ mesiac neuzavrie.
  6. V uzavretom mesiaci sa razenie nevloží a `PreparujMesiac` nič nezmení.

## Balík 2.18.1
Oprava reportu príjmu razení z klientov po skúške balíka 2.18.0 v skutočnom Accesse (14. 11. 2026). Výpočet, párovanie ani zápis razení sa nemenia.
- **`mod_22_KlientRazenia` 1.0.1**: upozornenie „vlastníka sa nepodarilo zistiť“ sa už nepočíta pre súbory odmietnuté skôr, než sa vlastník vôbec zisťuje (zlý tvar, duplicita, účet). Pri behu nanečisto zoznam odmietnutých už netvrdí, že súbory ostali v `chybne`, ale že ostali v `prijem` a naostro pôjdu do `chybne`.
- **Overené v skutočnom Accesse (2.18.0, kroky 1 až 9 skúšky nižšie)**: šesť platných súborov sa prevzalo v správnom poradí a kódoch, osem neplatných sa odmietlo s dôvodom v `.dovod.txt`, kontrola účtu (PRISNE odmietne, UPOZORNIT vloží ako neoverené), dnešné razenia čakajú a s `KlientAjDnesne` = 1 sa prevezmú, vlastník súboru sa zapisuje do `KlientRazenia`. Súbor bez `#END` sa odmietne hneď, ak má starý čas zmeny (Prieskumník ho pri kopírovaní zachová); skutočný klient súbor zapisuje práve teraz, preto počká 5 minút.
- **K skúške 2.18.0**: krok 4 s `KlientKontrolaVlastnika` = `UPOZORNIT` (predvolené) dá pri ručne skopírovaných súboroch všetkých 6 razení ako neoverené; to je správne. Na kontrolu tabuliek exportujte `DoCmd.TransferSpreadsheet acExport, acSpreadsheetTypeExcel12Xml, …` do `.xlsx`, export `DoCmd.TransferText` do CSV hlási pri slovenských regionálnych nastaveniach chybu 3441.
- **Neoverené v skutočnom Accesse**: samotná oprava reportu (kód prešiel `tools/kontrola_vba.py`, nespúšťal sa). Skúška: skopírujte `prijem\zle` do `prijem` a spustite príjem nanečisto. Report nesmie hlásiť „vlastníka sa nepodarilo zistiť“ a zoznam odmietnutých má hovoriť o priečinku `prijem`.
- **Inštalátor `Instaluj-Dochadzku.ps1` (doplnené 21. 11. 2026, balík sa nemení)**: rovnaká oprava ako v zostavovači klienta. Inštalátor po `Quit()` počká na skončenie procesu Accessu, ktorý spustil, a až potom vráti pôvodnú hodnotu `AccessVBOM` (Access ju pri ukončení mohol prepísať na 1); hodnotu ešte 3 s sleduje a do protokolu zapíše, čo ostalo v registri. Overené: kontrola syntaxe v PowerShell 7 a skúška funkcií s napodobeným registrom; **neoverené na skutočnom Windows PowerShell 5.1 a Accesse** (skúška: spustite inštaláciu na kópii, po nej `reg query HKCU\Software\Microsoft\Office\16.0\Access\Security /v AccessVBOM` nesmie nájsť hodnotu, ak ste ju predtým nemali).

## Balík 2.18.0
Strana HR klienta na razenie v Accesse: zamestnanci razia z Accessu na svojom pracovnom počítači, razenia prídu ako malé súbory do zdieľaného priečinka a HR ich prevezme jedným tlačidlom. Terminál (Lovable) pri tom nie je potrebný. Balík obsahuje aj všetko z 2.17.0. **Samotný klient (okno s tlačidlami na počítači zamestnanca) ešte nie je**, v tomto balíku je len príjem.
- **Súvislosť**: v práci sa smie používať len Access a Excel (odpoveď SOC z 12. 11. 2026), preto razenie nejde cez webový terminál. Návrh, protokol, práva na priečinky a hranice riešenia sú v `docs/KLIENT-ACCESS.md`.
- **Nový modul `mod_22_KlientRazenia` 1.0.0**: číta súbory `.rzn` z `<KlientPriecinok>\prijem`, skontroluje ich a vloží razenia do fronty `TerminalInbox` (id `KL-<id>`), odkiaľ ich spracuje `SpracujInbox` ako razenia z terminála. Prijaté súbory sa presunú do `spracovane\RRRR-MM`, odmietnuté do `chybne` s dôvodom v súbore `.dovod.txt` (po oprave ich možno vrátiť do `prijem`).
  - **Kontroly**: tvar súboru (rovnaké pravidlá ako `tools/klient_protokol.py`), účet (`login` v súbore patrí zamestnancovi s osobným číslom `oc` podľa `Zamestnanci.LoginAD`; `KlientKontrolaUctu` PRISNE/UPOZORNIT/VYPNUTE, predvolene PRISNE), vlastník súboru v sieti je ten istý účet (`KlientKontrolaVlastnika`, predvolene UPOZORNIT), čas razenia voči času vytvorenia súboru na serveri (`KlientMaxOdchylkaMin` 10, `KlientMaxOdlozenieDni` 3) a razenie v budúcnosti sa odmietne. Razenie, ktoré neprejde „mäkkou“ kontrolou, sa vloží ako **neoverené** (`TerminalInbox.Overenie = unverified`), počíta sa ako ostatné a je uvedené v reporte a v tabuľke `KlientRazenia`.
  - **Razenia dnešného dňa čakajú** na ďalší deň (párovanie príchodu, obeda a odchodu potrebuje celý deň; `KlientAjDnesne` = 1 to zmení). Nedopísaný súbor (chýba `#END`) počká 5 minút. Razenie doručené po prevzatí razení toho dňa sa vloží ako neoverené („skontrolujte poradie“).
  - Tabuľka `KlientRazenia` (každý súbor, stav, dôvod, vlastník) sa vytvorí pri prvom behu. Opakovaný príjem toho istého `id` nevloží razenie druhýkrát.
  - `GenerujKonfiguraciuKlienta` zapíše `konfiguracia\klient_konfig.txt` (text UTF-8 bez osobných údajov): tlačidlá prerušení podľa číselníka a kódov terminála (`TerminalMapaKodov`), ako ich má terminál.
- **`mod_19_TerminalImport` 1.4.0**: nová verejná `PrevedRazeniaKlienta`, ktorá použije to isté párovanie ako terminál (príchod, obed, odchod, prerušenia), takže výpočet dňa, editor, výkazy a uzávierka sa správajú rovnako. Import súboru z terminála sa nemení.
- **Karta 7 Exporty**: tlačidlá „Klient na razenie v Accesse: nastaviť priečinok a konfiguráciu tlačidiel“ a „Prijať razenia z klientov v Accesse“ (najprv sa ponúkne beh nanečisto; report sa uloží do `klient_prijem_report.txt`). `mod_UI_Tab_Export` 2.12.0, `mod_UI_PomocnikTexty` 1.3.3. Tlačidlá pribudnú po znovuvytvorení konzoly (inštalácia ju vytvorí, alebo karta 8 Znovu vytvoriť konzolu).
- **Nástroje**: `tools/klient_protokol.py` (zapisovač a kontrola `.rzn`, skúšobné súbory) a `tools/test_klient_protokol.py` (25 testov, bežia v CI). `contract/` sa nemení.
- **Čo ešte nie je**: klient (okno razenia na počítači zamestnanca, lokálny záznam, odloženie pri výpadku siete, inštalátor), prehľad vlastného mesiaca, označenie neoverených razení priamo v editore dňa (zatiaľ len report a tabuľka `KlientRazenia`; `ZdrojZapisu` je ako pri termináli `TERMINAL`), externý snímač a karty (neskôr, samostatne).
- **Obmedzenia**: párovanie obeda a odchodu vidí len razenia z jedného behu príjmu; razenie, ktoré dorazí po prevzatí dňa, sa nepáruje nanovo (označí sa neoverené). Zistenie vlastníka súboru používa stĺpec „Vlastník“ v Prieskumníkovi (Shell.Application) a v prostredí s obmedzeniami nemusí fungovať; vtedy sa razenia označia neoverené, alebo sa kontrola vypne.
- **Neoverené v skutočnom Accesse**: kód prešiel `tools/kontrola_vba.py` (0 nálezov), ale nespúšťal sa. Skúška na kópii databázy (miestny priečinok stačí, napr. `C:\dochadzka-test`):
  1. V okne priamych príkazov doplňte testovacieho zamestnanca: `CurrentDb.Execute "INSERT INTO Zamestnanci (OsobneCislo, LoginAD, Meno, Priezvisko) VALUES ('9000001','test.zam1','Test','Klient')"` (ak tabuľka vyžaduje ďalšie polia, doplňte ich).
  2. Karta 7, „Klient na razenie v Accesse: nastaviť priečinok…“, zadajte `C:\dochadzka-test`. Vzniknú `prijem`, `konfiguracia`, `spracovane`, `chybne` a `konfiguracia\klient_konfig.txt`; riadky `tlacidlo=` zodpovedajú tlačidlám prerušení z karty 5 a majú kód z `TerminalMapaKodov`.
  3. Skúšobné súbory (kdekoľvek, kde je Python): `python3 -I tools/klient_protokol.py vzor C:\dochadzka-test\prijem --den 2026-11-10 --zle`. Do `prijem` príde 6 súborov (príchod, obed, návrat, lekár, návrat, odchod) a do `prijem\zle` 8 neplatných.
  4. Súbory ste skopírovali vy, preto v tabuľke `NastaveniaSystemu` nastavte `KlientKontrolaVlastnika` = `VYPNUTE` a `KlientMaxOdchylkaMin` = `0`. „Prijať razenia z klientov“, **Nie (nanečisto)**: report hlási 6 prijatých a prehľad `7:31 WORK/IN -> č. 1 Z`, `11:30 WORK/OUT -> č. 7 Z`, `12:02 WORK/IN -> č. 7 K`, `13:15 DOCTOR/OUT -> č. 2 Z`, `13:58 DOCTOR/IN -> č. 2 K`, `15:36 WORK/OUT -> č. 1 K`. Nič sa nezapíše a súbory ostanú.
  5. To isté s **Áno**: „prijatých 6 (z toho neoverených 0)“, „Prenesené razenia: 6“, súbory sú v `spracovane\2026-11`, v `DochadzkaImport` má 9000001 šesť razení v uvedenom poradí. Druhý beh hlási 0 súborov. Skopírujte tie isté súbory znova: „duplicít 6“ a súbory idú do `spracovane\duplicity`.
  6. Skopírujte súbory z `prijem\zle` do `prijem`: 7 sa odmietne hneď (hlavička, kód, smer, dva časy, dvojitý kľúč, názov súboru) a leží v `chybne` s `.dovod.txt`; súbor `zle_bez_konca_*` sa po 5 minútach odmietne pre chýbajúci `#END`.
  7. Účet: zmeňte `LoginAD` testovacieho zamestnanca na `iny`, vráťte súbory z `spracovane\2026-11` do `prijem` (a vymažte riadky `TerminalInbox` s `ExterneID` začínajúcim `KL-`): pri PRISNE sa odmietnu „účet iny patrí inému osobnému číslu“, pri `KlientKontrolaUctu` = `UPOZORNIT` sa vložia ako neoverené a report ich vypíše.
  8. Dnešné razenia: súbory s `--den` dnešným dňom čakajú („čakajú na ďalší deň 6“); s `KlientAjDnesne` = `1` sa prevezmú.
  9. Vlastník: `?mod_22_KlientRazenia.UkazVlastnika("C:\dochadzka-test\spracovane\2026-11\<súbor>")` ukáže, ako Windows hlási vlastníka (napríklad `DOMENA\meno`); s `KlientKontrolaVlastnika` = `UPOZORNIT` majú súbory, ktoré vytvoril iný účet než `login`, príznak neoverené.
  10. Upratanie: `?mod_19_TerminalImport.OdstranTestoveData()`, riadky `TerminalInbox` s `KL-%` a tabuľku `KlientRazenia` vymažte ručne.

## Balík 2.17.0
Režim výpočtu sa uplatní vo výpočte dňa a v exporte podľa kontraktu 1.5.0. Bez nastavených režimov a vlastností prerušení sa výpočet ani export nemenia. Balík obsahuje aj všetko z 2.16.0.
- **Ako to funguje**: pred výpočtom každého dňa zamestnanca sa nastaví režim, ktorý mu v ten deň platí (`ZamestnanciRezimy`). Mimo obdobia platia základné nastavenia; v období sa vymenia hodnoty, ktoré režim prepisuje, ostatné ostanú základné. Výpočet dňa (`SpracujDen`, `SumarDna`, zaokrúhlenie) ostáva ten istý, mení sa len sada hodnôt, s ktorou beží.
  - Režim prepisuje: okno práce, hranicu celodennej prekážky, automatický obed (zapnutie, prah, odpočet), razený obed (režim, minúty), zaokrúhlenie (príchod, odchod, smer) a automatické opravy (režim, cieľ, prípady). Úprava prerušenia v režime: výpočet `COUNTED` / `UNPAID`, hranica celého dňa, pripočítanie k základu obeda.
  - **Hranica celého dňa prerušenia** (`PrahCelyDenMin`, kontrakt `full_day_min`): ak je nastavená, použije sa namiesto spoločnej hranice z nastavení. Rovnakú hranicu používa aj kontrola pravidiel prerušení (`mod_16`).
  - **Do základu obeda** (`DoZakladuObeda`, kontrakt `counts_to_lunch_base`): započítaný čas prerušenia sa pripočíta k odpracovanému času pri porovnaní s prahom „Obed od“ (automatický aj razený obed). Odpočet obeda sa stále berie z odpracovaného času, nie z prerušenia.
  - **Neplatný režim sa neuplatní**: ak režim nie je použiteľný (`ChybaRezimu`), deň sa počíta so základnými nastaveniami a do protokolu sa zapíše upozornenie. Export takýto režim preskočí a vypíše to v správe.
- **Moduly**: `mod_08_UdalostiDna` 1.5.1 (`NastavRezimVypoctu`, `RezimPrepisuje`, `PrmPrahPrerusenia`, `JeDoZakladuObeda`, sady parametrov vo vyrovnávacej pamäti), `modMesaatnaDochadzka` 2.9.0 a `mod_09_AutoOprava` 1.4.0 (režim sa nastaví pred každým dňom, na konci cyklu aj pri chybe sa vráti na základné nastavenia), `mod_16_PravidlaPreruseni` 1.1.1, `mod_20_KonfiguraciaExport` 1.3.0, `mod_21_RezimyVypoctu` 1.1.0 (`RezimyMesiaca`).
- **Export (kontrakt 1.5.0)**: `interruptions[]` dostane `full_day_min` a `counts_to_lunch_base` (len keď sú nastavené a len pre započítavané prerušenia); pribudnú `regimes[]` (len použiteľné režimy) a `employees[].months[].regime_ids` (číslo režimu pre každý deň mesiaca, kľúč sa vynechá, keď v mesiaci žiaden režim nie je). Bez režimov je súbor rovnaký ako v 2.16.0. Pred prvým súborom s týmito kľúčmi musí byť rozšírená súkromná databázová časť terminála; inak ho terminál odmietne.
- **Čo ešte nie je**: okno na nastavenie režimov a vlastností prerušení (zatiaľ len funkcie v okne priamych príkazov, ďalej), príručka pre správcov, zápis režimu do dňa (`DochadzkaDni`) a na zostavu, rozšírenie snímky uzávierky o režimy. Terminál režim zatiaľ vo výpočte neuplatňuje (etapa 2).
- **Obmedzenia**: pravidlo `unlabeled_out_is_lunch` (odchod bez dôvodu) v režime sa exportuje, ale pri importe z terminála ho Access zatiaľ neuplatňuje, tam platí základné nastavenie „Odchod bez dôvodu“. `auto_repair_mode` v režime je 0 až 2 (kontrakt pripúšťa 0 až 9, Access pozná len tieto). Režim použitý v uzavretom mesiaci nemožno meniť.
- **Neoverené v skutočnom Accesse**: kód prešiel `tools/kontrola_vba.py` (0 nálezov), ale nespúšťal sa. Skúška na kópii databázy, pracovný deň s fondom 8:00, obed 30 min od 6:00, okno práce 6:00 až 17:00:
  1. Bez režimov: prepočet mesiaca dá rovnaké súčty ako v 2.16.0 a export neobsahuje `regimes`.
  2. Režim bez automatického obeda: v okne priamych príkazov `?mod_21_RezimyVypoctu.UlozRezim(CurrentDb, 1, "Skúška")`, `?mod_21_RezimyVypoctu.UlozPravidloRezimu(CurrentDb, 1, "auto_lunch_enabled", 0)`, `?mod_21_RezimyVypoctu.UlozObdobie(CurrentDb, "<osobné číslo>", 1, #11/2/2026#, #11/6/2026#)` (každé vráti prázdny text). Deň 7:00 až 15:00 bez obeda dá v období 8:00, mimo neho 7:30; po zmazaní obdobia (`OdstranObdobie`) sa vráti 7:30.
  3. Základ obeda: v číselníku nastaviť prerušeniu `DoZakladuObeda` (`?mod_21_RezimyVypoctu.UlozVlastnostiPreruseni(CurrentDb, <č.>, Null, True)`). Deň práca 7:00 až 10:00 a prerušenie 10:00 až 14:00 dá 7:00 (práca 3:00 + prerušenie 4:00) bez príznaku; s príznakom základ 7:00 dosiahne prah, odpočíta sa 30 min z práce a výsledok je 6:30.
  4. Hranica celého dňa: prerušenie s intervalom 400 min dá bez vlastnej hranice celý denný fond (nad 360 min); s `PrahCelyDenMin` 480 sa počíta 400 min.
  5. Export zo záložky Export: súbor s režimom prejde `python3 contract/tools/verify_config.py <súbor> --strict` a `regime_ids` majú v období číslo režimu, inde 0.

## Balík 2.16.0
Dátová vrstva režimov výpočtu (kontrakt 1.5.0). **Výpočet sa nemení**: nové tabuľky sú prázdne a nové vlastnosti prerušení prázdne, kým ich správca nenastaví, a nič ich zatiaľ nečíta. Balík obsahuje aj všetko z 2.15.1.
- **Princíp**: či a ako sa prerušenie počíta, určujú parametre v Accesse, ktoré nastavuje správca (HR); my dodávame len počiatočné hodnoty podľa organizácie. Krízová situácia sa rieši režimom výpočtu priradeným zamestnancovi na obdobie, nie pevným pravidlom.
- **Nový modul `mod_21_RezimyVypoctu` 1.0.0**: tabuľky `RezimyVypoctu` (najviac 20 režimov, čísla 1 až 99), `RezimyPravidla` (prepísané pravidlá), `RezimyPreruseni` (úpravy prerušení) a `ZamestnanciRezimy` (obdobia od – do vrátane oboch dní). Vytvoria sa pri otvorení databázy (`mod_01_SystemInit` 2.9.2), existujúce údaje sa nedotknú.
  - Zoznam pravidiel, ktoré režim smie prepísať, je zatvorený a rovnaký ako v kontrakte 1.5.0 (okno práce, hranica celodennej prekážky, obed a jeho prah, razený obed, odchod bez dôvodu, zaokrúhlenie, automatické opravy). Každá hodnota sa pri uložení overí v rovnakých medziach ako v termináli; nepovolené pravidlo sa neuloží.
  - Úprava prerušenia v režime: výpočet (`COUNTED` alebo `UNPAID`), hranica celého dňa a pripočítanie k základu obeda. Prácu (č. 1) a obed (č. 7) režim nemení. Hranica a pripočítanie patria len prerušeniu, ktorého čas sa započítava.
  - Obdobia jedného zamestnanca sa nesmú prekrývať; zamestnanec aj režim musia existovať a režim musí byť použiteľný (`ChybaRezimu`). Režim priradený zamestnancovi sa nedá zmazať.
  - **Uzavretý mesiac sa nemení**: obdobie ani parametre režimu, ktoré by zasiahli uzavretý mesiac zamestnanca, sa neuložia (rovnaká zásada ako pri pracovnom fonde a pravidlách prerušení). Režim použitý v uzavretom mesiaci preto nemožno meniť; založí sa nový, alebo sa mesiac najprv otvorí.
- **`mod_10_Konfiguracia` 1.4.2**: dva nové stĺpce číselníka prerušení: `PrahCelyDenMin` (od akej dĺžky jedného intervalu sa započíta celý denný fond; prázdne = spoločná hranica z nastavení) a `DoZakladuObeda` (čas prerušenia sa pripočíta k základu pre prah obeda). Prerušenie č. 1, č. 7 a prerušenie, ktorého interval sa nezapočíta, ich mať nemôže (`UlozVlastnostiPreruseni`).
- **Čo ešte nie je**: režim sa vo výpočte dňa neuplatní a export podľa kontraktu 1.5.0 ho neobsahuje (ďalšia dávka); okno na nastavenie režimov a príručka pre správcov tiež ešte nie sú, hodnoty sa zatiaľ zapisujú len cez funkcie modulu. Rozšírenie snímky uzávierky o režimy príde s oknom.
- **Neoverené v skutočnom Accesse**: kód prešiel `tools/kontrola_vba.py` (0 nálezov), ale nespúšťal sa. Vyskúšajte na kópii: (1) po otvorení databázy existujú tabuľky `RezimyVypoctu`, `RezimyPravidla`, `RezimyPreruseni`, `ZamestnanciRezimy` a v `CiselnikPreruseni` stĺpce `PrahCelyDenMin` a `DoZakladuObeda`; (2) prepočet mesiaca dá rovnaké súčty ako v 2.15.1; (3) v okne priamych príkazov `?mod_21_RezimyVypoctu.UlozRezim(CurrentDb, 1, "Krízový režim")` vráti prázdny text a druhé volanie s iným číslom a rovnakým názvom vráti chybu; (4) `?mod_21_RezimyVypoctu.UlozPravidloRezimu(CurrentDb, 1, "rounding_mode", 9)` vráti chybu rozsahu.

## Balík 2.15.1
Prah obeda sa počíta od uvedenej hodnoty vrátane a razený obed (najmenej alebo vždy presne) sa uplatní len v dňoch, ktoré prah dosiahnu. Balík obsahuje aj všetko z 2.15.0 (ten sa nenasadzoval).
- **Prah „Obed od“ vrátane**: predvolená hodnota 360 min znamená, že automatický obed sa odpočíta už pri 6:00 odpracovaných; pri 5:59 ešte nie. Doteraz sa odpočítal až nad 6:00 (presne 6:00 sa neodpočítalo nič). Rovnaké porovnanie používa odhad zabudnutého odchodu v automatickej oprave.
- **Razený obed len nad prahom**: režim 1 (najmenej zadané minúty) a 2 (vždy presne) sa uplatnia, len ak odpracovaný čas spolu s razeným obedom dosiahne „Obed od“. Kratšia zmena nárok na prestávku nemá, obed v nej sa počíta skutočným časom. Predvolený režim 0 sa nemení.
- **Zmeny modulov**: `mod_08_UdalostiDna` 1.4.1 (`SumarDna`), `mod_09_AutoOprava` 1.3.1, `mod_10_Konfiguracia` 1.4.1 (text prehľadu), `mod_UI_Tab_Prerusenia` 2.11.1 a `mod_UI_PomocnikTexty` 1.3.2 (popisy), `mod_01_SystemInit` 2.9.1 (popis pravidla pri novej inštalácii; už vytvorený riadok pravidla v tabuľke ostáva s pôvodným textom „viac ako 6 hodín“, výpočet sa riadi hodnotou, nie textom).
- **Kontrakt**: len text `contract/README.md` (kľúč `lunch_recorded_mode` a výklad `auto_lunch_trigger_min` „od hodnoty vrátane“). Schéma, kľúče ani zlatý súbor sa nemenia. Terminál zatiaľ prah z exportu nepoužíva (vlastné nastavenie `OBED_PO_HODINACH`), takže sa v ňom nič nezmení, kým sa nenapíše výpočet podľa plánu z Accessu.
- **Dôsledok pre dni presne 6:00**: deň s presne 360 min práce bez pípnutého obeda má teraz odpočítaných 30 min (predtým nič).
- **Neoverené v skutočnom Accesse**: kód prešiel `tools/kontrola_vba.py`, ale nespúšťal sa. Vyskúšajte na kópii (pracovný deň s fondom, obed 30 min, okno práce 6:00 až 17:00): (1) príchod 7:00, odchod 13:00 bez obeda dá 5:30 (predtým 6:00); odchod 12:59 dá 5:59; (2) razený obed s režimom 1 a 30 min: príchod 7:00, obed 12:00 až 12:20, návrat do 13:10 je spolu 6:10 (práca 5:50 a obed 0:20), výsledok je 5:40; (3) príchod 7:00, obed 10:00 až 10:20, odchod 12:00 je spolu 5:00 (práca 4:40 a obed 0:20), pod prahom, režim 1 nič nedorovná a odpracované je 4:40; (4) pri predvolenom režime 0 ostáva všetko ako v 2.15.0.

## Balík 2.15.0
Pravidlá výpočtu na karte 5 (časť 2): razený obed, odchod bez dôvodu, zaokrúhlenie a doplnenie zabudnutých razení. Predvolené hodnoty dávajú rovnaký výsledok ako doteraz.
- **Súvislosť**: kontrakt 1.4.0 má voliteľné kľúče pravidiel (`lunch_recorded_mode`, `lunch_min_min`, `unlabeled_out_is_lunch`, `rounding_in_min`, `rounding_out_min`, `rounding_mode`, `auto_repair_target`, `auto_repair_cases`). Access ich zatiaľ nepoznal, takže ich nemal čo vyexportovať. Teraz ich Access naozaj používa vo vlastnom výpočte a exportuje, ak sa líšia od predvolených.
- **Karta 5, nová sekcia 2b „Pravidlá výpočtu“** (pod parametrami výpočtu; časový profil strediska je o kúsok nižšie):
  - **Razený obed** (`ObedZaznamenanyRezim`, `ObedZaznamenanyMin`): 0 skutočný čas (ako doteraz), 1 najmenej zadané minúty (kratší obed sa dorovná odpočtom z práce), 2 vždy presne zadané minúty (dlhší obed sa nepočíta ako práca navyše, kratší sa dorovná). Platí pre dni, v ktorých je obed odrazený. Automatický obed bez razenia sa nemení (parametre „Obed“ a „Obed od“ v sekcii 2).
  - **Odchod bez dôvodu** (`TerminalOdchodBezDovodu`, ako doteraz): obed alebo odchod; teraz sa dá nastaviť aj tu.
  - **Zaokrúhlenie** (`ZaokruhleniePrichodMin`, `ZaokruhlenieOdchodMin`, `ZaokruhlenieSmer`): prvý razený príchod a posledný razený odchod dňa na násobok zadaných minút od polnoci (0 = bez). Smer 0 príchod nahor a odchod nadol (ako dnes v termináli), 1 oba nahor, 2 oba nadol, 3 na najbližší (polovica nahor). Nezaokrúhľuje sa čas z automatickej opravy, návrat z prerušenia ani razenia upravené v editore dňa.
  - **Doplnenie opráv** (`AutoOpravaCiel`, `AutoOpravaPripady`): cieľ 0 do denného fondu (ako doteraz) alebo 1 na koniec okna práce; prípady 3 odchod aj návrat z prerušenia (ako doteraz), 1 len zabudnutý odchod, 2 len zabudnutý návrat. Opravy obeda tým nie sú dotknuté. Platí, ak je automatická oprava zapnutá (karta Automatické opravy).
  - Tlačidlá **Predvoľba: dnešný stav** (všetko ako doteraz) a **Predvoľba: odporúčané** (razený obed najmenej 30 minút, inak ako dnes) len vyplnia polia; uloží ich až **Uložiť pravidlá**. „Odporúčané“ je môj návrh, potvrďte ho s HR; po vyplnení dotazníkov sa upraví.
- **`mod_08_UdalostiDna` 1.4.0**: nové parametre v cache, `SumarDna` rešpektuje režim razeného obeda, nová `UplatniZaokruhlenie` a `ZaokruhliCas`; interval práce si pamätá, či skončil odchodom (`KonOdchod`). Pri predvolených hodnotách sa nič nezmení.
- **`modMesaatnaDochadzka` 2.8.0**: zaokrúhlenie sa uplatní hneď po spracovaní dňa, takže intervaly, zostava aj súčty dňa majú rovnaký čas. **`mod_09_AutoOprava` 1.3.0**: odhady používajú rovnaké súčty (aj zaokrúhlenie a razený obed), cieľ a prípady opráv. Opravy, ktoré vznikli podľa starého pravidla, sa po zmene pri ďalšej analýze označia ako zastarané a vzniknú nové návrhy.
- **`mod_10_Konfiguracia` 1.4.0**: `UlozPravidlaVypoctu`, `PredvolbaPravidielVypoctu`, `PravidlaVypoctuSucasne`; inicializácia doplní chýbajúce kľúče s predvolenými hodnotami. **`mod_20_KonfiguraciaExport` 1.2.0**: do `rules` pridá len kľúče, ktorých hodnota nie je predvolená (`lunch_min_min` len pri režime 1 alebo 2, `rounding_mode` len pri zapnutom zaokrúhlení); bez nastavenia je súbor rovnaký ako v 2.14.2. **`mod_UI_Tab_Prerusenia` 2.11.0** a **`mod_UI_PomocnikTexty` 1.3.1**: nová sekcia a jej nápoveda.
- **Čo Access nepoužíva**: `correction_deadline_day` a `early_return_ends_interruption` Access nevkladá (platia predvolené hodnoty kontraktu); patria do politiky terminálu.
- **Uzavreté mesiace**: nové pravidlá sa neuplatnia na mesiace, ktoré sa neprepočítajú; uzavretý mesiac sa neprepočíta. Rozšírenie snímky uzávierky o tieto pravidlá príde s ďalšou časťou.
- **Nasadenie**: súbor s novými kľúčmi `rules` terminál zatiaľ len prijme a overí, neuplatní ich. Skôr než ho prijmete v produkčnom termináli, musí byť nasadená databázová časť (krok 5, rozšírená kontrola súboru). Pri predvolených hodnotách sa v súbore nové kľúče nevyskytujú.
- **Nástroj `tools/kontrola_vba.py`**: nová kontrola 9, deklarácia na úrovni modulu (`Const`, premenná, `Type`) za prvou procedúrou je chyba (Access: „Only comments may appear after End Sub“); testy pridané.
- **Neoverené v skutočnom Accesse**: kód prešiel `tools/kontrola_vba.py` (0 nálezov), ale nespúšťal sa. Vyskúšajte na kópii: (1) predvolené hodnoty, prepočet mesiaca dáva rovnaké súčty ako v 2.14.2; (2) obed 12:00 až 12:20, deň 7:00 až 15:00: režim 1 aj 2 s 30 min dá 7:30 (450 min) namiesto 7:40; (3) zaokrúhlenie 15 min, príchod 7:03 a odchod 15:10 s predvoľbou smeru 0 počíta 7:15 až 15:00; (4) zabudnutý odchod po príchode o 7:00 pri fonde 7:30: cieľ 0 navrhne odchod 15:00, cieľ 1 17:00; (5) export konfigurácie s nastaveným razeným obedom obsahuje `lunch_recorded_mode` a `lunch_min_min` a prejde overovačom.

## Balík 2.14.2
Bezpečný import číselníka a parametrov prerušení z Ordata: nič sa neprepíše ani nezmaže bez výslovného súhlasu.
- **Súvislosť**: dávkový import z Ordata prepisoval číselník prerušení bez otázky (názov, skratku, texty aj kódy razení existujúceho čísla) a parametre prerušení zmazal a nahral nanovo.
  Názvy z Ordata sú bez diakritiky („Sluzobna cesta“), takže import by vrátil opravené názvy späť. Teraz sa najprv porovná a rozhoduje sa raz.
- **`mod_02_DBFImport` 2.7.0, číselník prerušení**: súbor sa načíta do pamäte a porovná so súčasným číselníkom. Prerušenia, ktoré v Accesse chýbajú, sa pridajú. Ak sa niektoré existujúce líši
  (názov, skratka, predvoľba, texty, kódy alebo funkcie razení), okno ukáže rozdiely (úplný zoznam je v logu) a opýta sa raz: Áno = prepísať hodnotami z Ordata, Nie (predvolené) = ponechať súčasné.
  Pri Nie sa nové prerušenie, ktorého kód razenia už patrí inému prerušeniu, nepridá (kolízia sa uvedie v zozname). Ak sa líšia kódy razení, okno na to upozorní: razenia z Ordata s inými kódmi
  sa k prerušeniu nepriradia. Bez rozdielov sa nepýta. Stĺpce tlačidla a príznakov (2.14.0) import nikdy nemení.
- **`mod_02_DBFImport` 2.7.0, parametre prerušení**: preberajú sa len na výslovné Áno (predvolené je Nie). Súčasné riadky sa nemažú ani neprepisujú, doplnia sa len chýbajúce kombinácie
  šablóna, rok, mesiac, prerušenie. Okno vysvetlí, že parametre slúžia na upozornenia a posielajú sa terminálu ako šablóny, vypočítaný čas nemenia. Pri uzavretých mesiacoch sa import nevykoná ako doteraz.
- **`mod_18_Uzavierka` 1.0.1**: `PrepisNastaveniPovoleny` má voliteľný parameter `bLenDopln`: import, ktorý len dopĺňa, kontroluje uzavreté mesiace, ale nepýta sa na prepis ručných úprav
  (nič sa neprepisuje). Fondy, kalendáre a priradenia sa importujú ako doteraz.
- Na konci dávkového importu sa vypíše, čo sa rozhodlo (rozdiely v číselníku, parametre).
- **Čo to nerieši**: samotné razenia z Ordata (kódy, ktoré Access nepozná, sa ako doteraz doplnia ako „NEZNÁME“), fondy, kalendár a priradenia zamestnancov (tie majú ochranu pri ručných úpravách a uzavretých mesiacoch).
- **Nástroj `tools/kontrola_vba.py`**: nová kontrola znakov mimo kódovej stránky Windows 1250. Inštalátor zapisuje moduly v ANSI kódovej stránke a modul s takým znakom (napríklad šípka) odmietne.
- **Neoverené v skutočnom Accesse**: nový kód prešiel `tools/kontrola_vba.py` (0 nálezov), ale nespúšťal sa. Overte dávkový import na kópii databázy: číselník s rozdielmi (obe odpovede), parametre (Áno aj Nie).

## Balík 2.14.1
Predvolené tlačidlá a príznaky prerušení pre terminál sa nastavia pri inštalácii; hlavičky stĺpcov zoznamu prerušení sú čitateľné.
- **Súvislosť**: po 2.14.0 sa tlačidlá a príznaky museli prerušenie po prerušení nastaviť ručne na karte 5. Teraz sa nastavia samy, zatiaľ podľa doterajších tlačidiel terminálu;
  po vyplnení dotazníkov sa predvoľba upraví podľa odpovedí.
- **Čo sa nastaví**: tlačidlá Lekár (č. 2, poradie 1), Sprievod (č. 16, 2), Služobná cesta (č. 12, 3, aj žiadosť vopred), Súkromné (č. 13, 4), Služobné vzdialenie (č. 4, 5, ikona errand,
  kód terminála `ERRAND`); Dovolenka (č. 8) a Nemoc (č. 11) bez tlačidla ako žiadosť len na celý deň so schválením vedúcim. „Nezapočíta sa do práce“ sa nenastavuje (rozhodnutie o výpočte).
- **Kedy sa to uplatní**: pri inštalácii novej databázy, pri aktualizácii databázy (jednorazovo, kľúč `PredvolbaTlacidielPouzita` v nastaveniach systému) a tlačidlom INICIALIZOVAŤ PREDVOLENÚ KONFIGURÁCIU.
  Uplatní sa len na prerušenia, v ktorých správca nikdy nič z tlačidla a príznakov nenastavil. Nastavené prerušenia (napríklad č. 13 s vlastným tlačidlom) sa nemenia a po prvom uplatnení sa predvoľba
  na existujúce prerušenia nevracia, takže vypnuté tlačidlo sa samo nezapne. Nové prerušenie, ktoré inicializácia vytvorí, dostane predvoľbu vždy.
- **`mod_10_Konfiguracia` 1.3.0**: `UplatniPredvolenyTlacidla`, predvoľba v `PredvolenePriznakyDef`, kód terminála pre tlačidlo sa doplní podľa názvu (`DOCTOR`, `FAMILY`, `TRIP`, `PRIV`, `ERRAND`),
  ak ho už nemá iné prerušenie (inak vznikne `PRER` a číslo prerušenia). Prehľad stavu konfigurácie ukazuje počet tlačidiel. Hlavičky stĺpcov zoznamu prerušení: Číslo, Názov, Skratka, Kód Z, Kód K, Auto, Tlačidlo.
- **`mod_13_Instalacia` 1.0.4**: inštalátor uplatní predvoľbu aj v databáze, ktorá už predvolenú konfiguráciu má, a vypíše, čo nastavil.
- **`mod_UI_Tab_Prerusenia` 2.10.1**: stĺpce zoznamu prerušení majú šírky podľa nových hlavičiek (nič sa neorezáva), okno INICIALIZOVAŤ vypíše, ktoré prerušenia dostali tlačidlo alebo príznaky.
- **Čo to nerieši**: kontrakt, terminál ani databáza sa nemenia. Kód `ERRAND` pre Služobné vzdialenie terminálová databáza zatiaľ nepozná (nový kód razenia je súčasť databázovej dávky, krok 5);
  do tej dávky sa súbor s ním do terminálu neimportuje. Import z Ordata sa v tomto balíku nemení.
- **Neoverené v skutočnom Accesse**: nový kód prešiel `tools/kontrola_vba.py`, ale nespúšťal sa. Po inštalácii skontrolujte kartu 5 a exportujte konfiguráciu (karta 7).

## Balík 2.14.0
Karta 5 vie nastaviť tlačidlo pre terminál a príznaky prerušení; konfigurácia pre terminál ich prenáša (kontrakt 1.3.0 a 1.4.0, strana Accessu, 1. časť).
- **Súvislosť**: kontrakt vo verziách 1.3.0 a 1.4.0 opisuje tlačidlá odchodu v termináli (text, poradie, ikona) a príznaky prerušenia (žiadosť vopred, schvaľovanie, len celý deň, nezapočítaný interval),
  ale Access ich nemal kde nastaviť ani exportovať. Všetko je voliteľné: prerušenie bez príznakov sa počíta a exportuje presne ako doteraz.
- **`mod_UI_Tab_Prerusenia` 2.10.0**: nový blok „Tlačidlo a príznaky pre terminál“ pod číselníkom prerušení (platí pre prerušenie vybrané v zozname, ukladá ho tlačidlo Uložiť):
  Tlačidlo v termináli, Text (najviac 24 znakov), Poradie 1 až 99, Ikona (zoznam doctor, family, trip, errand, private, lunch, home, other),
  Môže požiadať vopred, Schvaľuje vedúci, Len na celý deň, Nezapočíta sa do práce. Zoznam prerušení má nový stĺpec „Tlačidlo“. Príznaky sa pred uložením prerušenia skontrolujú,
  takže chyba v nich nenechá prerušenie uložené len čiastočne. Karta je o 2100 twipov vyššia (sekcie 2 a 3 sú nižšie); na malej obrazovke sa formulár posúva.
- **`mod_10_Konfiguracia` 1.2.0**: osem nových voliteľných stĺpcov v číselníku prerušení (doplnia sa samy), `UlozPriznakyPrerusenia`, `ChybaPriznakov`, `ChybaTlacidiel`.
  Pravidlá zodpovedajú kontraktu: č. 1 nemá tlačidlo ani príznaky, najviac 12 tlačidiel, rôzne texty, každé tlačidlo práve jeden kód terminála
  (ak nemá žiadny, vznikne `PRER` a číslo prerušenia v tabuľke TerminalMapaKodov), „Len na celý deň“ sa nedá spojiť s tlačidlom, „Nezapočíta sa do práce“ sa nedá dať obedu (č. 7).
- **`mod_20_KonfiguraciaExport` 1.1.0**: do prerušení pribudnú kľúče `terminal_button`, `terminal_label`, `terminal_order`, `terminal_icon`, `terminal_request`, `needs_approval`, `full_day_only`
  a `calc` = `UNPAID` – vždy len tie, ktoré správca nastavil. Pred zostavením súboru sa všetky prerušenia skontrolujú; pri chybe súbor nevznikne a správa povie, ktoré prerušenie opraviť
  (terminál by nezhodný súbor aj tak odmietol).
- **`mod_08_UdalostiDna` 1.3.0**: prerušenie s príznakom „Nezapočíta sa do práce“ má trvanie 0, takže sa nezapočíta ani do práce, ani do prekážok dňa (neplatený odchod). Prerušenia č. 1 a č. 7 to neovplyvní,
  bez príznaku sa výpočet nemení.
- **`mod_UI_PomocnikTexty` 1.3.0**: pomocník karty 5 opisuje tlačidlo a príznaky. Dva nové riadky posunú poradie nasledujúcich riadkov pomocníka; riadok, ktorý ste v tabuľke PomocnikTexty upravili ručne
  (Upravene = Áno), môže po obnove textov skončiť pri inom riadku.
- **Čo to nerieši**: terminál zatiaľ nové kľúče len prijme a overí; zobrazenie tlačidiel a výpočet `UNPAID` v termináli sa doplnia po rozhodnutí o spoločnom výpočte (D1).
  Pravidlá výpočtu (obed, zaokrúhľovanie, auto-oprava) a okno práce po mesiacoch a fondoch sú ďalšie časti (2.15.0 a ďalej). Pred prvým exportom s tlačidlami musí byť overenie konfigurácie
  na strane databázy terminálu rozšírené o nové kľúče (balík, ktorý spúšťa vlastník).
- **Neoverené v skutočnom Accesse**: nový kód prešiel `tools/kontrola_vba.py` (0 nálezov), ale nespúšťal sa. Chýba overenie vzhľadu a výšky karty 5, ukladania príznakov a exportu na reálnych údajoch.
  Pri chybe pošlite text hlásenia s názvom procedúry.

## Balík 2.13.0
Tlačidlo INICIALIZOVAŤ PREDVOLENÚ KONFIGURÁCIU (karta 5) vytvorí aj pracovný fond, šablónu pravidiel a kalendár a priradí ich zamestnancom.
- **Súvislosť**: v novej prázdnej databáze (nainštalovanej bez importu zo staršej) neboli žiadne fondy, šablóny ani kalendáre, takže dialóg „Priradiť fond, pravidlá a úväzok označeným…“
  nemal čo ponúknuť („Nie je čo zmeniť“) a karta Zamestnanci ukazovala „1 - (chyba v číselníku)“. Výpočet pritom fungoval: zamestnanec bez priradenia dostane fond, šablónu a kalendár č. 1
  a pri chýbajúcom fonde denný fond 450 min. Nastavenie bolo len neviditeľné a v exporte pre terminál bez názvu fondu.
- **`mod_17_FondyPravidla` 1.2.0**: nová `DoplnPredvolenyFondASablonu`. Nič neprepisuje:
  - pracovný fond vznikne len v databáze bez fondov (pružný, denný fond z nastavenia `PredvolenyFondMin`, predvolene 7:30, bez časového okna),
  - šablóna „Základná (bez kontroly)“ (jedno vypnuté pravidlo pre prácu, aby šablóna existovala; pravidlá prerušení sa nekontrolujú) len v databáze bez šablón,
  - kalendár „Pracovné dni Po-Pi, sviatky SR“ (bez vlastných dní, platí pracovný týždeň a tabuľka sviatkov) len v databáze bez kalendárov,
  - priradenie (fond, šablóna a kalendár č. 1, doterajší úväzok) dostanú len zamestnanci bez akéhokoľvek priradenia. Je to to isté, čo výpočet pre nich používal aj bez riadku,
    **výsledky výpočtu sa nemenia**; nastavenie je len viditeľné a exportuje sa s názvom,
  - platnosť začína mesiacom najstaršieho razenia (ak je starší ako január aktuálneho roka), inak januárom aktuálneho roka; staršie mesiace aj tak berú najstaršiu verziu,
  - opakované kliknutie doplní len nových zamestnancov bez priradenia.
- **`mod_10_Konfiguracia` 1.1.0**: `InicializujPracovneNastavenia` (obálka); `StavKonfiguracie` ukazuje aj počet šablón, kalendárov, zamestnancov s priradením a parametre výpočtu
  (okno práce, obed). `InicializujPredvolenuKonfiguraciu`, ktorú volá inštalátor, sa **nemení**: fond sa tam zámerne nevytvára, lebo inštalátor importuje zo staršej databázy a fond č. 1
  by sa zmiešal s fondom č. 1 zo starej databázy.
- **`mod_UI_Tab_Prerusenia` 2.9.0**: tlačidlo po potvrdení doplní konfiguráciu a pracovné nastavenia a vypíše, čo sa vytvorilo.
- **`mod_UI_Tab_Import` 2.8.0**: import zo staršej databázy upozorní (predvolené Nie), ak v tejto databáze už vznikol predvolený fond, šablóna alebo kalendár: fond č. 1 zo starej databázy
  sa zmieša s predvoleným a priradenia z inicializácie môžu prekryť priradenia zo starej databázy. **Poradie**: najprv import zo starej databázy, potom INICIALIZOVAŤ.
- **`mod_UI_PomocnikTexty` 1.2.1**: pomocník karty 5 opisuje nové správanie.
- **Čo to nerieši**: predvolený fond platí pre všetkých rovnako (100 % úväzok). Zamestnanci s iným fondom, úväzkom alebo kalendárom sa nastavia ručne („Priradiť…“) alebo prenesú zo starej databázy.
- **Neoverené v skutočnom Accesse**: nový kód prešiel `tools/kontrola_vba.py` (0 nálezov), ale nespúšťal sa. Pri chybe pošlite text hlásenia s názvom procedúry.

## Balík 2.12.1
Oprava chyby kompilácie v module konfigurácie pre terminál (balík 2.12.0 sa v Accesse nedal skompilovať).
- **Chyba**: Ladenie > Kompilovať hlásilo `Compile error: Expected array` v `mod_20_KonfiguraciaExport`, procedúra `SekciaSablony`.
  Príčina: premenná cyklu `j` a pomocná funkcia modulu `J()` (zápis textu do JSON) majú pre VBA rovnaké meno (veľkosť písmen sa nerozlišuje),
  premenná funkciu zatieni a `J(strNazov)` sa chápe ako indexovanie poľa.
- **`mod_20_KonfiguraciaExport` 1.0.1**: premenná cyklu v `SekciaSablony` sa volá `iMes`. Nič iné sa nemení, výstup je rovnaký.
- **Ručná oprava bez nového balíka**: v `SekciaSablony` premenovať `j` na `iMes` (6 riadkov: deklarácia v `Dim`, `For`, tri riadky v tele cyklu a `Next`).
- **Kontrola v repozitári**: `tools/kontrola_vba.py` (CI ju spúšťa pri každej zmene) hľadá túto chybu a príbuzné: zatienenie funkcie lokálnou premennou,
  nedeklarované premenné, volanie neexistujúceho alebo súkromného člena modulu, zlý počet argumentov, nezhodu typu pri ByRef a nespárované bloky.
  Všetkých 37 modulov balíka 2.12.1 prechádza bez nálezu. Nie je to náhrada kompilácie v Accesse (typy výrazov a členy objektov DAO nekontroluje).
- **Neoverené v skutočnom Accesse**: samotná oprava (kompilácia ani export sa tu nespúšťali). Pri ďalšej chybe pošlite snímku okna s názvom procedúry.

## Balík 2.12.0
Konfigurácia pre terminál s výpočtovým plánom (kontrakt 1.2.0, `dochs_config.json` v schéme 2).
- **Súvislosť**: dovtedajší export niesol len číselník prerušení, kódy razení a sviatky. Terminál tak nemohol počítať saldo rovnako ako Access
  (nepoznal fondy, úväzky ani kalendáre; prerušenia mal pevne v kóde). Teraz Access vypočíta pre každého zamestnanca a deň typ dňa a denný fond a pošle ich
  hotové, spolu s výkladom, ako sa ktoré prerušenie počíta, a s parametrami pravidiel prerušení. Terminál nemusí poznať pravidlá fondov.
- **Nový modul `mod_20_KonfiguraciaExport` 1.0.0**: `GenerujKonfiguraciuV2JSON`. Súbor je nadmnožina pôvodnej konfigurácie; pribúda `interruptions[].calc`
  (WORK / LUNCH / COUNTED podľa `mod_08.TrvanieIntervalu`), `terminal_code_map` (z `TerminalMapaKodov`), `funds`, `templates` (pravidlá prerušení po mesiacoch)
  a `employees[].months[]` s `day_types` a `expected_min` z `mod_08.NacitajKontextMesiaca`. Zamestnanec je len osobné číslo (číslo SAP z `TerminalMapaOsob`, ak je zadané).
  Okno plánu: predchádzajúci až nasledujúci mesiac (nastavenia `PlanMesiacovDozadu`, `PlanMesiacovDopredu`, predvolene 1 a 1, najviac 14 mesiacov).
  Pri chybe sa súbor nezapíše (nikdy čiastočný). Vyradený zamestnanec sa do mesiaca nezahrnie (rovnako ako vo výpočte).
- **`mod_12_TerminalPriprava` 1.3.0**: `ExportujKonfiguraciuDoSuboru` a `VytvorVerziuKonfiguracie` ukladajú novú konfiguráciu (v1 zostáva ako záloha).
- **`mod_16_PravidlaPreruseni` 1.1.0**: nová verejná `PravidlaSablonyPreMesiac` (export berie pravidlá tým istým výkladom ako kontrola dňa). Kontrola sa nemení.
- **`mod_06_AdminTools` 2.6.1**, **`mod_UI_Tab_Export` 2.11.1**: „Export pre Lovable“ aj tlačidlo exportu konfigurácie zapisujú novú konfiguráciu; správa ukáže počty.
- **Overenie súboru**: `python3 -I contract/tools/verify_config.py dochs_config.json` (v repozitári, bez Accessu). Čo kontroluje a ako sa plán počíta: `contract/README.md`.
- **Čo to nerobí**: výpočet dňa v Accesse sa NEMENÍ. Nezmenené ostáva aj to, že všetky prerušenia okrem práce a obeda sa započítavajú (nepoužíva sa `ZapocitavatDoFondu`);
  pravidlá prerušení dávajú len upozornenia.
- **Neoverené v skutočnom Accesse**: celý nový kód (kontrola párovania blokov a odkazov medzi modulmi; spustené nebolo). Pri chybe pošlite text chyby s názvom procedúry.

## Balík 2.11.1
Overenie zariadení z terminála: Access príznak ukladá a hlási pri importe.
- **Súvislosť**: terminál označuje razenia z neschválených zariadení (`device_verification = unverified`). Kontrakt hovorí, že Access ich má označiť na kontrolu,
  importér však príznak načítal a zahodil. Teraz sa ukladá a hlási. Razenia sa počítajú ako doteraz, import sa pre ne nezastavuje.
- **`mod_12_TerminalPriprava` 1.2.0**: tabuľka `TerminalInbox` dostane stĺpce `Overenie` (verified / unverified / confirmed) a `ZariadenieID` (celé ID zariadenia);
  doplnia sa samy v existujúcej databáze (jeden pokus za reláciu, pri neúspechu sa razenia prijímajú aj bez príznaku a zapíše sa varovanie do logu).
  `PrijmiRazenie` má dva nepovinné parametre navyše (staré volania fungujú). Nová `AktualizujOverenie` zmení iba príznak už prijatého razenia.
- **`mod_19_TerminalImport` 1.3.0**: report importu (aj nanečisto) uvádza počet a zamestnancov s razeniami z neschválených zariadení a zamestnancov, ktorí razili
  z viac než jedného overeného zariadenia v súbore (možná výmena zariadenia). Ak vedúci neoverené razenie medzitým potvrdil v termináli, pri opakovanom importe tej istej
  dávky sa zmení iba príznak (razenie sa nevkladá znova). Nič sa nemaže ani neprepočítava.
- **Test**: `testy/terminal/mesiac-2026-10/` doplnený o `overenie_test_2026-10.csv`, `overenie_test_potvrdene_2026-10.csv`, `make_overenie.py` a postup E v `POSTUP.txt`.
  Súbory prešli kontraktovým overovačom (`verify_export.py`).
- **Čo to nerobí**: neoverené razenie sa v editore dňa nijako nefarbí a nezablokuje uzávierku mesiaca. Hlásenie je v reporte importu a údaj je v tabuľke `TerminalInbox`.
- **Neoverené v skutočnom Accesse**: celý nový kód (kontrola párovania blokov a odkazov medzi modulmi; spustené nebolo). Pri chybe pošlite text chyby s názvom procedúry.

## Balík 2.11.0
Zneplatnené razenia z terminála (kontrakt 1.1, súbor `voids_RRRRMM.csv`).
- **Súvislosť**: zamestnanec (alebo vedúci / správca vo výkaze) môže v terminále požiadať o zneplatnenie razenia, napr. duplicity; vedúci alebo správca ju
  schváli. V terminále sa razenie nemaže ani nemení jeho hash. Terminál ho posiela v exporte razení ďalej a zneplatnenia v samostatnom súbore.
- **`mod_19_TerminalImport` 1.2.0**: `ImportujZneplatnenia` overí súbor (pätička, SHA-256, počet riadkov, hlavička, verzia, jedna organizácia), uloží zneplatnenia do novej
  tabuľky `TerminalZneplatnenia` (idempotentne podľa `external_id`) a použije ich: riadok `DochadzkaImport` dostane `Platnost = Nie` a `DovodNeplatnosti = ZNEPLATNENE_V_TERMINALI`.
  Razenie sa nemaže. Kontroluje sa `record_hash` (z pôvodného riadku vo fronte) a osobné číslo; pri nezhode sa nezneplatní (stav `NEZHODA`).
  Ak razenie ešte nie je importované, zneplatnenie čaká (`CAKA`) a použije sa po importe razení; pri uzavretom mesiaci čaká (`UZAVRETY`) a použije sa po jeho otvorení
  pri ďalšom spracovaní. Nové tlačidlá nie sú: súbor `voids_*.csv` sa vyberie v tom istom tlačidle „Importovať súbor z terminála“, ktoré ho podľa hlavičky rozpozná.
- **Samočinný test zneplatnení** (`SamoTestZneplatneni`; karta 7 > Samočinný test terminála > Nie): nanečisto, ostrý import nad testovacími údajmi 90000xx, výsledky pred a po
  (`terminal_test_access_vysledky_pred_zneplatnenim.csv`, `terminal_test_access_vysledky.csv`) a `terminal_test_zneplatnenia_report.txt`.
- **`mod_UI_Tab_Export` 2.11.0**: rozpoznanie `voids_*.csv`, voľba, ktorý samočinný test spustiť.
- **Test**: `testy/terminal/mesiac-2026-10/` doplnený o `voids_test_2026-10.csv` a `voids_test_negativne_2026-10.csv` a postupy C a D v `POSTUP.txt`.
- **Upozornenie k párovaniu**: kódy razení (príchod / odchod, obed) sa určujú pri importe z poradia razení za deň. Po zneplatnení sa nepárujú znova. U bežnej duplicity (rovnaké
  razenie dvakrát) je výsledok správny. Ak sa zneplatní prvé z dvoch rôzne spárovaných razení (napr. príchod, ktorý ukončil obed), skontrolujte deň v editore dochádzky.
- **Neoverené v skutočnom Accesse**: celý nový kód (lint, kontrola párovania blokov a modelová kontrola súborov; spustené nebolo). Pri chybe pošlite
  `terminal_test_zneplatnenia_report.txt` a text chyby s názvom procedúry.

## Balík 2.10.2
Opakovateľný test terminála a scenár na celý mesiac.
- **`mod_19_TerminalImport` 1.1.0**: samočinný test sa pred ostrým importom opýta, či odstrániť staré testovacie údaje 90000xx (inak by sa razenia z iného
  súboru pridali k starým a saldá by sa zdvojili). Po odstránení, ak vo fronte terminála nezostane nič, sa vynuluje zapamätaná organizácia a posledné punch_id,
  takže sa dá importovať súbor z inej organizácie terminála bez ručného zásahu.
- **Test na celý mesiac**: `testy/terminal/mesiac-2026-10/` (október 2026, zamestnanci 9000001 až 9000004, 237 razení, aj prechod na zimný čas,
  duplicity, otvorený deň a deň bez razenia), očakávané saldá z enginu terminálu a skript `porovnaj.py` na porovnanie terminál / Access. Postup je v `POSTUP.txt`.
- Neoverené v skutočnom Accesse.

## Balík 2.10.1
Oprava okna Pomocník: políčko „Nezobrazovať pri otvorení karty“ sa nedalo zaškrtnúť.
- **Príčina**: formulár `frmPomocnik` mal `AllowEdits = Nie`. V spojitom formulári to zamkne aj nesviazané ovládacie prvky v hlavičke a päte,
  takže sa nedalo zmeniť ani políčko, ani kliknutím na text vedľa neho (zmena hodnoty zlyhala potichu).
- **Oprava** (`mod_UI_Pomocnik` 1.2.1): `AllowEdits = Áno`, podklad okna je snapshot (`RecordsetType = 2`) a textové polia ostávajú `Locked`, takže texty sa
  stále nedajú prepísať. Stav sa pri kliknutí na text zapíše do `PomocnikStav` ako prvý a až potom do políčka; zmena sa zapíše do protokolu (`INFO`).
  Verzia formulára 1.2, takže sa okno pri najbližšom otvorení vytvorí znova (nič netreba mazať).
- Neoverené v skutočnom Accesse (príčina sa potvrdila zo správania Accessu v spojitých formulároch, nie spustením). Ak by to nepomohlo, pošlite riadky
  `mod_UI_Pomocnik` z tabuľky protokolu.

## Balík 2.10.0
Import súboru z terminála (kontrakt v1) a samočinný test spolupráce Access <-> terminál.
- **Nový modul `mod_19_TerminalImport` 1.0.0**: načíta `punches_*.csv`, overí pätičku (počet riadkov, SHA-256) a hash reťaz po používateľovi
  (čistý VBA, bez .NET), prevedie kódy terminála na prerušenia a kódy razenia Accessu (tabuľka `TerminalMapaKodov`, predvolené mapovanie siedmich kódov),
  spáruje odchod / príchod za deň, zapíše razenia do `TerminalInbox` (idempotentne) a spracuje ich do `DochadzkaImport` cez `SpracujInbox`.
  Zamestnanec sa hľadá cez `TerminalMapaOsob` alebo zhodou po odstránení / doplnení úvodných núl. Beh nanečisto nič nezapíše.
- **Karta 7 Exporty**: tlačidlá „Importovať súbor z terminála“ a „Samočinný test terminála“ (`mod_UI_Tab_Export` 2.10.0).
- **Samočinný test**: SHA-256 na známych vektoroch, kontrola mapovania a číselníka kódov razenia, beh nanečisto, voliteľne ostrý import testovacích
  zamestnancov 9000001 až 9000099, prepočet mesiaca a zápis `terminal_test_report.txt` a `terminal_test_access_vysledky.csv` (denné výsledky, intervaly, anomálie).
  Testovacie údaje: `testy/terminal/`. Upratanie: `mod_19_TerminalImport.OdstranTestoveData()`.
- **Neoverené v skutočnom Accesse**: celý modul (len lint, krížová kontrola a model algoritmov v Pythone: SHA-256 na 211 vstupoch zhodný s referenčnou
  implementáciou vrátane kontroly pretečenia 32-bitových Long, párovanie a hash reťaz na zlatom súbore kontraktu a na testovacom súbore).
  Pri chybe pošlite `terminal_test_report.txt` a text chyby s názvom procedúry.
- Nekontroluje sa zatiaľ nadväznosť reťaze na predchádzajúci import (posledný hash používateľa) a nespracúvajú sa celodenné udalosti dňa
  (LEAVE / SICK sa vedú ako začiatok prerušenia č. 8 / 11, ktoré sa ukončí podľa pravidla „koniec do konca smeny“).

## Balík 2.9.0
Uzávierka mesiaca (ochrana podpísaných zostáv), verzie fondov a pravidiel „platné od mesiaca“ s históriou, skok na zamestnanca a predvolené hodnoty v editoroch.
- **Uzávierka mesiaca** (`mod_18_Uzavierka`, `mod_UI_Uzavierka`, karta 6 > Uzávierka mesiaca…): postup návrh → tlač → podpis → Uzavrieť. Uzavrieť sa dá od posledného
  dňa mesiaca a len ak sa údaje od vytvorenia zostavy nezmenili (kontrolný kód zostavy musí sedieť s aktuálnym); zapíše sa, kto zostavu potvrdil.
  Uzavretý mesiac zamestnanca sa neprepočítava (aj hromadný prepočet ho preskočí), nedá sa meniť v editore dňa, nemažú sa jeho razenia ani výpočty (čistenie pomocných
  tabuliek), neprepíše ho import z Ordata ani import z modelu a nedá sa zmeniť fondom, pravidlami, úväzkom, kalendárom ani vyradením, ktoré by ho zasiahli.
  Razenia z terminálu do uzavretého mesiaca ostanú v `TerminalInbox` (stav UZAVRETY) a spracujú sa po otvorení. Otvorenie vyžaduje dôvod a zapíše sa do
  `DochadzkaUzavierkaLog`. „Overiť“ porovná uložené hodnoty s kontrolným kódom. Päta zostavy ukazuje NÁVRH alebo MESIAC JE UZAVRETÝ (dátum, kto potvrdil, kód),
  prípadne upozornenie, ak sa údaje po uzavretí zmenili. Ochrana je na úrovni aplikácie; kontrolný kód zmenu mimo aplikácie odhalí, ale nezabráni jej.
- **Editor fondov a pravidiel prerušení** (`mod_UI_Sablony` 1.1.0, `mod_17_FondyPravidla` 1.1.0): zoznam Zamestnanec (skok na fond / šablónu platnú pre neho
  v zvolenom mesiaci; z karty 2 sa editor otvorí na označenom zamestnancovi), zoznam Verzie (história „platné od mesiaca“), tlačidlo Kto používa, zoznam
  Predvoľba + Použiť (pevná 7:30 / 8:00, pružná, voľná, mesačný fond 165:00, dvanásťhodinová zmena; pravidlá: bez kontroly, obed, krátke prerušenie, lekár),
  nový fond z predvoľby, červené upozornenie pred uložením, ak by zmena zasiahla uzavretý mesiac.
- **Platnosť od mesiaca, bez kopírovania**: fond, pravidlá aj priradenie zamestnanca platia od zvoleného mesiaca až do ďalšej verzie. Nekopírujú sa po mesiacoch (ako
  šablóny v Ordata). Úväzok je súčasťou verzie priradenia (`ZamestnanciFondy.UvazokPercent`), takže zmena úväzku od mesiaca nemení minulosť.
- **Karta zamestnanca** (`mod_UI_ZamKarta` 1.1.0): zmena mesiaca zobrazí priradenie platné pre zamestnanca v tom mesiaci vrátane úväzku; uloženie zapíše verziu priradenia.
- **Ochrana pri importe a údržbe**: `mod_02_DBFImport`, `mod_14_ImportModelu`, `mod_06_AdminTools` (čistenie výpočtov), `mod_09_AutoOprava`, `mod_12_TerminalPriprava`
  nemenia uzavreté mesiace.
- **Pomocník 1.2.0**: texty o uzávierke, päte zostavy, verziách a predvoľbách v editoroch.
- Moduly: mod_UI_Core 2.9.0, mod_01_SystemInit 2.9.0, mod_UI_Tab_Vypocet 2.9.0, mod_06_AdminTools 2.6.0, mod_02_DBFImport 2.6.0, modMesaatnaDochadzka 2.7.0,
  mod_05_UI_AttendanceEditor 2.7.0, mod_08_UdalostiDna 1.2.0, mod_09_AutoOprava 1.2.0, mod_12_TerminalPriprava 1.1.0, mod_14_ImportModelu 1.1.0,
  mod_15_Zamestnanci 1.1.0, mod_17_FondyPravidla 1.1.0, mod_UI_Sablony 1.1.0, mod_UI_ZamKarta 1.1.0, mod_UI_Tab_Zamestnanci 1.1.0, mod_UI_Pomocnik 1.2.0,
  mod_UI_PomocnikTexty 1.2.0; nové: mod_18_Uzavierka 1.0.0, mod_UI_Uzavierka 1.0.0.
- **Neoverené v skutočnom Accesse** (len kontrola kódom, lint a simulácia inštalátora): rozloženie okien Uzávierka mesiaca, Pracovné fondy a Pravidlá prerušení, zoznam
  s poľami z funkcií VBA (`Uz_PoleZoznamu`), päta zostavy (`Uz_TextZostavy`), zoznam Zamestnanec (Table/Query) a dotazy volajúce funkcie VBA. Pri chybe pošlite
  inštalačný protokol alebo snímku s názvom modulu, riadkom a textom chyby.

## Balík 2.8.0
Oprava číslovania kariet, nová karta Zamestnanci, individuálne fondy/úväzky/vyradenie a pravidlá prerušení s upozorneniami.
- **Oprava posunu kariet**: karta Active Directory sa pri chýbajúcej doméne nevytvárala, no navigácia mapovala tlačidlá na strany podľa
  pozície – po jej zapnutí sa všetko posunulo a pod „2 AD“ sa zobrazil obsah Kontroly. Teraz majú karty pevné čísla (1 Import, 2 Zamestnanci,
  3 Kontrola, 4 Editor, 5 Prerušenia, 6 Výpočet, 7 Exporty, 8 Admin, 9 Active Directory – voliteľná, len v doméne alebo podľa nastavenia
  `ADKartaZobraz` = auto/1/0). Strana nesie svoj kľúč (Tag) a konzola sa prestaví, keď sa zmení zoznam kariet (`UIKonzolaKarty`).
- **„Invalid use of Null“ v `PomocnikAutoZobraz`**: `TVGet` spracuje neexistujúcu TempVar (Null) a nepoužije `CLng(Null)`.
- **Nová karta 2 Zamestnanci** (`mod_UI_Tab_Zamestnanci`, `mod_UI_ZamKarta`): zoznam pre zvolený mesiac (úväzok, pracovný fond, šablóna prerušení,
  stav), hľadanie, „aj vyradení“, karta zamestnanca (nový / úprava), úväzok v %, vyradenie od dátumu a vrátenie do evidencie,
  hromadné priradenie fondu, pravidiel, kalendára a úväzku vybraným zamestnancom vrátane vytvorenia novej skupiny (kópia fondu a šablóny).
- **Dátový model** (`mod_15_Zamestnanci`): nové stĺpce `Zamestnanci.Vyradeny`, `VyradenyOd`, `UvazokPercent`, `TextDisplej`, `Poznamka`.
  Fond a šablóna prerušení už boli viazané na zamestnanca (`ZamestnanciFondy`, platnosť od mesiaca), no chýbalo UI; `ParametrePreruseni` sa
  importovali, ale nepoužívali. Teraz sa používajú. Vyradení sa vynechajú z výpočtov, zostáv a analýzy; úväzok skracuje denný fond (`mod_08_UdalostiDna`).
- **Editor pracovných fondov** (`mod_UI_Sablony`, `mod_17_FondyPravidla`): typ fondu (1–4), denný/mesačný fond, voliteľne dĺžka podľa dňa v týždni
  (príchod od, odchod do, fond, prestávka). Ukladá sa od zvoleného mesiaca; nový fond vzniká kópiou.
- **Editor pravidiel prerušení**: povolený čas, najdlhšie/najkratšie trvanie, „odpracovať pred začiatkom“ (napr. obed najskôr po 3 h práce
  a v okne 11:00–13:30), voliteľne po dňoch v týždni, možnosť pravidlo vypnúť. Kontrola (`mod_16_PravidlaPreruseni`) pri porušení pridá anomáliu
  so závažnosťou VAROVANIE (v zozname „Na ručné posúdenie“ so značkou „(!)“); výpočet sa nemení. Celú kontrolu vypne `KontrolaPravidielPreruseni` = 0.
- **Menu a objekty**: tlačidlo Menu (Alt+M) ovláda len pás kariet, nové tlačidlo Objekty (Alt+O) ľavý navigačný panel s objektmi. Panel sa pri štarte
  skrýva spoľahlivejšie (`StartupShowDBWindow` + `NavigateTo` + `acCmdWindowHide`); konzola sa po skrytí vždy vráti do popredia.
- **Karta 5 Prerušenia**: tlačidlá „Pracovné fondy…“ a „Pravidlá prerušení…“ (sekcie 2 a 3 sa posunuli nižšie).
- **Pomocník 1.1.0**: texty pre 9 kariet, nová karta Zamestnanci, upozornenia z pravidiel, tlačidlo Objekty.
- Moduly: mod_UI_Core 2.8.0, mod_UI_Spolocne 1.2.0 (okná `Dlg*`), mod_UI_Pomocnik 1.1.0, mod_UI_PomocnikTexty 1.1.0, mod_UI_Tab_ADSync/Admin/Prerusenia 2.8.0,
  mod_UI_Tab_Vypocet 2.7.1, mod_01_SystemInit 2.8.0, mod_00_Common 2.7.0, mod_08_UdalostiDna 1.1.0, mod_09_AutoOprava 1.1.0, modMesaatnaDochadzka 2.6.0;
  nové: mod_15_Zamestnanci, mod_16_PravidlaPreruseni, mod_17_FondyPravidla, mod_UI_Tab_Zamestnanci, mod_UI_ZamKarta, mod_UI_Sablony (všetky 1.0.0).
- **Neoverené v skutočnom Accesse**: rozloženie nových okien, skrývanie navigačného panelu a dotazy volajúce funkcie VBA (`Zam_FondText`) bolo
  overené len kontrolou kódu a simuláciou inštalátora. Pri chybe pošlite modul, riadok a text z okna / protokolu.

## Balík 2.7.0
Opravy rozloženia konzoly, skrytie menu Accessu a kontextové info okná (Pomocník).
- **Navigácia kariet**: pevná hlavička konzoly s tlačidlami kariet 1–8 (Alt+1 … Alt+8), záložky tab-ovládača sú skryté, takže
  navigácia nezmizne ani pri posúvaní dlhej karty (napr. 3. Kontrola & Auto-oprava). Obsah konzoly má zvislý aj vodorovný
  posuvník; stavový riadok je v pevnej päte. Ak Access nepustí hlavičku/pätu formulára, použije sa záložné rozloženie s viditeľnými záložkami.
- **Menu a objekty Accessu**: pás kariet a navigačný panel sa pri štarte skryjú; tlačidlo Menu (Alt+M) ich zobrazí aj skryje,
  nastavenie `UIPriStarteSkryMenu` (karta 8). Vývojársky režim a skúšobný štart inštalátora menu neskrývajú. Pri zobrazení zostavy sa pás kariet zobrazí sám.
- **Pomocník (info okná kariet)**: nový `mod_UI_Pomocnik` + `mod_UI_PomocnikTexty`. Pre každú kartu (a prehľad celého postupu) okno s tabuľkou
  Druh | Čo | Popis (ČO TO JE, KROK, MOŽNOSŤ, TIP, POZOR, ĎALEJ), farebne formátované. Samo sa ukáže, ak činnosť na karte ešte nebola vykonaná
  (prázdna databáza → postup importu z Ordata / zadania osobných čísel; kontrola → ak nie sú opravy; …), nie je zaškrtnuté „Nezobrazovať“
  a v relácii sa pre kartu ešte neukázalo. Vyvolanie: tlačidlo Pomocník / Alt+P. Texty sú v tabuľkách `PomocnikKarty`, `PomocnikTexty`
  (upravený riadok sa neprepíše), stav v `PomocnikStav`.
- **Rozloženie okien**: roztiahnutie obsahu kariet na šírku konzoly, písmo Segoe UI, zmenšenie písma tam, kde by sa text orezal
  (`mod_UI_Spolocne 1.1.0`: `NormalizujFormular`), odstránenie pripojených popiskov polí; názvy stĺpcov v zoznamoch auto-opráv („Os. číslo“, „Typ anomálie“ …).
  Okno úpravy dňa: širšie stĺpce, Esc = Koniec, opravené popisy tlačidiel a klávesové skratky (skryté `[Ins]`/`[Del]` nefungovali). Okno priebehu má popisky polí.
- **Chyby „Invalid use of Null“**: `mod_03_ADSync.PrepocitajHierarchiu` (IIf vyhodnocuje oba argumenty → `CStr(Null)`) a
  `mod_05_UI_AttendanceEditor` (`Ed_PosunZamestnanca`, `Ed_ObnovZoznamZamestnancov` – `ItemData` s Null).
- **Import**: tlačidlá „Tento rok“ a „Minulý mesiac“ majú popisok (aké obdobie nastavia) a zapíšu ho do stavového riadka; tlačidlo „Pridať ako zamestnancov“ je širšie.
  „Minulý mesiac“ nastaví Od aj Do na celý predošlý mesiac (v novembri 2026 = október 2026) – správne.
- **Inštalátor / diagnostika**: skúšobný štart (`InstalacnyTestStartu`) neskrýva menu a nezobrazuje info okná, vždy vygeneruje konzolu nanovo,
  vypíše diagnostiku rozloženia a odlíši chyby z tohto štartu od starších záznamov v logu.
- Moduly: mod_UI_Core 2.7.0, mod_UI_Spolocne 1.1.0, mod_UI_Pomocnik 1.0.0 (nový), mod_UI_PomocnikTexty 1.0.0 (nový), mod_01_SystemInit 2.7.0,
  mod_13_Instalacia 1.0.3, mod_00_Common 2.6.0, mod_05_UI_AttendanceEditor 2.6.0, mod_09_AutoOprava 1.0.2, mod_03_ADSync 2.5.1,
  modMesaatnaDochadzka 2.5.2, mod_UI_Tab_Import/Export/ADSync/Prerusenia/Admin 2.7.0.

## Balík 2.6.5
- **Inštalátor**: hľadá databázy v priečinku inštalátora (rozlíši databázu z inštalátora a staršiu bez verzionovania),
  novú databázu vytvára v tom istom priečinku ako `dochadzka-<verzia>.accdb` a ponúkne predvolený postup
  (N = nová, I = nová + import, K = kópia + aktualizácia, A = aktualizácia na mieste) – stačí potvrdiť Enterom.
- **mod_UI_Spolocne 1.0.0 (nový)** – výber mesiaca rozbaľovacím zoznamom (dá sa písať aj názov mesiaca), zadávanie osobných
  čísel textom s automatickým rozpoznaním oddeľovača a rozsahov (1001-1010).
- **mod_02_DBFImport 2.5.1** – import už neignoruje obdobie z karty Import (čítal ho zo starého formulára sprievodcu
  a pýtal sa cez InputBox); nový filter osobných čísel pre import zamestnancov aj razení.
- **mod_UI_Tab_Import 2.6.1** – obdobie od–do zo zoznamu mesiacov + rýchle voľby (Tento rok, Minulý mesiac), pole Osobné čísla,
  tlačidlo „Pridať ako zamestnancov“, potvrdenie volieb pred importom, zapamätanie posledného obdobia.
- **mod_UI_Tab_Vypocet 2.6.0** – výber mesiaca zo zoznamu (+ tlačidlá < >), zadanie osobných čísel textom, priebeh v stavovom riadku.
- **mod_UI_Tab_Export 2.5.1, mod_UI_Tab_Konsolidacia 2.5.1, mod_05_UI_AttendanceEditor 2.5.1, mod_09_AutoOprava 1.0.1** – výber mesiaca zo zoznamu;
  export: osobné čísla s ľubovoľným oddeľovačom, vlastný dialóg priečinka (už neprepisuje cestu k DBF).
- **mod_14_ImportModelu 1.0.1** – opakovaný import zo staršej databázy sa „zacyklil“: doplňovanie do neprázdnej tabuľky porovnávalo
  kľúče cez Nz(), čo vylúčilo index (pri 60 000 razeniach miliardy porovnaní). Teraz sa porovnáva priamo (s indexom), v stavovom
  riadku je vidieť priebeh a pri opakovanom importe toho istého súboru sa zobrazí upozornenie.
- **mod_00_Common 2.5.1** – správy z logu sa zobrazujú v stavovom riadku konzoly; dialógy DBF čítajú cestu z konzoly.
- **mod_13_Instalacia 1.0.2** – `NastavVerziuBalika` (inštalátor zapisuje verziu balíka do databázy).
- **mod_UI_Core 2.6.1** – verzia UI 2.6.1 (konzola sa pri štarte prestaví s novými ovládacími prvkami).

## Balík 2.6.4
- **mod_13_Instalacia 1.0.1** – `InstalacnyTestStartu()` a `PoslednyChybyLog(n)` (diagnostika štartu aplikácie).
- Inštalátor: po vytvorení makra AutoExec sa jeho obsah znovu načíta (SaveAsText) a overí, že volá `AutoExecStart()` (inak sa skúsi iný formát makra); potom sa skúšobne spustí `AutoExecStart()` a do protokolu sa vypíšu posledné chyby z `LogImportu`.

## Balík 2.6.3
- **mod_10_Konfiguracia 1.0.1** – oprava chyby „Syntax error“: premenná `mOd` je v VBA nerozlíšiteľná od operátora `Mod` (premenované na `lOdMin`/`lDoMin`).

## Balík 2.6.2
- **modMesaatnaDochadzka 2.5.1** – oprava chyby kompilácie „Variable not defined“ (deklarácia `mDicNazvy` bola až za prvou procedúrou, presunutá na začiatok modulu).
- Inštalátor: spoľahlivá detekcia chyby kompilácie (príkaz Ladenie > Kompilovať projekt v editore VBA; po chybe inštalácia zastaví a nechá Access otvorený).

## Balík 2.6.1
- Inštalátor: oprava volania `Application.Run` z PowerShellu (argumenty sa odovzdávajú cez `[ref]`; chyba „Argument: '2' should be a PSReference“ po kompilácii). Moduly VBA sa nezmenili.
- Pri neúspechu inštalátor vypíše, ako pokračovať (zmazať rozpracovanú databázu alebo spustiť znova nad ňou).

## Balík 2.6.0
Prvý balík s inštalátorom a verzionovanými modulmi. Zahŕňa revíziu 2.5.0 (auto-oprava pípnutí, konfigurácia, import CSV/AD,
príprava terminálu) a:

- **Inštalátor** `Instaluj-Dochadzku.ps1` (+ `Instaluj.cmd`), manifest s SHA-256, selektívna aktualizácia modulov, záloha DB aj modulov.
- **mod_13_Instalacia 1.0.0** – inštalačná inicializácia, evidencia verzií (`VerzieModulov`).
- **mod_14_ImportModelu 1.0.0** – import dát zo staršej verzie databázy (nedeštruktívne dopĺňanie, jedna transakcia).
- **mod_01_SystemInit 2.6.0** – `AutoExecStart` vždy dorovná štruktúru; tabuľky so starou štruktúrou sa už nemažú, ale premenúvajú na `old_<čas>_<názov>`.
- **mod_UI_Core 2.6.0** – verzia UI 2.6.0 (konzola sa pri štarte prestaví).
- **mod_UI_Tab_Import 2.6.0** – tlačidlo „Importovať dáta zo staršej verzie databázy“.
- Zrušené moduly: `modExportLovableConfig`, `mod_UI_Tab_AutoOprava`.

### Pravidlo verzií
Zmena obsahu modulu ⇒ vyššia `'@Verzia X.Y.Z` (inak `tools/zostav_balik.py` zostavenie odmietne).
