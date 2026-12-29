#!/usr/bin/env python3
"""Servis kiosku: malá služba, cez ktorú servisná obrazovka kiosku reštartuje okno alebo počítač a zistí stav siete.

    servis_kiosku.py                 spustí službu (systemd, instaluj-servis.sh)
    servis_kiosku.py --nastav-pin    spýta sa na servisný PIN (6 až 12 číslic) a uloží len jeho odtlačok

- počúva len na 127.0.0.1:8766 a prijíma len stránku z KIOSK_URL (hlavičky Host a Origin),
- pozná len tri pevné akcie (stav, okno, pocitac); nič zo stránky sa nedostane do príkazu,
- každá akcia potrebuje servisný PIN; po 5 chybách sa PIN na 15 minút zamkne, aj cez reštart počítača,
- PIN sa neukladá ani nezapisuje do záznamov. Funguje bez siete aj bez servera dochádzky,
- fronty razení ani spárovania kiosku sa nedotýka.
"""
from __future__ import annotations

import argparse
import getpass
import hashlib
import hmac
import json
import os
import re
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer

PORT = 8766
NASTAVENIE = "/etc/lab-kiosk-servis.json"
POKUSY = "/var/lib/lab-kiosk-servis/pokusy.json"
KIOSK_NASTAVENIE = "/etc/default/lab-kiosk"
MAX_CHYB = 5
ZAMOK_S = 15 * 60
MAX_TELO = 200
PIN_RE = re.compile(r"[0-9]{6,12}")
AKCIE = {"stav": None, "okno": ["systemctl", "--no-block", "restart", "lab-kiosk.service"], "pocitac": ["systemctl", "reboot"]}


def odtlacok(pin: str, sol: bytes) -> bytes:
    return hashlib.scrypt(pin.encode(), salt=sol, n=2**15, r=8, p=1, maxmem=64 * 1024 * 1024, dklen=32)


