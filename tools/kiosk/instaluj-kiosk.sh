#!/usr/bin/env bash
# Kiosk, fáza F4: automatický štart kiosku (cage + Chromium na celú obrazovku) po zapnutí, bez prihlasovania.
#
#   sudo bash instaluj-kiosk.sh --url https://…/kiosk   # nový kiosk: nainštaluje a zapne službu lab-kiosk (spustí sa pri ďalšom štarte)
#   sudo bash instaluj-kiosk.sh                         # opakovanie na kiosku, ktorý už adresu má
#   sudo bash instaluj-kiosk.sh --odinstaluj            # službu vypne a odstráni
#   voliteľne: --ucet MENO   (inak účet „kiosk“; ak chýba, skript ho vytvorí bez hesla a bez práv správcu)
#
# Zamknutie (28. 12. 2026): kiosk beží pod vlastným účtom bez sudo, konzola sa nedá prepnúť klávesnicou (cage bez -s) a politiky Chromia
# dovoľujú len stránku kiosku, bez vývojárskych nástrojov, sťahovania, tlače, rozšírení a okna na výber súborov.
# POZOR pri prechode zo starého účtu: nový účet = nový profil, kiosk sa spáruje znova. NAJPRV musí kiosk ukázať, že nič nečaká na odoslanie
# (razenia vo fronte starého profilu by sa inak neodoslali). Potom starý kiosk v Správe zrušte.
#
# Čo mení:
#   /etc/systemd/system/lab-kiosk.service  služba: `cage -- chromium --kiosk …` na konzole tty1 pod bežným účtom
#   /etc/chromium-browser/policies/managed/lab-kiosk.json  politiky Chromia (patria rootovi, kiosk ich nezmení)
#   účet „kiosk“ (len ak chýba a nie je zadaný --ucet)
#   /etc/systemd/system/lab-kiosk.service.d/*.conf  doplnok, ktorý mení ExecStart (napr. zvuk.conf), sa premenuje na .zaloha-… (zvuk je už v službe)
#   /etc/default/lab-kiosk                 KIOSK_URL (adresa kiosku); prepíše sa len pri --url (starý súbor sa zálohuje),
#                                          inak sa ponechá; ak chýba, skript žiada --url (predvolená adresa nie je,
#                                          kiosk by sa mohol spárovať na inom serveri)
# Nemení: sieť, Wi-Fi, SSH, firewall, čítačku (služba lab-citacka), profily Chromia iných účtov (starý profil ostáva na disku s kľúčom zariadenia,
#         kým ho nezmažete), existujúce účty ani heslá.
# Službu hneď nespúšťa (obsadila by konzolu, kde možno beží ručný Chromium): spustí sa pri ďalšom štarte, napr. `sudo reboot`.
#
# Chromium dostane okrem --kiosk aj --noerrdialogs, --disable-infobars a --disable-session-crashed-bubble, aby sa po výpadku
# prúdu nezobrazilo okno „Obnoviť stránky?“, ktoré by na kiosku nikto neodkliknul.
#
# Údržba (cez SSH): sudo systemctl stop lab-kiosk   (konzola ostane prázdna; prihlásenie na nej vráti sudo systemctl start getty@tty1)
#                   sudo journalctl -u lab-kiosk -e  (záznam služby; správy mosta čítačky sú naďalej pod `journalctl -t lab-kiosk`)
# Návrat do stavu pred inštaláciou: sudo bash instaluj-kiosk.sh --odinstaluj
set -euo pipefail

# Len pre skúšky (test-instaluj-kiosk.sh): cesty pod predponou, bez systemctl a bez kontroly root.
KOREN="${LAB_KIOSK_KOREN:-}"
SLUZBA="lab-kiosk"
KIOSK_UCET="kiosk"
POLITIKY="$KOREN/etc/chromium-browser/policies/managed/lab-kiosk.json"
UNIT="$KOREN/etc/systemd/system/$SLUZBA.service"
NASTAVENIE="$KOREN/etc/default/$SLUZBA"

