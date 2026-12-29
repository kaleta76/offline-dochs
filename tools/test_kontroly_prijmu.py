#!/usr/bin/env python3
"""Skúšky kontrol pri príjme razení (HR Access, od balíka 2.24.0): skutočné funkcie z mod_19 a mod_22 spustené v LibreOffice Basic.
Neoveruje tabuľky, príjem súborov ani okná. Spustenie: python3 tools/test_kontroly_prijmu.py"""
import os
import shutil
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_nadcas as tn  # noqa: E402

VOLANIA = """
Public Function TOdch(z As String, s As String, lMax As Long) As String
Dim l As Long
l = OdchylkaMinut(z, s)
TOdch = l & "|" & TextOdchylky(l, lMax)
End Function
Public Function TMal(cas As String, posledny As String, lTol As Long) As Long
Dim b As Boolean
b = MalUzByt(CasZNastavenia(cas), CasZNastavenia(posledny), lTol)
TMal = 0
If b Then TMal = 1
End Function
"""


def zdroj():
    m19, m22 = tn.modul("mod_19_TerminalImport"), tn.modul("mod_22_KlientRazenia")
    s = "Option VBASupport 1\n"
    s += "".join(tn.cast(m19, "Function", n) for n in ("OdchylkaMinut", "TextOdchylky"))
    s += "".join(tn.cast(m22, "Function", n) for n in ("CasZNastavenia", "MalUzByt"))
    return s + VOLANIA


@unittest.skipUnless(tn.uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class KontrolyPrijmu(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        povodny, tn.zdroj = tn.zdroj, zdroj
        try:
            tn.Nadcas.setUpClass.__func__(cls)
        finally:
            tn.zdroj = povodny

    @classmethod
    def tearDownClass(cls):
        tn.Nadcas.tearDownClass.__func__(cls)

    volaj = tn.Nadcas.volaj

    def odch(self, zar, srv, limit=60):
        return self.volaj("TOdch", zar, srv, limit)

    def test_bezne_razenie(self):
        self.assertEqual(self.odch("2026-12-28T06:00:00", "2026-12-28T06:00:03"), "0|")
        self.assertEqual(self.odch("2026-12-28T06:00:00", "2026-12-28T07:00:00"), "60|")

    def test_neskoro_dorucene(self):
        self.assertEqual(self.odch("2026-12-28T06:00:00", "2026-12-28T07:01:00"), "61|na server prišlo o 61 min neskôr")
        self.assertEqual(self.odch("2026-12-31T22:30:00", "2027-01-02T22:30:00"), "2880|na server prišlo o 2880 min neskôr")

    def test_hodiny_popredu(self):
        self.assertEqual(self.odch("2026-12-28T06:05:00", "2026-12-28T06:00:00"), "-5|")
        self.assertEqual(self.odch("2026-12-28T06:20:00", "2026-12-28T06:00:00"), "-20|hodiny zariadenia boli o 20 min popredu")

    def test_vypnute_a_nezistene(self):
        self.assertEqual(self.odch("2026-12-28T06:00:00", "2026-12-29T06:00:00", 0), "1440|")
        self.assertEqual(self.odch("2026-12-28T06:00:00", ""), "0|")

    def test_subor_z_minulosti(self):
        posledny = "2026-12-28 09:00:00"
        self.assertEqual(self.volaj("TMal", "2026-12-28 07:00:00", posledny, 10), 1)
        self.assertEqual(self.volaj("TMal", "2026-12-28 08:55:00", posledny, 10), 0)  # mohlo byť práve na ceste
        self.assertEqual(self.volaj("TMal", "2026-12-28 15:30:00", posledny, 10), 0)
        self.assertEqual(self.volaj("TMal", "2026-12-28 07:00:00", "", 10), 0)  # prvý príjem po aktualizácii


if __name__ == "__main__":
    unittest.main()
