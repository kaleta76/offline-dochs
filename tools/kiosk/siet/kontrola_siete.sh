#!/usr/bin/env bash
# Kontrola siete kiosku (kábel, LTE USB modem alebo Wi-Fi). Spúšťa ju časovač lab-kiosk-siet.timer každú minútu, inštaluje instaluj-siet.sh.
#
# Kým spojenie ide, overuje server len každých 5 minút (šetrí dáta SIM). Pri výpadku overuje každú minútu a postupne:
#   2. minúta   znova nahodí zapojené rozhrania (nová adresa a cesta)
#   4. minúta   resetuje LTE modem cez USB (aj modem, ktorý sa neprepol do sieťového režimu)
#   7. minúta   reštartuje systemd-networkd
#   potom       každých 15 minút zopakuje reset modemu a nahodenie rozhraní
# Ak internet ide a nejde len server dochádzky, na sieť nesiaha. Počítač ani kiosk nikdy nereštartuje, razenia sa ukladajú ďalej.
# Zariadenie, ktoré počítač na USB vôbec nevidí, nahodiť nevie; zapíše to do záznamu: journalctl -t lab-kiosk-siet
set -u
KOREN="${LAB_KIOSK_KOREN:-}"   # len pre skúšky
STAV="$KOREN/run/lab-kiosk-siet"
SYS="$KOREN/sys"
OVERENIE_S=300
mkdir -p "$STAV"

zapis() { logger -t lab-kiosk-siet -- "$*"; }
cislo() { local v; v=$(cat "$STAV/$1" 2>/dev/null); [[ "$v" =~ ^[0-9]+$ ]] && echo "$v" || echo 0; }
teraz() { cut -d. -f1 "$KOREN/proc/uptime"; }   # nie hodiny: tie sa po štarte bez siete môžu posunúť

SERVER=$(sed -n 's#^KIOSK_URL=\(https://[A-Za-z0-9._:-]*\)/kiosk/*$#\1#p' "$KOREN/etc/default/lab-kiosk" 2>/dev/null | tail -1)
[ -n "$SERVER" ] || { zapis "chýba platná KIOSK_URL, kontrola sa nerobí"; exit 0; }

ma_cestu() { [ -n "$(ip -4 route show default)" ]; }
server_ide() { ma_cestu && [ "$(curl -s -m 15 -o /dev/null -w '%{http_code}' "$SERVER/_zdravie")" = 200 ]; }
internet_ide() { ma_cestu && curl -s -m 10 -o /dev/null https://1.1.1.1/; }

# Fyzické sieťové rozhrania okrem Wi-Fi (tú si drží wpa_supplicant)
rozhrania() { local r; for r in "$SYS"/class/net/*; do [ -e "$r/device" ] && [ ! -e "$r/wireless" ] && basename "$r"; done; }

# USB priečinky LTE modemov: podľa ovládača siete alebo výrobcu (Alcatel/TCL 1bbb, aj keď sa hlási len ako disk)
modemy() {
  local d i
  for d in "$SYS"/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] && [ -f "$d/authorized" ] || continue
    if [ "$(cat "$d/idVendor")" = 1bbb ]; then echo "$d"; continue; fi
    for i in "$d"/*:*; do
      case "$(basename "$(readlink "$i/driver" 2>/dev/null)")" in rndis_host | cdc_ether | cdc_ncm | cdc_mbim | qmi_wwan) echo "$d"; break ;; esac
    done
  done
}

nahod_rozhrania() {
  local r pocet=0
  for r in $(rozhrania); do
    ip link set "$r" up 2>/dev/null
    [ "$(cat "$SYS/class/net/$r/carrier" 2>/dev/null)" = 1 ] || continue
    networkctl reconfigure "$r" 2>/dev/null && pocet=$((pocet + 1)) && zapis "nahadzujem rozhranie $r"
  done
  [ "$pocet" -gt 0 ] || zapis "žiadne zapojené rozhranie: skontrolujte kábel alebo LTE modem"
}

resetuj_modemy() {
  local d nasiel=0
  for d in $(modemy); do
    nasiel=1
    zapis "resetujem LTE modem $(basename "$d")"
    echo 0 >"$d/authorized"; sleep "${LAB_KIOSK_PAUZA:-3}"; echo 1 >"$d/authorized"
  done
  [ "$nasiel" = 1 ] || zapis "LTE modem počítač na USB nevidí (port, kontakt alebo napájanie)"
}

T=$(teraz)
CHYBY=$(cislo chyby)
if [ "$CHYBY" = 0 ] && ma_cestu && [ -e "$STAV/overene" ] && [ $((T - $(cislo overene))) -lt "$OVERENIE_S" ]; then exit 0; fi

if server_ide; then
  [ "$CHYBY" = 0 ] || zapis "spojenie obnovené cez $(ip -4 route show default | head -1 | sed -n 's/.* dev \([^ ]*\).*/\1/p')"
  echo 0 >"$STAV/chyby"; echo "$T" >"$STAV/overene"
  exit 0
fi
CHYBY=$((CHYBY + 1))
echo "$CHYBY" >"$STAV/chyby"

if internet_ide; then
  if getent hosts "$(sed 's#https://##; s#:.*##' <<<"$SERVER")" >/dev/null; then
    [ "$CHYBY" = 1 ] && zapis "internet ide, server dochádzky neodpovedá; na sieť nesiaham"
    echo 1 >"$STAV/chyby"   # keby potom vypadla aj sieť, postup začne od začiatku
  elif [ $((CHYBY % 5)) = 2 ]; then
    zapis "internet ide, ale nefunguje preklad mien (DNS); reštartujem systemd-resolved"
    systemctl restart systemd-resolved
  fi
  exit 0
fi

[ "$CHYBY" = 1 ] && zapis "kiosk nemá spojenie do internetu"
case "$CHYBY" in
  2) nahod_rozhrania ;;
  4) resetuj_modemy ;;
  7) zapis "reštartujem systemd-networkd"; systemctl restart systemd-networkd ;;
  *) if [ "$CHYBY" -gt 7 ] && [ $((CHYBY % 15)) = 0 ]; then resetuj_modemy
     elif [ "$CHYBY" -gt 7 ] && [ $((CHYBY % 15)) = 2 ]; then nahod_rozhrania; fi ;;
esac
exit 0
