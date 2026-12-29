#!/usr/bin/env bash
# Kontrola siete kiosku: každú minútu overí spojenie a pri výpadku nahodí kábel, LTE modem alebo sieťovú službu.
#
#   sudo bash instaluj-siet.sh               nainštaluje alebo aktualizuje
#   sudo bash instaluj-siet.sh --odinstaluj  odstráni
#
# Čo mení: /opt/lab-kiosk-siet/, /etc/systemd/system/lab-kiosk-siet.{service,timer}. Nemení: netplan, heslá Wi-Fi, firewall, SSH ani kiosk.
# Čo presne robí: siet/kontrola_siete.sh. Záznam: journalctl -t lab-kiosk-siet
set -euo pipefail
KOREN="${LAB_KIOSK_KOREN:-}"   # len pre skúšky
OPT="$KOREN/opt/lab-kiosk-siet"
UNITY="$KOREN/etc/systemd/system"
sc() { [ -n "$KOREN" ] || systemctl "$@"; }
[ -n "$KOREN" ] || [ "$(id -u)" = 0 ] || { echo "CHYBA: spustite cez sudo: sudo bash $0" >&2; exit 1; }
cd "$(dirname "$(readlink -f "$0")")"

if [ "${1:-}" = "--odinstaluj" ]; then
  sc disable --now lab-kiosk-siet.timer 2>/dev/null || true
  rm -f "$UNITY/lab-kiosk-siet.service" "$UNITY/lab-kiosk-siet.timer"; rm -rf "$OPT"
  sc daemon-reload
  echo "Kontrola siete je odstránená."; exit 0
fi
[ -z "${1:-}" ] || { echo "CHYBA: neznámy argument: $1" >&2; exit 1; }
grep -q '^KIOSK_URL=https://' "$KOREN/etc/default/lab-kiosk" 2>/dev/null || { echo "CHYBA: najprv nainštalujte kiosk (instaluj-kiosk.sh)." >&2; exit 1; }

install -d -m 755 "$OPT" "$UNITY"
install -m 755 siet/kontrola_siete.sh "$OPT/kontrola_siete.sh"
cat >"$UNITY/lab-kiosk-siet.service" <<'KONIEC'
[Unit]
Description=Kontrola siete kiosku (kábel, LTE, Wi-Fi)

[Service]
Type=oneshot
ExecStart=/opt/lab-kiosk-siet/kontrola_siete.sh
TimeoutStartSec=120
LogLevelMax=notice
KONIEC
cat >"$UNITY/lab-kiosk-siet.timer" <<'KONIEC'
[Unit]
Description=Kontrola siete kiosku každú minútu

[Timer]
OnBootSec=60
OnUnitInactiveSec=60
AccuracySec=5

[Install]
WantedBy=timers.target
KONIEC
sc daemon-reload
sc enable lab-kiosk-siet.timer
sc restart lab-kiosk-siet.timer
echo "OK: kontrola siete je zapnutá. Záznam: journalctl -t lab-kiosk-siet"
