#!/usr/bin/env bash
# Skúška migrácie 0026 (zrušené karty v prehľade kioskov): najprv overí, že bez 0025 sa odmietne, potom základ, 0024 a 0025 (ako v 0025.sh),
# 0026 dvakrát, testy, návratový skript dvakrát, kontrola návratu a opätovné nasadenie. Použitie: tools/sql_test/0026.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
ZAKLAD=(
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql"
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql"
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql"
  "$HERE/0024_priprava.sql" "$M/0024_kiosk_model.sql"
)
# 1. Bez migrácie 0025 sa 0026 aj jej návrat odmietnu s jasnou správou a nič nezmenia.
for f in "$M/0026_zrusene_karty.sql" "$M/0026_spat_zachranny.sql"; do
  if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$f" 2>&1); then echo "CHYBA: $(basename "$f") prešiel bez migrácie 0025"; exit 1; fi
  if ! grep -q "chýba migrácia 0025\|chýba funkcia kiosk_admin_overview" <<<"$OUT"; then echo "CHYBA: $(basename "$f") zlyhal z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
  echo "OK: $(basename "$f") bez 0025 sa správne odmietol"
done
# 2. Hlavný beh.
exec "$HERE/run.sh" "${ZAKLAD[@]}" \
  "$M/0025_prehlad_kioskov.sql" \
  "$M/0026_zrusene_karty.sql" "$M/0026_zrusene_karty.sql" "$HERE/0026_testy.sql" \
  "$M/0026_spat_zachranny.sql" "$M/0026_spat_zachranny.sql" "$HERE/0026_po_navrate.sql" "$M/0026_zrusene_karty.sql" "$HERE/0026_po_znova.sql"
