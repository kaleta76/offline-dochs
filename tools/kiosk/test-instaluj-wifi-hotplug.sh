#!/usr/bin/env bash
# Skúška instaluj-wifi-hotplug.sh bez root a bez systemd: všetko ide do dočasného priečinka (LAB_WIFI_KOREN),
# systemctl ani udevadm sa nevolajú. Skutočné správanie systemd (zrušené Requires=, Restart=) sa tu neskúša, to sa overuje na kiosku.
# Použitie: bash tools/kiosk/test-instaluj-wifi-hotplug.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SKRIPT="$HERE/instaluj-wifi-hotplug.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export LAB_WIFI_KOREN="$T/koren" LAB_WIFI_BEZ_SYSTEMCTL=1
K="$LAB_WIFI_KOREN"
JED="$K/run/systemd/system"
ETC="$K/etc/systemd/system"
DROP="$ETC/netplan-wpa-wlx001f1f3bdc34.service.d/90-lab-restart.conf"
zle=0
ok() { echo "OK: $1"; }
zlyhalo() { echo "ZLYHALO: $1"; zle=1; }
spusti() { bash "$SKRIPT" "$@" >"$T/out.txt" 2>&1; }
vypis_stromu() { (cd "$K" 2>/dev/null && find . -mindepth 1 | LC_ALL=C sort) || true; }

# 1. neznámy argument sa odmietne a nič sa nezapíše
mkdir -p "$K"
if spusti --neznamy; then zlyhalo "prešiel neznámy argument"; else [ -z "$(vypis_stromu)" ] && ok "neznámy argument sa odmietne" || zlyhalo "neznámy argument niečo zapísal"; fi

