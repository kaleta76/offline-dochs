#!/bin/bash
# Test zaloha-db.sh na docasnom Postgrese. Skutocny Docker nie je potrebny: skratka `docker` v PATH presmeruje `docker exec` na lokalne
# nastroje (psql, pg_dump, pg_restore), `docker ps` vypise nazvy z premennej FAKE_NAMES. Nic sa nepripaja na siet.
# Pouzitie: bash tools/server/test_zaloha_db.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
SKRIPT="$HERE/zaloha-db.sh"
BIN=$(dirname "$(ls /usr/lib/postgresql/*/bin/initdb | sort -V | tail -1)")
WORK=$(mktemp -d)
PORT=${PGTEST_PORT:-54331}
chmod 755 "$WORK"
if [ "$(id -u)" = 0 ]; then chown postgres "$WORK"; as_pg() { su postgres -s /bin/bash -c "$1"; }; else as_pg() { bash -c "$1"; }; fi
cleanup() { as_pg "$BIN/pg_ctl -D '$WORK/data' -m immediate stop" >/dev/null 2>&1 || true; rm -rf "$WORK"; }
trap cleanup EXIT
as_pg "$BIN/initdb -D '$WORK/data' -A trust -U postgres -E UTF8 --locale=C.UTF-8" >/dev/null
as_pg "$BIN/pg_ctl -D '$WORK/data' -o \"-p $PORT -k '$WORK' -c listen_addresses=''\" -l '$WORK/log' -w start" >/dev/null
export PGHOST="$WORK" PGPORT="$PORT" PATH="$BIN:$PATH"
psql -U postgres -X -q -v ON_ERROR_STOP=1 -d postgres <<'SQL'
CREATE ROLE supabase_admin SUPERUSER LOGIN;
CREATE SCHEMA auth;
CREATE TABLE auth.users (id uuid PRIMARY KEY, email text);
CREATE TABLE public.punches (id bigserial PRIMARY KEY, user_id uuid, code text);
CREATE TABLE public.profiles (id uuid PRIMARY KEY);
INSERT INTO auth.users VALUES (gen_random_uuid(), 'a@test.invalid');
-- velky obsah archivu (skutocny Supabase ma tisice objektov, vacsina za datami tabuliek): obsah nad 64 kB za riadkom s punches musi prejst
-- kontrolou (chyba SIGPIPE pod pipefail pri grep -q, 12. 12. 2026)
DO $$ BEGIN
  FOR i IN 1..1500 LOOP
    EXECUTE format('CREATE TABLE public.zz_pomocna_tabulka_na_zvacsenie_obsahu_archivu_%s (id int PRIMARY KEY)', i);
  END LOOP;
END $$;
SQL

mkdir -p "$WORK/bin"
cat > "$WORK/bin/docker" <<'SHIM'
#!/bin/bash
case "$1" in
  info) [ -z "${FAKE_INFO_FAIL:-}" ] && exit 0 || exit 1 ;;
  ps) printf '%s\n' $FAKE_NAMES; exit 0 ;;
  exec) shift; [ "$1" = "-i" ] && shift; c=$1; shift
        case " $FAKE_NAMES " in *" $c "*) ;; *) echo "Error: No such container: $c" >&2; exit 1 ;; esac
        # napodobenina pg_hba v kontajneri: FAKE_SOCKET_FAIL = supabase_admin cez socket nepusti (dev-linux), FAKE_ADMIN_FAIL = vobec nepusti
        cmd=$1; shift; arg=(); tcp=0; user=""
        while [ $# -gt 0 ]; do
          case "$1" in
            -h) tcp=1; shift 2; continue ;;
            -U) user=$2 ;;
          esac
          arg+=("$1"); shift
        done
        case "$cmd" in psql|pg_dump)
          [ -z "${FAKE_ADMIN_FAIL:-}" ] || [ "$user" != supabase_admin ] || { echo "FATAL: password authentication failed" >&2; exit 2; }
          [ -z "${FAKE_SOCKET_FAIL:-}" ] || [ "$user" != supabase_admin ] || [ "$tcp" = 1 ] || { echo "FATAL: password authentication failed" >&2; exit 2; }
          echo "$cmd tcp=$tcp user=$user" >> "$SHIM_LOG" ;;
        esac
        exec "$cmd" "${arg[@]}" ;;
