#!/usr/bin/env bash
# Skúška instaluj-wifi-hotplug.sh bez root a bez systemd: všetko ide do dočasného priečinka (LAB_WIFI_KOREN),
# systemctl ani udevadm sa nevolajú. Skutočné správanie systemd (prednosť /etc pred /run, Restart=) sa tu neskúša, to sa overuje na kiosku.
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
MENO="netplan-wpa-wlx001f1f3bdc34.service"
GEN="$JED/$MENO"
KOPIA="$ETC/$MENO"
ZNACKA="# Upravená kópia netplanovej služby: tools/kiosk/instaluj-wifi-hotplug.sh"
zle=0
ok() { echo "OK: $1"; }
zlyhalo() { echo "ZLYHALO: $1"; zle=1; }
spusti() { bash "$SKRIPT" "$@" >"$T/out.txt" 2>&1; }
vypis_stromu() { (cd "$K" 2>/dev/null && find . -mindepth 1 | LC_ALL=C sort) || true; }
# vygenerovaná služba v tvare, aký ukázal kiosk1 (netplan 15. 12. 2026)
zapis_gen() { # $1 = rozhranie
  mkdir -p "$JED"
  cat >"$JED/netplan-wpa-$1.service" <<EOF
[Unit]
Description=WPA supplicant for netplan $1
Requires=sys-subsystem-net-devices-$1.device
After=sys-subsystem-net-devices-$1.device
Before=network.target
Wants=network.target

[Service]
Type=simple
ExecStart=/sbin/wpa_supplicant -c /run/netplan/wpa-$1.conf -i$1 -Dnl80211,wext
EOF
}

# 1. neznámy argument sa odmietne a nič sa nezapíše
mkdir -p "$K"
if spusti --neznamy; then zlyhalo "prešiel neznámy argument"; else [ -z "$(vypis_stromu)" ] && ok "neznámy argument sa odmietne" || zlyhalo "neznámy argument niečo zapísal"; fi

