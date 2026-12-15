#!/usr/bin/env bash
# Kiosk: Wi-Fi USB adaptér zasunutý (alebo znova zasunutý) po štarte sa sám pripojí, bez reštartu kiosku.
#
#   sudo bash instaluj-wifi-hotplug.sh               # nainštaluje pravidlo udev, pomocný skript a službu
#   sudo bash instaluj-wifi-hotplug.sh --odinstaluj  # všetko tri súbory odstráni
#
# Prečo: netplan vytvorí pre Wi-Fi rozhranie službu netplan-wpa-<rozhranie> (wpa_supplicant), ktorá potrebuje zariadenie adaptéra
# (Requires= a After= na sys-subsystem-net-devices-<rozhranie>.device) a nemá Restart=. Keď adaptér pri štarte chýba, štart služby
# zlyhá („Job … failed with result 'dependency'“) a po neskoršom zasunutí ju nič nespustí; Wi-Fi nenabehne až do reštartu.
# To isté hrozí, ak adaptér za chodu vypadne a znova sa objaví.
#
# Čo mení (tri nové súbory, nič iné):
#   /etc/udev/rules.d/90-lab-wifi-hotplug.rules   pri pridaní rozhrania wl* (udev, ACTION=add) spustí službu lab-wifi-hotplug
#   /etc/systemd/system/lab-wifi-hotplug.service  jednorazová služba (oneshot), spúšťa ju len udev, nie je zapnutá pri štarte
#   /usr/local/sbin/lab-wifi-hotplug              pomocný skript: nájde netplan-wpa-<rozhranie>.service, ktorých rozhranie
#                                                 existuje, a reštartuje ich (len v bežnej prevádzke; na štarte to rieši netplan)
# Nemení: netplan a heslo Wi-Fi (/etc/netplan/*), sieť, aktuálne spojenie (nič sa teraz nereštartuje), SSH, firewall, kiosk ani
#         čítačku, účty a heslá.
# Pozor: pri pridaní akéhokoľvek Wi-Fi rozhrania sa reštartujú všetky netplanové Wi-Fi služby (krátke prerušenie Wi-Fi); na kiosku
#        je jeden adaptér. Záznam: sudo journalctl -u lab-wifi-hotplug -e
# Návrat do stavu pred inštaláciou: sudo bash instaluj-wifi-hotplug.sh --odinstaluj
set -euo pipefail

# Len pre skúšky (test-instaluj-wifi-hotplug.sh): cesty pod predponou, bez systemctl a udevadm a bez kontroly root.
KOREN="${LAB_WIFI_KOREN:-}"
PRAVIDLO="$KOREN/etc/udev/rules.d/90-lab-wifi-hotplug.rules"
UNIT="$KOREN/etc/systemd/system/lab-wifi-hotplug.service"
POMOCNY="$KOREN/usr/local/sbin/lab-wifi-hotplug"

chyba() { echo "CHYBA: $*" >&2; exit 1; }
nacitaj() {
  if [ -n "${LAB_WIFI_BEZ_SYSTEMCTL:-}" ]; then return 0; fi
  systemctl daemon-reload
  udevadm control --reload
}

ODINSTALUJ=0
while [ $# -gt 0 ]; do
  case "$1" in
    --odinstaluj) ODINSTALUJ=1; shift ;;
    *) chyba "neznámy argument: $1" ;;
  esac
done

if [ -z "$KOREN" ] && [ "$(id -u)" != "0" ]; then
  echo "Spustite cez sudo: sudo bash $0" >&2
  exit 1
fi

if [ "$ODINSTALUJ" = 1 ]; then
  rm -f "$PRAVIDLO" "$UNIT" "$POMOCNY"
  nacitaj
  echo "Pravidlo, služba a pomocný skript sú odstránené. Wi-Fi nastavenie sa nemenilo."
  exit 0
fi

if [ -z "${LAB_WIFI_BEZ_SYSTEMCTL:-}" ]; then
  command -v udevadm >/dev/null || chyba "chýba udevadm."
  command -v systemctl >/dev/null || chyba "chýba systemctl."
fi

