# Náhradný kanál na skúšky prenosu dávok

Napodobňuje cestu, ktorou budú neskôr chodiť dávky medzi aplikáciou a HR Accessom (O365, e-mail alebo iná). **Len na skúšky s vymyslenými údajmi**: dávky zatiaľ nie sú zašifrované. Na srv1 sa skript odmietne spustiť.

- Človek pracuje len s priečinkami `odoslat` a `prijate`, osobitne pre stranu HR a stranu aplikácie. Kanál o obsahu nič nevie.
- Spojenie otvára vždy Windows, na dev-linuxe je len uzavretý SFTP účet `dochs-kanal`: bez hesla, bez príkazového riadka, vidí len svoj priečinok.
- Strana aplikácie je tiež vo Windows, lebo dávku skladá a rozkladá prehliadač správcu, nie server.

| Súbor | Kde |
|---|---|
| `priprav-kanal.sh` | dev-linux, cez sudo: založenie, platnosť prístupu, stav, zrušenie |
| `Kanal.ps1` | Windows: prenos a napodobnenie porúch; návod je na začiatku súboru |
| `test-kanal.sh` | CI: skutočný sshd a skutočný `Kanal.ps1` (v PowerShelli 7 na Linuxe, nie vo Windows) |

Odoslaný súbor sa u odosielateľa zmaže (sú v ňom osobné čísla, zo strany HR aj dni PN). Stratenú dávku nahradí ďalšia.