# 2. bez netplanovej Wi-Fi služby sa skript odmietne a nič nezmení
if spusti; then zlyhalo "bez netplanovej služby prešlo"; else grep -q "nenašla sa netplanová Wi-Fi služba" "$T/out.txt" && [ -z "$(vypis_stromu)" ] && ok "bez netplanovej služby sa odmietne a nič nezapíše" || zlyhalo "bez služby: zlá správa alebo zápis: $(cat "$T/out.txt")"; fi
# podivné názvy a cudzie služby sa nepovažujú za netplanovú Wi-Fi službu
mkdir -p "$JED"
: >"$JED/netplan-wpa-x;touch.service"; : >"$JED/netplan-wpa-\$(id).service"; : >"$JED/netplan-wpa-.service"; : >"$JED/netplan-wpa-a b.service"; : >"$JED/ina-sluzba.service"
if spusti; then zlyhalo "podivné názvy prešli ako služba"; else [ ! -d "$ETC" ] && ok "podivné názvy a cudzie služby sa preskočia" || zlyhalo "podivné názvy niečo zapísali"; fi
rm -f "$JED"/*

# 3. neočakávaný tvar vygenerovanej služby: odmietne sa a nič sa nezmení
zapis_gen wlx001f1f3bdc34
sed -i '/^Requires=/d' "$GEN"
if spusti; then zlyhalo "bez riadku Requires= prešlo"; else grep -q "iný tvar" "$T/out.txt" && [ ! -d "$ETC" ] && ok "služba bez riadku Requires= sa odmietne" || zlyhalo "bez Requires=: $(cat "$T/out.txt")"; fi
zapis_gen wlx001f1f3bdc34; sed -i 's/^Requires=.*/Requires=iny.device/' "$GEN"
if spusti; then zlyhalo "Requires= na iné zariadenie prešlo"; else [ ! -d "$ETC" ] && ok "Requires= na iné zariadenie sa odmietne" || zlyhalo "iné Requires= niečo zapísalo"; fi
zapis_gen wlx001f1f3bdc34; echo "Restart=on-failure" >>"$GEN"
if spusti; then zlyhalo "služba s Restart= prešla"; else [ ! -d "$ETC" ] && ok "služba, ktorá už má Restart=, sa odmietne" || zlyhalo "služba s Restart= niečo zapísala"; fi
zapis_gen wlx001f1f3bdc34; sed -i '/^\[Service\]$/d' "$GEN"
if spusti; then zlyhalo "bez [Service] prešlo"; else [ ! -d "$ETC" ] && ok "služba bez [Service] sa odmietne" || zlyhalo "bez [Service] niečo zapísalo"; fi
# jedna dobrá a jedna zlá služba: nezapíše sa ani dobrá
zapis_gen wlx001f1f3bdc34; zapis_gen wlz9; sed -i '/^Requires=/d' "$JED/netplan-wpa-wlz9.service"  # zlá je abecedne za dobrou, takže dobrá sa spracuje prvá
if spusti; then zlyhalo "jedna zlá služba neprevážila"; else [ ! -e "$KOPIA" ] && ok "pri jednej zlej službe sa nezapíše ani dobrá (všetko alebo nič)" || zlyhalo "dobrá služba sa zapísala"; fi
rm -f "$JED"/*

# 4. cudzia vlastná služba v /etc sa neprepíše
zapis_gen wlx001f1f3bdc34; mkdir -p "$ETC"; echo "[Service]" >"$KOPIA"
if spusti; then zlyhalo "prepísala sa cudzia služba"; else grep -q "neprepisujem" "$T/out.txt" && [ "$(cat "$KOPIA")" = "[Service]" ] && ok "cudzia vlastná služba v /etc sa neprepíše" || zlyhalo "cudzia služba: $(cat "$T/out.txt")"; fi
rm -f "$KOPIA"

# 5. inštalácia pre jednu službu
povodna=$(sha256sum "$GEN")
if spusti; then ok "inštalácia prešla"; else zlyhalo "inštalácia zlyhala: $(cat "$T/out.txt")"; fi
[ -f "$KOPIA" ] && ok "kópia služby je v /etc/systemd/system" || zlyhalo "chýba $KOPIA"
[ "$(stat -c %a "$KOPIA")" = 644 ] && ok "práva kópie 644" || zlyhalo "práva kópie"
[ "$(head -1 "$KOPIA")" = "$ZNACKA" ] && ok "prvý riadok je značka skriptu" || zlyhalo "značka na začiatku"
! grep -q '^Requires=' "$KOPIA" && ok "v kópii nie je žiadne Requires=" || zlyhalo "v kópii ostalo Requires="
grep -q 'sys-subsystem-net-devices' <(grep -v '^#' "$KOPIA") && ok "After= na zariadenie ostalo (len poradie, bez čakania)" || zlyhalo "After= na zariadenie zmizlo"
# okrem komentárov a dvoch pridaných riadkov je kópia rovnaká ako originál bez riadku Requires=
if diff <(grep -v '^#' "$KOPIA" | grep -v -x -e 'Restart=always' -e 'RestartSec=10') <(grep -v '^Requires=' "$GEN") >/dev/null; then ok "kópia sa od originálu líši len chýbajúcim Requires=, pridaným Restart a komentárom"; else zlyhalo "kópia sa líši aj inak: $(diff <(grep -v '^#' "$KOPIA" | grep -v -x -e 'Restart=always' -e 'RestartSec=10') <(grep -v '^Requires=' "$GEN"))"; fi
[ "$(awk '/^\[Service\]$/{f=1;next} f&&NR>0{print; n++} n==2{exit}' "$KOPIA" | tr '\n' '|')" = 'Restart=always|RestartSec=10|' ] && ok "Restart=always a RestartSec=10 sú hneď za [Service]" || zlyhalo "Restart riadky nie sú za [Service]"
[ "$(grep -c '^ExecStart=' "$KOPIA")" = 1 ] && grep -qx "ExecStart=/sbin/wpa_supplicant -c /run/netplan/wpa-wlx001f1f3bdc34.conf -iwlx001f1f3bdc34 -Dnl80211,wext" "$KOPIA" && ok "ExecStart je nezmenený" || zlyhalo "ExecStart sa zmenil"
[ "$(sha256sum "$GEN")" = "$povodna" ] && ok "vygenerovaná netplanová služba v /run sa nezmenila" || zlyhalo "skript zmenil súbor v /run"
[ ! -e "$K/etc/netplan" ] && ok "skript nesiaha na /etc/netplan" || zlyhalo "vznikol /etc/netplan"
ls "$ETC"/.*.nove >/dev/null 2>&1 && zlyhalo "ostal dočasný súbor" || ok "nezostal dočasný súbor"
grep -q "wlx001f1f3bdc34" "$T/out.txt" && ok "výpis menuje službu, pre ktorú kópia platí" || zlyhalo "výpis nemenuje službu"
grep -q "sa nič nereštartovalo" "$T/out.txt" && ok "výpis hovorí, že sa nič nereštartovalo" || zlyhalo "výpis o reštarte"

# 6. opakovaná inštalácia je bez zmeny
a=$(vypis_stromu; sha256sum "$KOPIA")
spusti && b=$(vypis_stromu; sha256sum "$KOPIA") && [ "$a" = "$b" ] && ok "opakovaná inštalácia nič nemení" || zlyhalo "opakovaná inštalácia"

# 7. dve rozhrania: kópia pre obe
zapis_gen wlan1
spusti; [ -f "$ETC/netplan-wpa-wlan1.service" ] && ! grep -q '^Requires=' "$ETC/netplan-wpa-wlan1.service" && [ -f "$KOPIA" ] && ok "dve rozhrania: kópia pre obe" || zlyhalo "dve rozhrania"
rm -f "$JED/netplan-wpa-wlan1.service" "$ETC/netplan-wpa-wlan1.service"

# 8. súbory z predošlých verzií (pravidlo udev, drop-in) sa pri inštalácii odstránia
mkdir -p "$K/etc/udev/rules.d" "$K/usr/local/sbin" "$ETC/$MENO.d"
: >"$K/etc/udev/rules.d/90-lab-wifi-hotplug.rules"; : >"$ETC/lab-wifi-hotplug.service"; : >"$K/usr/local/sbin/lab-wifi-hotplug"
: >"$K/etc/udev/rules.d/inde.rules"; : >"$K/usr/local/sbin/ina-vec"
: >"$ETC/$MENO.d/90-lab-restart.conf"
spusti
if [ ! -e "$K/etc/udev/rules.d/90-lab-wifi-hotplug.rules" ] && [ ! -e "$ETC/lab-wifi-hotplug.service" ] && [ ! -e "$K/usr/local/sbin/lab-wifi-hotplug" ]; then ok "inštalácia odstráni tri súbory z verzie s udev"; else zlyhalo "súbory z verzie s udev ostali"; fi
[ ! -e "$ETC/$MENO.d/90-lab-restart.conf" ] && [ ! -d "$ETC/$MENO.d" ] && ok "inštalácia odstráni drop-in z predošlej verzie aj prázdny priečinok" || zlyhalo "drop-in z predošlej verzie ostal"
[ -e "$K/etc/udev/rules.d/inde.rules" ] && [ -e "$K/usr/local/sbin/ina-vec" ] && ok "cudzie súbory v rovnakých priečinkoch ostanú" || zlyhalo "zmazali sa cudzie súbory"
mkdir -p "$ETC/$MENO.d"; : >"$ETC/$MENO.d/90-lab-restart.conf"; : >"$ETC/$MENO.d/vlastna.conf"
spusti
[ ! -e "$ETC/$MENO.d/90-lab-restart.conf" ] && [ -e "$ETC/$MENO.d/vlastna.conf" ] && ok "cudzí drop-in v rovnakom priečinku ostane" || zlyhalo "cudzí drop-in"
rm -rf "$ETC/$MENO.d"

# 9. odinštalovanie odstráni len naše kópie
echo "[Service]" >"$ETC/netplan-wpa-cudzia.service"
spusti --odinstaluj
[ ! -e "$KOPIA" ] && [ -e "$ETC/netplan-wpa-cudzia.service" ] && ok "odinštalovanie zmaže našu kópiu a ponechá cudziu službu" || zlyhalo "odinštalovanie"
spusti --odinstaluj && ok "odinštalovanie je opakovateľné" || zlyhalo "druhé odinštalovanie"
rm -f "$ETC/netplan-wpa-cudzia.service"
: >"$K/etc/udev/rules.d/90-lab-wifi-hotplug.rules"; : >"$ETC/lab-wifi-hotplug.service"; : >"$K/usr/local/sbin/lab-wifi-hotplug"; mkdir -p "$ETC/$MENO.d"; : >"$ETC/$MENO.d/90-lab-restart.conf"
spusti --odinstaluj
[ ! -e "$K/etc/udev/rules.d/90-lab-wifi-hotplug.rules" ] && [ ! -e "$ETC/lab-wifi-hotplug.service" ] && [ ! -e "$K/usr/local/sbin/lab-wifi-hotplug" ] && [ ! -d "$ETC/$MENO.d" ] && ok "odinštalovanie odstráni aj súbory z predošlých verzií" || zlyhalo "odinštalovanie nechalo súbory z predošlých verzií"
[ "$(sha256sum "$GEN")" = "$povodna" ] && ok "služba v /run ostala po všetkom nezmenená" || zlyhalo "služba v /run sa zmenila"
[ -z "$(find "$ETC" -mindepth 1 2>/dev/null)" ] && ok "po odinštalovaní v /etc/systemd/system nič nezostalo" || zlyhalo "po odinštalovaní zostalo: $(find "$ETC" -mindepth 1)"

# 10. skript nesiaha na netplan ani sieť (okrem zmienok v komentároch a výpisoch)
if grep -n -E 'netplan (apply|set|generate)|/etc/netplan|systemctl (restart|stop|start)|ip link|wpa_cli|udevadm trigger' "$SKRIPT" | grep -v '^[0-9]*:#' | grep -v 'echo ' >"$T/zakaz.txt"; then
  zlyhalo "skript siaha na netplan alebo sieť: $(cat "$T/zakaz.txt")"
else
  ok "skript nemení netplan ani sieť a nereštartuje služby"
fi
bash -n "$SKRIPT" && ok "syntax skriptu je v poriadku" || zlyhalo "syntax skriptu"
if command -v systemd-analyze >/dev/null; then
  zapis_gen wlx001f1f3bdc34; spusti
  sed 's#/sbin/wpa_supplicant#/bin/true#' "$KOPIA" >"$T/skus.service"
  systemd-analyze verify "$T/skus.service" >"$T/sa.txt" 2>&1
  if grep -E "Unknown (key|section)|Invalid|Failed to parse|Missing '='" "$T/sa.txt" >/dev/null; then zlyhalo "systemd-analyze: $(cat "$T/sa.txt")"; else ok "systemd-analyze: kópia služby nemá chybu v direktívach"; fi
fi

[ "$zle" = 0 ] && echo "HOTOVO: všetky skúšky prešli" || { echo "NIEKTORÁ SKÚŠKA ZLYHALA"; exit 1; }
