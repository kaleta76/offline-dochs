#!/usr/bin/env bash
# Skúška migrácie 0034 (kódy z Accessu sa zakladajú pri prijatí konfigurácie): najprv overí odmietnutia (chýbajúca 0022; cudzí spúšťač s rovnakým názvom), potom základ, 0033,
# tabuľku settings_versions so spúšťačom nemennosti (vybranú priamo zo súboru 0022, aby sa test nemohol rozísť s originálom), prípravu, 0034 dvakrát, testy, návratový skript
# dvakrát, kontrolu návratu a opätovné nasadenie. Použitie: tools/sql_test/0034.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
ZAKLAD=(
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql"
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql"
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql"
)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# Tabuľka settings_versions, jej index, funkcia a spúšťač nemennosti z 0022: od riadku CREATE TABLE po riadok, ktorý spúšťač nemennosti zakladá.
SV="$TMP/0022_settings_versions.sql"
awk '/^CREATE TABLE IF NOT EXISTS public\.settings_versions \(/ { on = 1 } on { print } /FOR EACH ROW EXECUTE FUNCTION public\.settings_versions_immutable\(\);/ { on = 0 }' "$M/0022_verzie_nastaveni.sql" > "$SV"
if [ "$(grep -c '^CREATE TABLE IF NOT EXISTS public.settings_versions' "$SV")" != "1" ] || [ "$(grep -c '^CREATE TRIGGER settings_versions_immutable' "$SV")" != "1" ]; then
  echo "CHYBA: z 0022 sa nepodarilo vybrať tabuľku settings_versions a spúšťač nemennosti"; exit 1
fi
chmod a+r "$SV"
# Prenos organizácie vypína spúšťače na tabuľkách zo svojho zoznamu: tabuľka settings_versions v ňom musí byť (zoznam je v 0022) a vypínanie je podľa zoznamu, nie podľa mena spúšťača.
if ! grep -q "'public.settings_versions'" "$M/0022_verzie_nastaveni.sql" || ! grep -q "IN (SELECT rel FROM org_transfer.spec())" "$M/0017_prenos_organizacie_import.sql"; then
  echo "CHYBA: zoznam tabuliek prenosu alebo vypínanie spúšťačov sa zmenilo, treba znova posúdiť, či spúšťač 0034 počas importu prenosu nebeží"; exit 1
fi
echo "OK: prenos organizácie vypína spúšťače podľa zoznamu tabuliek (settings_versions v ňom je), spúšťač 0034 počas importu prenosu nebeží"
# 1. Bez migrácie 0022 (bez settings_versions) sa 0034 odmietne s jasnou správou a nič nezmení.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$M/0033_kody_lunch_errand.sql" "$M/0034_kody_z_accessu.sql" 2>&1); then echo "CHYBA: 0034 prešla bez migrácie 0022"; exit 1; fi
if ! grep -q "Migrácia 0034 potrebuje migráciu 0022" <<<"$OUT"; then echo "CHYBA: 0034 bez 0022 zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0034 bez migrácie 0022 sa správne odmietla"
# 2. Cudzí spúšťač s rovnakým názvom: 0034 sa odmietne a cudzí spúšťač ostane.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$M/0033_kody_lunch_errand.sql" "$SV" "$HERE/0034_cudzi_spustac.sql" "$M/0034_kody_z_accessu.sql" 2>&1); then echo "CHYBA: 0034 prešla napriek cudziemu spúšťaču"; exit 1; fi
if ! grep -q "spúšťač settings_versions_access_codes patrí inej funkcii" <<<"$OUT"; then echo "CHYBA: 0034 s cudzím spúšťačom zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0034 sa pri cudzom spúšťači s rovnakým názvom správne odmietla"
# 3. Hlavný beh: základ, 0033, settings_versions, príprava, 0034 (dvakrát), testy, návrat (dvakrát), kontrola, znova 0034, kontrola.
# Kontrola pred (len čítanie) sa spúšťa pred migráciou aj po testoch, aby sa overilo, že sa dá vykonať.
exec "$HERE/run.sh" "${ZAKLAD[@]}" "$M/0033_kody_lunch_errand.sql" "$SV" "$HERE/0034_priprava.sql" "$M/0034_kontrola_pred.sql" \
  "$M/0034_kody_z_accessu.sql" "$M/0034_kody_z_accessu.sql" "$HERE/0034_testy.sql" "$M/0034_kontrola_pred.sql" \
  "$M/0034_spat_zachranny.sql" "$M/0034_spat_zachranny.sql" "$HERE/0034_po_navrate.sql" "$M/0034_kody_z_accessu.sql" "$HERE/0034_po_znova.sql"