chyba() { echo "CHYBA: $*" >&2; exit 1; }
sc() { if [ -n "${LAB_KIOSK_BEZ_SYSTEMCTL:-}" ]; then return 0; fi; systemctl "$@"; }
spravca_okien_zapnuty() {
  if [ -n "${LAB_KIOSK_BEZ_SYSTEMCTL:-}" ]; then [ -n "${LAB_KIOSK_DM:-}" ]; return; fi
  systemctl is-enabled --quiet display-manager.service 2>/dev/null
}

URL=""
UCET=""
ODINSTALUJ=0
while [ $# -gt 0 ]; do
  case "$1" in
    --url) [ $# -ge 2 ] || chyba "--url chce adresu."; URL="$2"; shift 2 ;;
    --ucet) [ $# -ge 2 ] || chyba "--ucet chce meno účtu."; UCET="$2"; shift 2 ;;
    --odinstaluj) ODINSTALUJ=1; shift ;;
    *) chyba "neznámy argument: $1" ;;
  esac
done

if [ -z "$KOREN" ] && [ "$(id -u)" != "0" ]; then
  echo "Spustite cez sudo: sudo bash $0" >&2
  exit 1
fi

if [ "$ODINSTALUJ" = 1 ]; then
  sc disable --now "$SLUZBA.service" 2>/dev/null || true
  rm -f "$UNIT" "$POLITIKY"
  sc daemon-reload
  sc reset-failed "$SLUZBA.service" 2>/dev/null || true
  sc start getty@tty1.service 2>/dev/null || true
  echo "Služba $SLUZBA je odstránená, na konzole je znova prihlásenie. Súbor $NASTAVENIE a účet kiosku ostali."
  exit 0
fi

NOVY_UCET=0
if [ -z "$UCET" ]; then
  UCET="$KIOSK_UCET"
  if ! getent passwd "$UCET" >/dev/null; then NOVY_UCET=1; fi
fi
[[ "$UCET" =~ ^[a-z_][a-z0-9_-]*$ ]] || chyba "meno účtu má neplatné znaky."
[ "$UCET" != "root" ] || chyba "kiosk nesmie bežať pod root."
if [ "$NOVY_UCET" = 0 ]; then
  getent passwd "$UCET" >/dev/null || chyba "účet $UCET neexistuje."
  [ "$(id -u "$UCET")" -ge 1000 ] || chyba "účet $UCET je systémový; kiosk má bežať pod bežným účtom."
  for skupina in $(id -nG "$UCET") ${LAB_KIOSK_SKUPINY:-}; do
    case "$skupina" in
      sudo|admin|adm|docker|lxd|disk|root) chyba "účet $UCET je v skupine $skupina (práva správcu); kiosk má mať vlastný účet. Spustite skript bez --ucet." ;;
    esac
  done
fi
[ -x "$KOREN/usr/bin/cage" ] || chyba "chýba cage (najprv tools/kiosk/priprav-hardver.sh)."
[ -x "$KOREN/snap/bin/chromium" ] || chyba "chýba Chromium zo snapu (najprv tools/kiosk/priprav-hardver.sh)."
if spravca_okien_zapnuty; then
  chyba "je zapnutý správca prihlasovania (display-manager); obsadil by konzolu. Nič som nezmenil, ozvite sa, ako ďalej."
