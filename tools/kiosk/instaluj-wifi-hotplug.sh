#!/usr/bin/env bash
# Kiosk: Wi-Fi USB adaptér zasunutý po štarte (alebo po výpadku) sa sám pripojí, bez reštartu kiosku.
#
#   sudo bash instaluj-wifi-hotplug.sh               # pre každú netplanovú Wi-Fi službu pridá upravenú kópiu v /etc
#   sudo bash instaluj-wifi-hotplug.sh --odinstaluj  # kópie odstráni (aj súbory z predošlých verzií skriptu, ak tam sú)
#
# Prečo: netplan vytvorí pre Wi-Fi rozhranie službu /run/systemd/system/netplan-wpa-<rozhranie>.service (wpa_supplicant), ktorá má
# Requires= na zariadenie adaptéra (sys-subsystem-net-devices-<rozhranie>.device) a nemá Restart=. Keď adaptér pri štarte chýba,
# systemd naňho čaká 90 s a potom štart služby zlyhá („Job … failed with result 'dependency'“, overené na kiosku1 15. 12. 2026);
# po neskoršom zasunutí ju nič nespustí a Wi-Fi nenabehne až do reštartu. Dva skôr skúšané spôsoby sa na kiosku1 neosvedčili:
# pravidlo udev (SYSTEMD_WANTS sa pri skutočnom zasunutí nenastavilo) a drop-in s prázdnym Requires= (systemd takú väzbu cez
# drop-in neodstráni, `systemctl show -p Requires` ju naďalej ukazoval).
#
# Čo mení: pre každú službu /run/systemd/system/netplan-wpa-<rozhranie>.service vytvorí jej upravenú kópiu
#   /etc/systemd/system/netplan-wpa-<rozhranie>.service
# (adresár /etc má pri hľadaní jednotiek prednosť pred /run, takže kópia vygenerovanú službu nahradí). Kópia sa od originálu líši
# presne tromi vecami: chýba riadok `Requires=sys-subsystem-net-devices-<rozhranie>.device` (služba sa spustí vždy a nečaká na
# adaptér; štart kiosku sa tým nezdrží o 90 s), v sekcii [Service] pribudne `Restart=always` a `RestartSec=10` (keď wpa_supplicant
# skončí, lebo adaptér chýba alebo vypadol, spustí sa po 10 s znova, kým sa adaptér neobjaví) a na začiatku je komentár so značkou
# tohto skriptu. Ostatné riadky (ExecStart s cestou ku konfigurácii v /run/netplan, After=, Before=, Wants=) sú rovnaké.
# Pri chýbajúcom adaptéri tak v zázname pribudne každých 10 s niekoľko riadkov s chybou wpa_supplicant.
# Ak by wpa_supplicant pri štarte s adaptérom predbehol vytvorenie rozhrania, Wi-Fi sa pripojí najneskôr o 10 s neskôr.
# Skript odmietne prácu (nič nezmení), ak má vygenerovaná služba iný tvar, ako sa očakáva (chýba riadok Requires= na zariadenie,
# chýba [Service] alebo už obsahuje Restart=), alebo ak už v /etc existuje vlastná služba toho istého mena bez našej značky.
# Nemení: netplan a heslo Wi-Fi (/etc/netplan/*), vygenerované súbory v /run, sieť ani aktuálne spojenie (služba sa teraz
#         nereštartuje; kópia platí od ďalšieho štartu služby, teda od ďalšieho štartu kiosku), SSH, firewall, kiosk ani čítačku,
#         účty a heslá.
# Pozn.: kópia je viazaná na meno rozhrania (wlx<MAC adaptéra>) a na tvar služby z čias inštalácie. Po zmene Wi-Fi v netplane
#        (iný adaptér, iná sieť v inom rozhraní) a reštarte spustite skript znova. Záznam: sudo journalctl -u netplan-wpa-<rozhranie> -e
# Návrat do stavu pred inštaláciou: sudo bash instaluj-wifi-hotplug.sh --odinstaluj
set -euo pipefail

