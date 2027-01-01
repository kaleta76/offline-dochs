# Kanál na prenos dávok

`Kanal.ps1` prenáša dávky medzi aplikáciou a HR Accessom, ručne alebo z Plánovača úloh. Má dve cesty:
- **`sftp`** cez dev-linux: trvalý kanál pre agenta a skúšky, **len s vymyslenými údajmi**. Na vlastnom serveri sa skript odmietne spustiť.
- **`priecinok`** cez spoločný priečinok, napríklad OneDrive synchronizovaný do Windows. Prepustí len zašifrované dávky `.dochsx`.

Plán prenáša len súbory. Prijatie dávky v Accesse a v aplikácii ostáva na človeku.

- V aplikácii (Chrome alebo Edge vo Windows) vyberte v Správe, Prenos s HR, priečinok strany aplikácie. Tlačidlo „Vybaviť prenos s HR“ potom prijme všetko z `prijate` a uloží dávku do `odoslat`. Zmenu nastavení výpočtu a novú databázu HR vždy potvrdzuje správca.
- Človek pracuje len s priečinkami `odoslat` a `prijate`, osobitne pre stranu HR a stranu aplikácie. Kanál o obsahu nič nevie.
- Spojenie otvára vždy Windows, na dev-linuxe je len uzavretý SFTP účet `dochs-kanal`: bez hesla, bez príkazového riadka, vidí len svoj priečinok.
- Strana aplikácie je tiež vo Windows, lebo dávku skladá a rozkladá prehliadač správcu, nie server.

| Súbor | Kde |
|---|---|
| `priprav-kanal.sh` | dev-linux, cez sudo: založenie, platnosť prístupu, stav, zrušenie |
| `Kanal.ps1` | Windows: prenos a napodobnenie porúch; návod je na začiatku súboru |
| `test-kanal.sh` | CI: skutočný sshd a skutočný `Kanal.ps1` (v PowerShelli 7 na Linuxe, nie vo Windows) |

Odoslaný súbor sa u odosielateľa zmaže (sú v ňom osobné čísla, zo strany HR aj dni PN). Stratenú dávku nahradí ďalšia.
