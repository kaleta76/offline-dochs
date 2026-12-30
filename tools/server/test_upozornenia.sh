#!/bin/bash
# Test upozornenia.sh: docasny Postgres so skutocnou migraciou 0051, maly SMTP server v Pythone, skutocny curl. Docker, crontab a id su napodobeniny.
# Nic sa neposiela na internet. Nepokryva sifrovane spojenie s postou (Gmail). Pouzitie: bash tools/server/test_upozornenia.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
BIN=$(dirname "$(ls /usr/lib/postgresql/*/bin/initdb | sort -V | tail -1)")
W=$(mktemp -d); PORT=54337; SMTP=54338
chmod 755 "$W"
if [ "$(id -u)" = 0 ]; then chown postgres "$W"; as_pg() { su postgres -s /bin/bash -c "$1"; }; else as_pg() { bash -c "$1"; }; fi
cleanup() { kill "$(cat "$W/smtp.pid" 2>/dev/null)" 2>/dev/null || true; as_pg "$BIN/pg_ctl -D '$W/data' -m immediate stop" >/dev/null 2>&1 || true; rm -rf "$W"; }
trap cleanup EXIT
as_pg "$BIN/initdb -D '$W/data' -A trust -U postgres -E UTF8 --locale=C.UTF-8" >/dev/null
as_pg "$BIN/pg_ctl -D '$W/data' -o \"-p $PORT -k '$W' -c listen_addresses=''\" -l '$W/log' -w start" >/dev/null
export PGHOST="$W" PGPORT="$PORT" PATH="$BIN:$PATH"
q() { psql -U postgres -X -At -q -v ON_ERROR_STOP=1 -d postgres "$@"; }
q <<'SQL'
CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role; CREATE SCHEMA auth;
CREATE TYPE public.app_role AS ENUM ('admin');
CREATE TABLE public.organizations (id uuid PRIMARY KEY);
CREATE TABLE public.audit_log (actor uuid, action text, target text, details jsonb);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid';
CREATE FUNCTION public.my_organization() RETURNS uuid LANGUAGE sql AS 'SELECT NULL::uuid';
CREATE FUNCTION public.has_role(uuid, public.app_role) RETURNS boolean LANGUAGE sql AS 'SELECT false';
SQL
q -f - < "$HERE/../../docs/migracie/0051_upozornenie_zaloha.sql"
O=aaaaaaaa-0000-4000-8000-000000000001
q -c "INSERT INTO public.organizations VALUES ('$O')" -c "INSERT INTO dochs_server.alerts (organization_id, email) VALUES ('$O', 'spravca@test.invalid')"

mkdir -p "$W/bin" "$W/zalohy-db"
cat > "$W/bin/docker" <<'S'
#!/bin/bash
[ -z "${DB_DOLE:-}" ] || exit 1
case "$1" in info) exit 0 ;; ps) echo supabase-db; exit 0 ;; esac
shift; [ "$1" != -i ] || shift
shift; shift
a=(); while [ $# -gt 0 ]; do case "$1" in -U) shift 2 ;; -h) shift 2 ;; *) a+=("$1"); shift ;; esac; done
exec psql -U postgres "${a[@]}"
S
cat > "$W/bin/crontab" <<'S'
#!/bin/bash
case "$1" in -l) cat "$CRONTAB_FILE" 2>/dev/null || exit 1 ;; -) cat > "$CRONTAB_FILE" ;; -r) rm -f "$CRONTAB_FILE" ;; esac
S
cat > "$W/bin/id" <<'S'
#!/bin/bash
case "$1" in -u) echo 1000 ;; -un) echo spravca ;; esac
S
chmod +x "$W/bin/"*
cat > "$W/smtp.py" <<'P'
import socketserver, sys
class H(socketserver.StreamRequestHandler):
    def handle(self):
        o = lambda t: self.wfile.write((t + "\r\n").encode())
        o("220 test")
        data, text = False, ""
        for r in self.rfile:
            r = r.decode().rstrip("\r\n")
            if data:
                if r == ".":
                    data = False; open(sys.argv[2], "a").write(text + "=====\n"); text = ""; o("250 ok")
                else: text += r + "\n"
            elif r[:4].upper() == "DATA": data = True; o("354 go")
            elif r[:4].upper() == "QUIT": o("221 bye"); return
            else:
                if r[:4].upper() in ("RCPT", "MAIL"): text += r + "\n"
                o("250 ok")