# Len pre skúšky (test-instaluj-wifi-hotplug.sh): cesty pod predponou, bez systemctl a udevadm a bez kontroly root.
KOREN="${LAB_WIFI_KOREN:-}"
JEDNOTKY="$KOREN/run/systemd/system"
ETC="$KOREN/etc/systemd/system"
ZNACKA="# Upravená kópia netplanovej služby: tools/kiosk/instaluj-wifi-hotplug.sh"
# Súbory z predošlých verzií skriptu; pri inštalácii a odinštalovaní sa odstránia.
STARY_DROPIN="90-lab-restart.conf"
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
  local adr
  for adr in "$ETC"/netplan-wpa-*.service.d; do
    [ -d "$adr" ] || continue
    rm -f "$adr/$STARY_DROPIN"
    rmdir "$adr" 2>/dev/null || true
  done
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
# upravená kópia služby $1 (názov) na štandardný výstup; vráti nenulu a nič nevypíše, ak má služba neočakávaný tvar
uprav_sluzbu() {
  local jm="$1" f rozhranie req
  f="$JEDNOTKY/$jm"
  rozhranie=${jm#netplan-wpa-}; rozhranie=${rozhranie%.service}
  req="Requires=sys-subsystem-net-devices-${rozhranie}.device"
  [ "$(grep -c -x -F -- "$req" "$f" || true)" = 1 ] || return 1
  [ "$(grep -c -x -F -- '[Service]' "$f" || true)" = 1 ] || return 1
  if grep -q '^Restart' "$f"; then return 1; fi
  echo "$ZNACKA"
  echo "# Originál: /run/systemd/system/$jm (vygenerovaný netplanom pri štarte). Odstránený je riadok $req"
  echo "# (bez adaptéra pri štarte by štart služby zlyhal), pridané sú Restart=always a RestartSec=10. Návrat: --odinstaluj."
  awk -v req="$req" '
    $0 == req { next }
    { print }
    $0 == "[Service]" { print "Restart=always"; print "RestartSec=10" }
  ' "$f"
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
  for f in "$ETC"/netplan-wpa-*.service; do
    [ -f "$f" ] || continue
    if grep -q -x -F -- "$ZNACKA" "$f"; then rm -f "$f"; fi
  done
  odstran_stare
  nacitaj
  echo "Upravené kópie netplanových Wi-Fi služieb sú odstránené (platí vygenerovaná služba od ďalšieho štartu). Wi-Fi nastavenie sa nemenilo."
  exit 0
fi

if [ -z "${LAB_WIFI_BEZ_SYSTEMCTL:-}" ]; then
  command -v systemctl >/dev/null || chyba "chýba systemctl."
fi
command -v awk >/dev/null || chyba "chýba awk."

mapfile -t SLUZBY < <(zoznam_sluzieb)
[ "${#SLUZBY[@]}" -gt 0 ] || chyba "nenašla sa netplanová Wi-Fi služba (netplan-wpa-*.service v /run/systemd/system): Wi-Fi nie je v netplane nastavené alebo sa ešte nevygenerovalo. Nič som nezmenil."

# najprv skontrolovať všetko, potom zapisovať: pri chybe sa nezmení nič
NOVE=()
for jm in "${SLUZBY[@]}"; do
  if [ -e "$ETC/$jm" ] && ! grep -q -x -F -- "$ZNACKA" "$ETC/$jm"; then
    chyba "v $ETC už existuje vlastná služba $jm (bez značky tohto skriptu); neprepisujem. Nič som nezmenil."
  fi
  obsah=$(uprav_sluzbu "$jm") || chyba "vygenerovaná služba $jm má iný tvar, ako skript očakáva (chýba riadok Requires= na zariadenie adaptéra alebo [Service], alebo už obsahuje Restart=). Nič som nezmenil."
  NOVE+=("$obsah")
done

install -d -m 755 "$ETC"
i=0
for jm in "${SLUZBY[@]}"; do
  tmp="$ETC/.$jm.nove"
  printf '%s\n' "${NOVE[$i]}" >"$tmp"
  chmod 644 "$tmp"
  mv -f "$tmp" "$ETC/$jm"
  i=$((i + 1))
done

odstran_stare
nacitaj
echo "Hotovo. Upravená kópia je pridaná pre: ${SLUZBY[*]}"
echo "Platí od ďalšieho štartu služby (reštart kiosku); teraz sa nič nereštartovalo."
echo "Skúška: kiosk bez adaptéra naštartovať, po minúte adaptér zasunúť a do 20 s skontrolovať: networkctl list --no-pager"
echo "Návrat: sudo bash $0 --odinstaluj"
