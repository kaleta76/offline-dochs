#!/bin/sh
# kluc-offline-pin.sh [--env] [SUBOR]      vygeneruje sukromny kluc pre PIN na kiosku bez siete (KIOSK_PIN_PRIVATE_KEY)
# kluc-offline-pin.sh --odtlacok [SUBOR]   vypise len odtlacok verejneho kluca z existujuceho suboru (na porovnanie kopii)
#
# Co robi: vygeneruje par RSA 2048 (PKCS#8, DER, base64 na jednom riadku) a sukromnu cast zapise vo forme riadku
#   KIOSK_PIN_PRIVATE_KEY=...
# do suboru s pravami 600 (predvolene ~/kiosk-pin-kluc.txt). So --env ju pripise aj do ~/aplikacia.env (vlastný server).
# Na obrazovku sa vypise len ODTLACOK verejneho kluca (prvych 16 znakov SHA-256 z formatu SPKI v skupinach po 4); sukromny kluc sa nikdy nevypisuje,
# nezapisuje do historie prikazov a existujuci subor ani existujuci kluc v aplikacia.env sa neprepise.
#
# Pravidla: JEDEN KLUC NA JEDEN SERVER (vlastný server, Lovable, dev-linux maju kazdy svoj; kiosk si verejny kluc nacita z toho servera, na ktorom bezi).
# Subor s klucom uloz na sifrovane DVD s ostatnymi klucmi a potom ho z disku zmaz (shred -u SUBOR). Bez kluca sa PIN-y z offline fronty nedaju overit.
# Sukromny kluc nikdy neposielaj do chatu, do Gitu ani do projektu. Pre Lovable: otvor subor, skopiruj hodnotu za "KIOSK_PIN_PRIVATE_KEY="
# a vloz ju do Lovable ako tajomstvo (Secrets) s nazvom KIOSK_PIN_PRIVATE_KEY.
set -eu
command -v openssl >/dev/null 2>&1 || { echo "CHYBA: chyba prikaz openssl"; exit 1; }

odtlacok() { # stdin: base64 PKCS#8 kluc; stdout: odtlacok verejneho kluca; navrat 1, ak to nie je platny kluc
  _pub=$(openssl base64 -d -A 2>/dev/null | openssl pkey -inform DER -pubout -outform DER 2>/dev/null | openssl base64 -A 2>/dev/null) || return 1
  [ -n "$_pub" ] || return 1
  printf '%s' "$_pub" | openssl base64 -d -A | openssl dgst -sha256 -hex | sed 's/^.*= *//' | cut -c1-16 | sed 's/\(....\)\(....\)\(....\)\(....\)/\1 \2 \3 \4/'
}

if [ "${1:-}" = "--odtlacok" ]; then
  SRC=${2:-$HOME/kiosk-pin-kluc.txt}
  [ -r "$SRC" ] || { echo "CHYBA: nemozem citat $SRC"; exit 1; }
  HODN=$(grep -m 1 '^KIOSK_PIN_PRIVATE_KEY=' "$SRC" | cut -d= -f2- || true)
  [ -n "$HODN" ] || { echo "CHYBA: v $SRC nie je riadok KIOSK_PIN_PRIVATE_KEY="; exit 1; }
  FP=$(printf '%s' "$HODN" | odtlacok) || { echo "CHYBA: hodnota v $SRC nie je platny kluc"; exit 1; }
  echo "Odtlacok verejneho kluca: $FP"
  exit 0
fi

DO_ENV=0
if [ "${1:-}" = "--env" ]; then DO_ENV=1; shift; fi
OUT=${1:-$HOME/kiosk-pin-kluc.txt}
ENVF=${APLIKACIA_ENV:-$HOME/aplikacia.env}
[ ! -e "$OUT" ] || { echo "CHYBA: $OUT uz existuje, nic neprepisujem (najprv ho skontroluj alebo zmaz)"; exit 1; }
if [ "$DO_ENV" = 1 ]; then
  [ -f "$ENVF" ] || { echo "CHYBA: $ENVF neexistuje (najprv spusti priprav-env.sh)"; exit 1; }
  if grep -q '^KIOSK_PIN_PRIVATE_KEY=' "$ENVF"; then echo "CHYBA: v $ENVF uz kluc je, nic neprepisujem"; exit 1; fi
fi
umask 077
KEY=$(openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 2>/dev/null | openssl pkcs8 -topk8 -nocrypt -outform DER 2>/dev/null | openssl base64 -A)
[ -n "$KEY" ] || { echo "CHYBA: generovanie kluca zlyhalo"; exit 1; }
FP=$(printf '%s' "$KEY" | odtlacok) || { echo "CHYBA: vygenerovany kluc nie je platny, nic sa nezapisalo"; exit 1; }
printf 'KIOSK_PIN_PRIVATE_KEY=%s\n' "$KEY" > "$OUT"
chmod 600 "$OUT"
echo "OK: sukromny kluc je v $OUT (prava 600). Nevypisuje sa."
if [ "$DO_ENV" = 1 ]; then
  # ak subor nekonci znakom noveho riadku, najprv ho pridaj
  [ -z "$(tail -c 1 "$ENVF")" ] || printf '\n' >> "$ENVF"
  printf 'KIOSK_PIN_PRIVATE_KEY=%s\n' "$KEY" >> "$ENVF"
  chmod 600 "$ENVF"
  echo "OK: riadok KIOSK_PIN_PRIVATE_KEY pripisany do $ENVF"
fi
echo "Odtlacok verejneho kluca: $FP"
echo "Dalej: subor ulozit na sifrovane DVD, na Lovable vlozit hodnotu ako tajomstvo KIOSK_PIN_PRIVATE_KEY, potom subor zmazat (shred -u)."
