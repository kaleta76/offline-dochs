#!/bin/bash
# zaloha-db.sh - zaloha databazy Supabase na tomto serveri (vlastny server aj dev-linux). Databazu len cita, nic v nej nemeni.
#
# Pouzitie:   bash zaloha-db.sh [STITOK] [--tiho]
#   STITOK    volitelny text do nazvu zalohy (pismena, cisla, - a _), napr. pred-0024. Zalohy so stitkom sa nikdy nemazu same.
#   --tiho    vypisuje len chyby (na cron). Vysledok sa vzdy zapise aj do zaloha.log v priecinku so zalohami.
#
# Co robi:
#   1. najde kontajner databazy (vlastný server: supabase-db, dev-linux: supabase_db_...), skontroluje volne miesto,
#   2. vytvori pg_dump -Fc celej databazy `postgres` do <priecinok>/<stroj>-db-RRRR-MM-DD_HHMMSS[-STITOK].dump (prava 600),
#   3. overi ju (pg_restore -l: archiv sa da precitat, su v nom udaje public.punches a auth.users),
#   4. ak je zadany verejny SSH kluc (ZALOHA_KLUC alebo ~/zaloha-kluc.pub), zasifruje ju programom age (balik age) a nesifrovany subor zmaze;
#      vznikne <nazov>.dump.age. Server ma len verejny kluc, rozsifrovat ju vie len ten, kto ma sukromny kluc (nikdy ho sem nekopiruj),
#   5. zapise subor .sha256 a zmaze najstarsie zalohy BEZ stitku, ak je ich viac ako ZALOHA_POCET. Nova zaloha musi byt overena skor,
#      nez sa nieco zmaze.
#
# Rozsifrovanie (na pocitaci so sukromnym klucom, age: winget install --id FiloSottile.age):
#   age -d -o subor.dump -i <sukromny kluc> subor.dump.age      (pg_restore -l subor.dump ukaze obsah; -o, nie presmerovanie > kvoli PowerShellu)
# age vie len kluce ssh-ed25519 a ssh-rsa (nie ecdsa ani sk-). Kluc sa zadava ako verejny subor .pub s jednym riadkom.
#
# Premenne (vsetky volitelne): ZALOHA_DIR (predvolene ~/zalohy-db), ZALOHA_POCET (14), ZALOHA_KLUC (predvolene ~/zaloha-kluc.pub,
# ak existuje), DB_CONTAINER, DB_USER.
# Kod ukoncenia: 0 = zaloha je hotova a overena, 1 = chyba (nic sa nezmazalo), 2 = zle pouzitie.
#
# Do cronu (az ked sa rozhodnes, skript sam nic neplanuje; pouzivatel musi byt v skupine docker, cron nema kto zadat heslo sudo):
#   30 2 * * *  bash $HOME/zaloha-db.sh --tiho
#
# POZOR: zaloha obsahuje ucty a odtlacky hesiel. Nepatri do Gitu, do chatu ani do projektu. Je na tom istom disku ako databaza,
# preto ju casom skopiruj aj inam (iba sifrovane, napr. 7-Zip s heslom, ktore pises len ty).
set -eu -o pipefail
umask 077

TIHO=0
STITOK=""
for a in "$@"; do
  case "$a" in
    --tiho) TIHO=1 ;;
    -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
    -*) echo "CHYBA: neznamy prepinac $a" >&2; exit 2 ;;
    *) STITOK=$a ;;
  esac
done
case "$STITOK" in *[!A-Za-z0-9_-]*) echo "CHYBA: stitok smie mat len pismena, cisla, - a _" >&2; exit 2 ;; esac
POCET=${ZALOHA_POCET:-14}
case "$POCET" in ''|*[!0-9]*) echo "CHYBA: ZALOHA_POCET musi byt cislo" >&2; exit 2 ;; esac

DEST=${ZALOHA_DIR:-$HOME/zalohy-db}
say() { [ "$TIHO" = 1 ] || echo "$@"; }
chyba() {
  echo "CHYBA: $1" >&2
  if [ -d "$DEST" ]; then echo "$(date '+%Y-%m-%d %H:%M:%S') CHYBA $1" >> "$DEST/zaloha.log"; fi
  exit 1
}
TMP=""
TMPAGE=""
TOCF=""
trap 'rm -f "$TMP" "$TMPAGE" "$TOCF"' EXIT

