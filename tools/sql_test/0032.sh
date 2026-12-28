#!/usr/bin/env bash
# Skúška migrácie 0032 (schvaľovanie: zástupca vedúceho, prepínač prísneho schvaľovania, záložné schvaľovanie správcom): najprv overí odmietnutia (chýbajúce
# migrácie, prebiehajúci prenos organizácie), potom základ, 0024 až 0030, príprava, 0032 dvakrát, testy, návratový skript dvakrát, kontrola návratu
# a opätovné nasadenie. Použitie: tools/sql_test/0032.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
ZAKLAD=(
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql"
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql"
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql"
)
KIOSK=(
  "$HERE/0024_priprava.sql" "$M/0024_kiosk_model.sql" "$M/0025_prehlad_kioskov.sql" "$M/0026_zrusene_karty.sql" "$M/0027_kiosk_pin.sql"
  "$HERE/0028_priprava.sql" "$M/0028_kiosk_offline_pin.sql"
)
PRED=("${ZAKLAD[@]}" "${KIOSK[@]}" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0030_priprava.sql" "$M/0030_deaktivacia_uctu.sql")
# 1. Bez migrácie 0024 (karty) sa 0032 odmietne s jasnou správou a nič nezmení.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$M/0032_schvalovanie_zastupca.sql" 2>&1); then echo "CHYBA: 0032 prešla bez migrácie 0024"; exit 1; fi
if ! grep -q "potrebuje migráciu 0024" <<<"$OUT"; then echo "CHYBA: 0032 bez 0024 zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0032 bez migrácie 0024 sa správne odmietla"
# 1b. Bez migrácie 0030 (deaktivácia účtu) sa 0032 odmietne: neaktívny zástupca by inak mohol byť „záloha“.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "${KIOSK[@]}" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$M/0032_schvalovanie_zastupca.sql" 2>&1); then echo "CHYBA: 0032 prešla bez migrácie 0030"; exit 1; fi
if ! grep -q "potrebuje migráciu 0030" <<<"$OUT"; then echo "CHYBA: 0032 bez 0030 zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0032 bez migrácie 0030 sa správne odmietla"
# 1c. Počas prebiehajúceho prenosu organizácie (export) sa 0032 odmietne a nič nezmení.
if OUT=$("$HERE/run.sh" "${PRED[@]}" "$HERE/0030_zacni_export.sql" "$M/0032_schvalovanie_zastupca.sql" 2>&1); then echo "CHYBA: 0032 prešla počas prenosu organizácie"; exit 1; fi
if ! grep -q "Prebieha prenos organizácie" <<<"$OUT"; then echo "CHYBA: 0032 počas prenosu zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0032 počas prenosu organizácie sa správne odmietla"
# 2. Hlavný beh: reťazec až po 0030, príprava, 0032 (dvakrát), testy, návrat (dvakrát), kontrola, znova 0032, kontrola.
exec "$HERE/run.sh" "${PRED[@]}" "$HERE/0032_priprava.sql" \
  "$M/0032_schvalovanie_zastupca.sql" "$M/0032_schvalovanie_zastupca.sql" "$HERE/0032_testy.sql" \
  "$M/0032_spat_zachranny.sql" "$M/0032_spat_zachranny.sql" "$HERE/0032_po_navrate.sql" "$M/0032_schvalovanie_zastupca.sql" "$HERE/0032_po_znova.sql"
