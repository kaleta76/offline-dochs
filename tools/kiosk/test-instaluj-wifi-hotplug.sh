#!/usr/bin/env bash
# Skúška instaluj-wifi-hotplug.sh bez root a bez systemd/udev: všetko ide do dočasného priečinka (LAB_WIFI_KOREN),
# systemctl ani udevadm sa pri inštalácii nevolajú. Pomocný skript sa skúša s podvrhnutým systemctl a vlastným „/sys/class/net“.
# Použitie: bash tools/kiosk/test-instaluj-wifi-hotplug.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SKRIPT="$HERE/instaluj-wifi-hotplug.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export LAB_WIFI_KOREN="$T/koren" LAB_WIFI_BEZ_SYSTEMCTL=1
PRAVIDLO="$LAB_WIFI_KOREN/etc/udev/rules.d/90-lab-wifi-hotplug.rules"
UNIT="$LAB_WIFI_KOREN/etc/systemd/system/lab-wifi-hotplug.service"
POMOCNY="$LAB_WIFI_KOREN/usr/local/sbin/lab-wifi-hotplug"
zle=0
ok() { echo "OK: $1"; }
zlyhalo() { echo "ZLYHALO: $1"; zle=1; }
spusti() { bash "$SKRIPT" "$@" >"$T/out.txt" 2>&1; }

# 1. neznámy argument sa odmietne a nič sa nezapíše
if spusti --neznamy; then zlyhalo "prešiel neznámy argument"; else [ ! -e "$PRAVIDLO" ] && ok "neznámy argument sa odmietne" || zlyhalo "neznámy argument zapísal súbor"; fi

# 2. inštalácia
if spusti; then ok "inštalácia prešla"; else zlyhalo "inštalácia zlyhala: $(cat "$T/out.txt")"; fi
for f in "$PRAVIDLO" "$UNIT" "$POMOCNY"; do [ -f "$f" ] || zlyhalo "chýba $f"; done
[ "$(stat -c %a "$PRAVIDLO")" = 644 ] && [ "$(stat -c %a "$UNIT")" = 644 ] && ok "práva pravidla a služby 644" || zlyhalo "práva pravidla alebo služby"
[ "$(stat -c %a "$POMOCNY")" = 755 ] && ok "práva pomocného skriptu 755" || zlyhalo "práva pomocného skriptu"
riadok=$(grep -v '^#' "$PRAVIDLO" | grep -v '^$')
[ "$riadok" = 'ACTION=="add", SUBSYSTEM=="net", KERNEL=="wl*", TAG+="systemd", ENV{SYSTEMD_WANTS}+="lab-wifi-hotplug.service"' ] && ok "pravidlo udev: pri pridaní wl* spustí službu" || zlyhalo "pravidlo udev: $riadok"
grep -q 'netplan-wpa' "$PRAVIDLO" && zlyhalo "pravidlo nemá obsahovať meno netplanovej služby (rozhranie sa pri pridaní ešte volá wlan0)" || ok "pravidlo nepoužíva meno rozhrania"
grep -qx 'Type=oneshot' "$UNIT" && grep -qx 'ExecStart=/usr/local/sbin/lab-wifi-hotplug' "$UNIT" && grep -qx 'After=systemd-networkd.service' "$UNIT" && ok "služba: oneshot, po systemd-networkd, spúšťa pomocný skript" || zlyhalo "služba"
grep -q '^\[Install\]' "$UNIT" && zlyhalo "služba nemá byť zapnutá pri štarte ([Install])" || ok "služba nemá [Install] (spúšťa ju len udev)"
sh -n "$POMOCNY" && ok "pomocný skript má platnú syntax" || zlyhalo "syntax pomocného skriptu"
head -1 "$POMOCNY" | grep -qx '#!/bin/sh' && ok "pomocný skript beží pod /bin/sh" || zlyhalo "shebang pomocného skriptu"
if command -v udevadm >/dev/null && udevadm verify --help >/dev/null 2>&1; then
  if udevadm verify --no-style "$PRAVIDLO" >"$T/udev.txt" 2>&1; then ok "udevadm verify: pravidlo je v poriadku"; else zlyhalo "udevadm verify: $(cat "$T/udev.txt")"; fi
