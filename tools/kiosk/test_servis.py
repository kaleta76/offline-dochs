#!/usr/bin/env python3
"""Testy servisu kiosku (bez root a bez systemd): python3 -I tools/kiosk/test_servis.py"""
import http.client
import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest

sys.dont_write_bytecode = True
TU = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(TU, "servis"))
import servis_kiosku as sk  # noqa: E402

POVOD = "https://kiosk.example.org"
PIN = "482913"


class Zaklad(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.TemporaryDirectory()
        self.addCleanup(self.t.cleanup)
        self.nast, self.pok = (os.path.join(self.t.name, n) for n in ("pin.json", "pokusy.json"))
        sk.uloz_pin(PIN, self.nast)
        self.cas = 1000.0
        self.pin = sk.Pin(self.nast, self.pok, cas=lambda: self.cas)


class OvereniePinu(Zaklad):
    def test_uklada_sa_len_odtlacok_s_pravami_600(self):
        with open(self.nast) as f:
            self.assertNotIn(PIN, f.read())
        self.assertEqual(os.stat(self.nast).st_mode & 0o777, 0o600)

    def test_slaby_alebo_zly_pin_sa_neulozi(self):
        for zly in ("12345", "111111", "123456", "987654", "12ab56", "1" * 13, "٤٨٢٩١٣"):
            with self.assertRaises(ValueError, msg=zly):
                sk.uloz_pin(zly, self.nast)
        self.assertTrue(self.pin.over(PIN))

    def test_zamok_po_piatich_chybach_prezije_restart(self):
        for _ in range(5):
            self.assertEqual(self.pin.zamknute_s(), 0)
            self.assertFalse(self.pin.over("000001"))
        nova = sk.Pin(self.nast, self.pok, cas=lambda: self.cas)
        self.assertGreater(nova.zamknute_s(), 890)
        self.cas += sk.ZAMOK_S + 1
        self.assertEqual(nova.zamknute_s(), 0)
        self.assertTrue(nova.over(PIN))

    def test_hodiny_posunute_dozadu_nepredlzia_zamok(self):
        for _ in range(5):
            self.pin.over("000001")
        self.cas -= 10 * 86400
        self.assertLessEqual(self.pin.zamknute_s(), sk.ZAMOK_S + 1)
        self.cas += sk.ZAMOK_S + 1
        self.assertEqual(self.pin.zamknute_s(), 0)

    def test_spravny_pin_vynuluje_chyby(self):
        for _ in range(4):
            self.pin.over("000001")
        self.assertTrue(self.pin.over(PIN))
        for _ in range(4):
            self.pin.over("000001")
        self.assertEqual(self.pin.zamknute_s(), 0)

    def test_poskodene_pocitadlo_nepovoli_neobmedzene_pokusy(self):
        with open(self.pok, "w") as f:
            f.write("{")
        self.pin.over("000001")
        self.assertGreater(self.pin.zamknute_s(), 0)


class Sluzba(Zaklad):
    def setUp(self):
        super().setUp()
        self.spustene = []
        self.s = sk.Servis(0, self.pin, lambda: POVOD, spusti=self.spustene.append, stav=lambda: {"siete": []})
        threading.Thread(target=self.s.serve_forever, daemon=True).start()
        self.addCleanup(self.s.server_close)
        self.addCleanup(self.s.shutdown)

    def volaj(self, telo, metoda="POST", cesta="/prikaz", **hl):
        c = http.client.HTTPConnection("127.0.0.1", self.s.server_port, timeout=10)
        h = {"Origin": POVOD, "Content-Type": "application/json", **{k.replace("_", "-"): v for k, v in hl.items()}}
        c.request(metoda, cesta, telo if isinstance(telo, (str, type(None))) else json.dumps(telo), h)
        r = c.getresponse()
        data = r.read()
        c.close()
        return r, json.loads(data) if data else None

    def test_akcie_so_spravnym_pinom(self):
        self.assertEqual(self.volaj({"pin": PIN, "akcia": "stav"})[1], {"vysledok": "ok", "stav": {"siete": []}})
        self.volaj({"pin": PIN, "akcia": "okno"})
        self.volaj({"pin": PIN, "akcia": "pocitac"})
        self.assertEqual(self.spustene, [["systemctl", "--no-block", "restart", "lab-kiosk.service"], ["systemctl", "reboot"]])

    def test_zly_pin_nic_nespusti_a_piaty_zamkne(self):
        v = [self.volaj({"pin": "000001", "akcia": "pocitac"})[1]["vysledok"] for _ in range(5)]
        self.assertEqual(v, ["zly_pin"] * 4 + ["zamknute"])
        self.assertEqual(self.volaj({"pin": PIN, "akcia": "pocitac"})[1]["vysledok"], "zamknute")
        self.assertEqual(self.spustene, [])

    def test_cudzia_stranka_a_iny_host(self):
        for hl in ({"Origin": "https://zla.example"}, {"Origin": "null"}, {"Host": "zla.example"}):
            r, _ = self.volaj({"pin": PIN, "akcia": "pocitac"}, **hl)
            self.assertEqual(r.status, 403)
            self.assertIsNone(r.getheader("Access-Control-Allow-Origin"))
        self.assertEqual(self.spustene, [])

    def test_nezname_akcie_a_zle_telo(self):
        for telo in ({"pin": PIN, "akcia": "rm"}, {"pin": PIN}, {"pin": 482913, "akcia": "stav"}, {"pin": PIN, "akcia": ["stav"]}, "[]", "x", {"pin": PIN, "akcia": "stav", "x": "y" * 300}):
            self.assertEqual(self.volaj(telo)[0].status, 400, telo)
        self.assertEqual(self.volaj({"pin": PIN, "akcia": "stav"}, Content_Type="text/plain")[0].status, 400)
        self.assertEqual(self.pin._nacitaj()[0], 0)

    def test_predbezna_ziadost_prehliadaca(self):
        r, _ = self.volaj(None, "OPTIONS")
        self.assertEqual((r.status, r.getheader("Access-Control-Allow-Origin"), r.getheader("Access-Control-Allow-Private-Network")), (204, POVOD, "true"))

    def test_chybajuci_pin_subor(self):
        os.remove(self.nast)
        self.assertEqual(self.volaj({"pin": PIN, "akcia": "pocitac"})[1]["vysledok"], "chyba")
        self.assertEqual(self.spustene, [])


class Ostatne(unittest.TestCase):
    def test_povod_z_nastavenia_kiosku(self):
        with tempfile.NamedTemporaryFile("w", suffix="k") as f:
            f.write("# x\nKIOSK_URL=https://Kiosk.example.org:8443/kiosk\n")
            f.flush()
            self.assertEqual(sk.povod_kiosku(f.name), "https://kiosk.example.org:8443")
        self.assertIsNone(sk.povod_kiosku("/neexistuje"))

    def test_vystup_zopakuje_neuspech(self):
        with tempfile.TemporaryDirectory() as d:
            prikaz = ["sh", "-c", f"echo x >>{d}/n; [ $(wc -l <{d}/n) -ge 3 ] && echo ok"]
            self.assertEqual(sk.vystup(prikaz), "ok\n")
        self.assertEqual(sk.vystup(["false"]), "")
        self.assertEqual(sk.vystup(["/neexistuje"]), "")

    def test_stav_sa_zisti_aj_bez_nastrojov(self):
        self.assertEqual(set(sk.zisti_stav()), {"siete", "internet_cez", "volny_disk_pct", "bezi_minut", "cas_zosuladeny"})

    def test_instalator(self):
        skript = os.path.join(TU, "instaluj-servis.sh")
        with tempfile.TemporaryDirectory() as t:
            def spusti(*a):
                return subprocess.run(["bash", skript, *a], env={**os.environ, "LAB_KIOSK_KOREN": t}, capture_output=True, text=True)
            r = spusti()
            self.assertIn("najprv nainštalujte kiosk", r.stderr)
            os.makedirs(t + "/etc/default")
            with open(t + "/etc/default/lab-kiosk", "w") as f:
                f.write("KIOSK_URL=https://kiosk.example.org/kiosk\n")
            sk.uloz_pin(PIN, t + "/etc/lab-kiosk-servis.json")
            self.assertEqual(spusti().returncode, 0)
            self.assertTrue(os.path.exists(t + "/opt/lab-kiosk-servis/servis_kiosku.py"))
            self.assertEqual(spusti("--odinstaluj").returncode, 0)
            self.assertFalse(os.path.exists(t + "/etc/lab-kiosk-servis.json"))
            self.assertTrue(os.path.exists(t + "/etc/default/lab-kiosk"))


if __name__ == "__main__":
    unittest.main()
