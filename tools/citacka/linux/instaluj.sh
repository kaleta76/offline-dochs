#!/usr/bin/env bash
# Linuxový most pre čítačku kariet ako služba (Ubuntu 24.04).
#
#   sudo bash instaluj.sh               nainštaluje alebo aktualizuje
#   sudo bash instaluj.sh --odinstaluj  odstráni (balíky ostanú)
#
# Čo mení:
#   balíky pcscd, libccid, python3-pyscard, python3-websockets, polkitd
#   služobný účet „citacka“ bez prihlásenia
#   /opt/lab-citacka/                              program a skúšobný klient
#   /etc/polkit-1/rules.d/50-lab-citacka.rules     prístup účtu k službe kariet
#   /etc/systemd/system/lab-citacka.service        služba (štart po zapnutí, reštart po páde)
#   /etc/default/lab-citacka                       nastavenie (existujúci súbor sa neprepíše)
# Firewall ani sieť nemení; most počúva len na 127.0.0.1.
set -euo pipefail

if [ "$(id -u)" != "0" ]; then
  echo "Spustite cez sudo: sudo bash $0" >&2
  exit 1
fi
cd "$(dirname "$(readlink -f "$0")")"

if [ "${1:-}" = "--odinstaluj" ]; then
  systemctl disable --now lab-citacka.service 2>/dev/null || true
  rm -f /etc/systemd/system/lab-citacka.service /etc/polkit-1/rules.d/50-lab-citacka.rules /etc/default/lab-citacka
  rm -rf /opt/lab-citacka
  systemctl daemon-reload
  userdel citacka 2>/dev/null || true
  echo "Most je odinštalovaný (balíky ostali)."
  exit 0
fi

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y pcscd libccid python3-pyscard python3-websockets polkitd

id citacka >/dev/null 2>&1 ||
  useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin citacka

install -d -m 755 /opt/lab-citacka /etc/polkit-1/rules.d
install -m 644 citacka_most.py skusobny_klient.py /opt/lab-citacka/
install -m 644 50-lab-citacka.rules /etc/polkit-1/rules.d/50-lab-citacka.rules
install -m 644 lab-citacka.service /etc/systemd/system/lab-citacka.service
if [ ! -f /etc/default/lab-citacka ]; then
  cat >/etc/default/lab-citacka <<'KONIEC'
# Parametre mosta, napr.: CITACKA_ARGS=--povolene=https://offline-dochs.lovable.app --povolene=https://server.example
CITACKA_ARGS=
KONIEC
fi

systemctl daemon-reload
systemctl restart polkit.service
systemctl enable --now pcscd.socket
systemctl restart pcscd.service
systemctl enable lab-citacka.service
systemctl restart lab-citacka.service
sleep 3

echo
if systemctl is-active --quiet lab-citacka.service; then
  echo "OK: služba lab-citacka beží."
else
  echo "CHYBA: služba lab-citacka nebeží." >&2
fi
journalctl -t lab-kiosk -n 5 --no-pager
echo
echo "Skúška s kartou:  python3 /opt/lab-citacka/skusobny_klient.py"
