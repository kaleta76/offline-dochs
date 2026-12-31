#!/usr/bin/env bash
# Skúška kontroly siete s náhradami príkazov, bez root a bez skutočnej siete: bash tools/kiosk/test-kontrola-siete.sh
set -u
TU=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
K="$T/k"; BIN="$T/bin"; LOG="$T/log"; ZLE=0
mkdir -p "$BIN" "$K/etc/default" "$K/proc" "$K/sys/bus/usb/devices" "$K/sys/class/net"
echo 'KIOSK_URL=https://kiosk.example.org/kiosk' >"$K/etc/default/lab-kiosk"
over() { if eval "$2"; then echo "ok: $1"; else echo "ZLE: $1"; ZLE=1; cat "$LOG"; fi; }

# náhrady: stav prostredia je v súboroch $T/ide_server, $T/ide_internet, $T/ide_dns, $T/cesta
cat >"$BIN/curl" <<E1
#!/bin/bash
echo curl >>"$T/curl"
case "\$*" in *1.1.1.1*) [ -e "$T/ide_internet" ];; *) [ -e "$T/ide_server" ] && printf 200 || printf 000;; esac
E1
cat >"$BIN/ip" <<E1
#!/bin/bash
case "\$*" in *"route show default"*) [ -e "$T/cesta" ] && echo "default via 192.168.1.1 dev enx1 metric 100"; exit 0;; *) echo "ip \$*" >>"$LOG";; esac
E1
printf '#!/bin/bash\n[ -e "%s/ide_dns" ]\n' "$T" >"$BIN/getent"
for p in logger networkctl systemctl; do printf '#!/bin/bash\necho "%s $*" >>"%s"\n' "$p" "$LOG" >"$BIN/$p"; done
chmod +x "$BIN"/*

CAS=100
krok() { : >"$LOG"; CAS=$((CAS + ${1:-60})); echo "$CAS.5 1.0" >"$K/proc/uptime"; PATH="$BIN:$PATH" LAB_KIOSK_KOREN="$K" LAB_KIOSK_PAUZA=0 bash "$TU/siet/kontrola_siete.sh"; }
nic() { [ ! -s "$LOG" ]; }
ma() { grep -q -- "$1" "$LOG"; }

# zapojený modem a kábel bez signálu; čítačka kariet sa nesmie resetovať nikdy
for r in eno1:0 enx1:1; do mkdir -p "$K/sys/class/net/${r%:*}/device"; echo "${r#*:}" >"$K/sys/class/net/${r%:*}/carrier"; done
mkdir -p "$K/sys/class/net/wlx1/device" "$K/sys/class/net/wlx1/wireless" "$K/sys/class/net/lo"; echo 1 >"$K/sys/class/net/wlx1/carrier"
usb() { mkdir -p "$K/sys/bus/usb/devices/$1"; echo "$2" >"$K/sys/bus/usb/devices/$1/idVendor"; echo povodne >"$K/sys/bus/usb/devices/$1/authorized"; }
usb 3-4 1bbb; usb 3-3 ae68; usb 5-1 abcd
mkdir -p "$K/sys/bus/usb/devices/5-1/5-1:1.0" "$T/drv/cdc_ether"; ln -s "$T/drv/cdc_ether" "$K/sys/bus/usb/devices/5-1/5-1:1.0/driver"
authorized() { cat "$K/sys/bus/usb/devices/$1/authorized"; }

touch "$T/cesta" "$T/ide_server" "$T/ide_internet" "$T/ide_dns"
krok; over "spojenie ide: nič nerobí" nic
: >"$T/curl"; krok; krok; over "do 5 minút sa server neoveruje znova (dáta SIM)" '[ ! -s "$T/curl" ]'
krok 200; over "po 5 minútach overí" '[ -s "$T/curl" ]'

rm "$T/ide_server"; krok 300; over "nejde len server: zapíše to" 'ma "na sieť nesiaham"'
for _ in 1 2 3 4 5 6 7 8; do krok; over "nejde len server: na sieť nesiaha" '! ma networkctl && ! ma systemctl'; done
mv "$T/cesta" "$T/bez"; krok; over "potom vypadne aj sieť: hneď nahodí rozhranie" 'ma "networkctl reconfigure enx1"'; mv "$T/bez" "$T/cesta"
touch "$T/ide_server"; krok; over "obnovenie sa zapíše" 'ma "spojenie obnovené"'

rm "$T/ide_server" "$T/ide_dns"; krok 300; krok; over "nefunkčné DNS: reštart systemd-resolved" 'ma "systemctl restart systemd-resolved"'
touch "$T/ide_server" "$T/ide_dns"; krok

rm "$T/cesta"; : >"$T/curl"
krok; over "strata cesty sa zistí hneď, nie po 5 minútach, a bez volania siete" 'ma "nemá spojenie" && [ ! -s "$T/curl" ]'
krok; over "2. minúta: nahodí len zapojené rozhranie, nie Wi-Fi" 'ma "networkctl reconfigure enx1" && ! ma "reconfigure eno1" && ! ma "reconfigure wlx1"'
krok; over "3. minúta: čaká" nic
krok; over "4. minúta: reset modemu podľa výrobcu aj ovládača" '[ "$(authorized 3-4)$(authorized 5-1)" = 11 ]'
over "  čítačky kariet sa nedotkne" '[ "$(authorized 3-3)" = povodne ]'
krok; krok; krok; over "7. minúta: reštart sieťovej služby" 'ma "systemctl restart systemd-networkd"'
for _ in 8 9 10 11 12 13 14; do krok; over "medzitým čaká" nic; done
krok; over "15. minúta: znova reset modemu" 'ma "resetujem LTE modem"'
over "nikdy nereštartuje počítač ani kiosk" '! grep -qE "reboot|lab-kiosk\.service" "$TU/siet/kontrola_siete.sh"'
rm -r "$K/sys/bus/usb/devices/3-4" "$K/sys/bus/usb/devices/5-1"
for _ in $(seq 15); do krok; done; over "modem nie je na USB: povie to" 'ma "na USB nevidí"'
touch "$T/cesta" "$T/ide_server"; krok; over "po návrate začína odznova" 'ma "spojenie obnovené" && [ "$(cat "$K/run/lab-kiosk-siet/chyby")" = 0 ]'

LAB_KIOSK_KOREN="$K" bash "$TU/instaluj-siet.sh" >/dev/null; over "inštalácia" '[ -x "$K/opt/lab-kiosk-siet/kontrola_siete.sh" ] && [ -f "$K/etc/systemd/system/lab-kiosk-siet.timer" ]'
LAB_KIOSK_KOREN="$K" bash "$TU/instaluj-siet.sh" --odinstaluj >/dev/null; over "odinštalovanie" '[ ! -e "$K/opt/lab-kiosk-siet" ] && [ -f "$K/etc/default/lab-kiosk" ]'
exit $ZLE