install -d -m 755 "$(dirname "$PRAVIDLO")" "$(dirname "$UNIT")" "$(dirname "$POMOCNY")"

cat >"$PRAVIDLO" <<'KONIEC'
# Nainštalované skriptom tools/kiosk/instaluj-wifi-hotplug.sh. Pri pridaní Wi-Fi rozhrania spustí pomocnú službu.
# Meno rozhrania sa tu nepoužíva: pri pridaní má ešte názov od jadra (wlan0), kým ho udev nepremenuje na wlx<MAC>.
ACTION=="add", SUBSYSTEM=="net", KERNEL=="wl*", TAG+="systemd", ENV{SYSTEMD_WANTS}+="lab-wifi-hotplug.service"
KONIEC
chmod 644 "$PRAVIDLO"

cat >"$UNIT" <<'KONIEC'
[Unit]
Description=Po zasunutí Wi-Fi adaptéra znova spustí netplanovú službu wpa_supplicant
After=systemd-networkd.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/lab-wifi-hotplug
KONIEC
chmod 644 "$UNIT"

cat >"$POMOCNY" <<'KONIEC'
#!/bin/sh
# Nainštalované skriptom tools/kiosk/instaluj-wifi-hotplug.sh (spúšťa ho služba lab-wifi-hotplug, tú udev pri pridaní wl* rozhrania).
# Nájde služby netplan-wpa-<rozhranie>.service, ktorých rozhranie už existuje, a reštartuje ich. Reštart (nie len štart) je tu
# zámerne: ak služba po vypadnutí adaptéra ostala „active“, držala by už neplatné rozhranie.
# Na štarte systému nerobí nič: vtedy službu spúšťa netplan sám a pri chýbajúcom adaptéri na neho čaká. Nerobí nič ani pri vypínaní.
set -u
JEDNOTKY="${LAB_WIFI_JEDNOTKY:-/run/systemd/system}"
SIET="${LAB_WIFI_SIET:-/sys/class/net}"
SYSTEMCTL="${LAB_WIFI_SYSTEMCTL:-systemctl}"
CAKAJ="${LAB_WIFI_CAKAJ:-10}"

# Beží len v bežnej prevádzke (running, degraded). Pri štarte (starting, initializing) službu spúšťa netplan sám, pri vypínaní
# (stopping) alebo v záchrannom režime (maintenance) by reštart nemal zmysel.
stav=$("$SYSTEMCTL" is-system-running 2>/dev/null || true)
case "$stav" in
  running|degraded) ;;
  *) echo "Stav systému je '$stav': nič nerobím (pri štarte spúšťa Wi-Fi službu netplan)."; exit 0 ;;
esac

n=0
hotovo=0
while :; do
  for f in "$JEDNOTKY"/netplan-wpa-*.service; do
    [ -e "$f" ] || continue
    jm=${f##*/}
    rozhranie=${jm#netplan-wpa-}
    rozhranie=${rozhranie%.service}
    case "$rozhranie" in ''|*[!A-Za-z0-9._:-]*) continue ;; esac
    [ -e "$SIET/$rozhranie" ] || continue
    echo "Rozhranie $rozhranie existuje: reštartujem $jm."
    if "$SYSTEMCTL" restart "$jm"; then echo "$jm: reštart prebehol."; else echo "$jm: reštart zlyhal." >&2; fi
    hotovo=1
  done
  [ "$hotovo" = 1 ] && break
  [ "$n" -ge "$CAKAJ" ] && break
  n=$((n + 1))
  sleep 1
done
[ "$hotovo" = 1 ] || echo "Nenašla sa netplanová Wi-Fi služba s existujúcim rozhraním (čakané $n s): nič nerobím."
exit 0
KONIEC
chmod 755 "$POMOCNY"

nacitaj
echo "Hotovo. Pravidlo udev, služba lab-wifi-hotplug a pomocný skript sú nainštalované; nič sa teraz nereštartovalo."
echo "Skúška bez reštartu: vytiahnite Wi-Fi adaptér, zasuňte ho a do 20 s skontrolujte: networkctl list --no-pager"
echo "Záznam: sudo journalctl -u lab-wifi-hotplug -e    Návrat: sudo bash $0 --odinstaluj"
