#!/usr/bin/env bash
# Kiosk: aktualizácie Ubuntu a Chromia len na pokyn (mobilné dáta) a spotreba dát.
#
#   sudo bash aktualizacie.sh --stav         # len čítanie: režim, posledná aktualizácia, prenesené dáta od štartu
#   sudo bash aktualizacie.sh --riadene      # vypne automatické sťahovanie; odvtedy aktualizuje len --aktualizuj
#   sudo bash aktualizacie.sh --aktualizuj   # zastaví kiosk, aktualizuje Ubuntu a snapy (aj Chromium), kiosk znova spustí
#   sudo bash aktualizacie.sh --automaticke  # návrat k automatickým aktualizáciám
#
# Čo mení --riadene: vypne časovače CASOVACE (len tie, ktoré bežia; zoznam si zapíše pre návrat), zapíše APT_SUBOR a pozastaví automatické
# aktualizácie snapov („snap refresh --hold“; ručná aktualizácia tým blokovaná nie je). Nemení: balíky, sieť, SSH, firewall, čítačku, účty ani heslá.
# Pozor: bez automatických aktualizácií nechodia ani bezpečnostné opravy. --aktualizuj treba spustiť aspoň raz za mesiac, --stav na to upozorní.
# --aktualizuj beží nezávisle od spojenia SSH (záznam ZAZNAM), takže výpadok Wi-Fi ju nepreruší. Balíky Ubuntu stiahne, kým kiosk beží; pri inštalácii a pri Chromiu kiosk neprijíma razenia (rádovo minúty);
# neodoslané razenia v profile prehliadača ostávajú. Reštart počítača skript nerobí, len ho odporučí.
set -euo pipefail

# Len pre skúšky (test-aktualizacie.sh): cesty pod predponou, bez kontroly root.
KOREN="${LAB_AKT_KOREN:-}"
APT_SUBOR="$KOREN/etc/apt/apt.conf.d/99lab-kiosk-aktualizacie"
STAV_ADR="$KOREN/var/lib/lab-kiosk-aktualizacie"
ZAZNAM="$KOREN/var/log/lab-kiosk-aktualizacia.log"
SIET="$KOREN/sys/class/net"
RESTART="$KOREN/run/reboot-required"
SLUZBA="lab-kiosk.service"
CASOVACE="apt-daily.timer apt-daily-upgrade.timer fwupd-refresh.timer motd-news.timer update-notifier-download.timer"
MAX_DNI=35
POKUSOV=10

