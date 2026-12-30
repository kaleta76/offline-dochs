#!/usr/bin/env python3
"""Skúšky príjmu dávok z priečinka (HR Access, od balíka 2.35.1): PrijmiVsetko a VyberZReportu z mod_UI_Davky spustené v LibreOffice Basic
s náhradami za čítanie, mazanie a odkladanie súborov. Neoveruje okná, tabuľky ani skutočné súbory.
Spustenie: python3 tools/test_davky_ui.py"""
import os
import shutil
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_nadcas as tn  # noqa: E402

# názov súboru nesie stav: STAV-DOVOD-meno
STUBY = """
Dim mReport As String
Dim mSuhrn As String
Dim mLog As String
Dim mDov As String
Private Function DovodPrijmu() As String
DovodPrijmu = mDov
End Function
Private Function SpracujSubor(ByVal c As String, ByVal b As Boolean) As String
Dim p
p = Split(Mid$(c, 3), "-")
mDov = p(1)
mLog = mLog & "S" & p(2) & " "
SpracujSubor = p(0)
End Function
Private Sub OdlozSubor(ByVal a As String, ByVal m As String)
mLog = mLog & "O" & Split(m, "-")(2) & " "
End Sub
Private Sub ZmazSubor(ByVal c As String)
mLog = mLog & "Z" & Split(c, "-")(2) & " "
End Sub
"""
VOLANIA = """
Public Function TPrijmi(s As String) As String
Dim b As Boolean
mLog = ""
b = PrijmiVsetko("P\\", Replace(s, "|", vbLf))
TPrijmi = mLog & IIf(b, "+", "-")
End Function
Public Function TVyber(r As String, st As String, d As String) As String
mDov = d
TVyber = VyberZReportu(r, st)
End Function
"""


def zdroj():
    ui = tn.modul("mod_UI_Davky")
    s = "Option VBASupport 1\n" + STUBY
    s += "".join(tn.cast(ui, "Function", n) for n in ("PrijmiVsetko", "RiadokReportu", "VyberZReportu"))
    return s.replace("mod_28_Davky.", "") + VOLANIA


REPORT = "\r\n".join([
    "Dávka zo servera č. 9 z 2026-12-30 22:29", "Server potvrdil našu dávku č. 4: spracovaná", "", "--- punches_202611.csv ---", "SHA-256 pätičky: OK (81e9)",
    "SKONTROLUJTE v editore dňa: 7 dní je ručne upravených:"] + ["  900000%d 2026-11-10" % i for i in range(7)] + [
    "Vypísané.", "  iný odsadený riadok", "", "Nové záznamy: 2, už známe: 200, čakajú: 1, s chybou: 3", "SKONTROLUJTE 3 záznamov.",
    "Prepočítajte mesiace 11/2026 (karta 6).", "Výsledok: spracovaná", ""])


@unittest.skipUnless(tn.uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class DavkyUi(unittest.TestCase):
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

    def test_poskodena_nezdrzi_dalsiu(self):
        self.assertEqual(self.volaj("TPrijmi", "NEPOUZITA-UNUSABLE-1|PROCESSED--2"), "S1 O1 S2 Z2 +")

    def test_bez_kluca_ostava_a_nezdrzi(self):
        self.assertEqual(self.volaj("TPrijmi", "NEPOUZITA--1|PROCESSED--2"), "S1 S2 Z2 +")
        self.assertEqual(self.volaj("TPrijmi", "NEPOUZITA--1"), "S1 -")

    def test_poradie_a_odmietnutie(self):
        self.assertEqual(self.volaj("TPrijmi", "PROCESSED--1|SUPERSEDED--2|POTVRDENIA--3"), "S1 Z1 S2 Z2 S3 Z3 +")
        self.assertEqual(self.volaj("TPrijmi", "REJECTED-DAMAGED-1|UZ_BOLA--2"), "S1 O1 S2 Z2 +")
        self.assertEqual(self.volaj("TPrijmi", "POTVRDENIA--1"), "S1 Z1 -")

    def test_preruseny_zapis_a_rozhodnutie_neskor_zastavia(self):
        self.assertEqual(self.volaj("TPrijmi", "REJECTED-INTERNAL-1|PROCESSED--2"), "S1 -")
        self.assertEqual(self.volaj("TPrijmi", "--1|PROCESSED--2"), "S1 -")

    def test_vyber(self):
        s = self.volaj("TVyber", REPORT, "PROCESSED", "-")
        r = s.split("\r\n")
        self.assertTrue(r[0].startswith("SKONTROLUJTE v editore"))
        self.assertEqual(sum(x.startswith("  9") for x in r), 5)
        self.assertIn("  ďalšie sú v davka_report.txt", r)
        for x in ("Nové záznamy: 2, už známe: 200, čakajú: 1, s chybou: 3", "Prepočítajte mesiace 11/2026 (karta 6).", "SKONTROLUJTE 3 záznamov.", "Server potvrdil našu dávku č. 4: spracovaná"):
            self.assertIn(x, r)
        for x in ("SHA-256", "punches_", "odsadený"):
            self.assertNotIn(x, s)

    def test_vyber_nepouzita(self):
        self.assertIn("nepouzite", self.volaj("TVyber", "Podpis dávky nesedí.", "NEPOUZITA", "UNUSABLE"))
        self.assertIn("ostáva v priečinku prijate", self.volaj("TVyber", "Iný kľúč.", "NEPOUZITA", ""))
        self.assertIn("spustite prenos znova", self.volaj("TVyber", "Dávka zo servera č. 1 z x\r\nVýsledok: odmietnutá", "REJECTED", "INTERNAL"))
        self.assertIn("netreba", self.volaj("TVyber", "Dávka", "SUPERSEDED", "-"))


if __name__ == "__main__":
    unittest.main()
