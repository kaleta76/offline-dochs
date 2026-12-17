#!/bin/bash
# Test kluc-offline-pin.sh v docasnom domovskom priecinku (nic sa nepripaja na siet, skutocne kluce sa nepouziju).
# Overi: prava 600, tvar riadku, platny RSA 2048, kluc sa nevypise, odtlacok sedi, nic sa neprepise, pripisanie do aplikacia.env, a ze kluc
# sa da nacitat cez WebCrypto (RSA-OAEP SHA-256 so stitkom), ako to urobi serverova funkcia aplikacie.
# Pouzitie: bash tools/server/test_kluc_offline_pin.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
S="$HERE/aplikacia/kluc-offline-pin.sh"
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
export HOME="$W/home"; mkdir -p "$HOME"
ok() { echo "OK: $1"; }
fail() { echo "CHYBA: $1"; exit 1; }

# 1. zakladny beh
OUT1=$(sh "$S" 2>&1)
F="$HOME/kiosk-pin-kluc.txt"
[ -f "$F" ] || fail "subor sa nevytvoril"
[ "$(stat -c %a "$F")" = 600 ] || fail "prava suboru nie su 600"
[ "$(wc -l < "$F")" = 1 ] && grep -q '^KIOSK_PIN_PRIVATE_KEY=[A-Za-z0-9+/=]\{500,\}$' "$F" || fail "tvar riadku nesedi"
KEY=$(cut -d= -f2- "$F")
printf '%s' "$KEY" | openssl base64 -d -A | openssl pkey -inform DER -text -noout 2>/dev/null | grep -q 'Private-Key: (2048 bit' || fail "nie je to RSA 2048"
case "$OUT1" in *"$KEY"*) fail "sukromny kluc sa vypisal na obrazovku" ;; esac
case "$OUT1" in *"${KEY:0:40}"*) fail "cast sukromneho kluca sa vypisala" ;; esac
FP1=$(echo "$OUT1" | sed -n 's/^Odtlacok verejneho kluca: //p')
echo "$FP1" | grep -q '^[0-9a-f]\{4\} [0-9a-f]\{4\} [0-9a-f]\{4\} [0-9a-f]\{4\}$' || fail "odtlacok ma zly tvar: $FP1"
ok "subor 600, riadok, RSA 2048, kluc sa nevypisal, odtlacok $FP1 ma spravny tvar"
[ "$(sh "$S" --odtlacok "$F")" = "Odtlacok verejneho kluca: $FP1" ] || fail "--odtlacok dava iny odtlacok"
ok "--odtlacok dava ten isty odtlacok"

# 2. neprepise sa
SUM=$(sha256sum "$F")
if sh "$S" >/dev/null 2>&1; then fail "druhy beh prepisal existujuci subor"; fi
[ "$(sha256sum "$F")" = "$SUM" ] || fail "existujuci subor sa zmenil"
ok "existujuci subor sa neprepise"

# 3. iny subor dava iny kluc
F2="$HOME/druhy.txt"
sh "$S" "$F2" >/dev/null
[ "$(cut -d= -f2- "$F2")" != "$KEY" ] && [ "$(sh "$S" --odtlacok "$F2")" != "Odtlacok verejneho kluca: $FP1" ] || fail "dva behy daju ten isty kluc"
ok "kazdy beh dava iny kluc"

