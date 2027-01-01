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
Public Function TMiesto(a As String, b As String, c As String, d As String, e As String) As Long
TMiesto = 0
If JeInaDatabaza(a, b, c, d, e) Then TMiesto = 1
End Function
Public Function TMes(n As String) As String
Dim p As String, l As Long
l = MesiacZNazvuSuboru(n, p)
TMes = l & "|" & p
End Function
Public Function TVznik(a As String, b As String, c As String) As String
TVznik = CasVznikuSuboru(a, b, c)
End Function
Public Function TZdr(h As String, r As Long, m As Long) As String
TZdr = ZdrojeMesiaca(h, r, m)
End Function
Public Function TPridaj(h As String, r As Long, m As Long, z As String) As String
TPridaj = PridajZdroje(h, r, m, z)
End Function
Public Function TText(m As String, i As String, s As String, k As String) As String
TText = TextCasuSuboru(m, i, s, k)
End Function
"""


def zdroj():
    m19, m22 = tn.modul("mod_19_TerminalImport"), tn.modul("mod_22_KlientRazenia")
    s = "Option VBASupport 1\n"
    s += "".join(tn.cast(m19, "Function", n) for n in ("OdchylkaMinut", "TextOdchylky", "MesiacZNazvuSuboru", "CasVznikuSuboru"))
    s += "".join(tn.cast(tn.modul("mod_12_TerminalPriprava"), "Function", n) for n in ("TextCasuSuboru", "ZdrojeMesiaca", "PridajZdroje"))
    s += "".join(tn.cast(m22, "Function", n) for n in ("CasZNastavenia", "MalUzByt", "JeInaDatabaza"))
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

    def test_kopia_databazy(self):
        t, t2 = "2027-01-04 07:00:05", "2027-02-01 08:00:00"
        z = "PC1 D:\\hr\\d.accdb|" + t + "|111"
        for zapis, miesto, vznik, disk, stary, ina in (
                ("", "PC1 D:\\hr\\d.accdb", t, "111", "", 0),                  # prvé otvorenie touto verziou
                ("PC1 D:\\hr|" + t, "PC1 D:\\x\\d.accdb", t2, "111", "", 0),    # zápis z 2.39.5 bez mena súboru
                (z, "pc1 d:\\HR\\D.accdb", t2, "222", "", 0),                  # obnova alebo zhutnenie na mieste
                (z, "PC1 D:\\hr\\d - kópia.accdb", t, "111", "TU", 1),         # iné meno v tom istom priečinku
                (z, "PC1 D:\\skuska\\d.accdb", t2, "111", "INDE", 1),
                (z, "PC1 D:\\skuska\\d.accdb", t, "111", "INDE", 1),           # robocopy, čas vzniku ostal
                (z, "\\\\PC1\\hr\\d.accdb", t, "111", "TU", 0),                # ten istý priečinok inou cestou
                (z, "\\\\PC1\\hr\\d - kópia.accdb", t, "111", "TU", 1),
                (z, "\\\\PC1\\hr\\d.accdb", t, "111", "", 0),                  # z iného počítača
                (z, "\\\\PC1\\hr\\d.accdb", "2027-01-04 08:00:05", "111", "", 0),   # letný čas
                (z, "PC2 D:\\hr\\d.accdb", t, "222", "", 1),                   # robocopy do iného počítača
                (z, "PC2 D:\\hr\\d.accdb", t2, "", "", 1),
                (z, "PC2 D:\\hr\\d.accdb", "", "", "", 1)):
            self.assertEqual(self.volaj("TMiesto", zapis, miesto, vznik, disk, stary), ina, (zapis, miesto, vznik, disk, stary))

    def test_mesiac_z_nazvu(self):
        for nazov, ma in (
            ("punches_202612.csv", "202612|"),
            ("Punches_202612 (1).csv", "202612|"),
            ("punches_20261229_2030.csv", "-1|2026-12-29 20:30:00"),
            ("punches_202613.csv", "0|"),
            ("punches_20261229.csv", "0|"),
            ("december.csv", "0|"),
            ("voids_202612.csv", "0|"),
        ):
            self.assertEqual(self.volaj("TMes", nazov), ma, nazov)

    def test_cas_vzniku(self):
        teraz = "2027-01-02 08:05:00"
        self.assertEqual(self.volaj("TVznik", "2026-12-28 15:10:00", "", teraz), "2026-12-28 15:10:00")
        # prírastok uložený neskôr (napr. z e-mailu): platí čas z názvu
        self.assertEqual(self.volaj("TVznik", "2027-01-02 08:00:00", "2026-12-28 15:10:00", teraz), "2026-12-28 15:10:00")
        self.assertEqual(self.volaj("TVznik", "2027-03-01 00:00:00", "", teraz), "")
        self.assertEqual(self.volaj("TVznik", "", "2026-12-28 15:10:00", teraz), "")

    def test_zdroje_razeni(self):
        def zdr(h, r, m):
            return self.volaj("TZdr", h, r, m)

        self.assertEqual(zdr("", 2026, 12), "")
        h = self.volaj("TPridaj", "", 2027, 1, "TK")
        self.assertEqual(h, "2027-01=TK")
        h = self.volaj("TPridaj", h, 2027, 10, "K")
        self.assertEqual([zdr(h, 2026, 12), zdr(h, 2027, 1), zdr(h, 2027, 9), zdr(h, 2027, 10), zdr(h, 2028, 2)], ["", "TK", "TK", "K", "K"])
        h = self.volaj("TPridaj", h, 2027, 3, "T")   # medzi dve existujúce
        self.assertEqual(h, "2027-01=TK;2027-03=T;2027-10=K")
        self.assertEqual(self.volaj("TPridaj", h, 2027, 3, "K"), "2027-01=TK;2027-03=K;2027-10=K")   # oprava toho istého mesiaca
        for i in range(40):
            h = self.volaj("TPridaj", h, 2028 + i // 12, i % 12 + 1, "TK")
        self.assertLessEqual(len(h), 240)
        self.assertEqual(zdr(h, 2031, 4), "TK")
        self.assertEqual(zdr("nezmysel;;2027-01", 2027, 5), "")

    def test_upozornenie_pred_uzavierkou(self):
        koniec, imp = "2027-01-01 00:00:00", "2027-01-02 08:00:00"
        self.assertIn("vznikol 2026-12-28 15:10, pred koncom", self.volaj("TText", "12/2026", imp, "2026-12-28 15:10:00", koniec))
        self.assertIn("pred koncom", self.volaj("TText", "12/2026", imp, "2026-12-31 23:59:59", koniec))
        self.assertEqual(self.volaj("TText", "12/2026", imp, koniec, koniec), "")
        self.assertIn("Nevie sa", self.volaj("TText", "12/2026", imp, "", koniec))
        self.assertIn("sa importoval 2026-12-28", self.volaj("TText", "12/2026", "2026-12-28 16:00:00", "", koniec))


if __name__ == "__main__":
    unittest.main()
