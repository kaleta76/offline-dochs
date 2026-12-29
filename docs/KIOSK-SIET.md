# Sieť kiosku: kábel, LTE modem a Wi-Fi

| Miesto | Pripojenie |
|---|---|
| hlavná budova | ethernetový kábel |
| druhá budova | LTE USB modem (Alcatel IK40) |
| údržba | USB Wi-Fi adaptér, len kým sa na kiosku pracuje |

Kábel a modem majú prednosť pred Wi-Fi. Bez siete kiosk prijíma razenia ďalej a odošle ich po obnovení spojenia.

## Kontrola siete

```
sudo bash tools/kiosk/instaluj-siet.sh
```

Každú minútu sleduje, či má kiosk spojenie. Kým ide, server overuje každých 5 minút. Pri výpadku v 2. minúte znova nahodí zapojené rozhrania, v 4. resetuje LTE modem cez USB, v 7. reštartuje sieťovú službu a potom reset opakuje každých 15 minút. Keď internet ide a nejde len server, na sieť nesiaha. Počítač nikdy nereštartuje.

Záznam: `journalctl -t lab-kiosk-siet`. Odstránenie: `--odinstaluj`.

## Čo skript neopraví

**Modem, ktorý počítač na USB nevidí.** V zázname je „LTE modem počítač na USB nevidí“. Kontrola: `lsusb` má ukázať `1bbb:0195`. Pomôže iný port, zasunutie na doraz alebo priame pripojenie bez predlžovačky. Na kiosku1 sa to stalo 29. 12. 2026, po presunutí do iného portu modem fungoval.

## LTE modem v netplane

`/etc/netplan/90-lte.yaml`. `optional: true` znamená len to, že štart na modem nečaká; po zasunutí sa nahodí sám.

```yaml
network:
  version: 2
  ethernets:
    lte:
      match:
        driver: rndis_host
      dhcp4: true
      dhcp4-overrides:
        route-metric: 100
      optional: true
```

## Skúška po inštalácii

1. `systemctl list-timers lab-kiosk-siet.timer` ukáže ďalšie spustenie.
2. Štart len s LTE: do dvoch minút zmizne pruh „Server je nedostupný“.
3. Za behu vytiahnuť modem, počkať na pruh, zasunúť späť: spojenie sa obnoví samo.
