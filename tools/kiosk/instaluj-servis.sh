#!/usr/bin/env bash
# Servisná obrazovka kiosku: miestna služba, ktorá po zadaní servisného PIN-u reštartuje okno kiosku alebo počítač.
#
#   sudo bash instaluj-servis.sh               nainštaluje alebo aktualizuje; ak PIN ešte nie je, spýta sa naň
#   sudo bash instaluj-servis.sh --novy-pin    zmení servisný PIN (napr. zabudnutý)
#   sudo bash instaluj-servis.sh --odinstaluj  odstráni službu aj PIN
#
# Čo mení: /opt/lab-kiosk-servis/, /etc/systemd/system/lab-kiosk-servis.service, /etc/lab-kiosk-servis.json (odtlačok PIN-u, práva 600),
#   /var/lib/lab-kiosk-servis/ (počítadlo chýb). Nemení: kiosk, spárovanie, frontu razení, sieť ani firewall (služba počúva len na 127.0.0.1).
# Popis a skúška: docs/KIOSK-SERVIS.md
set -euo pipefail
KOREN="${LAB_KIOSK_KOREN:-}"   # len pre skúšky
OPT="$KOREN/opt/lab-kiosk-servis"
UNIT="$KOREN/etc/systemd/system/lab-kiosk-servis.service"
PIN="$KOREN/etc/lab-kiosk-servis.json"
chyba() { echo "CHYBA: $*" >&2; exit 1; }
sc() { [ -n "$KOREN" ] || systemctl "$@"; }
[ -n "$KOREN" ] || [ "$(id -u)" = 0 ] || chyba "spustite cez sudo: sudo bash $0"
cd "$(dirname "$(readlink -f "$0")")"

case "${1:-}" in
  --odinstaluj)
    sc disable --now lab-kiosk-servis.service 2>/dev/null || true
    rm -f "$UNIT" "$PIN"; rm -rf "$OPT" "$KOREN/var/lib/lab-kiosk-servis"
    sc daemon-reload
    echo "Servis kiosku je odstránený."; exit 0 ;;
  --novy-pin)
    [ -e "$OPT/servis_kiosku.py" ] || chyba "servis nie je nainštalovaný."
    python3 -I "$OPT/servis_kiosku.py" --nastav-pin --nastavenie "$PIN"
    rm -f "$KOREN/var/lib/lab-kiosk-servis/pokusy.json"; exit 0 ;;
  "") ;;
  *) chyba "neznámy argument: $1" ;;
esac

grep -q '^KIOSK_URL=https://' "$KOREN/etc/default/lab-kiosk" 2>/dev/null || chyba "najprv nainštalujte kiosk (instaluj-kiosk.sh)."
install -d -m 755 "$OPT" "$(dirname "$UNIT")"
install -m 644 servis/servis_kiosku.py "$OPT/servis_kiosku.py"
[ -e "$PIN" ] || python3 -I "$OPT/servis_kiosku.py" --nastav-pin --nastavenie "$PIN"
install -m 644 servis/lab-kiosk-servis.service "$UNIT"
sc daemon-reload
sc enable lab-kiosk-servis.service
sc restart lab-kiosk-servis.service
if [ -z "$KOREN" ]; then sleep 2; systemctl is-active --quiet lab-kiosk-servis.service || chyba "služba nebeží: sudo journalctl -u lab-kiosk-servis -n 20"; fi
echo "OK: servis kiosku je nainštalovaný. Na kiosku podržte nadpis Dochádzka 5 sekúnd."
