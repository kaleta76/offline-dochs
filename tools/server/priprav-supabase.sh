#!/usr/bin/env bash
# Server srv1 (HP 705 G4, Ubuntu Server 24.04): Docker a vlastný Supabase.
# Kroky 3 a 4 z postupu „vlastný server“ (claude/postup-vlastny-server-10-12-2026.md).
#
#   sudo -v                                  # raz zadať heslo
#   bash priprav-supabase.sh 7057051.xyz     # spustiť ako bežný používateľ, nie cez sudo
#
# Čo mení:
#   balíky docker.io, docker-compose-v2, git, openssl, curl; používateľ sa pridá do skupiny docker
#   /etc/docker/daemon.json                  obmedzenie veľkosti záznamov kontajnerov (len ak súbor ešte nie je)
#   ~/supabase-project/                      Supabase vydanie self-hosted/v0.8.6 (zdroj sa porovná s pevným odtlačkom)
#   ~/supabase-project/.env                  nové tajné kľúče, chmod 600; skript ich nikam nevypíše
# Nemení sieť, firewall ani Tailscale. Všetky porty Supabase sú len na 127.0.0.1.
# Ak ~/supabase-project už existuje, skript sa zastaví a nič nezmení (nové kľúče by pokazili databázu).
set -euo pipefail

TAG="self-hosted/v0.8.6"
COMMIT="d65dacdb74d173f73839c98c09d74ddcc88a6502"   # vydanie v0.8.6, overené 11. 12. 2026
PROJEKT="$HOME/supabase-project"

chyba() { echo "CHYBA: $*" >&2; exit 1; }

[ "$(id -u)" != "0" ] || chyba "spustite ako bežný používateľ (bez sudo): bash $0 DOMENA"
DOMENA="${1:-}"
[[ "$DOMENA" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$ ]] ||
  chyba "zadajte doménu, napr.: bash $0 7057051.xyz"
[ ! -e "$PROJEKT" ] || chyba "$PROJEKT už existuje, nič som nezmenil. Nový kľúč by pokazil existujúcu databázu."

. /etc/os-release
[ "${ID:-}" = "ubuntu" ] || chyba "skript je pre Ubuntu Server (zistené: ${ID:-neznáme})"
pamat_mb=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
volne_gb=$(df -BG --output=avail "$HOME" | tail -1 | tr -dc '0-9')
[ "$pamat_mb" -ge 7000 ] || chyba "málo pamäte ($pamat_mb MB), treba aspoň 8 GB"
[ "$volne_gb" -ge 30 ] || chyba "málo miesta na disku (${volne_gb} GB voľných), treba aspoň 30 GB"

echo "== 1/5 Docker a nástroje"
sudo mkdir -p /etc/docker
if [ ! -e /etc/docker/daemon.json ]; then
  printf '{\n  "log-driver": "json-file",\n  "log-opts": { "max-size": "10m", "max-file": "3" }\n}\n' |
    sudo tee /etc/docker/daemon.json >/dev/null
else
  echo "Upozornenie: /etc/docker/daemon.json už existuje, nechávam ho bez zmeny (záznamy kontajnerov nemusia mať limit)."
fi
sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y docker.io docker-compose-v2 git openssl curl ca-certificates
sudo systemctl enable --now docker
sudo usermod -aG docker "$USER"
# v tomto okne ešte neplatí nová skupina; docker sa preto volá cez „sg docker“
d() { sg docker -c "$*"; }

echo "== 2/5 Stiahnutie Supabase $TAG"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git clone -q --depth 1 --branch "$TAG" https://github.com/supabase/supabase "$tmp/src"
[ "$(git -C "$tmp/src" rev-parse HEAD)" = "$COMMIT" ] ||
  chyba "stiahnutý zdroj nezodpovedá očakávanému vydaniu ($COMMIT); nepokračujem"
mkdir "$PROJEKT"
cp -rf "$tmp/src/docker/." "$PROJEKT/"
cd "$PROJEKT"

echo "== 3/5 Nastavenie a nové kľúče (nevypisujú sa)"
cp .env.example .env
chmod 600 .env
sh utils/generate-keys.sh --update-env >/dev/null
rm -f .env.old
nastav() {   # kľúč hodnota
  grep -q "^$1=" .env || chyba "v .env chýba $1"
  sed -i "s|^$1=.*|$1=$2|" .env
}
nastav SUPABASE_PUBLIC_URL "https://api.$DOMENA"
nastav API_EXTERNAL_URL "https://api.$DOMENA/auth/v1"
nastav SITE_URL "https://app.$DOMENA"
nastav API_GW_HTTP_PORT "127.0.0.1:8000"
nastav DISABLE_SIGNUP "true"
nastav ENABLE_PHONE_SIGNUP "false"
printf 'services:\n  supavisor:\n    ports: !override\n      - 127.0.0.1:5432:5432\n      - 127.0.0.1:6543:6543\n' \
  >docker-compose.local.yml
sh run.sh config add local
rm -f .env.old
chmod 600 .env

echo "== 4/5 Stiahnutie obrazov a štart (prvýkrát niekoľko minút)"
d "sh run.sh pull"
d "sh run.sh start"
d "docker compose ps --format 'table {{.Service}}\t{{.Status}}'"

echo "== 5/5 Kontrola portov (musia počúvať len na 127.0.0.1)"
zle=0
for port in 8000 5432 6543; do
  adresy=$(ss -ltnH "sport = :$port" | awk '{print $4}')
  if [ -z "$adresy" ]; then
    echo "CHYBA: port $port nepočúva"; zle=1
  elif echo "$adresy" | grep -qv '^127\.0\.0\.1:'; then
    echo "CHYBA: port $port počúva aj mimo tohto počítača:"; echo "$adresy"; zle=1
  else
    echo "OK: port $port len na 127.0.0.1"
  fi
done
echo "Odpoveď brány: / -> $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8000/)," \
     "/auth/v1/health -> $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8000/auth/v1/health)"
echo
if [ "$zle" = "0" ]; then
  echo "Hotovo. Kľúče sú v $PROJEKT/.env (len pre vás, chmod 600). Nikam ich neposielajte."
  echo "Odhláste sa a znova prihláste, aby platila skupina docker."
else
  echo "Niečo nie je v poriadku, pozrite hlásenia vyššie." >&2
  exit 1
fi