fi
if [ -n "$URL" ] && ! [[ "$URL" =~ ^https://[A-Za-z0-9._-]+(:[0-9]{1,5})?/kiosk/?$ ]]; then
  chyba "adresa musí byť v tvare https://server/kiosk (bez medzier a ďalších znakov)."
fi

if [ -z "$URL" ] && [ ! -e "$NASTAVENIE" ]; then chyba "nový kiosk: zadajte adresu, napr. --url https://server.example/kiosk"; fi

if [ "$NOVY_UCET" = 1 ]; then
  if [ -n "$KOREN" ]; then echo "skúška: vytvoril by sa účet $UCET"; else
    useradd --create-home --shell /usr/sbin/nologin --comment "Kiosk dochadzky" "$UCET"
    if getent group audio >/dev/null; then usermod -aG audio "$UCET"; fi
    echo "Vytvorený účet $UCET (bez hesla, bez sudo)."
  fi
fi

install -d -m 755 "$(dirname "$NASTAVENIE")" "$(dirname "$UNIT")"
if [ -n "$URL" ] || [ ! -e "$NASTAVENIE" ]; then
  if [ -e "$NASTAVENIE" ]; then cp -p "$NASTAVENIE" "$NASTAVENIE.zaloha-$(date +%Y%m%d-%H%M%S)"; fi
  printf '# Adresa stránky kiosku (instaluj-kiosk.sh).\nKIOSK_URL=%s\n' "$URL" >"$NASTAVENIE"
fi

# Politiky: povolená je len stránka kiosku na adrese z nastavenia; ostatné navigácie (aj file:// a chrome://) sú zakázané.
ADRESA=$(sed -n 's/^KIOSK_URL=//p' "$NASTAVENIE" | tail -1)
[[ "$ADRESA" =~ ^https://([A-Za-z0-9._-]+(:[0-9]{1,5})?)/kiosk/?$ ]] || chyba "v $NASTAVENIE nie je platná adresa kiosku; spustite s --url."
POVODCA="${BASH_REMATCH[1]}"
install -d -m 755 "$(dirname "$POLITIKY")"
cat >"$POLITIKY" <<KONIEC
{
  "URLBlocklist": ["*"],
  "URLAllowlist": ["https://.$POVODCA/kiosk"],
  "DeveloperToolsAvailability": 2,
  "RemoteDebuggingAllowed": false,
  "IncognitoModeAvailability": 1,
  "BrowserGuestModeEnabled": false,
  "BrowserAddPersonEnabled": false,
  "BrowserSignin": 0,
  "DownloadRestrictions": 3,
  "AllowFileSelectionDialogs": false,
  "PrintingEnabled": false,
  "ExtensionInstallBlocklist": ["*"],
  "TaskManagerEndProcessEnabled": false,
  "PasswordManagerEnabled": false,
  "AutofillAddressEnabled": false,
  "AutofillCreditCardEnabled": false,
  "TranslateEnabled": false,
  "LocalNetworkAccessAllowedForUrls": ["https://$POVODCA"],
  "LoopbackNetworkAllowedForUrls": ["https://$POVODCA"]
}
KONIEC
chmod 644 "$POLITIKY"

# Doplnok služby s vlastným ExecStart by zamknutie obišiel (pôvodný zvuk.conf mal cage -s), preto sa odloží.
for doplnok in "$UNIT.d"/*.conf; do
  [ -e "$doplnok" ] || continue
  if grep -q '^ExecStart=' "$doplnok"; then
    mv "$doplnok" "$doplnok.zaloha-$(date +%Y%m%d-%H%M%S)"
    echo "Odložený doplnok s vlastným príkazom štartu: $doplnok"
  fi
done

sed "s/__UCET__/$UCET/" >"$UNIT" <<'KONIEC'
[Unit]
Description=Kiosk dochádzky (cage + Chromium na tty1)
After=systemd-user-sessions.service systemd-logind.service getty@tty1.service lab-citacka.service
Wants=lab-citacka.service
Conflicts=getty@tty1.service
ConditionPathExists=/dev/tty1

[Service]
Type=simple
User=__UCET__
PAMName=login
UtmpIdentifier=tty1
UtmpMode=user
TTYPath=/dev/tty1
TTYReset=yes
TTYVHangup=yes
TTYVTDisallocate=yes
StandardInput=tty-fail
StandardOutput=journal
StandardError=journal
SyslogIdentifier=lab-kiosk-okno
EnvironmentFile=/etc/default/lab-kiosk
ExecStart=/usr/bin/cage -- /snap/bin/chromium --kiosk --no-first-run --noerrdialogs --disable-infobars --disable-session-crashed-bubble --autoplay-policy=no-user-gesture-required --ozone-platform=wayland ${KIOSK_URL}
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
KONIEC
chmod 644 "$UNIT"

sc daemon-reload
sc enable "$SLUZBA.service"
echo "Hotovo. Služba $SLUZBA je zapnutá pre účet $UCET a pri ďalšom štarte otvorí:"
grep '^KIOSK_URL=' "$NASTAVENIE"
echo "Spustí sa po reštarte: sudo reboot. Návrat: sudo bash $0 --odinstaluj"