# Ak pouzivatel nie je v skupine docker, pouzije sa sudo (v cron-e to nepojde, tam treba skupinu docker).
D=docker
docker info >/dev/null 2>&1 || D="sudo docker"

# 0. sifrovanie: verejny kluc a program age (kontrola hned, aby sa chyba neobjavila az po dumpe)
KLUC=${ZALOHA_KLUC:-}
[ -n "$KLUC" ] || { [ ! -e "$HOME/zaloha-kluc.pub" ] || KLUC="$HOME/zaloha-kluc.pub"; }
if [ -n "$KLUC" ]; then
  [ -r "$KLUC" ] || chyba "verejny kluc $KLUC sa neda citat"
  command -v age >/dev/null 2>&1 || chyba "chyba program age (sudo apt install age) alebo zmaz $KLUC, ak sifrovat nechces"
  printf 'x' | age -R "$KLUC" >/dev/null 2>&1 \
    || chyba "age neprijal kluc $KLUC (moze to byt len ssh-ed25519 alebo ssh-rsa, verejna cast, subor .pub)"
fi

# 1. kontajner, pouzivatel databazy, miesto
if [ -n "${DB_CONTAINER:-}" ]; then
  C=$DB_CONTAINER
else
  NAJDENE=$($D ps --format '{{.Names}}' | grep -E '^(supabase-db|supabase_db_.+)$' || true)
  N=$(printf '%s' "$NAJDENE" | grep -c . || true)
  [ "$N" = 1 ] || chyba "najdenych kontajnerov databazy: $N (${NAJDENE//$'\n'/, }). Zadaj DB_CONTAINER=nazov"
  C=$NAJDENE
fi
# Pripojenie: najprv pouzivatel supabase_admin, potom postgres; kazdy cez socket a potom cez TCP 127.0.0.1 (v kontajneri Supabase CLI na
# dev-linux supabase_admin cez socket nepusti, cez TCP ano; na vlastnom serveri ide cez socket). Vyberie sa prve, ktore funguje.
if [ -n "${DB_USER:-}" ]; then POUZIVATELIA=("$DB_USER"); else POUZIVATELIA=(supabase_admin postgres); fi
PGA=()
for u in "${POUZIVATELIA[@]}"; do
  for h in socket tcp; do
    if [ "$h" = tcp ]; then A=(-h 127.0.0.1 -U "$u"); else A=(-U "$u"); fi
    if $D exec "$C" psql "${A[@]}" -d postgres -Atqc 'select 1' >/dev/null 2>&1; then PGA=("${A[@]}"); break 2; fi
  done
done
[ "${#PGA[@]}" -gt 0 ] || chyba "nepodarilo sa pripojit k databaze v kontajneri $C (skusene: ${POUZIVATELIA[*]}, socket aj TCP)"
VEL=$($D exec "$C" psql "${PGA[@]}" -d postgres -X -At -v ON_ERROR_STOP=1 -c "select pg_database_size('postgres')") \
  || chyba "nepodarilo sa zistit velkost databazy v kontajneri $C"
mkdir -p "$DEST"
chmod 700 "$DEST"
VOLNE_KB=$(df -Pk "$DEST" | awk 'NR==2{print $4}')
POTREBA_KB=$(( VEL / 1024 * 3 + 102400 ))
[ "$VOLNE_KB" -gt "$POTREBA_KB" ] || chyba "malo miesta v $DEST (volne $VOLNE_KB kB, treba aspon $POTREBA_KB kB)"

# 2. dump do docasneho suboru
HOST=$(hostname -s)
BASE="$HOST-db-$(date +%Y-%m-%d_%H%M%S)${STITOK:+-$STITOK}"
CIEL="$DEST/$BASE.dump"
[ ! -e "$CIEL" ] || chyba "subor $CIEL uz existuje"
TMP="$DEST/.$BASE.dump.part"
say "== zaloha databazy z kontajnera $C (pripojenie: ${PGA[*]}) do $CIEL"
$D exec "$C" pg_dump "${PGA[@]}" -d postgres -Fc > "$TMP" || chyba "pg_dump zlyhal, nic sa nezmazalo"
[ -s "$TMP" ] || chyba "pg_dump vytvoril prazdny subor, nic sa nezmazalo"

