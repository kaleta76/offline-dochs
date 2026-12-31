#!/bin/sh
# kluce-davky.sh [--nove] [SUBOR_ENV]    vytvori sukromne kluce aplikacie na sifrovane davky s HR (kontrakt 1.11.0)
#
# Co robi: vytvori dva pary RSA 3072 (podpis, sifrovanie) a ich sukromnu cast pripise do suboru s nastavenim servera ako riadky
#   HR_SIGN_PRIVATE_KEY=...  a  HR_ENC_PRIVATE_KEY=...
# Predvolene ~/aplikacia.env (vlastný server). Na dev-linuxe: sh tools/server/aplikacia/kluce-davky.sh ~/offline-dochs/.env.local
# Existujuce kluce neprepise. S --nove ich nahradi: vsetci ludia v HR si potom musia znova nacitat kluc aplikacie.
# Kluce sa nikdy nevypisuju, neposielaj ich do chatu, Gitu ani projektu. Zalohovat ich netreba, po strate sa vytvoria nove.
# Po spusteni treba restartovat aplikaciu. Odtlacok na porovnanie ukaze aplikacia (Sprava, Prenos s HR, Sifrovanie).
set -eu
command -v openssl >/dev/null 2>&1 || { echo "CHYBA: chyba prikaz openssl"; exit 1; }
NOVE=0
if [ "${1:-}" = "--nove" ]; then NOVE=1; shift; fi
ENVF=${1:-${APLIKACIA_ENV:-$HOME/aplikacia.env}}
[ -f "$ENVF" ] && [ -w "$ENVF" ] || { echo "CHYBA: subor $ENVF neexistuje alebo sa don neda zapisat"; exit 1; }
if grep -q '^HR_\(SIGN\|ENC\)_PRIVATE_KEY=' "$ENVF" && [ "$NOVE" = 0 ]; then echo "V $ENVF uz kluce su, nic sa nezmenilo. Nove vytvori --nove."; exit 0; fi
kluc() { openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 2>/dev/null | openssl pkcs8 -topk8 -nocrypt -outform DER 2>/dev/null | openssl base64 -A; }
umask 077
A=$(kluc); B=$(kluc)
[ ${#A} -gt 2000 ] && [ ${#B} -gt 2000 ] || { echo "CHYBA: kluce sa nepodarilo vytvorit, nic sa nezmenilo"; exit 1; }
TMP=$(mktemp "$ENVF.XXXXXX")
trap 'rm -f "$TMP"' EXIT
sed '/^HR_\(SIGN\|ENC\)_PRIVATE_KEY=/d' "$ENVF" > "$TMP"
[ ! -s "$TMP" ] || [ -z "$(tail -c 1 "$TMP")" ] || printf '\n' >> "$TMP"
printf 'HR_SIGN_PRIVATE_KEY=%s\nHR_ENC_PRIVATE_KEY=%s\n' "$A" "$B" >> "$TMP"
# obsah sa prepise v povodnom subore, aby ostal vlastnik; prava sa zuzia na vlastnika
cat "$TMP" > "$ENVF"
chmod 600 "$ENVF"
echo "OK: kluce su v $ENVF (prava 600). Teraz restartujte aplikaciu."
