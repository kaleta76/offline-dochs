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
Public Function TDatum(s As Variant) As String
Dim d As Date
If DatumZTextu(s, d) Then TDatum = Year(d) & "-" & Month(d) & "-" & Day(d)
End Function
Public Function TCislo(a As Long, b As Long, c As Long, d As Long) As String
TCislo = CisloZBajtov(a, b, c, d)
End Function
Public Function TChybaCisla(s As String) As Long
TChybaCisla = Len(ChybaCisla(s))
End Function
Public Function THole(s As String) As String
THole = HoleCislo(s)
End Function
Public Function TLogin(s As String) As String
TLogin = CistyLogin(s) & "|" & IIf(JePlatnyLogin(CistyLogin(s)), "A", "N")
End Function
"""


def zdroj():
    m15 = tn.modul("mod_15_Zamestnanci")
    m32 = tn.modul("mod_32_CislaAplikacie")
    return "Option VBASupport 1\n" + tn.cast(tn.modul("mod_00_Common"), "Function", "DatumZTextu") + "".join(tn.cast(m32, "Function", n) for n in ("HoleCislo", "ChybaCisla", "CisloZBajtov")) + \
        tn.cast(tn.modul("mod_08_UdalostiDna"), "Function", "JeDenZamestnania") + \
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

    def test_datum_nezavisi_od_windows(self):
        for s in ("4.1.2027", "4. 1. 2027", "04.01.2027", " 4/1/2027 ", "2027-01-04", "4.\u00a01.\u00a02027"):
            self.assertEqual(self.volaj("TDatum", s), "2027-1-4", s)
        self.assertEqual(self.volaj("TDatum", "29.2.2028"), "2028-2-29")
        for s in ("", "4.1.", "4.1.27", "31.4.2027", "29.2.2027", "1.13.2027", "0.1.2027", "4,1,2027", "x.1.2027", "4.1.2027 7:00", "2027-1", "-1.1.2027"):
            self.assertEqual(self.volaj("TDatum", s), "", s)

    def test_cisla_pre_aplikaciu(self):
        self.assertEqual(self.volaj("TCislo", 0, 0, 0, 0), "10000000")
        self.assertEqual(self.volaj("TCislo", 5, 0x5D, 0x4A, 0x7F), "99999999")
        self.assertEqual(self.volaj("TCislo", 5, 0x5D, 0x4A, 0x80), "")
        self.assertEqual(self.volaj("TCislo", 255, 255, 255, 255), "")
        self.assertEqual(self.volaj("TCislo", 8 + 1, 2, 3, 4), str(10000000 + 0x01020304))
        for s, v in (("1234567", True), ("12345678", True), ("00123456", True), ("123456", False), ("123456789", False), ("12a45678", False), ("", False)):
            self.assertEqual(self.volaj("TChybaCisla", s) == 0, v, s)
        self.assertEqual((self.volaj("THole", "00123456"), self.volaj("THole", "0")), ("123456", "0"))

    def test_skutocne_cislo_neodide(self):
        # každý súbor pre aplikáciu berie číslo z jedného miesta
        for m in ("mod_20_KonfiguraciaExport", "mod_27_UdajePreAplikaciu"):
            t = tn.modul(m)
            self.assertIn("mod_32_CislaAplikacie.CisloPreAplikaciu(dicMapa, strOC)", t)
            self.assertNotIn("Else strPN = strOC", t)
        self.assertIn("mod_32_CislaAplikacie.JeNahradne()", tn.cast(tn.modul("mod_19_TerminalImport"), "Function", "NajdiOsobneCislo"))

    def test_vypocet_pouziva_nastup(self):
        m8, m15 = tn.modul("mod_08_UdalostiDna"), tn.modul("mod_15_Zamestnanci")
        self.assertIn("Call FondLenPocasZamestnania(db, strOC, iRok, iMesiac, k)", tn.cast(m8, "Sub", "NacitajKontextMesiaca"))
        for f in ("SqlAktivny", "SqlVynechVyradenych"):
            self.assertIn("PredNastupom(", tn.cast(m15, "Function", f))


if __name__ == "__main__":
    unittest.main()