# 3. kontrola: archiv sa da precitat a su v nom dolezite tabulky
# Obsah archivu sa uklada do suboru, nie do premennej: velky obsah cez rúru a `grep -q` pod pipefail konci kodom 141 (SIGPIPE).
TOCF="$DEST/.$BASE.toc.part"
$D exec -i "$C" sh -c 'f=/tmp/zaloha-over-$$.dump; cat > "$f"; pg_restore -l "$f"; r=$?; rm -f "$f"; exit $r' < "$TMP" > "$TOCF" \
  || chyba "zaloha sa neda precitat (pg_restore -l zlyhal), subor sa zahodil"
TABULIEK=$(grep -c ' TABLE DATA ' "$TOCF" || true)
grep -q ' TABLE DATA public punches ' "$TOCF" || chyba "v zalohe chybaju udaje tabulky public.punches (obsah archivu ma $(wc -l < "$TOCF") riadkov), subor sa zahodil"
grep -q ' TABLE DATA auth users ' "$TOCF" || chyba "v zalohe chybaju udaje tabulky auth.users (obsah archivu ma $(wc -l < "$TOCF") riadkov), subor sa zahodil"
if [ -n "$KLUC" ]; then
  CIEL="$CIEL.age"
  TMPAGE="$DEST/.$BASE.dump.age.part"
  age -R "$KLUC" -o "$TMPAGE" "$TMP" || chyba "sifrovanie zlyhalo, nesifrovana zaloha sa zahodila"
  head -n 1 "$TMPAGE" | grep -aq '^age-encryption.org/v1' || chyba "sifrovany subor nema ocakavanu hlavicku, zahodil sa"
  [ "$(wc -c < "$TMPAGE")" -gt "$(wc -c < "$TMP")" ] || chyba "sifrovany subor je kratsi nez povodny, zahodil sa"
  shred -u "$TMP" 2>/dev/null || rm -f "$TMP"
  TMP="$TMPAGE"
fi
mv "$TMP" "$CIEL"
chmod 600 "$CIEL"
( cd "$DEST" && sha256sum "$(basename "$CIEL")" > "$(basename "$CIEL").sha256" )
chmod 600 "$CIEL.sha256"
VELKOST=$(wc -c < "$CIEL" | tr -d ' ')
SHA=$(cut -c1-16 "$CIEL.sha256")

# 4. rotacia: len zalohy bez stitku, az po uspesnej novej zalohe
find "$DEST" -maxdepth 1 -type f \( -name "$HOST-db-????-??-??_??????.dump" -o -name "$HOST-db-????-??-??_??????.dump.age" \) | sort -r | tail -n +$((POCET + 1)) | while read -r stara; do
  rm -f "$stara" "$stara.sha256"
  say "   zmazana stara zaloha: $(basename "$stara")"
done || true
POCET_TERAZ=$(find "$DEST" -maxdepth 1 -type f \( -name "$HOST-db-*.dump" -o -name "$HOST-db-*.dump.age" \) | wc -l | tr -d ' ')

SIFR="nesifrovana"; [ -z "$KLUC" ] || SIFR="sifrovana klucom z $KLUC"
echo "$(date '+%Y-%m-%d %H:%M:%S') OK $(basename "$CIEL") $VELKOST B tabuliek_s_datami=$TABULIEK $SIFR" >> "$DEST/zaloha.log"
say "OK: $CIEL"
say "    velkost $VELKOST B, tabuliek s udajmi $TABULIEK, $SIFR, sha256 $SHA... (cely v .sha256)"
say "    zaloh v priecinku: $POCET_TERAZ (zalohy bez stitku starsie ako $POCET sa mazu)"
if [ -z "$KLUC" ]; then
  say "    POZOR: zaloha nie je sifrovana (obsahuje ucty a odtlacky hesiel). Sifrovanie: verejny kluc daj do ~/zaloha-kluc.pub a nainstaluj age."
fi
say "    Zaloha je na tom istom disku ako databaza: skopiruj ju aj inam. Nedavaj ju do Gitu, chatu ani projektu."
