#!/bin/bash
# upozornenia.sh - posle mail, ked zlyha alebo chyba zaloha databazy, dochadza disk alebo neodpoveda databaza (vlastny server aj dev-linux).
# Spusta ho pouzivatel servera (nie root), musi byt v skupine docker. Potrebuje migraciu 0051.
#
# Pouzitie:
#   bash upozornenia.sh posta       spyta sa na odosielaciu postu a ulozi ju do ~/.upozornenia/posta.cfg (prava 600)
#   bash upozornenia.sh instaluj    zapne kontrolu kazdych 5 minut (jeden riadok v crontabe)
#   bash upozornenia.sh stav        ukaze posledny vysledok
#   bash upozornenia.sh odstran     kontrolu vypne
#   bash upozornenia.sh beh         jedna kontrola (toto spusta cron)
#
# Kam sa posiela: adresa zo Spravy v aplikacii (Upozornenie na zalohu). Odtial sa da vyziadat aj skusobny mail.
# Kedy: hned pri novom probleme, potom raz za 24 hodin, kym trva, a raz, ked je znova v poriadku. Vypadok databazy az po 15 minutach.
# Gmail: smtp.gmail.com, port 465, cela adresa a "heslo aplikacie" (nie bezne heslo; vytvori sa v ucte Google pri zapnutom overeni v 2 krokoch).
# Mail nema osobne udaje. Heslo je len v posta.cfg, nevypisuje sa a nie je v zozname procesov. Nedavaj ho do Gitu ani do chatu.
# Neohlasi vypadok celeho servera alebo internetu: to musi sledovat iny stroj.
set -eu -o pipefail
umask 077
ZNACKA='# offline-dochs-upozornenia'
HERE=$(cd "$(dirname "$0")" && pwd)
D=$HOME/.upozornenia
CFG=$D/posta.cfg
ZAL=${ZALOHA_DIR:-$HOME/zalohy-db}
RE_MAIL='^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$'
chyba() { echo "CHYBA: $1" >&2; exit 1; }
[ "$(id -u)" != 0 ] || chyba "spusti ako bezny pouzivatel servera, nie ako root"
mkdir -p "$D"
ostatne() { crontab -l 2>/dev/null | grep -vF "$ZNACKA" || true; }
log() { echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "$D/upozornenia.log"; tail -n 500 "$D/upozornenia.log" > "$D/log.tmp" && mv "$D/log.tmp" "$D/upozornenia.log"; }

# --- databaza
C=""; PGA=()
pripoj() {
  C=${DB_CONTAINER:-$(docker ps --format '{{.Names}}' 2>/dev/null | grep -E '^(supabase-db|supabase_db_.+)$' | head -n 1 || true)}
  [ -n "$C" ] || return 1
  local u h
  for u in supabase_admin postgres; do for h in "" 127.0.0.1; do
    PGA=(-U "$u"); [ -z "$h" ] || PGA=(-h "$h" -U "$u")
    if timeout 20 docker exec "$C" psql "${PGA[@]}" -d postgres -Atqc 'select 1' >/dev/null 2>&1; then return 0; fi
  done; done
  return 1
}
sql() { timeout 30 docker exec -i "$C" psql "${PGA[@]}" -d postgres -X -At -q -v ON_ERROR_STOP=1 -f - <<< "$1"; }

# --- mail: posli ADRESA PREDMET TEXT
posli() {
  [ -r "$CFG" ] || { log "posta nie je nastavena"; return 1; }
  local od
  od=$(sed -n 's/^mail-from = "\(.*\)"$/\1/p' "$CFG")
  printf 'From: Dochadzka <%s>\r\nTo: <%s>\r\nSubject: %s\r\nDate: %s\r\nMessage-ID: <%s.%s@dochadzka>\r\nMIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Transfer-Encoding: 8bit\r\n\r\n%s\r\n' \
    "$od" "$1" "$2" "$(LC_ALL=C date -R)" "$(date +%s)" "$RANDOM$RANDOM" "${3//$'\n'/$'\r\n'}" > "$D/mail.tmp"
  if curl -q -sS --max-time 60 -K "$CFG" --mail-rcpt "$1" -T "$D/mail.tmp" >/dev/null 2> "$D/chyba.tmp"; then rm -f "$D/mail.tmp"; return 0; fi
  log "mail neodisiel: $(tr -d '\r\n' < "$D/chyba.tmp" | cut -c1-200)"
  rm -f "$D/mail.tmp"
  return 1
}

