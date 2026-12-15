#!/usr/bin/env bash
# Skúška migrácie 0025 (prehľad kioskov a kariet) na dočasnom Postgrese: základ a migrácia 0024 (ako v 0024.sh), potom 0025 dvakrát,
# testy, návratový skript dvakrát, kontrola návratu a opätovné nasadenie. Použitie: tools/sql_test/0025.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
exec "$HERE/run.sh" \
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql" \
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql" \
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql" \
  "$HERE/0024_priprava.sql" "$M/0024_kiosk_model.sql" \
  "$M/0025_prehlad_kioskov.sql" "$M/0025_prehlad_kioskov.sql" "$HERE/0025_testy.sql" \
  "$M/0025_spat_zachranny.sql" "$M/0025_spat_zachranny.sql" "$HERE/0025_po_navrate.sql" "$M/0025_prehlad_kioskov.sql" "$HERE/0025_po_znova.sql"
