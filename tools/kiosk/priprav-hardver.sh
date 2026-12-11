#!/usr/bin/env bash
# Kiosk, fáza F1: balíky a nastavenia hardvéru po čistej inštalácii Ubuntu Server 24.04.
#
#   sudo bash priprav-hardver.sh
#   sudo ELO_MATICA="a b c d e f" bash priprav-hardver.sh   # aj kalibrácia dotyku
#
# Čo mení:
#   balíky iw, pcscd, pcsc-tools, libinput-tools, cage; snap chromium
#   /etc/udev/rules.d/99-usb-bez-setrenia.rules  USB zariadenia sa neuspávajú
#   /etc/udev/rules.d/99-elo-touch.rules         len ak je zadaná ELO_MATICA
# Nemení sieť, Wi-Fi heslá, SSH ani BIOS (tie sa nastavujú ručne).
set -euo pipefail

if [ "$(id -u)" != "0" ]; then
  echo "Spustite cez sudo: sudo bash $0" >&2
  exit 1
fi

# Matica patrí konkrétnemu monitoru a kusu; zmerá sa testom dotyku. Prázdna = súbor sa nemení.
ELO_MATICA="${ELO_MATICA:-}"
cislo='-?[0-9]+(\.[0-9]+)?'
if [ -n "$ELO_MATICA" ] && ! [[ "$ELO_MATICA" =~ ^$cislo( $cislo){5}$ ]]; then
  echo "ELO_MATICA musí byť šesť čísel oddelených medzerou." >&2
  exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y iw pcscd pcsc-tools libinput-tools cage
snap install chromium

install -d -m 755 /etc/udev/rules.d
cat >/etc/udev/rules.d/99-usb-bez-setrenia.rules <<'KONIEC'
ACTION=="add", SUBSYSTEM=="usb", TEST=="power/control", ATTR{power/control}="on"
KONIEC

if [ -n "$ELO_MATICA" ]; then
  printf 'ACTION!="remove", SUBSYSTEM=="input", ATTRS{idVendor}=="04e7", ATTRS{idProduct}=="0022", ENV{LIBINPUT_CALIBRATION_MATRIX}="%s"\n' \
    "$ELO_MATICA" >/etc/udev/rules.d/99-elo-touch.rules
fi

udevadm control --reload
udevadm trigger --action=add --subsystem-match=usb
udevadm trigger --action=add --subsystem-match=input
echo "Hotovo. Po reštarte skontrolujte: grep . /sys/bus/usb/devices/*/power/control"
