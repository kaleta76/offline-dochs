# Priečinok na súborovom serveri pre klienta v Accesse

| Skript | Kto a kde |
|---|---|
| `Nastav-Priecinok-Dochadzky.ps1` | správca priamo na serveri s Windows: priečinky, práva, zdieľanie. Bez `-Vykonaj` len ukáže, čo by urobil |
| `Nastav-Moj-Mesiac.ps1` | správca na serveri, keď HR v Accesse nastaví priečinok a prevezme razenia: každému zamestnancovi vlastný podpriečinok v `mesiac`, ktorý číta len on a HR. Znova pri novom zamestnancovi alebo zmene prihlasovacieho mena |
| `Skus-Prava-Dochadzky.ps1` | zamestnanec a potom HR (`-SomHR`), každý pod svojím účtom na svojom počítači. S `-Mesiac` a `-CudzieCislo` overí, že zamestnanec číta svoj prehľad a cudzí nie |

Práva vychádzajú z `access/klient/README.md` a zo skúšky v doméne 24. 11. 2026. Skupiny zamestnancov a HR musí vytvoriť správca domény, skripty účty ani skupiny nemenia. Na NAS so Sambou (TrueNAS) treba práva nastaviť inak.
