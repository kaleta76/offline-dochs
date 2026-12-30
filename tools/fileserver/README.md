# Priečinok na súborovom serveri pre klienta v Accesse

| Skript | Kto a kde |
|---|---|
| `Nastav-Priecinok-Dochadzky.ps1` | správca priamo na serveri s Windows: priečinky, práva, zdieľanie. Bez `-Vykonaj` len ukáže, čo by urobil |
| `Skus-Prava-Dochadzky.ps1` | zamestnanec a potom HR (`-SomHR`), každý pod svojím účtom na svojom počítači |

Práva vychádzajú z `access/klient/README.md` a zo skúšky v doméne 24. 11. 2026. Skupiny zamestnancov a HR musí vytvoriť správca domény, skripty účty ani skupiny nemenia. Na NAS so Sambou (TrueNAS) treba práva nastaviť inak.