else
  echo "PRESKOČENÉ: udevadm verify nie je dostupný"
fi
if command -v systemd-analyze >/dev/null; then
  # kontrola direktív služby (bez skúmania chýb mimo služby: cieľ ExecStart v sandboxe neexistuje)
  sed "s#/usr/local/sbin/lab-wifi-hotplug#$POMOCNY#" "$UNIT" >"$T/lab-wifi-hotplug.service"
  systemd-analyze verify "$T/lab-wifi-hotplug.service" >"$T/sa.txt" 2>&1
  if grep -E "Unknown|Invalid|Failed to parse|Unknown section|Unknown key" "$T/sa.txt" >/dev/null; then zlyhalo "systemd-analyze: $(cat "$T/sa.txt")"; else ok "systemd-analyze: žiadna chyba v direktívach služby"; fi
fi

# 3. opakovaná inštalácia je bez zmeny
a=$(cat "$PRAVIDLO" "$UNIT" "$POMOCNY" | sha256sum)
spusti && b=$(cat "$PRAVIDLO" "$UNIT" "$POMOCNY" | sha256sum) && [ "$a" = "$b" ] && ok "opakovaná inštalácia nič nemení" || zlyhalo "opakovaná inštalácia"

# 4. pomocný skript: podvrhnutý systemctl a vlastný „/sys/class/net“
J="$T/jednotky"; S="$T/siet"; LOG="$T/systemctl.log"
mkdir -p "$J" "$S"
cat >"$T/systemctl" <<'KONIEC'
#!/bin/sh
echo "$*" >>"$LAB_TEST_LOG"
case "$1" in
  is-system-running) echo "${LAB_TEST_STAV-running}" ;;
  restart) [ -z "${LAB_TEST_RESTART_ZLYHA:-}" ] ;;
esac
KONIEC
chmod +x "$T/systemctl"
export LAB_TEST_LOG="$LOG"
pom() { : >"$LOG"; LAB_WIFI_JEDNOTKY="$J" LAB_WIFI_SIET="$S" LAB_WIFI_SYSTEMCTL="$T/systemctl" LAB_WIFI_CAKAJ="${CAKAJ:-1}" sh "$POMOCNY" >"$T/pom.txt" 2>&1; echo $? >"$T/kod.txt"; }
restarty() { grep -c '^restart ' "$LOG" || true; }

# 4a. bez netplanových služieb: nič nerobí a skončí úspešne
pom; [ "$(restarty)" = 0 ] && [ "$(cat "$T/kod.txt")" = 0 ] && ok "bez netplanových Wi-Fi služieb nič nerobí" || zlyhalo "bez služieb: $(cat "$LOG")"
# 4b. služba existuje, rozhranie nie: nereštartuje
: >"$J/netplan-wpa-wlx001f1f3bdc34.service"
pom; [ "$(restarty)" = 0 ] && [ "$(cat "$T/kod.txt")" = 0 ] && ok "rozhranie neexistuje: nereštartuje" || zlyhalo "bez rozhrania: $(cat "$LOG")"
grep -q "Nenašla sa" "$T/pom.txt" && ok "hlási, že nič nenašiel" || zlyhalo "chýba hlásenie o nenájdení"
# 4c. rozhranie existuje: reštartuje presne túto službu raz
mkdir "$S/wlx001f1f3bdc34"
pom; [ "$(restarty)" = 1 ] && grep -qx 'restart netplan-wpa-wlx001f1f3bdc34.service' "$LOG" && ok "rozhranie existuje: reštartuje presne jednu službu" || zlyhalo "reštart: $(cat "$LOG")"
# 4d. systém sa ešte spúšťa: nerobí nič
for stav in starting initializing stopping maintenance offline unknown ""; do
  LAB_TEST_STAV=$stav pom; [ "$(restarty)" = 0 ] && ok "pri stave '$stav' nerobí nič" || zlyhalo "stav '$stav': $(cat "$LOG")"