def zapis_subor(cesta: str, data: dict) -> None:
    """Zapíše celý súbor naraz (práva 600), aby po výpadku prúdu neostal napoly."""
    docasny = cesta + ".novy"
    fd = os.open(docasny, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(data, f)
        f.flush()
        os.fsync(f.fileno())
    os.replace(docasny, cesta)


def uloz_pin(pin: str, cesta: str) -> None:
    if not PIN_RE.fullmatch(pin):
        raise ValueError("PIN musí mať 6 až 12 číslic.")
    if len(set(pin)) == 1 or pin in "01234567890123" or pin in "98765432109876":
        raise ValueError("Taký PIN sa dá ľahko uhádnuť, zvoľte iný.")
    sol = os.urandom(16)
    zapis_subor(cesta, {"sol": sol.hex(), "odtlacok": odtlacok(pin, sol).hex()})


def povod_kiosku(cesta: str) -> str | None:
    try:
        with open(cesta, encoding="utf-8") as f:
            for riadok in f:
                m = re.fullmatch(r"KIOSK_URL=(https://[A-Za-z0-9._-]+(?::[0-9]{1,5})?)/kiosk/?\s*", riadok)
                if m:
                    return m.group(1).lower()
    except OSError:
        pass
    return None


class Pin:
    """Overenie PIN-u so zámkom. Pokus sa zapíše PRED overením, takže vypnutie počítača chybu nezmaže."""

    def __init__(self, nastavenie: str, pokusy: str, cas=time.time) -> None:
        self.nastavenie, self.pokusy, self.cas = nastavenie, pokusy, cas

    def _nacitaj(self) -> tuple[int, float]:
        try:
            with open(self.pokusy, encoding="utf-8") as f:
                d = json.load(f)
            return int(d["chyby"]), float(d["zamok_do"])
        except FileNotFoundError:
            return 0, 0.0
        except (OSError, ValueError, KeyError, TypeError):
            return MAX_CHYB - 1, 0.0  # poškodený súbor: ostáva jediný pokus

    def zamknute_s(self) -> int:
        """Koľko sekúnd je PIN ešte zamknutý; najviac ZAMOK_S, aj keď sa medzitým posunuli hodiny."""
        ostava = self._nacitaj()[1] - self.cas()
        if ostava > ZAMOK_S:  # hodiny skočili dozadu (vybitá batéria BIOS): zámok sa začne počítať odznova, inak by neskončil
            ostava = ZAMOK_S
            zapis_subor(self.pokusy, {"chyby": 0, "zamok_do": self.cas() + ZAMOK_S})
        return 0 if ostava <= 0 else int(ostava) + 1

    def over(self, pin: str) -> bool:
        with open(self.nastavenie, encoding="utf-8") as f:
            d = json.load(f)
        chyby = self._nacitaj()[0] + 1
        zamok = self.cas() + ZAMOK_S if chyby >= MAX_CHYB else 0.0
        zapis_subor(self.pokusy, {"chyby": 0 if zamok else chyby, "zamok_do": zamok})
        ok = hmac.compare_digest(odtlacok(pin, bytes.fromhex(d["sol"])), bytes.fromhex(d["odtlacok"]))
        if ok:
            zapis_subor(self.pokusy, {"chyby": 0, "zamok_do": 0.0})
        return ok


def vystup(prikaz: list[str]) -> str:
    """Výstup príkazu. Neúspech sa skúsi ešte dvakrát (`ip addr` skončí chybou, keď sa siete práve menia) a dôvod sa zapíše."""
    for _ in range(3):
        try:
            return subprocess.run(prikaz, capture_output=True, text=True, timeout=5, check=True).stdout
        except subprocess.CalledProcessError as e:
            print(f"{' '.join(prikaz)}: kód {e.returncode} {(e.stderr or '').strip()[:200]}", flush=True)
            time.sleep(0.2)
        except (OSError, subprocess.SubprocessError) as e:
            print(f"{' '.join(prikaz)}: {type(e).__name__}", flush=True)
            break
    return ""


def zisti_stav() -> dict:
    """Stav pre obrazovku. Čo sa nezistí, ostane None alebo prázdne."""
    siete, brana, disk, beh = [], None, None, None
    try:
        for r in json.loads(vystup(["ip", "-j", "-4", "addr"]) or "[]"):
            siete += [f"{r['ifname']} {a['local']}" for a in r.get("addr_info", []) if r["ifname"] != "lo"]
        brany = json.loads(vystup(["ip", "-j", "-4", "route", "show", "default"]) or "[]")
        brana = brany[0].get("dev") if brany else None
    except (ValueError, KeyError, TypeError):
        pass
    try:
        s = os.statvfs("/")
        disk = round(100 * s.f_bavail / s.f_blocks)
        with open("/proc/uptime", encoding="ascii") as f:
            beh = int(float(f.read().split()[0]) // 60)
    except (OSError, ValueError, ZeroDivisionError):
        pass
    cas = vystup(["timedatectl", "show", "-p", "NTPSynchronized", "--value"]).strip()
    return {"siete": siete, "internet_cez": brana, "volny_disk_pct": disk, "bezi_minut": beh, "cas_zosuladeny": {"yes": True, "no": False}.get(cas)}


def spusti(prikaz: list[str]) -> None:
    """Príkaz sa spustí o sekundu, aby stránka stihla dostať odpoveď."""
    t = threading.Timer(1.0, lambda: subprocess.run(prikaz, check=False, timeout=60))
    t.start()


class Servis(HTTPServer):
    allow_reuse_address = True

    def __init__(self, port: int, pin: Pin, povod, spusti=spusti, stav=zisti_stav) -> None:
        super().__init__(("127.0.0.1", port), Obsluha)
        self.pin, self.povod, self.spusti, self.stav = pin, povod, spusti, stav


class Obsluha(BaseHTTPRequestHandler):
    timeout = 5  # zaseknuté spojenie nesmie službu blokovať
    server: Servis
    server_version, sys_version = "servis-kiosku", ""

    def log_message(self, *_args) -> None:  # telo ani hlavičky sa nezapisujú
        pass

    def _povolene(self) -> bool:
        povod = self.server.povod()
        return povod is not None and self.headers.get("Origin", "").lower() == povod and self.headers.get("Host") == f"127.0.0.1:{self.server.server_port}"

    def _odpoved(self, kod: int, telo: dict | None) -> None:
        data = b"" if telo is None else json.dumps(telo).encode()
        self.send_response(kod)
        self.send_header("Access-Control-Allow-Origin", self.server.povod() or "null")
        self.send_header("Vary", "Origin")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        if kod == 204:
            self.send_header("Access-Control-Allow-Methods", "POST")
            self.send_header("Access-Control-Allow-Headers", "content-type")
            self.send_header("Access-Control-Allow-Private-Network", "true")
        self.end_headers()
        self.wfile.write(data)

    def _zamietni(self) -> None:
        self.send_response(403)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_OPTIONS(self) -> None:
        self._odpoved(204, None) if self._povolene() else self._zamietni()

    def do_POST(self) -> None:
        if not self._povolene():
            return self._zamietni()
        try:
            dlzka = int(self.headers.get("Content-Length", ""))
            if self.path != "/prikaz" or self.headers.get("Content-Type") != "application/json" or not 0 < dlzka <= MAX_TELO:
                raise ValueError
            d = json.loads(self.rfile.read(dlzka))
            pin, akcia = d["pin"], d["akcia"]
            if not (isinstance(pin, str) and PIN_RE.fullmatch(pin) and isinstance(akcia, str) and akcia in AKCIE):
                raise ValueError
        except (ValueError, KeyError, TypeError):
            return self._odpoved(400, {"vysledok": "zla_poziadavka"})
        try:
            zamok = self.server.pin.zamknute_s()
            if zamok:
                return self._odpoved(200, {"vysledok": "zamknute", "sekund": zamok})
            if not self.server.pin.over(pin):
                print("servis: nesprávny PIN", flush=True)
                zamok = self.server.pin.zamknute_s()
                return self._odpoved(200, {"vysledok": "zamknute", "sekund": zamok} if zamok else {"vysledok": "zly_pin"})
        except (OSError, ValueError, KeyError) as e:
            print(f"servis: PIN sa nedá overiť ({type(e).__name__})", flush=True)
            return self._odpoved(200, {"vysledok": "chyba"})
        print(f"servis: akcia {akcia}", flush=True)
        prikaz = AKCIE[akcia]
        if prikaz is None:
            return self._odpoved(200, {"vysledok": "ok", "stav": self.server.stav()})
        self.server.spusti(prikaz)
        return self._odpoved(200, {"vysledok": "ok"})


def main() -> int:
    p = argparse.ArgumentParser(description="Servis kiosku")
    p.add_argument("--nastav-pin", action="store_true")
    p.add_argument("--nastavenie", default=NASTAVENIE)
    a = p.parse_args()
    if a.nastav_pin:
        pin = getpass.getpass("Nový servisný PIN (6 až 12 číslic): ")
        if pin != getpass.getpass("Ešte raz: "):
            print("PIN-y sa nezhodujú, nič sa nezmenilo.", file=sys.stderr)
            return 1
        try:
            uloz_pin(pin, a.nastavenie)
        except ValueError as e:
            print(e, file=sys.stderr)
            return 1
        print("Servisný PIN je uložený (len odtlačok).")
        return 0
    if povod_kiosku(KIOSK_NASTAVENIE) is None:
        print(f"V {KIOSK_NASTAVENIE} nie je platná KIOSK_URL.", file=sys.stderr)
        return 1
    Servis(PORT, Pin(a.nastavenie, POKUSY), lambda: povod_kiosku(KIOSK_NASTAVENIE)).serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