class S(socketserver.ThreadingTCPServer): allow_reuse_address = True
S(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
P
smtp_start() { python3 -I "$W/smtp.py" "$SMTP" "$W/maily" & echo $! > "$W/smtp.pid"; sleep 1; }
smtp_start; touch "$W/maily"
export HOME="$W" CRONTAB_FILE="$W/cron" PATH="$W/bin:$PATH"
U="$HERE/upozornenia.sh"
ok() { echo "OK: $1"; }
zle() { echo "ZLYHALO: $1" >&2; tail -n 30 "$W/maily" "$W/.upozornenia/upozornenia.log" >&2 || true; exit 1; }
maily() { grep -c '^=====' "$W/maily" || true; }

# 1. nastavenie posty
printf '\n\nodosielatel@test.invalid\nab cd"e\\f\n' | bash "$U" posta > "$W/o1" 2>&1 || zle "posta"
C="$W/.upozornenia/posta.cfg"
[ "$(stat -c %a "$C")" = 600 ] && grep -qF 'user = "odosielatel@test.invalid:abcd\"e\\f"' "$C" && grep -q '^ssl-reqd$' "$C" && grep -q 'smtps://smtp.gmail.com:465' "$C" || zle "tvar posta.cfg"
! grep -q 'abcd' "$W/o1" || zle "heslo sa nesmie vypisat"
if printf 'a b\n1\nx\ny\n' | bash "$U" posta >/dev/null 2>&1; then zle "zle udaje sa maju odmietnut"; fi
grep -q gmail "$C" || zle "zle udaje nesmu prepisat dobre"
printf 'url = "smtp://127.0.0.1:%s"\nmail-from = "odosielatel@test.invalid"\n' "$SMTP" > "$C"
ok "nastavenie posty"

# 2. zaloha nie je zapnuta: jeden mail, druhy beh nic
echo '0 5 * * 1 echo ostatne' > "$CRONTAB_FILE"
bash "$U" instaluj > "$W/o2" 2>&1 || { cat "$W/o2"; zle instaluj; }
grep -q ostatne "$CRONTAB_FILE" && [ "$(grep -c offline-dochs-upozornenia "$CRONTAB_FILE")" = 1 ] || zle "crontab"
[ "$(maily)" = 1 ] && grep -q 'nie je zapnutá' "$W/maily" && grep -qi 'RCPT TO:<spravca@test.invalid>' "$W/maily" || zle "mail o nezapnutej zalohe"
bash "$U" beh; [ "$(maily)" = 1 ] || zle "rovnaky problem sa nema opakovat"
[ "$(q -c "SELECT problem || (backup_at IS NULL)::text FROM dochs_server.state")" = nezapnutatrue ] || zle "stav v databaze"
ok "novy problem raz"

# 3. v poriadku, zlyhana, stara
echo '30 2 * * * bash x # offline-dochs-zaloha-db' >> "$CRONTAB_FILE"
Z="$W/zalohy-db"; touch "$Z/srv-db-2026-01-01_000000.dump.age"; echo "2026-01-01 OK x" > "$Z/zaloha.log"
bash "$U" beh; [ "$(maily)" = 2 ] && grep -q 'znova v poriadku' "$W/maily" || zle "mail o oprave"
bash "$U" beh; [ "$(maily)" = 2 ] || zle "v poriadku sa neopakuje"
[ "$(q -c "SELECT problem IS NULL AND backup_at > now() - interval '1 hour' FROM dochs_server.state")" = t ] || zle "cas zalohy"
echo "2026-01-02 CHYBA x" >> "$Z/zaloha.log"; bash "$U" beh; [ "$(maily)" = 3 ] && grep -q 'zlyhala' "$W/maily" || zle "zlyhana zaloha"
sed -i 's/ [0-9]*$/ 1000/' "$W/.upozornenia/poslane"; bash "$U" beh; [ "$(maily)" = 4 ] || zle "po dni sa ma pripomenut"
echo "2026-01-03 OK x" >> "$Z/zaloha.log"; touch -d '30 hours ago' "$Z/srv-db-2026-01-01_000000.dump.age"; bash "$U" beh
[ "$(maily)" = 5 ] && grep -q 'staršia ako 26' "$W/maily" || zle "stara zaloha"
touch "$Z/srv-db-2026-01-01_000000.dump.age"; bash "$U" beh; [ "$(maily)" = 6 ] || zle "oprava 2"
ok "zlyhana, stara, pripomienka, oprava"

# 4. skusobny mail zo Spravy
q -c "UPDATE dochs_server.alerts SET test_at = now(), sent_at = NULL"
bash "$U" beh; [ "$(maily)" = 7 ] && grep -q 'skusobny mail' "$W/maily" || zle "skusobny mail"
[ "$(q -c "SELECT test_at IS NULL AND sent_at IS NOT NULL FROM dochs_server.alerts")" = t ] || zle "vysledok skusky v databaze"
ok "skusobny mail"

# 5. posta nejde: vysledok v databaze, neodoslane sa skusi znova
kill "$(cat "$W/smtp.pid")"; sleep 0.5
q -c "UPDATE dochs_server.alerts SET test_at = now()"; bash "$U" beh
[ "$(q -c "SELECT test_at IS NULL AND failed_at IS NOT NULL FROM dochs_server.alerts")" = t ] || zle "neuspech v databaze"
echo "2026-01-04 CHYBA x" >> "$Z/zaloha.log"; bash "$U" beh; smtp_start 2>/dev/null; bash "$U" beh
[ "$(maily)" = 8 ] || zle "neodoslane upozornenie sa ma skusit znova"
ok "vypadok posty"

# 6. databaza neodpoveda: az treti raz, na zapamatanu adresu; po obnove mail o oprave
echo "2026-01-05 OK x" >> "$Z/zaloha.log"; bash "$U" beh; [ "$(maily)" = 9 ] || zle "oprava 3"
DB_DOLE=1 bash "$U" beh; DB_DOLE=1 bash "$U" beh; [ "$(maily)" = 9 ] || zle "restart databazy nie je vypadok"
DB_DOLE=1 bash "$U" beh; [ "$(maily)" = 10 ] && grep -q 'neodpovedá' "$W/maily" || zle "vypadok databazy"
DB_DOLE=1 bash "$U" beh; [ "$(maily)" = 10 ] || zle "vypadok raz"
bash "$U" beh; [ "$(maily)" = 11 ] || zle "obnova databazy"
ok "vypadok databazy"

# 7. bez adresy sa nic neposiela, stav a vypnutie
q -c "DELETE FROM dochs_server.alerts"; echo "2026-01-06 CHYBA x" >> "$Z/zaloha.log"; bash "$U" beh; [ "$(maily)" = 11 ] || zle "bez adresy"
q -c "INSERT INTO dochs_server.alerts (organization_id, email) VALUES ('$O', 'spravca@test.invalid')"; bash "$U" beh; [ "$(maily)" = 12 ] || zle "nova adresa sa dozvie o trvajucom probleme"
bash "$U" stav > "$W/o7"; grep -q 'kontrola: zapnuta' "$W/o7" || zle stav
bash "$U" odstran >/dev/null; grep -q ostatne "$CRONTAB_FILE" && ! grep -q upozornenia "$CRONTAB_FILE" || zle odstran
ok "bez adresy, stav, odstran"
echo "HOTOVO"
