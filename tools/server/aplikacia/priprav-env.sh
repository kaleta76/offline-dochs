#!/bin/sh
# priprav-env.sh DOMENA [cesta/k/supabase/.env]
# Vytvori ~/aplikacia.env (prava 600) pre aplikaciu: adresu servera a kluce precita zo Supabase .env
# na tomto serveri. Kluce sa nikde nevypisuju a nikam sa neposielaju. Existujuci subor neprepise.
set -eu
DOM=${1:?pouzitie: sh priprav-env.sh DOMENA   (napr. 7057051.xyz)}
SRC=${2:-$HOME/supabase-project/.env}
OUT=${APLIKACIA_ENV:-$HOME/aplikacia.env}
case "$DOM" in
  *[!a-zA-Z0-9.-]*|''|.*|*..*|*-) echo "CHYBA: neplatna domena: $DOM"; exit 1 ;;
esac
[ -r "$SRC" ] || { echo "CHYBA: nemozem citat $SRC"; exit 1; }
[ ! -e "$OUT" ] || { echo "CHYBA: $OUT uz existuje, nic neprepisujem (zmaz ho, ak ho chces vytvorit znova)"; exit 1; }
get() { grep -m 1 "^$1=" "$SRC" | cut -d= -f2- | tr -d '"' | tr -d "'" ; }
ANON=$(get ANON_KEY)
SVC=$(get SERVICE_ROLE_KEY)
[ -n "$ANON" ] && [ -n "$SVC" ] || { echo "CHYBA: v $SRC chyba ANON_KEY alebo SERVICE_ROLE_KEY"; exit 1; }
umask 077
cat > "$OUT" <<ENV
VITE_SUPABASE_URL=https://api.$DOM
VITE_SUPABASE_PUBLISHABLE_KEY=$ANON
SUPABASE_URL=http://127.0.0.1:8000
SUPABASE_PUBLISHABLE_KEY=$ANON
SUPABASE_SERVICE_ROLE_KEY=$SVC
ENV
chmod 600 "$OUT"
echo "OK: $OUT vytvoreny (prava 600). Kluce sa nevypisuju."
