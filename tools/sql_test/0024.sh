#!/usr/bin/env bash
# Skúška migrácie 0024 (model kiosku) na dočasnom Postgrese: príprava, migrácia, opakovanie migrácie, testy, návratový skript, kontrola návratu
# a opätovné nasadenie. Použitie: tools/sql_test/0024.sh   (pozri run.sh: základ schémy 0000 až 0006 + migrácie z docs/migracie bez súkromných balíkov)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
exec "$HERE/run.sh" \
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql" \
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql" \
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql" \
  "$HERE/0024_priprava.sql" "$M/0024_kiosk_model.sql" "$M/0024_kiosk_model.sql" "$HERE/0024_testy.sql" \
  "$M/0024_spat_zachranny.sql" "$M/0024_spat_zachranny.sql" "$HERE/0024_po_navrate.sql" "$M/0024_kiosk_model.sql" "$HERE/0024_po_znova.sql"