done
for stav in running degraded; do
  LAB_TEST_STAV=$stav pom; [ "$(restarty)" = 1 ] && ok "pri stave '$stav' reštartuje" || zlyhalo "stav $stav: $(cat "$LOG")"
done
# 4e. zlyhaný reštart nezhodí pomocný skript (služba lab-wifi-hotplug nemá skončiť ako zlyhaná)
LAB_TEST_RESTART_ZLYHA=1 pom; [ "$(cat "$T/kod.txt")" = 0 ] && grep -q "reštart zlyhal" "$T/pom.txt" && ok "zlyhaný reštart sa len ohlási" || zlyhalo "zlyhaný reštart: kód $(cat "$T/kod.txt")"
# 4f. nebezpečné alebo cudzie názvy sa preskočia
: >"$J/netplan-wpa-x;touch.service"; : >"$J/netplan-wpa-\$(id).service"; : >"$J/netplan-wpa-.service"; : >"$J/ina-sluzba.service"
mkdir -p "$S/x;touch" "$S/\$(id)"
pom; [ "$(restarty)" = 1 ] && grep -qx 'restart netplan-wpa-wlx001f1f3bdc34.service' "$LOG" && ok "podivné názvy sa preskočia" || zlyhalo "podivné názvy: $(cat "$LOG")"
rm -f "$J/netplan-wpa-x;touch.service" "$J/netplan-wpa-\$(id).service" "$J/netplan-wpa-.service" "$J/ina-sluzba.service"
# 4g. dve rozhrania: reštartuje obe
: >"$J/netplan-wpa-wlan1.service"; mkdir "$S/wlan1"
pom; [ "$(restarty)" = 2 ] && ok "dve rozhrania: reštartuje obe" || zlyhalo "dve rozhrania: $(cat "$LOG")"
rm -f "$J/netplan-wpa-wlan1.service"; rmdir "$S/wlan1"
# 4h. rozhranie sa objaví až po chvíli (premenovanie): skript počká
rmdir "$S/wlx001f1f3bdc34"
( sleep 2; mkdir "$S/wlx001f1f3bdc34" ) &
CAKAJ=6 pom; wait
[ "$(restarty)" = 1 ] && ok "rozhranie sa objavilo až po chvíli: skript počkal a reštartoval" || zlyhalo "oneskorené rozhranie: $(cat "$LOG")"
# 4i. čakanie je obmedzené
rmdir "$S/wlx001f1f3bdc34"
zac=$(date +%s); CAKAJ=2 pom; trv=$(( $(date +%s) - zac ))
[ "$(restarty)" = 0 ] && [ "$trv" -le 5 ] && ok "čakanie je obmedzené (${trv} s)" || zlyhalo "čakanie: ${trv} s, $(cat "$LOG")"

# 5. odinštalovanie
spusti --odinstaluj && [ ! -e "$PRAVIDLO" ] && [ ! -e "$UNIT" ] && [ ! -e "$POMOCNY" ] && ok "odinštalovanie odstráni všetky tri súbory" || zlyhalo "odinštalovanie"
spusti --odinstaluj && ok "odinštalovanie je opakovateľné" || zlyhalo "druhé odinštalovanie"

# 6. skript nesiaha na netplan ani sieť
if grep -n -E 'netplan (apply|set|generate)|/etc/netplan|systemctl (restart|stop|start) (systemd-networkd|netplan)|ip link|wpa_cli' "$SKRIPT" | grep -v '^[0-9]*:#' | grep -v 'echo ' >"$T/zakaz.txt"; then
  # povolené sú len zmienky v komentároch a v pomocnom skripte (reštart netplan-wpa-*.service je jeho účel)
  grep -v 'netplan-wpa' "$T/zakaz.txt" >"$T/zakaz2.txt" || true
  [ ! -s "$T/zakaz2.txt" ] && ok "skript nemení netplan ani sieť" || zlyhalo "skript siaha na netplan alebo sieť: $(cat "$T/zakaz2.txt")"
else
  ok "skript nemení netplan ani sieť"
fi

[ "$zle" = 0 ] && echo "HOTOVO: všetky skúšky prešli" || { echo "NIEKTORÁ SKÚŠKA ZLYHALA"; exit 1; }
