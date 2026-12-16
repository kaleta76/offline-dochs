#!/usr/bin/env bash
# Skúška migrácie 0027 (kiosk PIN a prepínač razenia z aplikácie): najprv overí, že bez 0026 sa odmietne, potom základ, 0024, 0025 a 0026, príprava odtlačkov,
# 0027 dvakrát, testy, návratový skript dvakrát, kontrola návratu a opätovné nasadenie. Použitie: tools/sql_test/0027.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
ZAKLAD=(
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql"
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql"
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql"
  "$HERE/0024_priprava.sql" "$M/0024_kiosk_model.sql" "$M/0025_prehlad_kioskov.sql"
)
# 1. Bez migrácie 0026 sa 0027 odmietne s jasnou správou a nič nezmení.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$M/0027_kiosk_pin.sql" 2>&1); then echo "CHYBA: 0027 prešla bez migrácie 0026"; exit 1; fi
if ! grep -q "chýba migrácia 0026" <<<"$OUT"; then echo "CHYBA: 0027 bez 0026 zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0027 bez 0026 sa správne odmietla"
# 2. Hlavný beh.
exec "$HERE/run.sh" "${ZAKLAD[@]}" "$M/0026_zrusene_karty.sql" "$HERE/0027_priprava.sql" \
  "$M/0027_kiosk_pin.sql" "$M/0027_kiosk_pin.sql" "$HERE/0027_testy.sql" \
  "$M/0027_spat_zachranny.sql" "$M/0027_spat_zachranny.sql" "$HERE/0027_po_navrate.sql" "$M/0027_kiosk_pin.sql" "$HERE/0027_po_znova.sql"
