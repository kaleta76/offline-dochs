#!/usr/bin/env bash
# Skúška migrácie 0030 (deaktivácia účtu zamestnanca – príznak aktívny/neaktívny): najprv overí odmietnutia (chýbajúce migrácie, prebiehajúci prenos organizácie),
# potom základ, 0024 až 0029, príprava, 0030 dvakrát, testy, návratový skript dvakrát, kontrola návratu a opätovné nasadenie. Použitie: tools/sql_test/0030.sh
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
# 1. Na prázdnom základe (bez tabuliek kiosku) sa 0030 odmietne s jasnou správou a nič nezmení.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$M/0030_deaktivacia_uctu.sql" 2>&1); then echo "CHYBA: 0030 prešla bez migrácií kiosku"; exit 1; fi
if ! grep -q "potrebuje migrácie" <<<"$OUT"; then echo "CHYBA: 0030 bez migrácií kiosku zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0030 bez migrácií kiosku sa správne odmietla"
# 1b. Počas prebiehajúceho prenosu organizácie (export) sa 0030 odmietne a nič nezmení.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "${KIOSK[@]}" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0030_priprava.sql" "$HERE/0030_zacni_export.sql" "$M/0030_deaktivacia_uctu.sql" 2>&1); then echo "CHYBA: 0030 prešla počas prenosu organizácie"; exit 1; fi
if ! grep -q "Prebieha prenos organizácie" <<<"$OUT"; then echo "CHYBA: 0030 počas prenosu zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0030 počas prenosu organizácie sa správne odmietla"
# 2. Hlavný beh: celý reťazec až po 0029, potom 0030 (dvakrát), testy, návrat (dvakrát), kontrola, znova 0030, kontrola.
exec "$HERE/run.sh" "${ZAKLAD[@]}" "${KIOSK[@]}" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0030_priprava.sql" \
  "$M/0030_deaktivacia_uctu.sql" "$M/0030_deaktivacia_uctu.sql" "$HERE/0030_testy.sql" \
  "$M/0030_spat_zachranny.sql" "$M/0030_spat_zachranny.sql" "$HERE/0030_po_navrate.sql" "$M/0030_deaktivacia_uctu.sql" "$HERE/0030_po_znova.sql"
