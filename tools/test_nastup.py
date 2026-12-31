#!/usr/bin/env python3
"""Skúšky nástupu a odchodu počas mesiaca a prihlasovacieho mena (HR Access, od balíka 2.37.0) v LibreOffice Basic.
Neoveruje čítanie a zápis tabuliek ani okná. Spustenie: python3 tools/test_nastup.py"""
import os
import shutil
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_nadcas as tn  # noqa: E402

VOLANIA = """
Public Function TDen(d As String, od As String, dok As String) As Long
Dim a As Variant, b As Variant
a = Null: b = Null
If Len(od) > 0 Then a = Datum(od)
If Len(dok) > 0 Then b = Datum(dok)
TDen = IIf(JeDenZamestnania(Datum(d), a, b), 1, 0)
End Function
Private Function Datum(s As String) As Date
Datum = DateSerial(CInt(Left$(s, 4)), CInt(Mid$(s, 6, 2)), CInt(Right$(s, 2)))
End Function
Public Function TLogin(s As String) As String
TLogin = CistyLogin(s) & "|" & IIf(JePlatnyLogin(CistyLogin(s)), "A", "N")
End Function
"""


def zdroj():
    m15 = tn.modul("mod_15_Zamestnanci")
    return "Option VBASupport 1\n" + tn.cast(tn.modul("mod_08_UdalostiDna"), "Function", "JeDenZamestnania") + \
        "".join(tn.cast(m15, "Function", n) for n in ("CistyLogin", "JePlatnyLogin")) + VOLANIA


@unittest.skipUnless(tn.uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class Nastup(unittest.TestCase):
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

    def fond(self, od, do):
        # november 2026: 21 pracovných dní po 7:30 (17. 11. je pracovný deň)
        dni = [d for d in range(1, 31) if (d - 2) % 7 < 5]
        self.assertEqual(len(dni), 21)
        return 450 * sum(self.volaj("TDen", "2026-11-%02d" % d, od, do) for d in dni)

    def test_fond_novembra(self):
        self.assertEqual(self.fond("", ""), 9450)
        self.assertEqual(self.fond("2026-11-16", ""), 11 * 450)
        self.assertEqual(self.fond("", "2026-11-14"), 10 * 450)
        self.assertEqual(self.fond("2026-11-09", "2026-11-14"), 5 * 450)
        self.assertEqual(self.fond("2015-01-01", ""), 9450)
        self.assertEqual(self.fond("2026-12-01", ""), 0)

    def test_hranicne_dni(self):
        self.assertEqual(self.volaj("TDen", "2026-11-16", "2026-11-16", ""), 1)
        self.assertEqual(self.volaj("TDen", "2026-11-15", "2026-11-16", ""), 0)
        self.assertEqual(self.volaj("TDen", "2026-11-14", "", "2026-11-14"), 0)
        self.assertEqual(self.volaj("TDen", "2026-11-13", "", "2026-11-14"), 1)

    def test_prihlasovacie_meno(self):
        for s, v in (("jan.novak", "jan.novak|A"), (" FIRMA\\jan.novak ", "jan.novak|A"), ("jan.novak@firma.sk", "jan.novak|A"), ("Ján Novák", "Ján Novák|N"), ("", "|N")):
            self.assertEqual(self.volaj("TLogin", s), v)

    def test_vypocet_pouziva_nastup(self):
        m8, m15 = tn.modul("mod_08_UdalostiDna"), tn.modul("mod_15_Zamestnanci")
        self.assertIn("Call FondLenPocasZamestnania(db, strOC, iRok, iMesiac, k)", tn.cast(m8, "Sub", "NacitajKontextMesiaca"))
        for f in ("SqlAktivny", "SqlVynechVyradenych"):
            self.assertIn("PredNastupom(", tn.cast(m15, "Function", f))


if __name__ == "__main__":
    unittest.main()
