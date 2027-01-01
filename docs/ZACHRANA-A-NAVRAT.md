# Záchrana: návrat k bezpečnému stavu

Čo robiť, ak po zásahu (Lovable, pull request, migrácia) aplikácia prestane fungovať. Kód a databáza sa vracajú zvlášť.

Kapitoly „Bezpečný bod“, „Kód“ a „Databáza (Lovable Cloud)“ sú pre Lovable a rok 2026 do novembra. Bezpečný bod z 3. 11. je starší než kiosk a dnešná databáza; na vlastnom serveri ho nepoužívajte.

## Vlastný server

1. **Aplikácia po nasadení nefunguje, databáza sa nemenila:** nasaďte predošlý commit tým istým postupom (`tools/server/aplikacia/README.md`). Číslo commitu pred nasadením si vždy zapíšte.
2. **Nefunguje po migrácii:** spustite jej `docs/migracie/00XX_spat_zachranny.sql`, potom nasaďte kód spred migrácie. Čo návrat zmaže, je v hlavičke skriptu.
3. **Poškodená databáza alebo server:** obnova zo zálohy `tools/server/zaloha-db.sh`. **Celá obnova ešte nebola vyskúšaná**; pred ostrou prevádzkou ju treba urobiť na prázdnom stroji a postup sem dopísať. V zálohe databázy nie je `aplikacia.env` ani kľúč PIN-ov kiosku; bez kľúča sa neodošlú PIN-y zadané bez siete.
4. **Po obnove staršej zálohy** chýbajú razenia prijaté po nej, kiosk ich už nemá. Zamestnanci ich doplnia žiadosťou o opravu. Server znova použije čísla razení, preto do HR exportujte celý mesiac, nie „od čísla“.

Či denná záloha beží, ukáže `bash zaloha-db-cron.sh stav` (kód 1 = posledná zlyhala alebo je staršia ako 36 hodín). Samo sa to neohlási, treba to pozerať.

## Databáza HR (Access)

Od HR 2.36.0 si databáza robí zálohu sama (karta 8, Záloha databázy): raz denne a pred uzávierkou, do priečinka, ktorý smie čítať len HR a správca. Obnova bola v skutočnom Accesse vyskúšaná 31. 12. 2026.

1. Všetci v HR zatvoria Access. Poškodený súbor nemažte, len ho premenujte.
2. Najnovšiu dobrú kópiu `dochadzka_RRRRMMDD-HHMMSS_….accdb` skopírujte na pôvodné miesto pod pôvodný názov. Priamo v zálohe nepracujte. Access na to upozorní, len ak je priečinok záloh dôveryhodný; inak ukáže anglické „active content … is blocked“. Vtedy súbor zatvorte a otvorte až skopírovaný na pôvodnom mieste.
3. Otvorte databázu. Razenia z klienta prijaté po zálohe v nej chýbajú: súbory vráťte z `spracovane\RRRR-MM` do `prijem` a prevezmite ich znova. Tie, ktoré v databáze sú, sa nezdvoja; ostatné môžu byť neoverené a HR ich potvrdí.
4. Ručné opravy, uzávierky a príkazy po zálohe treba zadať znova.
5. Pri prenose dávkami Access pri ďalšej dávke zistí obnovu a vypýta si nové číslovanie. V aplikácii potom potvrďte nové označenie HR a vytvorte novú dávku.

## Bezpečný bod