# 4. aplikacia.env
ENVF="$HOME/aplikacia.env"
if sh "$S" --env "$HOME/treti.txt" >/dev/null 2>&1; then fail "--env prebehlo bez aplikacia.env"; fi
[ ! -e "$HOME/treti.txt" ] || fail "pri chybe sa vytvoril subor"
printf 'SUPABASE_URL=http://127.0.0.1:8000\nSUPABASE_PUBLISHABLE_KEY=abc' > "$ENVF"   # bez noveho riadku na konci
chmod 644 "$ENVF"
OUT4=$(sh "$S" --env "$HOME/treti.txt" 2>&1)
[ "$(stat -c %a "$ENVF")" = 600 ] || fail "prava aplikacia.env nie su 600"
[ "$(grep -c '^KIOSK_PIN_PRIVATE_KEY=' "$ENVF")" = 1 ] && grep -q '^SUPABASE_URL=http://127.0.0.1:8000$' "$ENVF" && grep -q '^SUPABASE_PUBLISHABLE_KEY=abc$' "$ENVF" || fail "aplikacia.env nema spravny obsah"
[ "$(sh "$S" --odtlacok "$ENVF")" = "$(sh "$S" --odtlacok "$HOME/treti.txt")" ] || fail "kluc v aplikacia.env nie je ten isty ako v subore"
KEY4=$(cut -d= -f2- "$HOME/treti.txt")
case "$OUT4" in *"$KEY4"*) fail "pri --env sa kluc vypisal" ;; esac
ok "--env pripise riadok, ostatne riadky ostanu, prava 600, kluc sa nevypise"
ENVSUM=$(sha256sum "$ENVF")
if sh "$S" --env "$HOME/stvrty.txt" >/dev/null 2>&1; then fail "--env prepisalo existujuci kluc v aplikacia.env"; fi
[ "$(sha256sum "$ENVF")" = "$ENVSUM" ] && [ ! -e "$HOME/stvrty.txt" ] || fail "aplikacia.env alebo subory sa pri odmietnuti zmenili"
ok "existujuci kluc v aplikacia.env sa neprepise"

# 5. poskodeny alebo chybajuci vstup
echo 'KIOSK_PIN_PRIVATE_KEY=nie-je-kluc' > "$HOME/zly.txt"
if sh "$S" --odtlacok "$HOME/zly.txt" >/dev/null 2>&1; then fail "--odtlacok prijal neplatny kluc"; fi
if sh "$S" --odtlacok "$HOME/neexistuje.txt" >/dev/null 2>&1; then fail "--odtlacok prijal neexistujuci subor"; fi
ok "neplatny alebo chybajuci subor sa odmietne"

# 6. kompatibilita s WebCrypto (serverova funkcia): import PKCS#8, odvodenie verejneho kluca z JWK, RSA-OAEP SHA-256 so stitkom
if command -v node >/dev/null 2>&1; then
  KEYV="$KEY" node --input-type=module -e '
    import { webcrypto as c } from "node:crypto";
    const pk8 = Buffer.from(process.env.KEYV, "base64");
    const priv = await c.subtle.importKey("pkcs8", pk8, { name: "RSA-OAEP", hash: "SHA-256" }, true, ["decrypt"]);
    const jwk = await c.subtle.exportKey("jwk", priv);
    const pub = await c.subtle.importKey("jwk", { kty: "RSA", n: jwk.n, e: jwk.e, alg: "RSA-OAEP-256", ext: true }, { name: "RSA-OAEP", hash: "SHA-256" }, true, ["encrypt"]);
    const spki = Buffer.from(await c.subtle.exportKey("spki", pub));
    const label = new TextEncoder().encode("dochs-kiosk-pin-v1");
    const msg = new TextEncoder().encode(JSON.stringify({ p: "123456", s: "9000001", u: "00000000-0000-4000-8000-000000000001" }));
    const ct = await c.subtle.encrypt({ name: "RSA-OAEP", label }, pub, msg);
    const back = new TextDecoder().decode(await c.subtle.decrypt({ name: "RSA-OAEP", label }, priv, ct));
    if (back !== new TextDecoder().decode(msg)) throw new Error("rozsifrovanie nesedi");
    let zle = false;
    try { await c.subtle.decrypt({ name: "RSA-OAEP", label: new TextEncoder().encode("ine") }, priv, ct); } catch { zle = true; }
    if (!zle) throw new Error("iny stitok mal zlyhat");
    const sha = Buffer.from(await c.subtle.digest("SHA-256", spki)).toString("hex").slice(0, 16).replace(/(....)(?=.)/g, "$1 ");
    console.log(sha);
  ' > "$W/fp.txt" || fail "WebCrypto skuska zlyhala"
  [ "$(cat "$W/fp.txt")" = "$FP1" ] || fail "odtlacok z WebCrypto ($(cat "$W/fp.txt")) sa lisi od odtlacku skriptu ($FP1)"
  ok "kluc sa da nacitat cez WebCrypto, odvodit z neho verejny kluc, sifrovat a desifrovat so stitkom; odtlacok sedi so skriptom"
else
  echo "PRESKOCENE: node nie je k dispozicii (skuska WebCrypto)"
fi
echo "HOTOVO: vsetky kontroly presli"
