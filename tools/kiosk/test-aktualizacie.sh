#!/usr/bin/env bash
# Skúška aktualizacie.sh bez root, siete a systemd: cesty idú do dočasného priečinka, systemctl, snap a apt-get sú náhrady, ktoré si zapisujú volania.
# Skutočné správanie apt, snapd a systemd sa tu neskúša, to sa overuje na kiosku. Použitie: bash tools/kiosk/test-aktualizacie.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
S="$HERE/aktualizacie.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
export LAB_AKT_KOREN="$T/k" T LAB_AKT_KROK=0.1 LAB_AKT_CAKAJ=0.01
K="$T/k"; V="$T/volania"; APT="$K/etc/apt/apt.conf.d/99lab-kiosk-aktualizacie"; ST="$K/var/lib/lab-kiosk-aktualizacie"
mkdir -p "$T/bin" "$K/proc" "$K/run" "$K/sys/class/net/eth0/device" "$K/sys/class/net/eth0/statistics" "$K/sys/class/net/lo/statistics"
echo "172800.5 1" >"$K/proc/uptime"; echo 30000000 >"$K/sys/class/net/eth0/statistics/rx_bytes"; echo 10000000 >"$K/sys/class/net/eth0/statistics/tx_bytes"
echo 999000000 >"$K/sys/class/net/lo/statistics/rx_bytes"
# zapnuté časovače a bežiaci kiosk sú súbory
mkdir -p "$T/zap"; touch "$T/zap/apt-daily.timer" "$T/zap/apt-daily-upgrade.timer" "$T/zap/iny.timer" "$T/bezi"
cat >"$T/bin/systemctl" <<'X'
#!/usr/bin/env bash
echo "systemctl $*" >>"$T/volania"
case "$1" in
  is-enabled) [ -e "$T/zap/${!#}" ] ;;
  disable) rm -f "$T/zap/${!#}" ;;
  enable) touch "$T/zap/${!#}" ;;
  is-active) [ -e "$T/bezi" ] ;;
  stop) rm -f "$T/bezi" ;;
  start) touch "$T/bezi" ;;
esac
X
cat >"$T/bin/snap" <<'X'
#!/usr/bin/env bash
echo "snap $*" >>"$T/volania"
[ ! -e "$T/snap-zlyha" ]
X
cat >"$T/bin/apt-get" <<'X'
#!/usr/bin/env bash
echo "apt-get $* kiosk=$([ -e "$T/bezi" ] && echo bezi || echo stoji)" >>"$T/volania"
[ -e "$T/apt-caka" ] && sleep 3
[ ! -e "$T/apt-zlyha" ] || exit 100
# výpadok siete: prvých N sťahovaní zlyhá
if [[ " $* " == *" --download-only "* ]] && [ -s "$T/vypadky" ]; then n=$(cat "$T/vypadky"); if [ "$n" -gt 0 ]; then echo $((n - 1)) >"$T/vypadky"; exit 100; fi; fi
# počítadlo rastie, potom sa karta odpojí (počítadlo od nuly) a rastie ďalej: spolu 20 + 5 MB pri "update", nič pri ďalších
N="$LAB_AKT_KOREN/sys/class/net/eth0/statistics"
case " $* " in *" update "*)
  sleep 0.5; echo 50000000 >"$N/rx_bytes"; sleep 0.5
  echo 0 >"$N/rx_bytes"; echo 0 >"$N/tx_bytes"; sleep 0.5; echo 5000000 >"$N/rx_bytes"; sleep 0.5 ;;