# 2. bez netplanovej Wi-Fi služby sa skript odmietne a nič nezmení
if spusti; then zlyhalo "bez netplanovej služby prešlo"; else grep -q "nenašla sa netplanová Wi-Fi služba" "$T/out.txt" && [ -z "$(vypis_stromu)" ] && ok "bez netplanovej služby sa odmietne a nič nezapíše" || zlyhalo "bez služby: zlá správa alebo zápis: $(cat "$T/out.txt")"; fi
# podivné názvy sa nepovažujú za službu
mkdir -p "$JED"
: >"$JED/netplan-wpa-x;touch.service"; : >"$JED/netplan-wpa-\$(id).service"; : >"$JED/netplan-wpa-.service"; : >"$JED/netplan-wpa-a b.service"; : >"$JED/ina-sluzba.service"
if spusti; then zlyhalo "podivné názvy prešli ako služba"; else [ ! -d "$ETC" ] && ok "podivné názvy a cudzie služby sa preskočia" || zlyhalo "podivné názvy niečo zapísali"; fi
rm -f "$JED"/*

# 3. inštalácia pre jednu službu
printf '[Unit]\nRequires=sys-subsystem-net-devices-wlx001f1f3bdc34.device\n\n[Service]\nExecStart=/sbin/wpa_supplicant -c /run/netplan/wpa-wlx001f1f3bdc34.conf -iwlx001f1f3bdc34\n' >"$JED/netplan-wpa-wlx001f1f3bdc34.service"
povodna=$(sha256sum "$JED/netplan-wpa-wlx001f1f3bdc34.service")
if spusti; then ok "inštalácia prešla"; else zlyhalo "inštalácia zlyhala: $(cat "$T/out.txt")"; fi
[ -f "$DROP" ] && ok "súbor úpravy je v /etc/systemd/system/<služba>.d/" || zlyhalo "chýba $DROP"
[ "$(stat -c %a "$DROP")" = 644 ] && ok "práva súboru 644" || zlyhalo "práva súboru"
obsah=$(grep -v '^#' "$DROP" | grep -v '^$')
[ "$(printf '%s' "$obsah" | tr '\n' '|')" = '[Unit]|Requires=|[Service]|Restart=always|RestartSec=10' ] && ok "obsah: prázdne Requires=, Restart=always, RestartSec=10" || zlyhalo "obsah úpravy: $obsah"
grep -q '^\[Install\]' "$DROP" && zlyhalo "úprava nemá obsahovať [Install]" || ok "úprava nemá [Install]"
[ "$(sha256sum "$JED/netplan-wpa-wlx001f1f3bdc34.service")" = "$povodna" ] && ok "vygenerovaná netplanová služba v /run sa nezmenila" || zlyhalo "skript zmenil súbor v /run"
[ ! -e "$K/etc/netplan" ] && ok "skript nesiaha na /etc/netplan" || zlyhalo "vznikol /etc/netplan"
grep -q "wlx001f1f3bdc34" "$T/out.txt" && ok "výpis menuje službu, pre ktorú úprava platí" || zlyhalo "výpis nemenuje službu"
grep -q "sa nič nereštartovalo" "$T/out.txt" && ok "výpis hovorí, že sa nič nereštartovalo" || zlyhalo "výpis o reštarte"

# 4. opakovaná inštalácia je bez zmeny
a=$(vypis_stromu; sha256sum "$DROP")
spusti && b=$(vypis_stromu; sha256sum "$DROP") && [ "$a" = "$b" ] && ok "opakovaná inštalácia nič nemení" || zlyhalo "opakovaná inštalácia"

# 5. dve rozhrania: úprava pre obe
: >"$JED/netplan-wpa-wlan1.service"
spusti; [ -f "$ETC/netplan-wpa-wlan1.service.d/90-lab-restart.conf" ] && [ -f "$DROP" ] && ok "dve rozhrania: úprava pre obe" || zlyhalo "dve rozhrania"
rm -rf "$JED/netplan-wpa-wlan1.service" "$ETC/netplan-wpa-wlan1.service.d"

# 6. súbory z prvej verzie (pravidlo udev) sa pri inštalácii odstránia
mkdir -p "$K/etc/udev/rules.d" "$K/usr/local/sbin"
: >"$K/etc/udev/rules.d/90-lab-wifi-hotplug.rules"; : >"$ETC/lab-wifi-hotplug.service"; : >"$K/usr/local/sbin/lab-wifi-hotplug"
: >"$K/etc/udev/rules.d/inde.rules"; : >"$K/usr/local/sbin/ina-vec"
spusti
if [ ! -e "$K/etc/udev/rules.d/90-lab-wifi-hotplug.rules" ] && [ ! -e "$ETC/lab-wifi-hotplug.service" ] && [ ! -e "$K/usr/local/sbin/lab-wifi-hotplug" ]; then ok "inštalácia odstráni tri súbory z prvej verzie"; else zlyhalo "súbory z prvej verzie ostali"; fi
[ -e "$K/etc/udev/rules.d/inde.rules" ] && [ -e "$K/usr/local/sbin/ina-vec" ] && ok "cudzie súbory v rovnakých priečinkoch ostanú" || zlyhalo "zmazali sa cudzie súbory"

# 7. odinštalovanie odstráni len naše úpravy
: >"$ETC/netplan-wpa-wlx001f1f3bdc34.service.d/vlastna.conf"
spusti --odinstaluj
[ ! -e "$DROP" ] && [ -e "$ETC/netplan-wpa-wlx001f1f3bdc34.service.d/vlastna.conf" ] && ok "odinštalovanie zmaže našu úpravu a ponechá cudziu v tom istom priečinku" || zlyhalo "odinštalovanie s cudzou úpravou"
rm -f "$ETC/netplan-wpa-wlx001f1f3bdc34.service.d/vlastna.conf"
spusti; spusti --odinstaluj
[ ! -d "$ETC/netplan-wpa-wlx001f1f3bdc34.service.d" ] && ok "odinštalovanie odstráni aj prázdny priečinok" || zlyhalo "prázdny priečinok ostal"
spusti --odinstaluj && ok "odinštalovanie je opakovateľné" || zlyhalo "druhé odinštalovanie"
: >"$K/etc/udev/rules.d/90-lab-wifi-hotplug.rules"; : >"$ETC/lab-wifi-hotplug.service"; : >"$K/usr/local/sbin/lab-wifi-hotplug"
spusti --odinstaluj
[ ! -e "$K/etc/udev/rules.d/90-lab-wifi-hotplug.rules" ] && [ ! -e "$ETC/lab-wifi-hotplug.service" ] && [ ! -e "$K/usr/local/sbin/lab-wifi-hotplug" ] && ok "odinštalovanie odstráni aj súbory z prvej verzie" || zlyhalo "odinštalovanie nechalo súbory z prvej verzie"
[ "$(sha256sum "$JED/netplan-wpa-wlx001f1f3bdc34.service")" = "$povodna" ] && ok "služba v /run ostala po všetkom nezmenená" || zlyhalo "služba v /run sa zmenila"

# 8. skript nesiaha na netplan ani sieť (okrem zmienok v komentároch a výpisoch)
if grep -n -E 'netplan (apply|set|generate)|/etc/netplan|systemctl (restart|stop|start)|ip link|wpa_cli|udevadm trigger' "$SKRIPT" | grep -v '^[0-9]*:#' | grep -v 'echo ' >"$T/zakaz.txt"; then
  zlyhalo "skript siaha na netplan alebo sieť: $(cat "$T/zakaz.txt")"
else
  ok "skript nemení netplan ani sieť a nereštartuje služby"
fi
bash -n "$SKRIPT" && ok "syntax skriptu je v poriadku" || zlyhalo "syntax skriptu"

[ "$zle" = 0 ] && echo "HOTOVO: všetky skúšky prešli" || { echo "NIEKTORÁ SKÚŠKA ZLYHALA"; exit 1; }
