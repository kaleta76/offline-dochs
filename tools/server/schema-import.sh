#!/bin/sh
# schema-import.sh <zaloha.dump> - spustit na novom serveri.
# Z dumpu (pg_dump -Fc) nahra LEN strukturu schem public, org_transfer, settings_archive,
# spustac na auth.users a tri vzorove ciselniky. Ziadne ucty, razenia ani organizacie.
# Zapisuje len do prazdnej databazy, v jednej transakcii: ak cokolvek zlyha, nezmeni sa nic.
set -eu
C=${DB_CONTAINER:-supabase-db}
DUMP=${1:?pouzitie: schema-import.sh subor.dump}
[ -s "$DUMP" ] || { echo "CHYBA: subor $DUMP neexistuje alebo je prazdny"; exit 1; }
sql() { docker exec -i "$C" psql -U supabase_admin -d postgres -v ON_ERROR_STOP=1 -X -q -At "$@"; }

n=$(echo "select count(*) from pg_tables where schemaname = 'public';" | sql -f -)
[ "$n" = "0" ] || { echo "CHYBA: databaza nie je prazdna (tabuliek v public: $n), nic sa nemeni"; exit 1; }

T=$(docker exec "$C" mktemp -d)
cleanup() { docker exec "$C" sh -c "rm -f $T/zaloha.dump $T/toc $T/sel.list $T/schema.sql && rmdir $T" >/dev/null 2>&1 || true; }
trap cleanup EXIT

docker exec -i "$C" sh -c "cat > $T/zaloha.dump" < "$DUMP"
docker exec "$C" sh -c "pg_restore -l $T/zaloha.dump > $T/toc"

# vyber poloziek z obsahu dumpu
docker exec -i "$C" sh -c "awk -f - $T/toc > $T/sel.list" <<'VYBER'
/^;/ { next }
{ r = $0; sub(/^[0-9]+; [0-9]+ [0-9]+ /, "", r) }
r ~ /^TABLE DATA / { if (r ~ /^TABLE DATA public (absence_codes|holidays|settings) /) print; next }
r ~ /^SEQUENCE SET / { next }
r ~ /^SCHEMA - (org_transfer|settings_archive) / { print; next }
r ~ /^(ACL|COMMENT) - SCHEMA (org_transfer|settings_archive) / { print; next }
r ~ /^TRIGGER auth users on_auth_user_created / { print; next }
r ~ /^(SCHEMA|ACL|COMMENT) - / { next }
r ~ /^[A-Z ]+ (public|org_transfer|settings_archive) / { print }
VYBER
docker exec "$C" grep -q "TRIGGER auth users on_auth_user_created" "$T/sel.list" || { echo "CHYBA: v dumpe chyba spustac on_auth_user_created, nic sa nemeni"; exit 1; }
docker exec "$C" sh -c "pg_restore -L $T/sel.list -f $T/schema.sql $T/zaloha.dump"

{
  # Predvolene prava docasne zrusit. Inak by nove funkcie dostali prava navyse (aj pre neprihlasenych).
  # Povodne predvolene prava obnovi samotny dump na svojom konci.
  cat <<'RESET'
do $reset$
declare r record;
begin
  for r in select pg_get_userbyid(d.defaclrole) as rola, d.defaclobjtype as typ
             from pg_default_acl d join pg_namespace s on s.oid = d.defaclnamespace
            where s.nspname = 'public' loop
    execute format('alter default privileges for role %I in schema public revoke all on %s from anon, authenticated, service_role',
      r.rola, case r.typ when 'r' then 'tables' when 'S' then 'sequences' when 'f' then 'functions' else 'types' end);
  end loop;
end
$reset$;
RESET
  docker exec "$C" cat "$T/schema.sql"
} | sql --single-transaction -f - > /dev/null

echo "OK: struktura nahrata. Kontrola (poslat do chatu):"
sql -f - <<'KONTROLA'
select 'tabulky v public: ' || count(*) from pg_tables where schemaname = 'public';
select 'ciselniky absence_codes/holidays/settings: ' || (select count(*) from public.absence_codes) || '/' || (select count(*) from public.holidays) || '/' || (select count(*) from public.settings);
select 'ucty: ' || count(*) from auth.users;
select 'tabulky bez RLS: ' || coalesce(string_agg(tablename, ', ' order by tablename), 'ziadne') from pg_tables where schemaname = 'public' and not rowsecurity;
select 'funkcie volatelne bez prihlasenia: ' || coalesce(string_agg(p.proname, ', ' order by p.proname), 'ziadne')
  from pg_proc p join pg_namespace s on s.oid = p.pronamespace
 where s.nspname = 'public' and p.prorettype <> 'trigger'::regtype and has_function_privilege('anon', p.oid, 'execute');
KONTROLA
