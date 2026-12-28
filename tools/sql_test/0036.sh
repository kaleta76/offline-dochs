#!/usr/bin/env bash
# Skúška migrácie 0036 (zrušenie karty zruší PIN, vynútenie voľby „razenie z aplikácie“, trvalý zámok PIN-u aj bez siete): odmietnutie bez 0030, migrácia dvakrát, testy,
# návrat dvakrát, kontrola návratu, znova migrácia a kontrola po. Použitie: tools/sql_test/0036.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
PRED=(
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql"
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql"
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql"
  "$HERE/0024_priprava.sql" "$M/0024_kiosk_model.sql" "$M/0025_prehlad_kioskov.sql" "$M/0026_zrusene_karty.sql" "$M/0027_kiosk_pin.sql"
  "$HERE/0028_priprava.sql" "$M/0028_kiosk_offline_pin.sql" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0030_priprava.sql"
)
N="$M/0036_kiosk_bezpecnost.sql"
if OUT=$("$HERE/run.sh" "${PRED[@]}" "$N" 2>&1); then echo "CHYBA: 0036 prešla bez migrácie 0030"; exit 1; fi
if ! grep -q "potrebuje migrácie 0028 a 0030" <<<"$OUT"; then echo "CHYBA: 0036 bez 0030 zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0036 bez migrácie 0030 sa správne odmietla"
OUT=$(PGTEST_SHOW=1 "$HERE/run.sh" "${PRED[@]}" "$M/0030_deaktivacia_uctu.sql" "$HERE/0036_priprava.sql" "$M/0036_kontrola_pred.sql" "$N" "$N" "$HERE/0036_testy.sql" \
  "$M/0036_spat_zachranny.sql" "$M/0036_spat_zachranny.sql" "$HERE/0036_po_navrate.sql" "$N" "$M/0036_kontrola_po.sql")
echo "$OUT" | grep -E '^==|HOTOVO|kontrola|mam_|karta_zrusi' || true
if ! grep -Eq '^ t +\| t +\| t +\| t +\| f *$' <<<"$OUT"; then echo "CHYBA: kontrola pred migráciou nevyšla t t t t f"; exit 1; fi
if ! grep -Eq '^ t +\| t +\| t +\| t +\| t *$' <<<"$OUT"; then echo "CHYBA: kontrola po migrácii nevyšla vo všetkých stĺpcoch t"; exit 1; fi
echo "OK: migrácia 0036, testy, návrat a obe kontroly prešli"