esac
exit 1
SHIM
cat > "$WORK/bin/crontab" <<'SHIM'
#!/bin/bash
case "$1" in
  -l) if [ -s "$CRONTAB_FILE" ]; then cat "$CRONTAB_FILE"; else echo "no crontab" >&2; exit 1; fi ;;
  -) cat > "$CRONTAB_FILE" ;;
  -r) rm -f "$CRONTAB_FILE" ;;
  *) exit 1 ;;
esac
SHIM
cat > "$WORK/bin/id" <<'SHIM'
#!/bin/bash
case "$1" in -u) echo 1000 ;; -un) echo spravca ;; *) exec /usr/bin/id "$@" ;; esac
SHIM
chmod +x "$WORK/bin/docker" "$WORK/bin/crontab" "$WORK/bin/id"
export CRONTAB_FILE="$WORK/crontab.txt"
export SHIM_LOG="$WORK/shim.log"
export PATH="$WORK/bin:$PATH"
export FAKE_NAMES="supabase-db"
export HOME="$WORK"
ZALOHA_DIR="$WORK/zalohy-db"   # predvolene miesto skriptov ($HOME/zalohy-db); schválne sa nepreberá cez prostredie

ok() { echo "OK: $1"; }
# pg_restore -l | grep -q pod pipefail zlyha na velkom obsahu (SIGPIPE), preto cez subor
ma_punches() { pg_restore -l "$1" > "$WORK/toc.tmp" && grep -q ' TABLE DATA public punches ' "$WORK/toc.tmp"; }
zle() { echo "ZLYHALO: $1" >&2; exit 1; }
H=$(hostname -s)

# 1. zakladna zaloha
bash "$SKRIPT" > "$WORK/out1" 2>&1 || { cat "$WORK/out1"; zle "zaloha mala prejst"; }
F=$(ls "$ZALOHA_DIR"/$H-db-????-??-??_??????.dump)
[ "$(stat -c %a "$F")" = 600 ] && [ "$(stat -c %a "$ZALOHA_DIR")" = 700 ] || zle "prava suboru 600 a priecinka 700"
( cd "$ZALOHA_DIR" && sha256sum -c "$(basename "$F").sha256" >/dev/null ) || zle "sha256 nesedi"
ma_punches "$F" || zle "dump nema tabulku punches"
grep -q ' OK ' "$ZALOHA_DIR/zaloha.log" || zle "log nema zaznam OK"
! grep -q 'a@test.invalid' "$WORK/out1" || zle "vystup nesmie obsahovat udaje z databazy"
[ "$(pg_restore -l "$F" | sed -n '/ TABLE DATA public punches /,$p' | wc -c)" -gt 70000 ] || zle "obsah archivu za riadkom punches ma byt vacsi nez 64 kB (inak test nezachyti chybu SIGPIPE)"
ok "zakladna zaloha, prava, sha256, log, velky obsah archivu"

# 2. --tiho nevypise nic
sleep 1
[ -z "$(bash "$SKRIPT" --tiho 2>&1)" ] || zle "--tiho nema nic vypisat"
ok "--tiho"

# 3. stitok a rotacia: stare zalohy bez stitku sa mazu, so stitkom nie, najnovsie ostavaju
for d in 01 02 03 04; do : > "$ZALOHA_DIR/$H-db-2020-01-${d}_000000.dump"; : > "$ZALOHA_DIR/$H-db-2020-01-${d}_000000.dump.sha256"; done
: > "$ZALOHA_DIR/$H-db-2020-01-01_000000-pred-0001.dump"
sleep 1
ZALOHA_POCET=3 bash "$SKRIPT" pred-0024 > "$WORK/out3" 2>&1 || { cat "$WORK/out3"; zle "zaloha so stitkom mala prejst"; }
ls "$ZALOHA_DIR"/$H-db-????-??-??_??????-pred-0024.dump >/dev/null || zle "chyba zaloha so stitkom"
[ -e "$ZALOHA_DIR/$H-db-2020-01-01_000000-pred-0001.dump" ] || zle "zaloha so stitkom sa nesmie zmazat"
BEZ=$(ls "$ZALOHA_DIR"/$H-db-????-??-??_??????.dump | wc -l)
[ "$BEZ" = 3 ] || zle "po rotacii maju ostat 3 zalohy bez stitku, je ich $BEZ"
[ ! -e "$ZALOHA_DIR/$H-db-2020-01-01_000000.dump" ] && [ ! -e "$ZALOHA_DIR/$H-db-2020-01-01_000000.dump.sha256" ] || zle "najstarsia mala zmiznut aj so sha256"
[ -e "$F" ] || zle "novsia zaloha z kroku 1 ma ostat"
ok "stitok a rotacia"

