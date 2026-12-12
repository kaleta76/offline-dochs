#!/bin/bash
# zaloha-db.sh - zaloha databazy Supabase na tomto serveri (srv1 aj dev-linux). Databazu len cita, nic v nej nemeni.
#
# Pouzitie:   bash zaloha-db.sh [STITOK] [--tiho]
#   STITOK    volitelny text do nazvu zalohy (pismena, cisla, - a _), napr. pred-0024. Zalohy so stitkom sa nikdy nemazu same.
#   --tiho    vypisuje len chyby (na cron). Vysledok sa vzdy zapise aj do zaloha.log v priecinku so zalohami.
#
# Co robi:
#   1. najde kontajner databazy (srv1: supabase-db, dev-linux: supabase_db_...), skontroluje volne miesto,
#   2. vytvori pg_dump -Fc celej databazy `postgres` do <priecinok>/<stroj>-db-RRRR-MM-DD_HHMMSS[-STITOK].dump (prava 600),
#   3. overi ju (pg_restore -l: archiv sa da precitat, su v nom udaje public.punches a auth.users), zapise subor .sha256,
#   4. zmaze najstarsie zalohy BEZ stitku, ak je ich viac ako ZALOHA_POCET. Nova zaloha musi byt overena skor, nez sa nieco zmaze.
#
# Premenne (vsetky volitelne): ZALOHA_DIR (predvolene ~/zalohy-db), ZALOHA_POCET (14), DB_CONTAINER, DB_USER.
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
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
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
trap 'rm -f "$TMP"' EXIT

# Ak pouzivatel nie je v skupine docker, pouzije sa sudo (v cron-e to nepojde, tam treba skupinu docker).
D=docker
docker info >/dev/null 2>&1 || D="sudo docker"

# 1. kontajner, pouzivatel databazy, miesto
if [ -n "${DB_CONTAINER:-}" ]; then
  C=$DB_CONTAINER
else
  NAJDENE=$($D ps --format '{{.Names}}' | grep -E '^(supabase-db|supabase_db_.+)$' || true)
  N=$(printf '%s' "$NAJDENE" | grep -c . || true)
  [ "$N" = 1 ] || chyba "najdenych kontajnerov databazy: $N (${NAJDENE//$'\n'/, }). Zadaj DB_CONTAINER=nazov"
  C=$NAJDENE
fi
if [ -n "${DB_USER:-}" ]; then
  U=$DB_USER
else
  U=supabase_admin
  $D exec "$C" psql -U "$U" -d postgres -Atqc 'select 1' >/dev/null 2>&1 || U=postgres
fi
VEL=$($D exec "$C" psql -U "$U" -d postgres -X -At -v ON_ERROR_STOP=1 -c "select pg_database_size('postgres')") \
  || chyba "nepodarilo sa pripojit k databaze v kontajneri $C (pouzivatel $U)"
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
say "== zaloha databazy z kontajnera $C (pouzivatel $U) do $CIEL"
$D exec "$C" pg_dump -U "$U" -d postgres -Fc > "$TMP" || chyba "pg_dump zlyhal, nic sa nezmazalo"
[ -s "$TMP" ] || chyba "pg_dump vytvoril prazdny subor, nic sa nezmazalo"

# 3. kontrola: archiv sa da precitat a su v nom dolezite tabulky
TOC=$($D exec -i "$C" sh -c 'f=/tmp/zaloha-over-$$.dump; cat > "$f"; pg_restore -l "$f"; r=$?; rm -f "$f"; exit $r' < "$TMP") \
  || chyba "zaloha sa neda precitat (pg_restore -l zlyhal), subor sa zahodil"
TABULIEK=$(printf '%s\n' "$TOC" | grep -c ' TABLE DATA ' || true)
printf '%s\n' "$TOC" | grep -q ' TABLE DATA public punches ' || chyba "v zalohe chybaju udaje tabulky public.punches, subor sa zahodil"
printf '%s\n' "$TOC" | grep -q ' TABLE DATA auth users ' || chyba "v zalohe chybaju udaje tabulky auth.users, subor sa zahodil"
mv "$TMP" "$CIEL"
chmod 600 "$CIEL"
( cd "$DEST" && sha256sum "$BASE.dump" > "$BASE.dump.sha256" )
chmod 600 "$CIEL.sha256"
VELKOST=$(wc -c < "$CIEL" | tr -d ' ')
SHA=$(cut -c1-16 "$CIEL.sha256")

# 4. rotacia: len zalohy bez stitku, az po uspesnej novej zalohe
find "$DEST" -maxdepth 1 -type f -name "$HOST-db-????-??-??_??????.dump" | sort -r | tail -n +$((POCET + 1)) | while read -r stara; do
  rm -f "$stara" "$stara.sha256"
  say "   zmazana stara zaloha: $(basename "$stara")"
done || true
POCET_TERAZ=$(find "$DEST" -maxdepth 1 -type f -name "$HOST-db-*.dump" | wc -l | tr -d ' ')

echo "$(date '+%Y-%m-%d %H:%M:%S') OK $BASE.dump $VELKOST B tabuliek_s_datami=$TABULIEK" >> "$DEST/zaloha.log"
say "OK: $CIEL"
say "    velkost $VELKOST B, tabuliek s udajmi $TABULIEK, sha256 $SHA... (cely v .sha256)"
say "    zaloh v priecinku: $POCET_TERAZ (zalohy bez stitku starsie ako $POCET sa mazu)"
say "    Zaloha je na tom istom disku ako databaza: skopiruj ju aj inam (sifrovane). Nedavaj ju do Gitu, chatu ani projektu."
