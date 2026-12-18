#!/usr/bin/env bash
# Skúška migrácie 0031 (kiosk: Môj mesiac a žiadosti zamestnanca): najprv overí odmietnutia (chýbajúce migrácie), potom základ, 0024 až 0030, náhrady častí
# 0022 a 0024, príprava, skutočné funkcie nastavení z 0022 (vybraté zo súboru migrácie, aby zrkadlo v 0031 nemohlo nepozorovane zaostať), 0031 dvakrát,
# testy, návratový skript dvakrát, kontrola návratu a opätovné nasadenie. Použitie: tools/sql_test/0031.sh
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
# Skutočné funkcie nastavení z 0022: každá od riadku CREATE OR REPLACE FUNCTION po prvý riadok, ktorý je len „$$;“ alebo „END $$;“.
FUNKCIE="$TMP/0022_funkcie_nastaveni.sql"
for f in settings_month_now settings_version_for settings_num settings_version_meta settings_for_month; do
  awk -v name="public.$f(" 'index($0, "CREATE OR REPLACE FUNCTION " name) == 1 { on = 1 } on { print } on && /^(END )?\$\$;$/ { on = 0 }' "$M/0022_verzie_nastaveni.sql" >> "$FUNKCIE"
done
POCET=$(grep -c '^CREATE OR REPLACE FUNCTION' "$FUNKCIE" || true)
if [ "$POCET" != "5" ]; then echo "CHYBA: z 0022 sa podarilo vybrať $POCET funkcií nastavení namiesto 5"; exit 1; fi
chmod a+r "$FUNKCIE"
PRED=("${ZAKLAD[@]}" "${KIOSK[@]}" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0030_priprava.sql" "$M/0030_deaktivacia_uctu.sql")
# 1. Bez migrácií kiosku sa 0031 odmietne s jasnou správou a nič nezmení.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "$M/0031_kiosk_mesiac.sql" 2>&1); then echo "CHYBA: 0031 prešla bez migrácií kiosku"; exit 1; fi
if ! grep -q "potrebuje migrácie 0006, 0024 až 0028" <<<"$OUT"; then echo "CHYBA: 0031 bez migrácií kiosku zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0031 bez migrácií kiosku sa správne odmietla"
# 1b. Bez migrácie 0030 (deaktivácia účtu) sa 0031 odmietne: inak by sa neaktívny zamestnanec dostal k svojmu mesiacu.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "${KIOSK[@]}" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$M/0031_kiosk_mesiac.sql" 2>&1); then echo "CHYBA: 0031 prešla bez migrácie 0030"; exit 1; fi
if ! grep -q "potrebuje migráciu 0030" <<<"$OUT"; then echo "CHYBA: 0031 bez 0030 zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0031 bez migrácie 0030 sa správne odmietla"
# 1c. Bez migrácií 0022 a 0024 (verzie nastavení, plán z Accessu) sa 0031 odmietne.
if OUT=$("$HERE/run.sh" "${ZAKLAD[@]}" "${KIOSK[@]}" "$M/0029_zmazanie_uctu_zamestnanca.sql" "$HERE/0030_priprava.sql" "$M/0030_deaktivacia_uctu.sql" "$M/0031_kiosk_mesiac.sql" 2>&1); then echo "CHYBA: 0031 prešla bez funkcií nastavení a plánu"; exit 1; fi
if ! grep -q "potrebuje migrácie 0022 a 0024" <<<"$OUT"; then echo "CHYBA: 0031 bez funkcií nastavení zlyhala z iného dôvodu:"; echo "$OUT" | tail -5; exit 1; fi
echo "OK: 0031 bez funkcií nastavení a plánu sa správne odmietla"
# 2. Hlavný beh: reťazec až po 0030, náhrady 0022 a 0024, príprava, skutočné funkcie nastavení, 0031 (dvakrát), testy, návrat (dvakrát), kontrola, znova 0031, kontrola.
exec "$HERE/run.sh" "${PRED[@]}" "$HERE/0031_nahrada_0022.sql" "$FUNKCIE" "$HERE/0031_priprava.sql" \
  "$M/0031_kiosk_mesiac.sql" "$M/0031_kiosk_mesiac.sql" "$HERE/0031_testy.sql" \
  "$M/0031_spat_zachranny.sql" "$M/0031_spat_zachranny.sql" "$HERE/0031_po_navrate.sql" "$M/0031_kiosk_mesiac.sql" "$HERE/0031_po_znova.sql"
