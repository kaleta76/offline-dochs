#!/usr/bin/env bash
# Kiosk, fáza F4: automatický štart kiosku (cage + Chromium na celú obrazovku) po zapnutí, bez prihlasovania.
#
#   sudo bash instaluj-kiosk.sh                         # nainštaluje a zapne službu lab-kiosk (spustí sa pri ďalšom štarte)
#   sudo bash instaluj-kiosk.sh --url https://…/kiosk   # nastaví aj adresu stránky kiosku
#   sudo bash instaluj-kiosk.sh --odinstaluj            # službu vypne a odstráni
#   voliteľne: --ucet MENO   (inak účet, z ktorého bol skript spustený cez sudo)
#
# Čo mení:
#   /etc/systemd/system/lab-kiosk.service  služba: `cage -s -- chromium --kiosk …` na konzole tty1 pod bežným účtom
#   /etc/default/lab-kiosk                 KIOSK_URL (adresa kiosku); prepíše sa len pri --url (starý súbor sa zálohuje),
#                                          inak sa ponechá, a ak chýba, použije sa https://offline-dochs.lovable.app/kiosk
# Nemení: sieť, Wi-Fi, SSH, firewall, čítačku (služba lab-citacka), profil Chromia (rovnaký účet = rovnaký profil, takže ostane
#         spárovaný kiosk, kľúč zariadenia aj povolenie pripojenia k čítačke), účty ani heslá.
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
UNIT="$KOREN/etc/systemd/system/$SLUZBA.service"
NASTAVENIE="$KOREN/etc/default/$SLUZBA"
PREDVOLENA_URL="https://offline-dochs.lovable.app/kiosk"

chyba() { echo "CHYBA: $*" >&2; exit 1; }
sc() { if [ -n "${LAB_KIOSK_BEZ_SYSTEMCTL:-}" ]; then return 0; fi; systemctl "$@"; }
spravca_okien_zapnuty() {
  if [ -n "${LAB_KIOSK_BEZ_SYSTEMCTL:-}" ]; then [ -n "${LAB_KIOSK_DM:-}" ]; return; fi
  systemctl is-enabled --quiet display-manager.service 2>/dev/null
}

URL=""
UCET="${SUDO_USER:-}"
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
  rm -f "$UNIT"
  sc daemon-reload
  sc reset-failed "$SLUZBA.service" 2>/dev/null || true
  sc start getty@tty1.service 2>/dev/null || true
  echo "Služba $SLUZBA je odstránená, na konzole je znova prihlásenie. Súbor $NASTAVENIE ostal."
  exit 0
fi

[ -n "$UCET" ] || chyba "neviem, pod akým účtom má kiosk bežať: spustite cez sudo alebo zadajte --ucet."
[[ "$UCET" =~ ^[a-z_][a-z0-9_-]*$ ]] || chyba "meno účtu má neplatné znaky."
[ "$UCET" != "root" ] || chyba "kiosk nesmie bežať pod root."
getent passwd "$UCET" >/dev/null || chyba "účet $UCET neexistuje."
[ "$(id -u "$UCET")" -ge 1000 ] || chyba "účet $UCET je systémový; kiosk má bežať pod bežným účtom."
[ -x "$KOREN/usr/bin/cage" ] || chyba "chýba cage (najprv tools/kiosk/priprav-hardver.sh)."
[ -x "$KOREN/snap/bin/chromium" ] || chyba "chýba Chromium zo snapu (najprv tools/kiosk/priprav-hardver.sh)."
if spravca_okien_zapnuty; then
  chyba "je zapnutý správca prihlasovania (display-manager); obsadil by konzolu. Nič som nezmenil, ozvite sa, ako ďalej."
fi
if [ -n "$URL" ] && ! [[ "$URL" =~ ^https://[A-Za-z0-9._-]+(:[0-9]{1,5})?/kiosk/?$ ]]; then
  chyba "adresa musí byť v tvare https://server/kiosk (bez medzier a ďalších znakov)."
fi

install -d -m 755 "$(dirname "$NASTAVENIE")" "$(dirname "$UNIT")"
if [ -n "$URL" ] || [ ! -e "$NASTAVENIE" ]; then
  if [ -e "$NASTAVENIE" ]; then cp -p "$NASTAVENIE" "$NASTAVENIE.zaloha-$(date +%Y%m%d-%H%M%S)"; fi
  printf '# Adresa stránky kiosku (instaluj-kiosk.sh).\nKIOSK_URL=%s\n' "${URL:-$PREDVOLENA_URL}" >"$NASTAVENIE"
fi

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
ExecStart=/usr/bin/cage -s -- /snap/bin/chromium --kiosk --no-first-run --noerrdialogs --disable-infobars --disable-session-crashed-bubble --ozone-platform=wayland ${KIOSK_URL}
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