chyba() { echo "CHYBA: $*" >&2; exit 1; }
root() { [ -n "$KOREN" ] || [ "$(id -u)" = 0 ] || chyba "spustite cez sudo"; }
riadene() { [ -e "$APT_SUBOR" ]; }
# prenesené bajty (prijaté + odoslané) cez skutočné sieťové karty od štartu počítača
bajty() {
  local r spolu=0 a b
  for r in "$SIET"/*; do
    [ -e "$r/device" ] || continue
    a=$(cat "$r/statistics/rx_bytes" 2>/dev/null || echo 0); b=$(cat "$r/statistics/tx_bytes" 2>/dev/null || echo 0)
    spolu=$((spolu + a + b))
  done
  echo "$spolu"
}
# Priebežné meranie do súboru $1, kým existuje $1.bezi. Počítadlo karty sa môže počas aktualizácie vynulovať (USB Wi-Fi sa odpojí a pripojí),
# preto sa sčítavajú prírastky; pokles znamená nový začiatok od nuly.
meraj() {
  local minule teraz spolu=0
  minule=$(bajty)
  while [ -e "$1.bezi" ]; do
    sleep "${LAB_AKT_KROK:-2}"
    teraz=$(bajty)
    if [ "$teraz" -ge "$minule" ]; then spolu=$((spolu + teraz - minule)); else spolu=$((spolu + teraz)); fi
    minule=$teraz
    echo "$spolu" >"$1"
  done
}
mb() { echo "$(($1 / 1000000)) MB"; }

stav() {
  local dni posledna sek b
  if riadene; then echo "Režim: riadené (sťahuje sa len cez --aktualizuj)"; else echo "Režim: automatické (Ubuntu a Chromium sa sťahujú samy)"; fi
  if posledna=$(cat "$STAV_ADR/posledna" 2>/dev/null) && [[ "$posledna" =~ ^[0-9]+$ ]]; then
    dni=$((($(date +%s) - posledna) / 86400))
    echo "Posledná aktualizácia týmto skriptom: $(date -d "@$posledna" '+%d. %m. %Y %H:%M') (pred $dni dňami)"
    if riadene && [ "$dni" -gt "$MAX_DNI" ]; then echo "POZOR: chýbajú bezpečnostné opravy, spustite --aktualizuj."; fi
  else
    echo "Posledná aktualizácia týmto skriptom: ešte nebola"
    if riadene; then echo "POZOR: spustite --aktualizuj."; fi
  fi
  echo "Snapy: $(snap refresh --time 2>/dev/null | tr '\n' ' ' || true)"
  if [ -e "$RESTART" ]; then echo "POZOR: počítač čaká na reštart (sudo reboot)."; fi
  sek=$(cut -d. -f1 "$KOREN/proc/uptime"); b=$(bajty)
  echo "Prenesené dáta od štartu ($((sek / 3600)) h): najmenej $(mb "$b") (po výpadku Wi-Fi karty počíta od nuly)"
  if [ "$sek" -ge 86400 ]; then echo "Priemer: $(mb $((b * 86400 / sek))) za deň, $(mb $((b * 86400 / sek * 30))) za 30 dní"; fi
}

zapni_riadene() {
  local c
  mkdir -p "$STAV_ADR" "$(dirname "$APT_SUBOR")"
  snap refresh --hold >/dev/null || chyba "snap refresh --hold zlyhal; nič som nezmenil"
  touch "$STAV_ADR/casovace"
  for c in $CASOVACE; do
    systemctl is-enabled --quiet "$c" 2>/dev/null || continue
    systemctl disable --now "$c" >/dev/null 2>&1 || chyba "časovač $c sa nepodarilo vypnúť; skript spustite znova"
    grep -qxF "$c" "$STAV_ADR/casovace" || echo "$c" >>"$STAV_ADR/casovace"
  done
  printf '%s\n' '// tools/kiosk/aktualizacie.sh --riadene; návrat: --automaticke' 'APT::Periodic::Enable "0";' >"$APT_SUBOR"
  echo "OK: automatické aktualizácie sú vypnuté. Aspoň raz za mesiac spustite: sudo bash $0 --aktualizuj"
}

zapni_automaticke() {
  local c
  snap refresh --unhold >/dev/null || chyba "snap refresh --unhold zlyhal; nič som nezmenil"
  if [ -e "$STAV_ADR/casovace" ]; then
    while IFS= read -r c; do
      case " $CASOVACE " in *" $c "*) systemctl enable --now "$c" >/dev/null 2>&1 || chyba "časovač $c sa nepodarilo zapnúť; skript spustite znova" ;; esac
    done <"$STAV_ADR/casovace"
  fi
  rm -f "$APT_SUBOR" "$STAV_ADR/casovace"
  echo "OK: automatické aktualizácie sú zapnuté."
}

# Príkaz zopakuje, kým neprejde: najviac POKUSOV-krát s prestávkou (USB Wi-Fi pri dlhom sťahovaní vypadáva; apt pokračuje od miesta, kde skončil).
opakuj() {
  local i
  for ((i = 1; i <= POKUSOV; i++)); do
    if "$@"; then return 0; fi
    [ "$i" -lt "$POKUSOV" ] || break
    echo "Nepodarilo sa ($i. pokus z $POKUSOV), o chvíľu skúsim znova."
    sleep "${LAB_AKT_CAKAJ:-30}"
  done
  return 1
}

# Vlastná aktualizácia; volá ju --aktualizuj ako samostatný proces so záznamom do súboru.
aktualizuj_vnutri() {
  local meranie
  BEZAL=0
  MERANIE="$STAV_ADR/meranie"
  mkdir -p "$STAV_ADR"
  echo 0 >"$MERANIE"
  touch "$MERANIE.bezi"
  meraj "$MERANIE" &
  meranie=$!
  if systemctl is-active --quiet "$SLUZBA"; then BEZAL=1; fi
  # kiosk sa spustí znova pri každom konci, aj po chybe
  spusti_kiosk() { rm -f "$MERANIE.bezi"; if [ "$BEZAL" = 1 ]; then systemctl start "$SLUZBA" && echo "OK: kiosk znova beží" || echo "CHYBA: kiosk sa nespustil: sudo systemctl start $SLUZBA"; fi; }
  trap spusti_kiosk EXIT
  export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a
  echo "== Sťahujem Ubuntu (kiosk zatiaľ beží)"
  opakuj apt-get -q -o APT::Update::Error-Mode=any update || chyba "zoznam balíkov sa nepodarilo stiahnuť; nič sa nezmenilo"
  opakuj apt-get -q -y --with-new-pkgs --download-only upgrade || chyba "balíky sa nepodarilo stiahnuť; nič sa nenainštalovalo, skúste neskôr"
  if [ "$BEZAL" = 1 ]; then echo "== Zastavujem kiosk"; systemctl stop "$SLUZBA"; fi
  echo "== Inštalujem Ubuntu"
  # bez --with-new-pkgs by sa nové jadro (potrebuje nový balík) vynechalo
  apt-get -q -y --with-new-pkgs -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold upgrade
  apt-get -q clean
  echo "== Snapy (Chromium)"
  opakuj snap refresh || chyba "snapy sa nepodarilo aktualizovať; Ubuntu je hotové, spustite --aktualizuj neskôr znova"
  if riadene; then snap refresh --hold >/dev/null; fi
  date +%s >"$STAV_ADR/posledna"
  rm -f "$MERANIE.bezi"
  wait "$meranie" || true
  echo "OK: aktualizované, prenesené dáta: $(mb "$(cat "$MERANIE")")"
  if [ -e "$RESTART" ]; then echo "POZOR: treba reštart počítača: sudo reboot"; fi
}

case "${1:-}" in
  --stav) root; stav ;;
  --riadene) root; zapni_riadene ;;
  --automaticke) root; zapni_automaticke ;;
  --aktualizuj)
    root
    mkdir -p "$STAV_ADR" "$(dirname "$ZAZNAM")"
    exec 9>"$STAV_ADR/zamok"
    flock -n 9 || chyba "aktualizácia už beží; priebeh: sudo tail -f $ZAZNAM"
    : >"$ZAZNAM"
    setsid bash "$0" --vnutri >"$ZAZNAM" 2>&1 </dev/null &
    p=$!
    exec 9>&-
    tail --pid="$p" -n +1 -f "$ZAZNAM" &
    t=$!
    kod=0; wait "$p" || kod=$?
    wait "$t" || true
    [ "$kod" = 0 ] || chyba "aktualizácia zlyhala (kód $kod); záznam: $ZAZNAM"
    ;;
  --vnutri) root; aktualizuj_vnutri ;;
  *) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
