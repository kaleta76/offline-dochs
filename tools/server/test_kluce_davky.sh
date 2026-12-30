#!/bin/bash
# Test kluce-davky.sh v docasnom priecinku: kluce sa pridaju raz, nevypisu sa, ostatne riadky ostanu, --nove ich nahradi a aplikacia ich nacita (WebCrypto).
set -euo pipefail
S="$(cd "$(dirname "$0")" && pwd)/aplikacia/kluce-davky.sh"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail() { echo "CHYBA: $1"; exit 1; }
F="$W/env"; printf 'SUPABASE_URL=http://127.0.0.1:8000\nPOSLEDNY=bez konca riadku' > "$F"
O=$(sh "$S" "$F"); H1=$(sha256sum "$F")
[ "$(grep -c '^HR_SIGN_PRIVATE_KEY=[A-Za-z0-9+/=]*$' "$F")$(grep -c '^HR_ENC_PRIVATE_KEY=[A-Za-z0-9+/=]*$' "$F")" = 11 ] || fail "riadky s klucmi"
grep -qx 'SUPABASE_URL=http://127.0.0.1:8000' "$F" && grep -qx 'POSLEDNY=bez konca riadku' "$F" || fail "povodne riadky sa zmenili"
[ "$(stat -c %a "$F")" = 600 ] || fail "prava"
case "$O" in *MII*) fail "kluc sa vypisal" ;; esac
sh "$S" "$F" >/dev/null; [ "$(sha256sum "$F")" = "$H1" ] || fail "druhe spustenie nieco zmenilo"
node -e '
const e=Object.fromEntries(require("fs").readFileSync(process.argv[1],"utf8").trim().split("\n").map(l=>[l.slice(0,l.indexOf("=")),l.slice(l.indexOf("=")+1)]));
(async()=>{const s=crypto.subtle;const a=await s.importKey("pkcs8",Buffer.from(e.HR_SIGN_PRIVATE_KEY,"base64"),{name:"RSA-PSS",hash:"SHA-256"},false,["sign"]);
await s.importKey("pkcs8",Buffer.from(e.HR_ENC_PRIVATE_KEY,"base64"),{name:"RSA-OAEP",hash:"SHA-256"},false,["decrypt"]);
if(a.algorithm.modulusLength!==3072||e.HR_SIGN_PRIVATE_KEY===e.HR_ENC_PRIVATE_KEY)process.exit(1)})()' "$F" || fail "aplikacia kluc nenacita"
sh "$S" --nove "$F" >/dev/null; [ "$(sha256sum "$F")" != "$H1" ] && [ "$(grep -c '^HR_' "$F")" = 2 ] || fail "--nove"
! sh "$S" "$W/nie-je" >/dev/null 2>&1 || fail "chybajuci subor"
[ "$(ls "$W")" = env ] || fail "ostal docasny subor"
echo "Vsetko OK"
