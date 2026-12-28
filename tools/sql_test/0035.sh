#!/usr/bin/env bash
# Skúška migrácie 0035 (kiosk berie tlačidlá z konfigurácie z Accessu: funkcia kiosk_terminal_config): najprv overí odmietnutia (chýbajúce 0022 a 0024), potom reťazec kiosku
# (0024 až 0028), skutočnú tabuľku settings_versions a funkcie verzií z 0022 (vybrané priamo zo súboru 0022, aby sa test nemohol rozísť s originálom), prípravu, 0035 dvakrát,
# testy, návratový skript dvakrát, kontrolu návratu a opätovné nasadenie. Použitie: tools/sql_test/0035.sh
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
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# Tabuľka settings_versions, jej index, funkcia a spúšťač nemennosti z 0022: od riadku CREATE TABLE po riadok, ktorý spúšťač nemennosti zakladá.
SV="$TMP/0022_settings_versions.sql"
awk '/^CREATE TABLE IF NOT EXISTS public\.settings_versions \(/ { on = 1 } on { print } /FOR EACH ROW EXECUTE FUNCTION public\.settings_versions_immutable\(\);/ { on = 0 }' "$M/0022_verzie_nastaveni.sql" > "$SV"
if [ "$(grep -c '^CREATE TABLE IF NOT EXISTS public.settings_versions' "$SV")" != "1" ] || [ "$(grep -c '^CREATE TRIGGER settings_versions_immutable' "$SV")" != "1" ]; then
  echo "CHYBA: z 0022 sa nepodarilo vybrať tabuľku settings_versions a spúšťač nemennosti"; exit 1
fi
# Funkcie settings_month_now a settings_version_for z 0022: od ich prvého riadku po riadok, ktorý ruší práva funkcie settings_month_now.
FN="$TMP/0022_funkcie_verzii.sql"
awk '/^CREATE OR REPLACE FUNCTION public\.settings_month_now\(\)/ { on = 1 } on { print } /^REVOKE ALL ON FUNCTION public\.settings_month_now\(\)/ { on = 0 }' "$M/0022_verzie_nastaveni.sql" > "$FN"
if [ "$(grep -c '^CREATE OR REPLACE FUNCTION public.settings_month_now' "$FN")" != "1" ] || [ "$(grep -c '^CREATE OR REPLACE FUNCTION public.settings_version_for' "$FN")" != "1" ]; then
  echo "CHYBA: z 0022 sa nepodarilo vybrať funkcie settings_month_now a settings_version_for"; exit 1
fi
chmod a+r "$SV" "$FN"
# 1. Bez migrácie 0022 (bez settings_versions a funkcií verzií) sa 0035 odmietne s jasnou správou a nič nezmení.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "${KIOSK[@]}" "$M/0035_kiosk_konfiguracia_terminalu.sql" 2>&1); then echo "CHYBA: 0035 prešla bez migrácie 0022"; exit 1; fi
if ! grep -q "Migrácia 0035 potrebuje migráciu 0022" <<<"$OUT"; then echo "CHYBA: 0035 bez 0022 zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0035 bez migrácie 0022 sa správne odmietla"
# 2. Bez modelu kiosku (migrácia 0024) sa 0035 odmietne s jasnou správou a nič nezmení.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$HERE/0024_priprava.sql" "$HERE/0035_nahrad_stub.sql" "$SV" "$FN" "$M/0035_kiosk_konfiguracia_terminalu.sql" 2>&1); then echo "CHYBA: 0035 prešla bez migrácie 0024"; exit 1; fi
if ! grep -q "Migrácia 0035 potrebuje migráciu 0024" <<<"$OUT"; then echo "CHYBA: 0035 bez 0024 zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0035 bez migrácie 0024 sa správne odmietla"
# 3. Hlavný beh: základ, reťazec kiosku, skutočná settings_versions a funkcie verzií, príprava, 0035 (dvakrát), testy, návrat (dvakrát), kontrola, znova 0035, kontrola.
# Kontroly pred a po (len čítanie) sa spúšťajú aj tu, aby sa overilo, že sa dajú vykonať.
OUT=$(PGTEST_SHOW=1 "$HERE/run.sh" "${ZAKLAD[@]}" "${KIOSK[@]}" "$HERE/0035_nahrad_stub.sql" "$SV" "$FN" "$HERE/0035_priprava.sql" "$M/0035_kontrola_pred.sql" \
  "$M/0035_kiosk_konfiguracia_terminalu.sql" "$M/0035_kiosk_konfiguracia_terminalu.sql" "$HERE/0035_testy.sql" "$M/0035_kontrola_po.sql" \
  "$M/0035_spat_zachranny.sql" "$M/0035_spat_zachranny.sql" "$HERE/0035_po_navrate.sql" "$M/0035_kiosk_konfiguracia_terminalu.sql" "$HERE/0035_po_znova.sql")
echo "$OUT"
# Kontrola po musí pri funkcii kiosk_terminal_config ukázať vo všetkých piatich stĺpcoch „t“ (SECURITY DEFINER, prázdny search_path, anon, authenticated, PUBLIC nesmie):
# výraz kontroly sa už raz pomýlil (porovnával text „=X/“, ktorý nájde aj anon=X/), preto sa výpis kontroluje tu.
if ! grep -Eq 'kiosk_terminal_config\(text\) +\| t +\| t +\| t +\| t +\| t *$' <<<"$OUT"; then
  echo "CHYBA: kontrola po migrácii 0035 neukázala vo všetkých stĺpcoch „t“ pri funkcii kiosk_terminal_config"; exit 1
fi
echo "OK: kontrola po migrácii 0035 ukazuje správne práva funkcie"
