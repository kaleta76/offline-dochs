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
Dim mPoc As String
Private Function GetNastavenie(a, b) As String
GetNastavenie = mPoc
End Function
Private Sub SetNastavenie(a, b, c)
mPoc = b
End Sub
Private Function ChceOdlozit(ByVal m As String) As Boolean
ChceOdlozit = (Right$(m, 1) = "A")
End Function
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
Public Function TPrir(r As String, st As String) As String
mPoc = st
TPrir = Replace(VyberZReportu(r, "PROCESSED"), vbCrLf, "|") & "#" & mPoc
End Function
Public Function TZorad(s As String, n As Long) As String
TZorad = Replace(SkratSuhrn(ZoradSuhrn(Replace(s, "|", vbCrLf)), n), vbCrLf, "|")
End Function
Public Function TBez(s As String) As String
TBez = KlientVeta(s)
End Function
Public Function TCaka(s As String) As String
TCaka = Replace(CakajuNaHR(Replace(s, "|", vbCrLf)), vbCrLf, "|")
End Function
"""


def zdroj():
    ui = tn.modul("mod_UI_Davky")
    s = "Option VBASupport 1\n" + STUBY
    s += "".join(tn.cast(ui, "Function", n) for n in ("PrijmiVsetko", "RiadokReportu", "LenPrirastok", "VyberZReportu", "ZoradSuhrn", "SkratSuhrn", "BezNul", "KlientVeta", "CakajuNaHR"))
    return s.replace("mod_28_Davky.", "").replace("mod_00_Common.", "") + VOLANIA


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

    def test_davka_pre_iny_kluc(self):
        self.assertEqual(self.volaj("TPrijmi", "NEPOUZITA-INY_KLUC-1A|PROCESSED--2"), "S1A O1A S2 Z2 +")
        self.assertEqual(self.volaj("TPrijmi", "NEPOUZITA-INY_KLUC-1N|PROCESSED--2"), "S1N S2 Z2 +")

    def test_stare_upozornenia_sa_neopakuju(self):
        r = "Nové záznamy: 0, už známe: 9\r\nSKONTROLUJTE 39 prijatých záznamov, ktoré sa nedostali do dochádzky\r\nSKONTROLUJTE 77 razení, ktoré už boli prijaté\r\n"
        a, poc = self.volaj("TPrir", r, "").split("#")
        self.assertEqual((a.count("SKONTROLUJTE nové (39, spolu 39)"), a.count("(77, spolu 77)"), poc), (1, 1, "39;;77"))
        a, poc = self.volaj("TPrir", r, poc).split("#")
        self.assertNotIn("SKONTROLUJTE", a)
        self.assertIn("Staršie záznamy na kontrolu", a)
        a, poc = self.volaj("TPrir", r.replace("39", "41"), poc).split("#")
        self.assertIn("SKONTROLUJTE nové (2, spolu 41)", a)
        # vyriešené a potom znova: od nuly
        a, poc = self.volaj("TPrir", "Nové záznamy: 1, už známe: 9\r\n", poc).split("#")
        self.assertNotIn("Staršie", a)
        self.assertIn("SKONTROLUJTE nové (39, spolu 39)", self.volaj("TPrir", r, poc))

    def test_poradie_a_skratenie_suhrnu(self):
        s = "Razenia z klientov: prijatých 2|SKONTROLUJTE v editore:|  9000014 2026-11-10|POZOR: Podpis nesedí.|Prepočítajte mesiace 12/2026 (karta 6).|Nič nové.|Prepočítajte mesiace 12/2026 (karta 6).|Pre aplikáciu: dávka je pripravená na odoslanie.|"
        self.assertEqual(self.volaj("TZorad", s, 850), "Prepočítajte mesiace 12/2026 (karta 6).|Pre aplikáciu: dávka je pripravená na odoslanie.|POZOR: Podpis nesedí.|SKONTROLUJTE v editore:|  9000014 2026-11-10|Razenia z klientov: prijatých 2|Nič nové.|")
        k = self.volaj("TZorad", s, 120)
        self.assertTrue(k.startswith("Prepočítajte") and "Pre aplikáciu" in k and k.endswith("Pokračovanie je v súbore davka_report.txt vedľa databázy."))
        self.assertNotIn("9000014", k)

    def test_razenia_z_klientov(self):
        self.assertEqual(self.volaj("TBez", "Výsledok: prijatých 2 (z toho neoverených 0), odmietnutých 0, čakajú na ďalší deň 3, čakajú na HR 10, duplicít 0"),
                         "prijatých 2, čakajú na ďalší deň 3, čakajú na HR 10")
        self.assertEqual(self.volaj("TBez", "Výsledok: prijatých 0 (z toho neoverených 0), odmietnutých 1, duplicít 0"), "odmietnutých 1")
        self.assertEqual(self.volaj("TBez", "Výsledok: prijatých 0 (z toho neoverených 0), odmietnutých 0"), "nič nové")
        t = self.volaj("TCaka", "Výsledok: x|ČAKAJÚ NA HR (súbory):|  9000005 nemá prihlasovacie meno|UPOZORNENIE: y|  z|")
        self.assertIn("|  9000005 nemá prihlasovacie meno|", t)
        self.assertNotIn("UPOZORNENIE", t)
        self.assertEqual(self.volaj("TCaka", "Výsledok: x|"), "")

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
        for x in ("Nové záznamy z aplikácie: 2", "Prepočítajte mesiace 11/2026 (karta 6).", "SKONTROLUJTE 3 záznamov.", "Aplikácia prijala našu dávku č. 4."):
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
