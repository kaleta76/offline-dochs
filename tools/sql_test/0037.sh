#!/usr/bin/env bash
# Skúška migrácie 0037 (schvaľovanie na kiosku kartou a PIN-om): odmietnutie bez 0032, migrácia dvakrát, testy, návrat dvakrát, kontrola, znova migrácia a kontrola po.
# Použitie: tools/sql_test/0037.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
PRED=(
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql"
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql"
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql"
  "$HERE/0024_priprava.sql" "$M/0024_kiosk_model.sql" "$M/0025_prehlad_kioskov.sql" "$M/0026_zrusene_karty.sql" "$M/0027_kiosk_pin.sql"
  "$HERE/0028_priprava.sql" "$M/0028_kiosk_offline_pin.sql" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0030_priprava.sql" "$M/0030_deaktivacia_uctu.sql"
)
N="$M/0037_kiosk_schvalovanie.sql"
if OUT=$("$HERE/run.sh" "${PRED[@]}" "$N" 2>&1); then echo "CHYBA: 0037 prešla bez migrácie 0032"; exit 1; fi
if ! grep -q "potrebuje migráciu 0032" <<<"$OUT"; then echo "CHYBA: 0037 bez 0032 zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0037 bez migrácie 0032 sa správne odmietla"
OUT=$(PGTEST_SHOW=1 "$HERE/run.sh" "${PRED[@]}" "$HERE/0032_priprava.sql" "$M/0032_schvalovanie_zastupca.sql" "$HERE/0037_priprava.sql" "$M/0037_kontrola_pred.sql" "$N" "$N" \
  "$HERE/0037_testy.sql" "$M/0037_spat_zachranny.sql" "$M/0037_spat_zachranny.sql" "$HERE/0037_po_navrate.sql" "$N" "$M/0037_kontrola_po.sql")
echo "$OUT" | grep HOTOVO
if ! grep -Eq '^ t +\| t +\| t +\| t +\| f *$' <<<"$OUT"; then echo "CHYBA: kontrola pred migráciou nevyšla t t t t f"; exit 1; fi
if ! grep -Eq '^ t +\| t +\| t +\| t +\| t *$' <<<"$OUT"; then echo "CHYBA: kontrola po migrácii nevyšla vo všetkých stĺpcoch t"; exit 1; fi
echo "OK: migrácia 0037, testy, návrat a obe kontroly prešli"
