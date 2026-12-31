# Aktualizácie kiosku a spotreba dát

Ubuntu a Chromium (snap) sa predvolene aktualizujú samy, Chromium má stovky MB. Na mobilných dátach preto kiosk aktualizuje správca, keď sa to hodí (napr. cez Wi-Fi). Skript: `tools/kiosk/aktualizacie.sh`.

| Príkaz | Čo urobí |
|---|---|
| `sudo bash tools/kiosk/aktualizacie.sh --stav` | režim, posledná aktualizácia, prenesené dáta od štartu a priemer za deň; nič nemení |
| `… --riadene` | vypne automatické sťahovanie |
| `… --aktualizuj` | stiahne Ubuntu (kiosk zatiaľ beží, výpadok siete zopakuje), zastaví kiosk, nainštaluje, aktualizuje Chromium, kiosk spustí a vypíše spotrebu |
| `… --automaticke` | návrat k automatickým aktualizáciám |

- **V riadenom režime nechodia ani bezpečnostné opravy.** `--aktualizuj` spustite aspoň raz za mesiac; `--stav` po 35 dňoch upozorní.
- Kiosk počas inštalácie neprijíma razenia, preto ju robte mimo príchodov a odchodov. Neodoslané razenia ostávajú v kiosku.
- Výpadok SSH aktualizáciu nepreruší. Záznam je v `/var/log/lab-kiosk-aktualizacia.log`.
- Na kiosku1 repozitár neaktualizujte cez `git pull` (skrátená kópia), ale: `git fetch origin main && git checkout --detach FETCH_HEAD`.
- Reštart počítača skript len odporučí (`sudo reboot`). Potom skontrolujte kartu, razenie a zvuk.
- Prenesené dáta zahŕňajú všetky sieťové karty, teda aj Wi-Fi a SSH. Po odpojení USB Wi-Fi karty počítadlo začína od nuly, preto je údaj od štartu len spodná hranica. Spotrebu SIM ukáže presne len operátor alebo modem.