text_problemu() {
  case "$1" in
    zlyhala) echo "Posledná záloha databázy zlyhala. Dôvod je v súbore zaloha.log v priečinku so zálohami." ;;
    stara) echo "Najnovšia záloha databázy je staršia ako 26 hodín." ;;
    ziadna) echo "Na serveri nie je žiadna záloha databázy." ;;
    nezapnuta) echo "Denná záloha databázy nie je zapnutá." ;;
    disk) echo "Na disku so zálohami je menej ako 10 % voľného miesta." ;;
    databaza) echo "Databáza dochádzky neodpovedá aspoň 15 minút. Razenia z kiosku a aplikácie čakajú v zariadeniach." ;;
  esac
}

beh() {
  exec 9> "$D/zamok"; flock -n 9 || exit 0
  local problem="" najn cas="" n db=1 host riadky="" minuly="" kedy=0 teraz text predmet id mail test vsetky ok
  teraz=$(date +%s); host=$(hostname -s)
  najn=$(find "$ZAL" -maxdepth 1 -type f \( -name '*-db-*.dump' -o -name '*-db-*.dump.age' \) -printf '%T@\n' 2>/dev/null | sort -rn | head -n 1 || true)
  cas=${najn%%.*}
  if ! crontab -l 2>/dev/null | grep -q 'offline-dochs-zaloha-db'; then problem=nezapnuta
  elif [ -s "$ZAL/zaloha.log" ] && ! tail -n 1 "$ZAL/zaloha.log" | grep -q ' OK '; then problem=zlyhala
  elif [ -z "$cas" ]; then problem=ziadna
  elif [ $(( teraz - cas )) -gt 93600 ]; then problem=stara
  elif [ "$(df -P "$ZAL" | awk 'NR==2 { sub("%", "", $5); print $5 }')" -gt 90 ]; then problem=disk; fi

  # adresy z databazy; ich kopia sa pouzije, ked databaza neodpoveda
  if pripoj && riadky=$(sql "INSERT INTO dochs_server.state (checked_at, backup_at, problem) VALUES (now(), to_timestamp(${cas:-NULL}), NULLIF('$problem', ''))
      ON CONFLICT (one) DO UPDATE SET checked_at = excluded.checked_at, backup_at = excluded.backup_at, problem = excluded.problem;
      SELECT organization_id || ' ' || email || ' ' || (test_at IS NOT NULL) FROM dochs_server.alerts;" 2>/dev/null); then
    printf '%s\n' "$riadky" > "$D/adresy"; rm -f "$D/vypadok"
  else
    db=0; n=$(( $(cat "$D/vypadok" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$D/vypadok"
    # prve dve kontroly mozu byt len restart: vtedy sa nic nemeni
    [ "$n" -ge 3 ] || return 0
    problem=databaza
  fi

  [ ! -s "$D/poslane" ] || read -r minuly kedy < "$D/poslane" || true
  [ "$minuly" != - ] || minuly=""
  vsetky=0; predmet=""; text=""
  if [ -n "$problem" ] && { [ "$problem" != "$minuly" ] || [ $(( teraz - kedy )) -ge 86400 ]; }; then
    vsetky=1; predmet="Dochadzka $host: treba zasah"; text="$(text_problemu "$problem")"
  elif [ -z "$problem" ] && [ -n "$minuly" ]; then
    vsetky=1; predmet="Dochadzka $host: znova v poriadku"; text="Zálohy aj databáza sú znova v poriadku."
  fi
  ok=0
  while read -r id mail test; do
    [[ "$id" =~ ^[0-9a-f-]{36}$ && "$mail" =~ $RE_MAIL ]] || continue
    if [ "$vsetky" = 0 ]; then
      { [ "$test" = true ] && [ "$db" = 1 ]; } || continue
      predmet="Dochadzka $host: skusobny mail"; text="Upozornenia zo servera $host fungujú. Tento mail ste si vyžiadali v Správe."
    fi
    if posli "$mail" "$predmet" "$text"$'\n\n'"Server: $host"$'\n'"Čas: $(date '+%d.%m.%Y %H:%M')"; then
      ok=1; log "mail odisiel: $predmet"
      [ "$db" = 0 ] || sql "UPDATE dochs_server.alerts SET sent_at = now(), failed_at = NULL, test_at = NULL WHERE organization_id = '$id'" >/dev/null || true
    else
      [ "$db" = 0 ] || sql "UPDATE dochs_server.alerts SET failed_at = now(), test_at = NULL WHERE organization_id = '$id'" >/dev/null || true
    fi
  done < <(cat "$D/adresy" 2>/dev/null || true)
  # ked neodislo nikomu (vypadok posty, ziadna adresa), skusi sa znova pri dalsej kontrole
  if [ "$vsetky" = 1 ] && [ "$ok" = 1 ]; then echo "${problem:--} $teraz" > "$D/poslane"; log "stav: ${problem:-v poriadku}"; fi
}

case "${1:-}" in
  posta)
    command -v curl >/dev/null 2>&1 || chyba "chyba program curl (sudo apt install curl)"
    read -r -p "SMTP server [smtp.gmail.com]: " S; S=${S:-smtp.gmail.com}
    read -r -p "Port [465]: " P; P=${P:-465}
    read -r -p "Adresa, z ktorej sa posiela (aj prihlasovacie meno): " U
    read -r -s -p "Heslo aplikacie (nezobrazi sa): " H; echo
    [[ "$S" =~ ^[A-Za-z0-9.-]+$ && "$P" =~ ^[0-9]+$ && "$U" =~ $RE_MAIL ]] || chyba "server, port alebo adresa nema spravny tvar, nic sa neulozilo"
    H=${H// /}
    [ -n "$H" ] || chyba "heslo je prazdne, nic sa neulozilo"
    H=${H//\\/\\\\}; H=${H//\"/\\\"}
    SCH=smtp; [ "$P" != 465 ] || SCH=smtps
    printf 'url = "%s://%s:%s"\nssl-reqd\nmail-from = "%s"\nuser = "%s:%s"\n' "$SCH" "$S" "$P" "$U" "$U" "$H" > "$CFG.nove"
    chmod 600 "$CFG.nove"; mv "$CFG.nove" "$CFG"
    echo "OK: ulozene. Teraz: bash $0 instaluj, potom v aplikacii Sprava zadaj adresu a daj Poslat skusobny mail."
    ;;
  instaluj)
    [ -r "$CFG" ] || chyba "najprv: bash $0 posta"
    docker info >/dev/null 2>&1 || chyba "pouzivatel $(id -un) nie je v skupine docker"
    pripoj || chyba "databaza neodpoveda"
    [ "$(sql "SELECT to_regclass('dochs_server.alerts') IS NOT NULL")" = t ] || chyba "v databaze chyba migracia 0051"
    { ostatne; echo "*/5 * * * * bash '$HERE/upozornenia.sh' beh >/dev/null 2>&1 $ZNACKA"; } > "$D/cron.tmp"
    crontab - < "$D/cron.tmp"; rm -f "$D/cron.tmp"
    beh
    echo "OK: kontrola bezi kazdych 5 minut."
    ;;
  odstran)
    ostatne > "$D/cron.tmp"
    if [ -s "$D/cron.tmp" ]; then crontab - < "$D/cron.tmp"; else crontab -r 2>/dev/null || true; fi
    rm -f "$D/cron.tmp"
    echo "OK: kontrola je vypnuta. Nastavenie posty ostalo v $CFG."
    ;;
  stav)
    if crontab -l 2>/dev/null | grep -qF "$ZNACKA"; then echo "kontrola: zapnuta"; else echo "kontrola: VYPNUTA"; fi
    if [ -r "$CFG" ]; then echo "posta: nastavena"; else echo "posta: NENASTAVENA"; fi
    echo "adries: $(grep -c '@' "$D/adresy" 2>/dev/null || true)"
    tail -n 5 "$D/upozornenia.log" 2>/dev/null | sed 's/^/   /' || true
    ;;
  beh) beh ;;
  *) sed -n '2,20p' "$0"; exit 2 ;;
esac
