#!/usr/bin/env bash
# Kiosk: Wi-Fi USB adaptér zasunutý po štarte (alebo po výpadku) sa sám pripojí, bez reštartu kiosku.
#
#   sudo bash instaluj-wifi-hotplug.sh               # pre každú netplanovú Wi-Fi službu pridá úpravu (drop-in)
#   sudo bash instaluj-wifi-hotplug.sh --odinstaluj  # úpravy odstráni (aj súbory z prvej verzie skriptu, ak tam sú)
#
# Prečo: netplan vytvorí pre Wi-Fi rozhranie službu netplan-wpa-<rozhranie> (wpa_supplicant), ktorá má Requires= na zariadenie
# adaptéra (sys-subsystem-net-devices-<rozhranie>.device) a nemá Restart=. Keď adaptér pri štarte chýba, štart služby zlyhá
# („Job … failed with result 'dependency'“, overené na kiosku1 15. 12. 2026) a po neskoršom zasunutí ju nič nespustí; Wi-Fi nenabehne
# až do reštartu. Riešenie cez pravidlo udev (SYSTEMD_WANTS) sa na kiosku1 neosvedčilo: udev ho pri skutočnom zasunutí nenastavil.
#
# Čo mení: pre každú službu /run/systemd/system/netplan-wpa-<rozhranie>.service (vznikla z netplanu pri štarte) jeden nový súbor
#   /etc/systemd/system/netplan-wpa-<rozhranie>.service.d/90-lab-restart.conf
# s tromi riadkami: `Requires=` (vynuluje väzbu na zariadenie adaptéra: služba sa spustí vždy), `Restart=always` a `RestartSec=10`
# (keď wpa_supplicant skončí, lebo adaptér chýba alebo vypadol, služba sa po 10 s sama spustí znova, kým sa adaptér neobjaví).
# Pri chýbajúcom adaptéri tak v zázname pribudne každých 10 s niekoľko riadkov s chybou wpa_supplicant; štart systému už na adaptér
# nečaká 90 s (kiosk sa tým nezdrží). Ak by wpa_supplicant pri štarte predbehol vytvorenie rozhrania adaptéra, Wi-Fi sa pripojí
# najneskôr o 10 s neskôr.
# Nemení: netplan a heslo Wi-Fi (/etc/netplan/*), vygenerované súbory v /run, sieť ani aktuálne spojenie (služba sa teraz
#         nereštartuje; úprava platí od ďalšieho štartu služby, teda od ďalšieho štartu kiosku alebo vypadnutia wpa_supplicant),
#         SSH, firewall, kiosk ani čítačku, účty a heslá.
# Pozn.: úprava je viazaná na meno rozhrania (wlx<MAC adaptéra>). Po výmene adaptéra za iný a novej konfigurácii Wi-Fi v netplane
#        a reštarte spustite skript znova. Záznam: sudo journalctl -u netplan-wpa-<rozhranie> -e
# Návrat do stavu pred inštaláciou: sudo bash instaluj-wifi-hotplug.sh --odinstaluj
set -euo pipefail

# Len pre skúšky (test-instaluj-wifi-hotplug.sh): cesty pod predponou, bez systemctl a udevadm a bez kontroly root.
KOREN="${LAB_WIFI_KOREN:-}"
JEDNOTKY="$KOREN/run/systemd/system"
ETC="$KOREN/etc/systemd/system"
SUBOR="90-lab-restart.conf"
# Súbory z prvej verzie skriptu (pravidlo udev, ktoré sa neosvedčilo); pri inštalácii a odinštalovaní sa odstránia.
STARE_PRAVIDLO="$KOREN/etc/udev/rules.d/90-lab-wifi-hotplug.rules"
STARA_SLUZBA="$KOREN/etc/systemd/system/lab-wifi-hotplug.service"
STARY_POMOCNY="$KOREN/usr/local/sbin/lab-wifi-hotplug"
STARE_PRAVIDLO_BOLO=0

chyba() { echo "CHYBA: $*" >&2; exit 1; }
nacitaj() {
  if [ -n "${LAB_WIFI_BEZ_SYSTEMCTL:-}" ]; then return 0; fi
  systemctl daemon-reload
  if [ "$STARE_PRAVIDLO_BOLO" = 1 ]; then udevadm control --reload; fi
}
odstran_stare() {
  if [ -e "$STARE_PRAVIDLO" ]; then STARE_PRAVIDLO_BOLO=1; fi
  rm -f "$STARE_PRAVIDLO" "$STARA_SLUZBA" "$STARY_POMOCNY"
}
# názvy netplanových Wi-Fi služieb, ktoré existujú v $JEDNOTKY a majú bezpečný tvar mena rozhrania
zoznam_sluzieb() {
  local f jm
  for f in "$JEDNOTKY"/netplan-wpa-*.service; do
    [ -e "$f" ] || continue
    jm=${f##*/}
    [[ "$jm" =~ ^netplan-wpa-[A-Za-z0-9._:-]+\.service$ ]] || continue
    echo "$jm"
  done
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
  for adr in "$ETC"/netplan-wpa-*.service.d; do
    [ -d "$adr" ] || continue
    rm -f "$adr/$SUBOR"
    rmdir "$adr" 2>/dev/null || true
  done
  odstran_stare
  nacitaj
  echo "Úpravy netplanových Wi-Fi služieb sú odstránené (platia od ďalšieho štartu služby). Wi-Fi nastavenie sa nemenilo."
  exit 0
fi

if [ -z "${LAB_WIFI_BEZ_SYSTEMCTL:-}" ]; then
  command -v systemctl >/dev/null || chyba "chýba systemctl."
fi

mapfile -t SLUZBY < <(zoznam_sluzieb)
[ "${#SLUZBY[@]}" -gt 0 ] || chyba "nenašla sa netplanová Wi-Fi služba (netplan-wpa-*.service v /run/systemd/system): Wi-Fi nie je v netplane nastavené alebo sa ešte nevygenerovalo. Nič som nezmenil."

for jm in "${SLUZBY[@]}"; do
  adr="$ETC/$jm.d"
  install -d -m 755 "$adr"
  cat >"$adr/$SUBOR" <<'KONIEC'
# Nainštalované skriptom tools/kiosk/instaluj-wifi-hotplug.sh.
# Netplan viaže službu na zariadenie adaptéra (Requires=): bez adaptéra pri štarte jej štart zlyhá a nič ju už nespustí.
# Prázdne Requires= túto väzbu zruší, Restart= zabezpečí, že sa služba po chybe (adaptér chýba alebo vypadol) sama spustí znova.
[Unit]
Requires=

[Service]
Restart=always
RestartSec=10
KONIEC
  chmod 644 "$adr/$SUBOR"
done

odstran_stare
nacitaj
echo "Hotovo. Úprava je pridaná pre: ${SLUZBY[*]}"
echo "Platí od ďalšieho štartu služby (reštart kiosku); teraz sa nič nereštartovalo."
echo "Skúška: kiosk bez adaptéra naštartovať, po minúte adaptér zasunúť a do 20 s skontrolovať: networkctl list --no-pager"
echo "Návrat: sudo bash $0 --odinstaluj"
