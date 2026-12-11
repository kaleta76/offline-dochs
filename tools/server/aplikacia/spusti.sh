#!/bin/sh
# spusti.sh - zostavi aplikaciu a spusti ju v Dockeri na tomto serveri (port 3000, len 127.0.0.1).
# Predtym: sh tools/server/aplikacia/priprav-env.sh DOMENA
# Opakovane spustenie = aktualizacia (po `git pull`): stary kontajner sa nahradi novym.
set -eu
ENVF=${APLIKACIA_ENV:-$HOME/aplikacia.env}
cd "$(dirname "$0")/../../.."
# Ak pouzivatel nie je v skupine docker, pouzije sa sudo (subor s klucmi sa aj tak cita ako pouzivatel).
D=docker
docker info >/dev/null 2>&1 || D="sudo docker"
[ -r "$ENVF" ] || { echo "CHYBA: chyba $ENVF (najprv: sh tools/server/aplikacia/priprav-env.sh DOMENA)"; exit 1; }
get() { grep -m 1 "^$1=" "$ENVF" | cut -d= -f2- ; }
URL=$(get VITE_SUPABASE_URL)
KEY=$(get VITE_SUPABASE_PUBLISHABLE_KEY)
[ -n "$URL" ] && [ -n "$KEY" ] || { echo "CHYBA: v $ENVF chyba VITE_SUPABASE_URL alebo VITE_SUPABASE_PUBLISHABLE_KEY"; exit 1; }

echo "== 1/3 Zostavenie (prvy raz niekolko minut)"
$D build -f tools/server/aplikacia/Dockerfile \
  --build-arg VITE_SUPABASE_URL="$URL" --build-arg VITE_SUPABASE_PUBLISHABLE_KEY="$KEY" \
  -t offline-dochs-app:latest .

echo "== 2/3 Spustenie"
$D rm -f offline-dochs-app >/dev/null 2>&1 || true
$D run -d --name offline-dochs-app --restart unless-stopped --network host \
  --env-file "$ENVF" --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges \
  offline-dochs-app:latest >/dev/null

echo "== 3/3 Kontrola"
i=0
until curl -fsS http://127.0.0.1:3000/_zdravie >/dev/null 2>&1; do
  i=$((i + 1))
  [ "$i" -le 20 ] || { echo "CHYBA: aplikacia neodpoveda. Zaznam: $D logs offline-dochs-app"; exit 1; }
  sleep 1
done
echo "OK: aplikacia bezi na 127.0.0.1:3000"
code=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:3000/auth)
echo "Stranka /auth -> $code (ocakavane 200)"
sudo ss -ltn | grep ':3000 ' || true
