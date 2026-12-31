#!/usr/bin/env bash
# Skúška migrácie 0051 (upozornenie na zálohu): migrácia dvakrát, testy, návrat dvakrát, znova migrácia, kontrola po.
# Použitie: tools/sql_test/0051.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
N="$M/0051_upozornenie_zaloha.sql"
OUT=$(PGTEST_SHOW=1 "$HERE/run.sh" "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql" "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" \
  "$M/0018_audit_zrusenia_organizacie.sql" "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql" "$HERE/0024_priprava.sql" \
  "$M/0024_kiosk_model.sql" "$M/0051_kontrola_pred.sql" "$N" "$N" "$HERE/0051_testy.sql" \
  "$M/0051_spat_zachranny.sql" "$M/0051_spat_zachranny.sql" "$HERE/0051_po_navrate.sql" "$N" "$M/0051_kontrola_po.sql" 2>&1) \
  || { echo "$OUT" | grep -E '^==|ERROR|DETAIL|CONTEXT|ZLYHAL' | tail -8; exit 1; }
echo "$OUT" | grep HOTOVO
if ! grep -Eq '^ t +\| t +\| t *$' <<<"$OUT"; then echo "CHYBA: kontrola po migrácii nevyšla vo všetkých stĺpcoch t"; exit 1; fi
echo "OK: migrácia 0051, testy, návrat a kontrola prešli"
