#!/usr/bin/env bash
# Skúška migrácie 0029 (zmazanie účtu zamestnanca bez razení): najprv overí, že bez migrácie 0022/0024 sa odmietne, potom základ, 0024 až 0028,
# príprava, 0029 dvakrát, testy, návratový skript dvakrát, kontrola návratu a opätovné nasadenie. Použitie: tools/sql_test/0029.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
ZAKLAD=(
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql"
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql"
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql"
)
# 1. Na prázdnom základe (bez tabuliek kiosku a uzávierok) sa 0029 odmietne s jasnou správou a nič nezmení.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$M/0029_zmazanie_uctu_zamestnanca.sql" 2>&1); then echo "CHYBA: 0029 prešla bez migrácií 0022 a 0024"; exit 1; fi
if ! grep -q "potrebuje migrácie 0022 a 0024" <<<"$OUT"; then echo "CHYBA: 0029 bez 0024 zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0029 bez 0022 a 0024 sa správne odmietla"
# 2. Hlavný beh: celý reťazec až po 0028, potom 0029 (dvakrát), testy, návrat (dvakrát), kontrola, znova 0029, kontrola.
exec "$HERE/run.sh" "${ZAKLAD[@]}" \
  "$HERE/0024_priprava.sql" "$M/0024_kiosk_model.sql" "$M/0025_prehlad_kioskov.sql" "$M/0026_zrusene_karty.sql" "$M/0027_kiosk_pin.sql" \
  "$HERE/0028_priprava.sql" "$M/0028_kiosk_offline_pin.sql" "$HERE/0029_priprava.sql" \
  "$M/0029_zmazanie_uctu_zamestnanca.sql" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0029_testy.sql" \
  "$M/0029_spat_zachranny.sql" "$M/0029_spat_zachranny.sql" "$HERE/0029_po_navrate.sql" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0029_po_znova.sql"
