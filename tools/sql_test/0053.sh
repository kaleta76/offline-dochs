#!/usr/bin/env bash
# Skúška migrácie 0053 (práva na profiles): práva ako po obnove na vlastnom serveri, migrácia dvakrát, testy, návrat, znova migrácia, kontroly 0053 a 0050.
# Použitie: tools/sql_test/0053.sh
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
M="$HERE/../../docs/migracie"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
# Skutočné funkcie nastavení z 0022 (rovnako ako v 0031.sh).
FUNKCIE="$TMP/0022_funkcie_nastaveni.sql"
for f in settings_month_now settings_version_for settings_num settings_version_meta settings_for_month settings_admin_org; do
  awk -v name="public.$f(" 'index($0, "CREATE OR REPLACE FUNCTION " name) == 1 { on = 1 } on { print } on && /^(END )?\$\$;$/ { on = 0 }' "$M/0022_verzie_nastaveni.sql" >> "$FUNKCIE"
done
chmod -R a+rX "$TMP"
PRED=(
  "$M/0007_zrusenie_testovacej_organizacie.sql" "$M/0008_verify_punch_synced.sql"
  "$M/0016_prenos_organizacie_export.sql" "$M/0017_prenos_organizacie_import.sql" "$M/0018_audit_zrusenia_organizacie.sql"
  "$M/0019_razenia_po_prestahovani.sql" "$M/0020_sprava_a_ukoncenie_organizacie.sql" "$M/0021_zmeny_od_exportu_parovaci_kod.sql"
  "$HERE/0024_priprava.sql" "$M/0024_kiosk_model.sql" "$M/0025_prehlad_kioskov.sql" "$M/0026_zrusene_karty.sql" "$M/0027_kiosk_pin.sql"
  "$HERE/0028_priprava.sql" "$M/0028_kiosk_offline_pin.sql" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0030_priprava.sql" "$M/0030_deaktivacia_uctu.sql"
  "$HERE/0031_nahrada_0022.sql" "$FUNKCIE" "$M/0031_kiosk_mesiac.sql" "$HERE/0032_priprava.sql" "$M/0032_schvalovanie_zastupca.sql" "$M/0036_kiosk_bezpecnost.sql"
  "$M/0037_kiosk_schvalovanie.sql" "$M/0038_kiosk_telefon.sql" "$HERE/0039_priprava.sql" "$M/0039_nepritomnosti.sql"
)
N="$M/0053_prava_profiles.sql"
PRED+=("$HERE/0040_priprava.sql" "$M/0040_udaje_z_hr.sql" "$M/0041_kiosk_minuly_mesiac.sql" "$M/0042_pn_od_veduceho.sql" "$HERE/0043_priprava.sql" "$M/0043_pocet_ziadosti.sql"
  "$M/0044_ochrana_razeni.sql" "$M/0045_razenia_z_klienta.sql" "$M/0046_prikazy_na_nadcas.sql" "$M/0047_davky_s_hr.sql" "$HERE/0048_priprava.sql" "$M/0048_prikazy_v_aplikacii.sql" "$HERE/0049_priprava.sql" "$M/0049_sifrovanie_davok.sql")
PRED+=("$M/0050_neeviduje_dochadzku.sql" "$M/0051_upozornenie_zaloha.sql" "$M/0052_dni_upravene_v_hr.sql")
OUT=$(PGTEST_SHOW=1 "$HERE/run.sh" "${PRED[@]}" "$HERE/0053_priprava.sql" "$N" "$N" "$HERE/0053_testy.sql" "$M/0053_spat_zachranny.sql" "$N" "$M/0053_kontrola_po.sql" "$M/0050_kontrola_po.sql" 2>&1) \
  || { echo "$OUT" | grep -E '^==|ERROR|DETAIL|CONTEXT|ZLYHAL|NOTICE' | tail -12; exit 1; }
echo "$OUT" | grep HOTOVO
if ! grep -Eq '^ t +\| t +\| t *$' <<<"$OUT"; then echo "CHYBA: kontrola po 0053 nevyšla t t t"; exit 1; fi
if ! grep -Eq '^ t +\| t +\| t +\| t *$' <<<"$OUT"; then echo "CHYBA: kontrola po 0050 nevyšla t t t t"; exit 1; fi
echo "OK: migrácia 0053, testy, návrat a kontroly 0053 a 0050 prešli"
