#!/usr/bin/env bash
# Skúška migrácie 0033 (kódy LUNCH a ERRAND do číselníkov): najprv overí odmietnutia (prebiehajúci prenos organizácie; návrat pri použitom kóde),
# potom základ, príprava, 0033 dvakrát, testy, návratový skript dvakrát, kontrola návratu a opätovné nasadenie. Použitie: tools/sql_test/0033.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
ZAKLAD=(
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql"
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql"
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql"
)
# 1. Počas prebiehajúceho prenosu organizácie (export) sa 0033 odmietne a nič nezmení.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$HERE/0033_priprava.sql" "$HERE/0030_zacni_export.sql" "$M/0033_kody_lunch_errand.sql" 2>&1); then echo "CHYBA: 0033 prešla počas prenosu organizácie"; exit 1; fi
if ! grep -q "Prebieha prenos organizácie" <<<"$OUT"; then echo "CHYBA: 0033 počas prenosu zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0033 počas prenosu organizácie sa správne odmietla"
# 1b. Aj návratový skript sa počas prenosu odmietne.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$HERE/0033_priprava.sql" "$M/0033_kody_lunch_errand.sql" "$HERE/0030_zacni_export.sql" "$M/0033_spat_zachranny.sql" 2>&1); then echo "CHYBA: návrat 0033 prešiel počas prenosu organizácie"; exit 1; fi
if ! grep -q "Prebieha prenos organizácie" <<<"$OUT"; then echo "CHYBA: návrat 0033 počas prenosu zlyhal z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: návrat 0033 počas prenosu organizácie sa správne odmietol"
# 2. Kód ERRAND používa razenie: návrat sa odmietne s jasnou správou (rozhodnutie sa robí pred prvým zmazaním, v jednom bloku DO, takže nič sa nezmení).
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$HERE/0033_priprava.sql" "$M/0033_kody_lunch_errand.sql" "$HERE/0033_pouzite.sql" "$M/0033_spat_zachranny.sql" 2>&1); then echo "CHYBA: návrat 0033 prešiel napriek použitému kódu"; exit 1; fi
if ! grep -q "Návrat 0033: kód LUNCH alebo ERRAND používa 1 riadkov v tabuľke punches" <<<"$OUT"; then echo "CHYBA: návrat 0033 pri použitom kóde zlyhal z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: návrat 0033 sa pri použitom kóde správne odmietol"
# 3. Hlavný beh: základ, príprava, 0033 (dvakrát), testy, návrat (dvakrát), kontrola, znova 0033, kontrola.
exec "$HERE/run.sh" "${ZAKLAD[@]}" "$HERE/0033_priprava.sql" \
  "$M/0033_kody_lunch_errand.sql" "$M/0033_kody_lunch_errand.sql" "$HERE/0033_testy.sql" \
  "$M/0033_spat_zachranny.sql" "$M/0033_spat_zachranny.sql" "$HERE/0033_po_navrate.sql" "$M/0033_kody_lunch_errand.sql" "$HERE/0033_po_znova.sql"
