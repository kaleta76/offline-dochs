#!/usr/bin/env bash
# Náhradný kanál na skúšky prenosu dávok: uzavretý SFTP účet na dev-linuxe. Len vymyslené údaje, nikdy nie na srv1.
#
#   sudo bash priprav-kanal.sh zaloz 'ssh-ed25519 AAAA...'   založí účet a priečinky, vypíše riadok s kľúčom servera
#   sudo bash priprav-kanal.sh platnost 202612301500         prístup skončí v tomto čase (miestny čas servera)
#   sudo bash priprav-kanal.sh platnost bez                  prístup bez konca platnosti
#   sudo bash priprav-kanal.sh stav                          účet, platnosť, čo čaká v priečinkoch
#   sudo bash priprav-kanal.sh zrus                          odstráni účet, nastavenie aj priečinky
#
# Účet nemá heslo ani príkazový riadok a vidí len svoj priečinok. Prihlasovanie ostatných účtov sa nemení.
set -euo pipefail
UCET=dochs-kanal
KOREN=/srv/dochs-kanal
KLUCE=/etc/ssh/dochs-kanal
KONF=/etc/ssh/sshd_config.d/90-dochs-kanal.conf
SSHD=$(command -v sshd || echo /usr/sbin/sshd)

chyba() { echo "CHYBA: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || chyba "spustite cez sudo"
# srv1 poznáme podľa mena aj podľa kontajnera vlastného Supabase
[ "$(hostname -s)" != srv1 ] || chyba "toto je srv1, kanál je len na skúšky"
if command -v docker >/dev/null && docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx supabase-db; then
  chyba "beží tu databáza srv1 (supabase-db), kanál je len na skúšky"
fi

mkdir -p /run/sshd         # Ubuntu ho vytvára až so službou, sshd -t ho potrebuje
nacitaj_sshd() {
  # KANAL_BEZ_SLUZBY=1 používa len test, ktorý si sshd spúšťa sám
  [ "${KANAL_BEZ_SLUZBY:-0}" = 1 ] || systemctl try-reload-or-restart ssh
}

case "${1:-}" in
zaloz)
  kluc=${2:-}
  [[ "$kluc" =~ ^ssh-ed25519\ [A-Za-z0-9+/=]{60,80}(\ [A-Za-z0-9._@-]*)?$ ]] || chyba "druhý údaj má byť verejný kľúč v úvodzovkách, začína ssh-ed25519"
  grep -Eqi '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config || chyba "sshd_config nečíta priečinok sshd_config.d"
  id "$UCET" >/dev/null 2>&1 || useradd --system --home-dir / --no-create-home --shell /usr/sbin/nologin "$UCET"
  usermod -p '*' "$UCET"                              # žiadne heslo neplatí, kľúč áno
  install -d -o root -g root -m 755 "$KOREN" "$KLUCE"
  install -d -o "$UCET" -g "$(id -gn "$UCET")" -m 700 "$KOREN/SRV_HR" "$KOREN/HR_SRV"
  printf 'restrict %s\n' "$kluc" > "$KLUCE/authorized_keys"
  chmod 644 "$KLUCE/authorized_keys"
  cat > "$KONF" <<K
# Náhradný kanál na skúšky dávok (tools/davky/kanal/priprav-kanal.sh)
Match User $UCET
    ChrootDirectory $KOREN
    ForceCommand internal-sftp
    AuthorizedKeysFile $KLUCE/authorized_keys
    AuthenticationMethods publickey
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    DisableForwarding yes
    PermitTTY no
Match all
K
  if ! "$SSHD" -t; then rm -f "$KONF"; chyba "sshd nové nastavenie odmietol, vrátil som pôvodné"; fi
  povolene=$("$SSHD" -T -C "user=$UCET,host=x,addr=127.0.0.1" | grep -Ei '^(allowusers|allowgroups|denyusers|denygroups) ' || true)
  [ -z "$povolene" ] || echo "POZOR: server obmedzuje, kto sa smie prihlásiť, účet $UCET treba povoliť: $povolene"
  nacitaj_sshd
  echo "Hotovo. Tento riadok patrí do Windows (Kanal.ps1 -Pokyn server -Hodnota '...'):"
  ip=${KANAL_ADRESA:-$(hostname -I | awk '{print $1}')}
  echo "$ip $(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)"
  ;;
platnost)
  [ -f "$KLUCE/authorized_keys" ] || chyba "kanál nie je založený"
  kluc=$(grep -o 'ssh-ed25519 .*' "$KLUCE/authorized_keys")
  case "${2:-}" in
  bez) volby=restrict ;;
  *) [[ "${2:-}" =~ ^[0-9]{12}$ ]] || chyba "čas zadajte ako RRRRMMDDHHMM alebo napíšte bez"
     date -d "${2:0:8} ${2:8:2}:${2:10:2}" >/dev/null 2>&1 || chyba "taký čas neexistuje"
     volby="restrict,expiry-time=\"$2\"" ;;
  esac
  printf '%s %s\n' "$volby" "$kluc" > "$KLUCE/authorized_keys"
  echo "Platnosť prístupu: ${2}"
  ;;
stav)
  id "$UCET" 2>/dev/null || { echo "Kanál nie je založený."; exit 0; }
  p=$(grep -o 'expiry-time="[0-9]*"' "$KLUCE/authorized_keys" || true)
  echo "Platnosť: ${p:-bez konca}"
  for d in SRV_HR HR_SRV; do echo "$d:"; ls -l --time-style=long-iso "$KOREN/$d" | tail -n +2; done
  ;;
zrus)
  rm -f "$KONF"
  "$SSHD" -t
  nacitaj_sshd
  pkill -KILL -u "$UCET" 2>/dev/null || true
  ! id "$UCET" >/dev/null 2>&1 || userdel "$UCET"
  rm -rf "$KLUCE" "$KOREN"
  echo "Kanál je odstránený."
  ;;
*) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