esac
X
chmod +x "$T"/bin/*; export PATH="$T/bin:$PATH"
zle=0
ok() { if eval "$2"; then echo "OK: $1"; else echo "ZLYHALO: $1"; sed 's/^/    /' "$T/out"; zle=1; fi; }
spusti() { : >"$V"; bash "$S" "$@" >"$T/out" 2>&1; kod=$?; }

spusti; ok "bez argumentu len návod" '[ $kod = 2 ] && [ ! -s "$V" ] && grep -q -- "--riadene" "$T/out"'
spusti --stav; ok "stav: automatické, dáta bez lo, priemer za deň" '[ $kod = 0 ] && grep -q "Režim: automatické" "$T/out" && grep -q "(48 h): najmenej 40 MB" "$T/out" && grep -q "20 MB za deň, 600 MB za 30 dní" "$T/out" && ! grep -qE "disable|enable --|--hold" "$V"'
touch "$T/snap-zlyha"; spusti --riadene; ok "zlyhanie snap: nič sa nezmení" '[ $kod = 1 ] && [ ! -e "$APT" ] && [ -e "$T/zap/apt-daily.timer" ]'; rm "$T/snap-zlyha"
spusti --riadene; ok "riadené: časovače vypnuté, snap pozastavený" '[ $kod = 0 ] && [ -e "$APT" ] && [ ! -e "$T/zap/apt-daily.timer" ] && [ ! -e "$T/zap/apt-daily-upgrade.timer" ] && [ -e "$T/zap/iny.timer" ] && grep -qx "snap refresh --hold" "$V"'
spusti --riadene; ok "opakovane: zoznam časovačov ostane" '[ $kod = 0 ] && [ "$(wc -l <"$ST/casovace")" = 2 ]'
spusti --stav; ok "stav: riadené a výzva na prvú aktualizáciu" 'grep -q "Režim: riadené" "$T/out" && grep -q "POZOR: spustite --aktualizuj" "$T/out"'
touch "$K/run/reboot-required"; spusti --aktualizuj
ok "aktualizácia: kiosk počas nej stojí a potom beží" '[ $kod = 0 ] && [ -e "$T/bezi" ] && [ "$(grep "^apt-get" "$V" | grep -v "update\|--download-only" | grep -c "kiosk=bezi")" = 0 ] && grep -q -- "--download-only.*kiosk=bezi" "$V" && grep -qx "snap refresh" "$V" && [ "$(tail -n 2 "$V" | head -n 1)" = "snap refresh --hold" ]'
ok "nové jadro sa nevynechá" 'grep "upgrade" "$V" | grep -q -- "--with-new-pkgs"'
ok "aktualizácia: spotreba aj po vynulovaní počítadla, reštart a dátum" 'grep -q "prenesené dáta: 25 MB" "$T/out" && grep -q "treba reštart" "$T/out" && [[ "$(cat "$ST/posledna")" =~ ^[0-9]+$ ]]'
cp "$ST/posledna" "$T/dat"; touch "$T/apt-zlyha"; spusti --aktualizuj
ok "chyba apt: kiosk znova beží, dátum sa nezmení, kód 1" '[ $kod = 1 ] && [ -e "$T/bezi" ] && cmp -s "$ST/posledna" "$T/dat" && ! grep -qx "snap refresh" "$V"'; rm "$T/apt-zlyha"
echo 3 >"$T/vypadky"; spusti --aktualizuj
ok "tri výpadky siete: sťahovanie sa zopakuje a dobehne" '[ $kod = 0 ] && [ "$(grep -c -- "--download-only" "$V")" = 4 ] && [ -e "$T/bezi" ]'
cp "$ST/posledna" "$T/dat"; echo 99 >"$T/vypadky"; spusti --aktualizuj
ok "trvalý výpadok: kiosk sa vôbec nezastaví, nič sa neinštaluje" '[ $kod = 1 ] && ! grep -q "systemctl stop" "$V" && [ "$(grep "^apt-get" "$V" | grep -v "update\|--download-only" | wc -l)" = 0 ] && grep -q "nič sa nenainštalovalo" "$T/out" && cmp -s "$ST/posledna" "$T/dat"'; rm "$T/vypadky"
rm "$T/bezi"; spusti --aktualizuj; ok "zastavený kiosk sa nespustí" '[ $kod = 0 ] && [ ! -e "$T/bezi" ]'; touch "$T/bezi"
# spojenie spadne uprostred: aktualizácia dobehne; druhé spustenie sa medzitým odmietne
touch "$T/apt-caka"; rm -f "$ST/posledna"; bash "$S" --aktualizuj >"$T/out2" 2>&1 & p=$!; sleep 1
spusti --aktualizuj; ok "druhá aktualizácia naraz sa odmietne" '[ $kod = 1 ] && grep -q "už beží" "$T/out"'
kill -HUP "$p" 2>/dev/null; wait "$p" 2>/dev/null; for _ in $(seq 30); do [ -e "$ST/posledna" ] && [ -e "$T/bezi" ] && break; sleep 1; done
ok "po výpadku spojenia dobehne" '[ -e "$ST/posledna" ] && [ -e "$T/bezi" ]'; rm -f "$T/apt-caka"
echo $(($(date +%s) - 40 * 86400)) >"$ST/posledna"; spusti --stav; ok "po 40 dňoch upozorní" 'grep -q "chýbajú bezpečnostné opravy" "$T/out"'
echo cudzi.timer >>"$ST/casovace"; spusti --automaticke; ok "návrat: len vlastné časovače, súbor preč, snap uvoľnený" '[ $kod = 0 ] && [ -e "$T/zap/apt-daily.timer" ] && [ ! -e "$T/zap/cudzi.timer" ] && [ ! -e "$APT" ] && grep -qx "snap refresh --unhold" "$V"'
[ "$zle" = 0 ] && echo "HOTOVO: všetko prešlo" || { echo "NIEČO ZLYHALO"; exit 1; }
