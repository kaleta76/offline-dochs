# Servis kiosku na mieste

Ako kiosk obnoviť, keď pri ňom stojíte a nie ste na domácej Wi-Fi. Čakajúce razenia ani spárovanie sa pri žiadnom z krokov nestratia.

| Situácia | Čo spraviť |
|---|---|
| Obrazovka reaguje | podržať nadpis **Dochádzka** 5 sekúnd, zadať servisný PIN, vybrať Načítať znova, Reštartovať okno alebo Reštartovať počítač |
| Obrazovka nereaguje | krátko stlačiť vypínač, počkať na vypnutie, zapnúť; kiosk sa spustí sám |
| Treba sa dostať dovnútra | SSH cez hotspot telefónu, ktorý má kiosk uložený ako ďalšiu Wi-Fi |

Servisná obrazovka ukáže aj počet čakajúcich razení, či odpovedá server, siete a adresy kiosku, zosúladenie času a voľný disk. Bez siete funguje tiež.

## Inštalácia

```
sudo bash tools/kiosk/instaluj-servis.sh
```

Skript sa spýta na servisný PIN (6 až 12 číslic). Zmena: `--novy-pin`. Odstránenie: `--odinstaluj`.

- PIN je iný než PIN zamestnanca alebo správcu a platí len pre tento kiosk. Uloží sa len jeho odtlačok, čitateľný pre správcu počítača.
- Po 5 chybách sa zadávanie na 15 minút zamkne, reštart zámok nezruší. Zabudnutý PIN sa mení cez SSH.
- Zrušiť spárovanie sa odtiaľto nedá, robí sa v Správe.
- Vypínač a USB porty majú byť v zamknutej skrini.

## Skúška

1. Krátky dotyk nadpisu nič nespraví, 5 sekúnd otvorí zadanie PIN-u.
2. Zlý PIN: „Nesprávny servisný PIN“. Po piatom zamknutie, aj po reštarte.
3. Reštartovať okno aj počítač: kiosk nabehne sám a je spárovaný.
4. Bez siete: razenie kartou, reštart počítača, potom pripojiť; razenie sa odošle práve raz.

Záznam: `sudo journalctl -u lab-kiosk-servis -e` (PIN sa nezapisuje).

## Sieť podľa budovy

| Miesto | Bežná prevádzka | Údržba |
|---|---|---|
| hlavná budova | ethernetový kábel | zasunúť USB Wi-Fi adaptér a zapnúť hotspot telefónu |
| druhá budova | LTE USB modem | rovnako |

- Musí to byť **ten istý adaptér**, na ktorom sa Wi-Fi nastavila (meno rozhrania obsahuje jeho adresu). Pripojí sa sám do pol minúty, reštart netreba (`tools/kiosk/instaluj-wifi-hotplug.sh`).
- Hotspot musí byť v pásme 2,4 GHz a WPA2. Kiosk ho má v netplane ako ďalšiu sieť popri domácej.
- Adresu kiosku ukáže servisná obrazovka v riadku Siete. Potom `ssh spravca@ADRESA` z notebooku na tom istom hotspote.
- SSH má byť povolené len na Wi-Fi rozhraní a len kľúčom, nikdy na kábli ani na modeme. Po údržbe adaptér vytiahnuť.