# 4. zle pouzitie
set +e
bash "$SKRIPT" 'zle znaky' >/dev/null 2>&1; [ $? = 2 ] || zle "stitok s medzerou ma skoncit kodom 2"
bash "$SKRIPT" --nieco >/dev/null 2>&1; [ $? = 2 ] || zle "neznamy prepinac ma skoncit kodom 2"
ZALOHA_POCET=x bash "$SKRIPT" >/dev/null 2>&1; [ $? = 2 ] || zle "zly ZALOHA_POCET ma skoncit kodom 2"
set -e
ok "zle pouzitie"

# 5. viac kontajnerov alebo ziadny: chyba, nic sa nezmazalo
PRED=$(ls "$ZALOHA_DIR"/*.dump | wc -l)
set +e
FAKE_NAMES="supabase-db supabase_db_abc" bash "$SKRIPT" > "$WORK/out5" 2>&1; R=$?
set -e
[ "$R" = 1 ] && grep -q 'DB_CONTAINER' "$WORK/out5" || zle "dva kontajnery maju skoncit chybou s radou o DB_CONTAINER"
set +e
FAKE_NAMES="nginx" bash "$SKRIPT" > "$WORK/out5b" 2>&1; R=$?
set -e
[ "$R" = 1 ] || zle "ziadny kontajner databazy ma skoncit chybou"
[ "$(ls "$ZALOHA_DIR"/*.dump | wc -l)" = "$PRED" ] || zle "pri chybe sa nic nesmie zmazat ani pridat"
set +e
DB_CONTAINER=neexistuje bash "$SKRIPT" --tiho >/dev/null 2>&1; R=$?
set -e
[ "$R" = 1 ] || zle "DB_CONTAINER s neznamym kontajnerom ma skoncit chybou"
ok "kontajnery"

# 6. dev-linux: nazov supabase_db_<id> sa najde sam
sleep 1
FAKE_NAMES="supabase_db_nbvsk supabase_kong_nbvsk" bash "$SKRIPT" --tiho || zle "dev-linux nazov kontajnera sa mal najst"
ok "dev-linux nazov kontajnera"

# 6b. pripojenie ako v kontajneri Supabase CLI na dev-linux: supabase_admin cez socket nepusti, cez TCP ano; potom aj bez supabase_admin
sleep 1
: > "$SHIM_LOG"
FAKE_SOCKET_FAIL=1 bash "$SKRIPT" --tiho || zle "supabase_admin cez TCP mal zafungovat"
grep -q 'pg_dump tcp=1 user=supabase_admin' "$SHIM_LOG" || { cat "$SHIM_LOG"; zle "pg_dump mal bezat ako supabase_admin cez TCP"; }
sleep 1
: > "$SHIM_LOG"
FAKE_ADMIN_FAIL=1 bash "$SKRIPT" --tiho || zle "bez supabase_admin mal zafungovat postgres"
grep -q 'pg_dump tcp=0 user=postgres' "$SHIM_LOG" || { cat "$SHIM_LOG"; zle "pg_dump mal bezat ako postgres cez socket"; }
sleep 1
set +e
FAKE_ADMIN_FAIL=1 DB_USER=supabase_admin bash "$SKRIPT" > "$WORK/o6c" 2>&1; R=$?
set -e
[ "$R" = 1 ] && grep -q 'nepodarilo sa pripojit' "$WORK/o6c" || { cat "$WORK/o6c"; zle "ak sa k databaze nedá pripojit, ma skoncit chybou"; }
ok "pripojenie (socket, TCP, postgres)"

# 7. zaloha-db-cron.sh (crontab, id a docker su napodobeniny; skutocny crontab sa nemeni)
CRON="$HERE/zaloha-db-cron.sh"
bash -n "$CRON" || zle "zaloha-db-cron.sh ma chybu v syntaxi"
cp "$SKRIPT" "$WORK/zaloha-db.sh"; cp "$CRON" "$WORK/zaloha-db-cron.sh"
CR="$WORK/zaloha-db-cron.sh"
echo '0 5 * * 1 echo ostatne' > "$CRONTAB_FILE"
set +e
bash "$CR" > "$WORK/o8a" 2>&1; R=$?
bash "$CR" instaluj abc > "$WORK/o8b" 2>&1; R2=$?
bash "$CR" instaluj 25:00 > "$WORK/o8c" 2>&1; R3=$?
FAKE_INFO_FAIL=1 bash "$CR" instaluj > "$WORK/o8d" 2>&1; R4=$?
set -e
[ "$R" = 2 ] || zle "bez akcie ma cron skript skoncit kodom 2"
[ "$R2" = 1 ] && [ "$R3" = 1 ] || zle "zly cas ma skoncit chybou"
[ "$R4" = 1 ] && grep -q 'skupine docker' "$WORK/o8d" || zle "bez skupiny docker ma instaluj skoncit chybou s radou"
[ "$(cat "$CRONTAB_FILE")" = "0 5 * * 1 echo ostatne" ] || zle "pri chybe sa crontab nesmie zmenit"
sleep 1
bash "$CR" instaluj 03:05 > "$WORK/o8e" 2>&1 || { cat "$WORK/o8e"; zle "instaluj mal prejst"; }
[ "$(grep -c 'offline-dochs-zaloha-db' "$CRONTAB_FILE")" = 1 ] || zle "v crontabe ma byt jeden nas riadok"
grep -q '^5 3 \* \* \* bash .*/zaloha-db.sh. --tiho # offline-dochs-zaloha-db$' "$CRONTAB_FILE" || { cat "$CRONTAB_FILE"; zle "riadok v crontabe nema ocakavany tvar"; }
grep -q ostatne "$CRONTAB_FILE" || { cat "$CRONTAB_FILE"; cat "$WORK/o8e"; zle "cudzi riadok crontabu mal ostat"; }
sleep 1
ZALOHA_POCET=5 bash "$CR" instaluj 04:00 > /dev/null 2>&1 || zle "opakovany instaluj mal prejst"
[ "$(grep -c 'offline-dochs-zaloha-db' "$CRONTAB_FILE")" = 1 ] && grep -q "^0 4 .*ZALOHA_POCET='5' bash " "$CRONTAB_FILE" || { cat "$CRONTAB_FILE"; zle "opakovany instaluj ma riadok nahradit (aj s ZALOHA_POCET), nie pridat"; }
bash "$CR" stav > "$WORK/o8f" 2>&1 || { cat "$WORK/o8f"; zle "stav po instalacii ma byt v poriadku"; }
grep -q 'cron: zapnuty' "$WORK/o8f" || zle "stav ma hlasit zapnuty cron"
find "$ZALOHA_DIR" -name '*.dump' -exec touch -d '3 days ago' {} +
set +e
bash "$CR" stav > "$WORK/o8g" 2>&1; R=$?
set -e
[ "$R" = 1 ] && grep -q 'starsia ako 36' "$WORK/o8g" || zle "stara zaloha pri zapnutom crone ma stav oznacit chybou"
bash "$CR" odstran > /dev/null 2>&1
! grep -q 'offline-dochs-zaloha-db' "$CRONTAB_FILE" && grep -q 'ostatne' "$CRONTAB_FILE" || zle "odstran ma zmazat len nas riadok"
bash "$CR" odstran 2>&1 | grep -q 'nebola zapnuta' || zle "druhy odstran nema nic menit"
set +e
bash "$CR" stav > "$WORK/o8h" 2>&1; R=$?
set -e
[ "$R" = 0 ] && grep -q 'cron: VYPNUTY' "$WORK/o8h" || zle "pri vypnutom crone stav nema byt chyba kvoli veku zalohy"
rm -f "$CRONTAB_FILE"
sleep 1
bash "$CR" instaluj 02:30 > /dev/null 2>&1 || zle "instaluj do prazdneho crontabu mal prejst"
grep -q '^30 2 ' "$CRONTAB_FILE" || zle "riadok pre 02:30 chyba"
bash "$CR" odstran > /dev/null 2>&1
[ ! -s "$CRONTAB_FILE" ] || zle "ak v crontabe nic iné nebolo, ma po odstran zostat prazdny"
ok "zaloha-db-cron.sh"

# 7b. sifrovanie verejnym SSH klucom (age): kluc je len v ~/zaloha-kluc.pub, sukromny kluc server nema
ssh-keygen -q -t ed25519 -N '' -f "$WORK/kluc" -C test
ssh-keygen -q -t ecdsa -N '' -f "$WORK/ecdsa" -C test
cp "$WORK/ecdsa.pub" "$HOME/zaloha-kluc.pub"
set +e
bash "$SKRIPT" > "$WORK/o9a" 2>&1; R=$?
set -e
[ "$R" = 1 ] && grep -q 'age neprijal kluc' "$WORK/o9a" || { cat "$WORK/o9a"; zle "nepodporovany kluc ma skoncit chybou pred dumpom"; }
cp "$WORK/kluc.pub" "$HOME/zaloha-kluc.pub"
sleep 1
bash "$SKRIPT" > "$WORK/o9b" 2>&1 || { cat "$WORK/o9b"; zle "sifrovana zaloha mala prejst"; }
AGEF=$(ls "$ZALOHA_DIR"/$H-db-????-??-??_??????.dump.age)
[ ! -e "${AGEF%.age}" ] || zle "nesifrovany subor mal zmiznut"
[ "$(stat -c %a "$AGEF")" = 600 ] || zle "prava sifrovaneho suboru maju byt 600"
( cd "$ZALOHA_DIR" && sha256sum -c "$(basename "$AGEF").sha256" >/dev/null ) || zle "sha256 sifrovaneho suboru nesedi"
[ -z "$(ls -A "$ZALOHA_DIR"/.*.part 2>/dev/null || true)" ] || zle "docasne subory mali zmiznut"
! pg_restore -l "$AGEF" >/dev/null 2>&1 || zle "sifrovany subor sa nesmie dat precitat bez kluca"
! grep -aq 'a@test.invalid' "$AGEF" || zle "v sifrovanom subore nesmie byt citatelny udaj"
age -d -o "$WORK/rozsifrovane.dump" -i "$WORK/kluc" "$AGEF" || zle "age nerozsifroval zalohu sukromnym klucom"
ma_punches "$WORK/rozsifrovane.dump" || zle "rozsifrovana zaloha nema tabulku punches"
age -d -i "$WORK/ecdsa" "$AGEF" >/dev/null 2>&1 && zle "iny kluc nesmie zalohu rozsifrovat" || true
grep -q 'sifrovana klucom' "$ZALOHA_DIR/zaloha.log" || zle "log ma uviest sifrovanie"
bash "$HERE/zaloha-db-cron.sh" stav 2>&1 | grep -q 'najnovsia zaloha: .*\.dump\.age' || zle "stav ma poznat aj sifrovane zalohy"
sleep 1
ZALOHA_POCET=2 bash "$SKRIPT" --tiho
[ "$(ls "$ZALOHA_DIR"/$H-db-????-??-??_??????.dump* | grep -vc '\.sha256$')" = 2 ] || zle "rotacia ma pocitat aj sifrovane zalohy"
rm -f "$HOME/zaloha-kluc.pub"
ok "sifrovanie age"

# 8. chyba tabulka auth.users: zaloha sa zahodi, stare ostanu, log ma CHYBA
psql -U postgres -X -q -d postgres -c 'DROP TABLE auth.users'
PRED=$(ls "$ZALOHA_DIR"/*.dump | wc -l)
sleep 1
set +e
bash "$SKRIPT" > "$WORK/out7" 2>&1; R=$?
set -e
[ "$R" = 1 ] && grep -q 'auth.users' "$WORK/out7" || zle "chybajuca auth.users ma zlyhat"
[ "$(ls "$ZALOHA_DIR"/*.dump | wc -l)" = "$PRED" ] || zle "neplatna zaloha sa nesmie ulozit ani nic zmazat"
[ -z "$(ls -A "$ZALOHA_DIR"/.*.part 2>/dev/null || true)" ] || zle "docasny subor mal zmiznut"
tail -1 "$ZALOHA_DIR/zaloha.log" | grep -q ' CHYBA ' || zle "log ma mat zaznam CHYBA"
ok "neplatna zaloha sa zahodi"

echo "HOTOVO: vsetky kontroly prebehli"
