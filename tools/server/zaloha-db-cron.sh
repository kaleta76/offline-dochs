#!/bin/bash
# zaloha-db-cron.sh - pravidelna zaloha databazy: zapne, vypne a skontroluje denny cron, ktory spusta zaloha-db.sh.
# Obidva skripty maju byt v tom istom priecinku (napr. ~). Spusta ich pouzivatel servera (nie root), skript nepouziva sudo.
#
# Pouzitie:
#   bash zaloha-db-cron.sh instaluj [HH:MM]   zapne dennu zalohu (predvolene 02:30); najprv urobi jednu skusobnu zalohu
#   bash zaloha-db-cron.sh odstran            vypne dennu zalohu (zalohy a log ostanu)
#   bash zaloha-db-cron.sh stav               ukaze, ci je cron zapnuty, posledne zapisy v logu a stari najnovsej zalohy
#
# Co sa zmeni: v crontabe tohto pouzivatela pribudne (alebo sa nahradi) jediny riadok oznaceny `# offline-dochs-zaloha-db`:
#   MM HH * * * bash /cesta/zaloha-db.sh --tiho # offline-dochs-zaloha-db
# Ostatne riadky crontabu sa nemenia. Zalohy su v ~/zalohy-db (alebo ZALOHA_DIR), uchova sa 14 najnovsich (ZALOHA_POCET).
# Premenne ZALOHA_DIR, ZALOHA_POCET a ZALOHA_KLUC sa do cronu neprenasaju samy: ak ich chces, zadaj ich pri instaluj (zapisu sa do riadku).
# Sifrovanie: ak existuje ~/zaloha-kluc.pub, cron ho pouzije sam (pozri zaloha-db.sh).
# Cron zapisuje vysledok do zaloha.log; kod ukoncenia prikazu `stav` je 1, ak posledna zaloha zlyhala alebo je starsia ako 36 hodin.
set -eu -o pipefail

ZNACKA='# offline-dochs-zaloha-db'
HERE=$(cd "$(dirname "$0")" && pwd)
ZALOHA="$HERE/zaloha-db.sh"
DEST=${ZALOHA_DIR:-$HOME/zalohy-db}
chyba() { echo "CHYBA: $1" >&2; exit 1; }
[ "$(id -u)" != 0 ] || chyba "spusti ako bezny pouzivatel servera, nie ako root (zalohy by patrili rootovi)"
command -v crontab >/dev/null 2>&1 || chyba "chyba prikaz crontab (balik cron: sudo apt install cron)"

terajsi() { crontab -l 2>/dev/null | grep -vF "$ZNACKA" || true; }

akcia=${1:-}
case "$akcia" in
  instaluj)
    CAS=${2:-02:30}
    case "$CAS" in [0-2][0-9]:[0-5][0-9]) ;; *) chyba "cas zadaj ako HH:MM, napr. 02:30" ;; esac
    HOD=${CAS%%:*}; MIN=${CAS##*:}
    [ "$HOD" -le 23 ] || chyba "hodina musi byt 00 az 23"
    [ -r "$ZALOHA" ] || chyba "vedla tohto skriptu chyba zaloha-db.sh ($ZALOHA)"
    docker info >/dev/null 2>&1 || chyba "pouzivatel $(id -un) nie je v skupine docker; cron nema kto zadat heslo sudo. Pridaj ho (sudo usermod -aG docker $(id -un)), odhlas sa a prihlas"
    echo "== skusobna zaloha (ak zlyha, cron sa nezapne)"
    bash "$ZALOHA" || chyba "skusobna zaloha zlyhala, cron sa nezapol"
    PREFIX=""
    [ -z "${ZALOHA_DIR:-}" ] || PREFIX="ZALOHA_DIR='$ZALOHA_DIR' "
    [ -z "${ZALOHA_POCET:-}" ] || PREFIX="${PREFIX}ZALOHA_POCET='$ZALOHA_POCET' "
    [ -z "${ZALOHA_KLUC:-}" ] || PREFIX="${PREFIX}ZALOHA_KLUC='$ZALOHA_KLUC' "
    RIADOK="$((10#$MIN)) $((10#$HOD)) * * * ${PREFIX}bash '$ZALOHA' --tiho $ZNACKA"
    NOVY=$(terajsi; echo "$RIADOK")
    printf '%s\n' "$NOVY" | crontab -
    echo "OK: denna zaloha zapnuta o $CAS"
    echo "    $RIADOK"
    echo "    kontrola: bash $0 stav"
    ;;
  odstran)
    if crontab -l 2>/dev/null | grep -qF "$ZNACKA"; then
      NOVY=$(terajsi)
      if [ -z "$NOVY" ]; then crontab -r; else printf '%s\n' "$NOVY" | crontab -; fi
      echo "OK: denna zaloha vypnuta (zalohy a log ostali v $DEST)"
    else
      echo "Denna zaloha nebola zapnuta, nic sa nezmenilo."
    fi
    ;;
  stav)
    RC=0
    RIADOK=$(crontab -l 2>/dev/null | grep -F "$ZNACKA" || true)
    if [ -n "$RIADOK" ]; then echo "cron: zapnuty"; echo "      $RIADOK"; else echo "cron: VYPNUTY"; fi
    if [ -s "$DEST/zaloha.log" ]; then
      echo "log ($DEST/zaloha.log), posledne zapisy:"
      tail -n 5 "$DEST/zaloha.log" | sed 's/^/      /'
      tail -n 1 "$DEST/zaloha.log" | grep -q ' OK ' || { echo "POZOR: posledny zapis nie je OK"; RC=1; }
    else
      echo "log: este neexistuje"
      [ -z "$RIADOK" ] || RC=1
    fi
    NAJNOVSIA=$(find "$DEST" -maxdepth 1 -type f \( -name '*-db-*.dump' -o -name '*-db-*.dump.age' \) -printf '%T@ %f\n' 2>/dev/null | sort -rn | head -n 1 || true)
    if [ -n "$NAJNOVSIA" ]; then
      T=${NAJNOVSIA%% *}; T=${T%%.*}
      VEK=$(( ( $(date +%s) - T ) / 3600 ))
      echo "najnovsia zaloha: ${NAJNOVSIA#* } (stara $VEK h)"
      [ "$VEK" -le 36 ] || { [ -z "$RIADOK" ] || { echo "POZOR: najnovsia zaloha je starsia ako 36 hodin"; RC=1; }; }
    else
      echo "najnovsia zaloha: ziadna"
      [ -z "$RIADOK" ] || RC=1
    fi
    exit "$RC"
    ;;
  *)
    sed -n '2,15p' "$0"
    exit 2
    ;;
esac