Commit **`8f1d9487d09b4aecffae04ce0c284641935f9412`** (zlúčenie PR #10, 3. 11. 2026) je stav, v ktorom prešlo CI a boli zlúčené zneplatnenie razení, overenie zariadení aj príprava vydaní.
História sa neprepisuje (pravidlo v `AGENTS.md`), takže tento commit v repozitári ostáva a dá sa k nemu kedykoľvek vrátiť.

## Kód (GitHub, Lovable)

1. Na GitHube pozri **Commits** na `main`: ktorý commit zmenu spôsobil, ktoré súbory sa zmenili a či je CI zelené. Najcitlivejšie sú `contract/`, `access/`, `.github/`, `AGENTS.md`, `drizzle/` a `supabase/`.
2. Vráť ho **novým commitom**, nikdy nie prepisovaním histórie (žiadny force push):
   ```
   git checkout -b navrat main
   git revert <commit>                      # zruší jeden commit
   git checkout 8f1d9487 -- cesta/k/suboru  # alebo obnoví súbor z bezpečného bodu
   git commit -m "Návrat ..." && git push -u origin navrat
   ```
   Potom pull request a zlúčenie. Rovnako to vie urobiť Claude.
3. Lovable zmenu prevezme z `main` sám. Do ostrej aplikácie sa dostane až po **Publish**.

Kód vrátiš tak, aby sedel s databázou. Kód po PR #6 stĺpce `voided_at` a `void_request_id` vyžaduje, takže bez migrácie 0006 by sa mesiac nenačítal.

## Databáza (Lovable Cloud)

Návrat kódu databázu **nevráti**: spustená migrácia ostáva. Ak je chyba v databáze, najprv skús opravu dopredu (nová migrácia, ktorú napíše Claude a spustí Lovable).

### Migrácia 0006 späť

Skript [`migracie/0006_spat_zachranny.sql`](migracie/0006_spat_zachranny.sql) vráti databázu do stavu pred migráciou 0006:

- zruší funkcie `request_punch_void` a `decide_punch_void`,
- vráti pôvodné pravidlo vkladania „punches own insert“ (z migrácie 0002),
- zmaže tabuľku `punch_void_requests` a stĺpce `punches.voided_at`, `punches.void_request_id`.

Čo to znamená: razenia aj ich hash reťaz ostanú, ale **stratíš informáciu, ktoré razenia boli zneplatnené**, a tie sa začnú znova počítať do dochádzky. Ak máš zneplatnenia, ktoré chceš zachovať, najprv si ich vyexportuj.
Kód od PR #6 stĺpce vyžaduje, takže po skripte treba kód vrátiť pred zneplatnenie razení (commit `890992d`, zlúčenie PR #5). Stratia sa tým aj zmeny z PR #6 až #10 v terminále. Preto je to krajné riešenie.

Spustenie v Lovable chate: „Spusti migráciu zo súboru docs/migracie/0006_spat_zachranny.sql presne tak, ako je, nič nemeň.“ (približne 1 kredit).

**Overené:** skript prešiel na lokálnom PostgreSQL 16 so zjednodušenými kópiami pomocných funkcií: po ňom zmizli stĺpce, tabuľka aj obe funkcie, text pravidla vkladania je rovnaký ako pred migráciou 0006, razenia a záznamy `audit_log` ostali, zamestnanec môže razenie vložiť a druhé spustenie nič nezmení.
**Neoverené:** beh na ostrej databáze Lovable Cloud.

### Migrácia 0007 späť

Skript [`migracie/0007_spat_zachranny.sql`](migracie/0007_spat_zachranny.sql) zruší funkcie `set_organization_test`, `test_organization_summary`, `purge_organization` a `delete_test_organization`, vráti pôvodnú funkciu `guard_last_admin` a zmaže stĺpec `organizations.is_test`. Údaje organizácií sa nemenia. **Už zrušené testovacie organizácie sa týmto neobnovia**, vráti ich len záloha ([`ZALOHA-DATABAZY.md`](ZALOHA-DATABAZY.md)).
Kód od PR s touto migráciou volá funkcie len z obrazovky Správa → Testovacia organizácia a stĺpec `is_test` číta nepovinne, preto sa po skripte ostatné obrazovky nezmenia. Spustenie: SQL editor v Lovable Cloud, alebo v chate *„Spusti migráciu zo súboru docs/migracie/0007_spat_zachranny.sql presne tak, ako je, nič nemeň.“*

Skript [`migracie/0018_spat_zachranny.sql`](migracie/0018_spat_zachranny.sql) vráti funkciu `purge_organization` do znenia z migrácie 0007 (záznam o zrušení organizácie s účtom správcu v `actor`). Nič iné nemení, záznamy v audite ostávajú. Skript je opakovateľný.
**Overené:** na lokálnom PostgreSQL 16 (spustený dvakrát, po ňom platí pôvodná ochrana posledného správcu). **Neoverené:** beh na ostrej databáze Lovable Cloud.

### Migrácia 0021 späť

Skript [`migracie/0021_spat_zachranny.sql`](migracie/0021_spat_zachranny.sql) vráti funkciu `org_transfer.drift_cols()` do znenia z migrácie 0016 (kontrola zmien od exportu znova sleduje aj `devices.pairing_code` a `pairing_expires_at`). Dôsledok je len zbytočné upozornenie „zariadenia: zmenil sa obsah“, keď čakajúce zariadenie vymení párovací kód; údaje sa nestratia. Opakovateľný; rozpracovaný prenos treba zrušiť a export zopakovať. **Neoverené** na ostrej databáze Lovable Cloud (sandbox PostgreSQL 16: stav funkcie ako po 0016).

### Migrácia 0016 späť

Skript [`migracie/0016_spat_zachranny.sql`](migracie/0016_spat_zachranny.sql) zruší spúšťače `a_punches_transfer_lock` (zámok razení pri prenose) a `a_organizations_transfer_guard` (ochrana pred predčasným zrušením), funkcie `org_export_begin`, `org_export_page`, `org_export_finish`, `org_transfer_status`, `org_transfer_cancel`, `org_transfer_confirm_and_delete` a schému `org_transfer` s históriou prenosov (ak v nej nie je súkromný balík 0015, vtedy schéma ostane). Údaje organizácií ani razenia sa nemenia. Skript **nevracia** označenie „testovacia organizácia“, ktoré nastavil prenos (vráťte ho tlačidlom v karte Servis alebo `set_organization_test(false)`). Aplikácia na týchto funkciách zatiaľ nezávisí. Spustenie: SQL editor v Lovable Cloud. Skript je opakovateľný. Popis prenosu: [`PRENOS-ORGANIZACIE.md`](PRENOS-ORGANIZACIE.md).

Skript [`migracie/0020_spat_zachranny.sql`](migracie/0020_spat_zachranny.sql) vráti oznamy do znenia z migrácie 0019: funkcie `late_punches_import`, `punch_move_notice`, `org_transfer_set_destination`, `org_transfer_get_destination` a spúšťač `transfers_move_notice` dostanú znenie z 0019, `delete_test_organization` sa vráti do znenia z 0007 (len názov), zmažú sa funkcie `org_transfer_set_notice`, `org_transfer.put_announced`, `org_transfer.valid_message`, oznamy `ended` a správy v `org_transfer.move_notices` (stĺpec sa zruší, `transfer_id` je znova povinný). Neskoré razenia už zapísané s predponou `neskoré: ` v `device` ostávajú (sú to bežné neoverené razenia). Spúšťa sa **pred** `0019_spat`. Aplikácia po návrate funguje ďalej (pole správy sa neukáže, oznam „zrušená“ nevzniká). Overené v sandboxe PostgreSQL 16 (stav funkcií a tabuliek ako po 0019, aj opakovane), neoverené na ostrej databáze.

Skript [`migracie/0019_spat_zachranny.sql`](migracie/0019_spat_zachranny.sql) zruší oznam o presťahovaní a príjem neskorých razení: funkcie `punch_move_notice`, `org_transfer_set_destination`, `org_transfer_get_destination`, `late_punches_import`, spúšťač `transfers_move_notice` a tabuľku `org_transfer.move_notices`. Už nahraté razenia (bežné neoverené razenia v hash reťazi) ani audit nemaže; 0016 a 0017 ostávajú. Spúšťa sa pred `0017_spat` a `0016_spat`. Overené v sandboxe PostgreSQL 16 (stav funkcií, tabuliek a spúšťačov ako pred migráciou, aj opakovane), neoverené na ostrej databáze.

Skript [`migracie/0017_spat_zachranny.sql`](migracie/0017_spat_zachranny.sql) zruší import organizácie tlačidlom: funkcie `org_import_status`, `org_import_begin`, `org_import_chunk`, `org_import_check`, `org_import_commit`, `org_import_cancel`, odkladacie tabuľky `org_transfer.import_rows` a `org_transfer.imports` (rozpracované importy a história) a pomocné funkcie importu. Už importované organizácie ani audit nemaže; export (0016) ostáva. Ak vraciate aj 0016, spustite najprv tento skript. Karta importu potom len oznámi, že funkcia v databáze chýba. Skript je opakovateľný.
**Overené:** na lokálnom PostgreSQL 16 (stav funkcií, spúšťačov a počtov riadkov je po skripte rovnaký ako pred migráciou, aj opakovane a s nainštalovaným balíkom 0015). **Neoverené:** beh na ostrej databáze Lovable Cloud.

### Zálohy databázy

Lovable Cloud robí denné zálohy databázy (približne 14 dní) a ponúka Export celej databázy. Postup, overenie stiahnutého súboru a poistka pred ručným zásahom: [`ZALOHA-DATABAZY.md`](ZALOHA-DATABAZY.md). Kým sú v databáze len testovacie údaje, strata nie je riziko. Pred zapísaním reálnych osobných čísel treba u Lovable overiť, kde sa zálohy ukladajú a kto k nim má prístup.
