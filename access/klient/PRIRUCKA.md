# Dochádzka – razenie (príručka pre zamestnanca)

Razíte v programe **Dochádzka** (odkaz na ploche). Otvorí sa okno; stačí kliknúť na tlačidlo.

## Ako razím

- **Príchod** pri príchode do práce.
- **Odchod** pri odchode z práce. Odchod počas dňa sa berie ako obed alebo ako odchod z práce (text pod tlačidlom Odchod hovorí ako).
- **Tlačidlá prerušení** (Lekár, Služobne a ďalšie) kliknite, keď odchádzate na prerušenie. Po návrate kliknite **Návrat do práce** (to isté tlačidlo ako Príchod). Po tlačidle Nadčas okno píše „Nadčas od …“ a tlačidlo ostáva Príchod.
- **Inak než v starom systéme:** prerušenie má len jedno tlačidlo na začiatok (napríklad Obed), nie „Obed odchod“ a „Obed príchod“. Po návrate vždy **Návrat do práce**. Keď omylom kliknete znova na Obed, program sa opýta, či ste sa vrátili. **Áno** zapíše návrat, **Nie** nezapíše nič.
- Po kliknutí sa tlačidlá na 5 sekúnd zablokujú, aby sa razenie nezapísalo dvakrát.
- Ak program ukáže otázku („Rovnaké razenie ste zapísali pred chvíľou“ alebo „V tomto klientovi dnes nemáte zapísaný príchod“), odpovedzte **Áno**, len ak chcete razenie naozaj zapísať.

## Čo vidím v okne

- Hore vaše osobné číslo a stav dňa („V práci od 07:31“, „Mimo práce od 15:36“, „Prerušenie: Lekár od 13:15“).
- „**Dnes**“: vaše razenia z dnešného dňa (najnovšie hore) a pri každom, či je **odoslané**, alebo **čaká na odoslanie**.
- „**Môj mesiac**“: prehľad po dňoch, ktorý pripravuje HR (odpracované, saldo, koľko ešte zostáva odpracovať). Dnešok v ňom ešte nie je. Dni označené `!` treba doriešiť s HR.
- Dolu „Čaká na odoslanie: N“.

## Čo znamená „čaká na odoslanie“

Razenie je **zapísané** na vašom počítači a nestratí sa. Odošle sa samo, keď bude dostupný server (skúša sa každú minútu a pri ďalšom spustení programu). Nemusíte ho raziť znova. Ak ste zatvárali program s čakajúcimi razeniami, program na to upozorní.

## Čo robiť pri chybe

| Správa | Čo urobiť |
|---|---|
| „Osobné číslo sa nepodarilo zistiť z AD. Napíšte HR.“ | Razenie je vypnuté; napíšte HR. |
| „Hodiny počítača nie sú v časovom pásme Bratislava, razenie sa nezapísalo.“ | Opravte dátum, čas a časové pásmo v nastaveniach Windows (alebo požiadajte IT) a razte znova. |
| „Razenie sa NEZAPÍSALO: nedá sa zapísať na disk počítača …“ | Nič sa nezapísalo; napíšte IT a medzitým dajte HR vedieť čas príchodu/odchodu. |
| „Problém s právami na odoslanie, obráťte sa na HR.“ (červený pruh) | Razenia sú v počítači v bezpečí, ale neodchádzajú; napíšte HR. |
| „Razenie čaká už N dni, HR ho nemusí prijať.“ (žltý pruh) | Server je dlho nedostupný; ozvite sa HR, aby razenie potvrdili. |
| „Klient už beží“ | Program už máte otvorený (pozrite panel úloh). |

Ak ste zabudli raziť alebo ste sa pomýlili, razenie neopravujte opakovaným klikaním: oznámte to HR, ktorá dochádzku upraví.

## Ukončenie

Program zatvorte tlačidlom **Koniec**. Pred zatvorením sa ešte raz pokúsi odoslať čakajúce razenia.
