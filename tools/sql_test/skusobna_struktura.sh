#!/usr/bin/env bash
# Skúška skriptu tools/server/skusobna-struktura.sql na dočasnom Postgrese (nič sa nepripája na reálnu databázu). Použitie: tools/sql_test/skusobna_struktura.sh
# Skript sa spúšťa tak ako na serveri (psql s premennými), ale cez run.sh: každý krok je samostatné pripojenie, hlavička kroku nastaví premenné (\set, \gset)
# a za ňu sa pripojí celý skript. Overuje: skúšku bez zápisu, zápis, opakovanie, dorovnanie po ručnej zmene, druhého správcu, odmietnutia (ostrá organizácia,
# chýbajúce alebo zlé parametre, cudzí účet s číslom zo zoznamu, prenos organizácie), režim bez vytvárania účtov, beh bez migrácie 0032 a že sa nič tajné nevypíše.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
SKRIPT=${SKRIPT:-"$HERE/../server/skusobna-struktura.sql"}
TMP=$(mktemp -d); chmod 755 "$TMP"; trap 'rm -rf "$TMP"' EXIT
ZAKLAD=(
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql"
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql"
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql"
)
KIOSK=(
  "$HERE/0024_priprava.sql" "$M/0024_kiosk_model.sql" "$M/0025_prehlad_kioskov.sql" "$M/0026_zrusene_karty.sql" "$M/0027_kiosk_pin.sql"
  "$HERE/0028_priprava.sql" "$M/0028_kiosk_offline_pin.sql"
)
BEZ_0032=("${ZAKLAD[@]}" "${KIOSK[@]}" "$HERE/skus_priprava.sql")
S_0032=("${ZAKLAD[@]}" "${KIOSK[@]}" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0030_priprava.sql" "$M/0030_deaktivacia_uctu.sql" "$M/0032_schvalovanie_zastupca.sql" "$HERE/skus_priprava.sql")
# krok NAZOV "hlavička psql" -> súbor s hlavičkou a celým skriptom; vypíše jeho cestu
krok() { local f="$TMP/$1.sql"; printf '%s\n' "$2" > "$f"; cat "$SKRIPT" >> "$f"; echo "$f"; }
ORG_S="SELECT left(id::text, 12) AS org FROM public.organizations WHERE name = 'SKUS TEST' \\gset"
ORG_D="SELECT left(id::text, 12) AS org FROM public.organizations WHERE name = 'SKUS DVA' \\gset"
ORG_O="SELECT left(id::text, 12) AS org FROM public.organizations WHERE name = 'SKUS OSTRA' \\gset"
# očakávané zlyhanie: spustí reťazec a overí text chyby (po chybe sa transakcia zahodí, takže sa nič nezapíše)
musi_zlyhat() { local vzor="$1"; shift; local out
  if out=$("$HERE/run.sh" "$@" 2>&1); then echo "CHYBA: malo zlyhať ($vzor)"; echo "$out" | tail -5; exit 1; fi
  if ! grep -q -- "$vzor" <<<"$out"; then echo "CHYBA: zlyhalo z iného dôvodu než „$vzor“:"; echo "$out" | tail -6; exit 1; fi
  echo "OK: odmietnuté – $vzor"; }

# 1. Odmietnutia (na kratšom reťazci bez 0032 – všetky nastanú pred zmenou štruktúry)
musi_zlyhat "Chýba -v org" "${BEZ_0032[@]}" "$(krok f1 '\set zapis 1')"
musi_zlyhat "nie je označená ako testovacia" "${BEZ_0032[@]}" "$(krok f2 "$ORG_O"$'\n''\set zapis 1')"
musi_zlyhat "zodpovedá 0 organizácií" "${BEZ_0032[@]}" "$(krok f3 '\set org 99999999'$'\n''\set zapis 1')"
musi_zlyhat "Predpona organizácie musí mať" "${BEZ_0032[@]}" "$(krok f4 '\set org abc')"
musi_zlyhat "2 pôvodných správcov" "${BEZ_0032[@]}" "$(krok f5 "$ORG_D"$'\n''\set zapis 1')"
musi_zlyhat "Predpone správcu zodpovedá 0 správcov" "${BEZ_0032[@]}" "$(krok f5b "$ORG_D"$'\n''\set spravca aaaaaaaa'$'\n''\set zapis 1')"
musi_zlyhat "už existujú účty s číslami 9000013" "${BEZ_0032[@]}" "$HERE/skus_cudzi.sql" "$(krok f6 "$ORG_S"$'\n''\set zapis 1')"
musi_zlyhat "Prebieha prenos organizácie" "${BEZ_0032[@]}" "$HERE/skus_prenos.sql" "$(krok f7 "$ORG_S"$'\n''\set zapis 1')"
musi_zlyhat "Zástupca 9000012 pre vedúceho 9000011 nie je v organizácii" "${S_0032[@]}" "$HERE/skus_ciastocne.sql" "$(krok f8 "$ORG_S"$'\n''\set vytvor 0'$'\n''\set zapis 1')"

# 2. Hlavný beh s migráciou 0032: skúška, zápis, opakovanie s ručnou zmenou, druhý správca (dvakrát)
"$HERE/run.sh" "${S_0032[@]}" \
  "$(krok h1 "$ORG_S")" "$HERE/skus_t1_sucho.sql" \
  "$(krok h2 "$ORG_S"$'\n''\set zapis 1')" "$HERE/skus_t2_zapis.sql" \
  "$(krok h3 "$ORG_S"$'\n''\set zapis 1')" "$HERE/skus_t3_znova.sql" \
  "$(krok h4 "$ORG_S"$'\n''\set zapis 1'$'\n''\set druhy_spravca 1')" "$(krok h5 "$ORG_S"$'\n''\set zapis 1'$'\n''\set druhy_spravca 1')" "$HERE/skus_t4_spravca.sql"

# 3. Bez migrácie 0032 (zástupcovia sa preskočia), v organizácii s dvoma správcami s určeným správcom, prevzatie cudzieho účtu a režim bez vytvárania účtov
"$HERE/run.sh" "${BEZ_0032[@]}" "$HERE/skus_cudzi.sql" \
  "$(krok i1 "$ORG_S"$'\n''\set zapis 1'$'\n''\set prevziat 1')" "$HERE/skus_t5_bez0032.sql" \
  "$(krok i2 "$ORG_D"$'\n''\set zapis 1'$'\n''\set spravca f1000000')" "$HERE/skus_t6_dvaja.sql"
"$HERE/run.sh" "${S_0032[@]}" \
  "$(krok j1 "$ORG_S"$'\n''\set vytvor 0'$'\n''\set zapis 1')" "$HERE/skus_t7_bez_vytvorenia.sql"

# 4. Nič tajné vo výpise: kód organizácie ani hash hesla sa nesmú objaviť
VYSTUP=$(PGTEST_SHOW=1 "$HERE/run.sh" "${S_0032[@]}" "$(krok k1 "$ORG_S"$'\n''\set zapis 1')" 2>&1)
if grep -q 'zztajnykodskus' <<<"$VYSTUP" || grep -q '\$2[aby]\$' <<<"$VYSTUP"; then echo "CHYBA: výpis obsahuje kód alebo hash hesla"; exit 1; fi
if ! grep -q 'ZAPÍSANÉ' <<<"$VYSTUP" || ! grep -q 'VED1' <<<"$VYSTUP"; then echo "CHYBA: výpis neobsahuje výsledok"; echo "$VYSTUP" | tail -20; exit 1; fi
echo "OK: výpis neobsahuje kód organizácie ani heslá a obsahuje výsledok"
echo "HOTOVO: skúška skriptu skusobna-struktura.sql prebehla bez chyby"
