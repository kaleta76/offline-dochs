#!/usr/bin/env bash
# Skúška instaluj-kiosk.sh bez root a bez systemd: všetko ide do dočasného priečinka (LAB_KIOSK_KOREN), systemctl sa nevolá.
# Použitie: bash tools/kiosk/test-instaluj-kiosk.sh
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SKRIPT="$HERE/instaluj-kiosk.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export LAB_KIOSK_KOREN="$T" LAB_KIOSK_BEZ_SYSTEMCTL=1
UNIT="$T/etc/systemd/system/lab-kiosk.service"
NAST="$T/etc/default/lab-kiosk"
ucet=nobody
getent passwd "$ucet" >/dev/null || { echo "SKÚŠKA PRESKOČENÁ: chýba účet $ucet"; exit 0; }
zle=0
ok() { echo "OK: $1"; }
zlyhalo() { echo "ZLYHALO: $1"; zle=1; }
spusti() { bash "$SKRIPT" "$@" >"$T/out.txt" 2>&1; }

# 1. bez cage a Chromia sa skript odmietne a nič nezapíše
if spusti --ucet $ucet; then zlyhalo "bez cage prešlo"; else grep -q "chýba cage" "$T/out.txt" && [ ! -e "$UNIT" ] && ok "bez cage sa odmietne, nič nezapíše" || zlyhalo "bez cage: zlá správa alebo zápis"; fi
mkdir -p "$T/usr/bin" "$T/snap/bin"; : >"$T/usr/bin/cage"; chmod +x "$T/usr/bin/cage"
if spusti --ucet $ucet; then zlyhalo "bez Chromia prešlo"; else grep -q "chýba Chromium" "$T/out.txt" && ok "bez Chromia sa odmietne" || zlyhalo "bez Chromia: zlá správa"; fi
: >"$T/snap/bin/chromium"; chmod +x "$T/snap/bin/chromium"

# 2. neplatné vstupy
for zla in "http://x.sk/kiosk" "https://x.sk/iné" "https://x.sk/kiosk bonus" 'https://x.sk/kiosk";rm' "https://x.sk/kiosk?a=1" "https://x y/kiosk"; do
  if spusti --ucet $ucet --url "$zla"; then zlyhalo "prešla zlá adresa: $zla"; else [ ! -e "$UNIT" ] || zlyhalo "zlá adresa zapísala službu: $zla"; fi
done
ok "zlé adresy sa odmietli a nič sa nezapísalo"
# účet a očakávaná správa (rôzne dôvody sa nesmú zamieňať)
while IFS='|' read -r zly sprava; do
  if spusti --ucet "$zly"; then zlyhalo "prešiel zlý účet: $zly"; else grep -q "$sprava" "$T/out.txt" && [ ! -e "$UNIT" ] || zlyhalo "účet '$zly': čakala sa správa '$sprava', je: $(cat "$T/out.txt")"; fi
done <<'ZOZNAM'
root|nesmie bežať pod root
Zly Ucet|neplatné znaky
../x|neplatné znaky
$(id)|neplatné znaky
neexistuje-xyz|neexistuje
ZOZNAM
if getent passwd daemon >/dev/null; then
  if spusti --ucet daemon; then zlyhalo "prešiel systémový účet daemon"; else grep -q "je systémový" "$T/out.txt" && [ ! -e "$UNIT" ] && ok "systémový účet sa odmietne" || zlyhalo "systémový účet: zlá správa"; fi
fi
ok "zlé účty sa odmietli so správnou správou"
if spusti --ucet $ucet --neznamy; then zlyhalo "prešiel neznámy argument"; else ok "neznámy argument sa odmietne"; fi

# 3. správca prihlasovania
if LAB_KIOSK_DM=1 spusti --ucet $ucet; then zlyhalo "prešlo so správcom prihlasovania"; else grep -q "display-manager" "$T/out.txt" && [ ! -e "$UNIT" ] && ok "so správcom prihlasovania sa odmietne a nič nezmení" || zlyhalo "správca prihlasovania: zlá správa"; fi

# 4. čistá inštalácia
if spusti --ucet $ucet; then ok "inštalácia prešla"; else zlyhalo "inštalácia zlyhala: $(cat "$T/out.txt")"; fi
grep -qx "KIOSK_URL=https://offline-dochs.lovable.app/kiosk" "$NAST" && ok "predvolená adresa" || zlyhalo "predvolená adresa"
grep -qx "User=$ucet" "$UNIT" && ok "služba beží pod zadaným účtom" || zlyhalo "účet v službe"
! grep -q "__UCET__" "$UNIT" && ok "žiadny nenahradený zástupný znak" || zlyhalo "zástupný znak ostal"
for riadok in "^PAMName=login$" "^TTYPath=/dev/tty1$" "^Conflicts=getty@tty1.service$" "^Restart=always$" "^WantedBy=multi-user.target$" "^EnvironmentFile=/etc/default/lab-kiosk$"; do
  grep -q "$riadok" "$UNIT" || zlyhalo "v službe chýba $riadok"
done
vykonaj=$(grep '^ExecStart=' "$UNIT")
case "$vykonaj" in
  'ExecStart=/usr/bin/cage -s -- /snap/bin/chromium --kiosk --no-first-run '*'--ozone-platform=wayland ${KIOSK_URL}') ok "príkaz štartu (cage, Chromium --kiosk, adresa z prostredia)" ;;
  *) zlyhalo "príkaz štartu: $vykonaj" ;;
esac
[ "$(stat -c %a "$UNIT")" = "644" ] && ok "práva služby 644" || zlyhalo "práva služby"

# 5. opakovanie nemení nastavenie ani nerobí zálohu; --url prepíše a zálohuje
spusti --ucet $ucet; ls "$T"/etc/default | grep -q zaloha && zlyhalo "opakovanie spravilo zálohu" || ok "opakovanie nemení nastavenie"
spusti --ucet $ucet --url "https://kiosk.example.org:8443/kiosk" && grep -qx "KIOSK_URL=https://kiosk.example.org:8443/kiosk" "$NAST" && ok "--url prepíše adresu" || zlyhalo "--url"
ls "$T"/etc/default | grep -q "lab-kiosk.zaloha-" && ok "pôvodné nastavenie sa zálohovalo" || zlyhalo "záloha nastavenia"
spusti --ucet $ucet; grep -qx "KIOSK_URL=https://kiosk.example.org:8443/kiosk" "$NAST" && ok "bez --url sa adresa ponechá" || zlyhalo "adresa sa bez --url zmenila"

# 6. odinštalovanie
spusti --odinstaluj && [ ! -e "$UNIT" ] && [ -e "$NAST" ] && ok "odinštalovanie odstráni službu a ponechá nastavenie" || zlyhalo "odinštalovanie"
spusti --odinstaluj && ok "odinštalovanie je opakovateľné" || zlyhalo "druhé odinštalovanie"

[ "$zle" = 0 ] && echo "HOTOVO: všetky skúšky prešli" || { echo "NIEKTORÁ SKÚŠKA ZLYHALA"; exit 1; }
