#!/usr/bin/env python3
"""Skúšky prehľadu Môj mesiac (HR mod_30_MojMesiac -> klient kl_09_Mesiac) a mazania starých záloh (mod_31_Zaloha): čisté funkcie z VBA spustené v
LibreOffice Basic. Súbor zostavený funkciami HR číta klient. Neoveruje tabuľky, práva na serveri, okná ani kopírovanie databázy.
Spustenie: python3 tools/test_moj_mesiac.py"""
import datetime
import os
import re
import shutil
import sys
import unittest

sys.dont_write_bytecode = True
TU = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, TU)
import test_nadcas as tn  # noqa: E402

VOLANIA = """
Public Function TLogin(t As String, o As String) As String
TLogin = LoginZPrav(t, o)
End Function
Public Function TUsek(t As String, c As Long, n As String, z As Long, k As Long, d As Long) As String
TUsek = PridajUsek(t, c, n, z, k, d = 1)
End Function
Public Function TObed(a As String, h As Long, f As Long, o As Long) As String
TObed = BezVybavenehoObeda(a, h = 1, f, o)
End Function
Public Function TPriz(a As String, h As Long, u As Long, p As Long) As String
TPriz = PriznakyDna(a, h = 1, u = 1, p = 1)
End Function
Public Function TDen(d As String, f As Long, o As Long, s As Long, n As Long, p As String, t As String) As String
TDen = RiadokDna(d, f, o, s, n, p, t)
End Function
Public Function TMes(m As String, u As Long, d As String, f As Long, fd As Long, o As Long, s As Long, z As Long, n As Long, x As Long) As String
TMes = RiadokMesiaca(m, u = 1, d, f, fd, o, s, z, n, x)
End Function
Public Function TPocet(t As String, o As String) As Long
TPocet = PocetMesiacov(t, o)
End Function
Public Function TOkno(t As String, i As Long) As String
Dim n As String, s As String, d As String, b As Boolean
b = MesiacPreOkno(t, i, n, s, d)
TOkno = IIf(b, "A", "N") & "|" & n & "|" & s & "|" & d
End Function
Public Function TZmaz(z As String, r As Long, m As Long, d As Long, dni As Long, mes As Long) As String
TZmaz = NaZmazanie(z, DateSerial(r, m, d), dni, mes)
End Function
Public Function TPriecinok(p As String, d As String, k As String) As String
TPriecinok = ChybaPriecinkaZalohy(p, d, k)
End Function
"""


def konstanty(m):
    return "".join("Const %s As %s = %s\n" % x for x in re.findall(r"^P(?:rivate|ublic) Const (\w+) As (String|Long) = ([^'\n]+)", m, re.M) if x[0] not in ("NADPIS", "PISMO"))


def zdroj():
    m30, m31 = tn.modul("mod_30_MojMesiac"), tn.modul("mod_31_Zaloha")
    klient = os.path.join(TU, "..", "access", "klient", "moduly")
    with open(os.path.join(klient, "kl_09_Mesiac.bas"), encoding="utf-8") as f:
        k9 = f.read()
    with open(os.path.join(klient, "kl_00_Spolocne.bas"), encoding="utf-8") as f:
        k0 = f.read()
    s = "Option VBASupport 1\n" + konstanty(m30) + konstanty(m31) + konstanty(k9)
    s += "".join(tn.cast(m30, "Function", n) for n in ("LoginZPrav", "CasHM", "CistyText", "PridajUsek", "PriznakyDna", "BezVybavenehoObeda", "RiadokDna", "RiadokMesiaca"))
    s += "".join(tn.cast(m31, "Function", n) for n in ("BezLomky", "ChybaPriecinkaZalohy", "DenKopie", "NaZmazanie"))
    s += tn.cast(k0, "Function", "RozdelRiadky").replace("As String()", "As Variant")
    s += "".join(tn.cast(k9, "Function", n) for n in ("HM", "HMZ", "JeCislica", "JeDatum", "JeCeleCislo", "DenText", "NazovMesiaca", "TextPriznakov", "JeProblem", "ZalomText", "JePoslednyDen", "Hodnota", "PocetMesiacov", "Cislo", "MesiacPreOkno"))
    # LibreOffice nevie priradiť výsledok funkcie do poľa a() As String
    s = re.sub(r"\ba = (?:kl_00_Spolocne\.)?RozdelRiadky\(strText\)", "a = Split(Replace(Replace(strText, vbCr & vbLf, vbLf), vbCr, vbLf), vbLf)", s)
    return s + VOLANIA


@unittest.skipUnless(tn.uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class MojMesiac(unittest.TestCase):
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

    def test_prava(self):
        t = "DOCHSPRAVA;1\r\n9000001;Tester1\r\n9000002;tester2\r\n#END\r\n\r\n"
        self.assertEqual(self.volaj("TLogin", t, "9000001"), "tester1")
        self.assertEqual(self.volaj("TLogin", "\ufeff" + t, "9000002"), "tester2")
        self.assertEqual(self.volaj("TLogin", t, "900000"), "")
        self.assertEqual(self.volaj("TLogin", t.replace("#END", ""), "9000001"), "")
        self.assertEqual(self.volaj("TLogin", t.replace("DOCHSPRAVA;1", "DOCHSZOZNAM;1"), "9000001"), "")
        self.assertEqual(self.volaj("TLogin", t.replace("#END", "9000001;iny\r\n#END"), "9000001"), "")
        self.assertEqual(self.volaj("TLogin", "", "9000001"), "")

    def test_useky_a_priznaky(self):
        s = self.volaj("TUsek", "", 1, "Pracovná doba", 420, 600, 0)
        s = self.volaj("TUsek", s, 2, "Lekár; vyšetrenie", 600, 665, 0)
        self.assertEqual(self.volaj("TUsek", s, 8, "Dovolenka", 0, 1439, 1), "7:00-10:00, Lekár, vyšetrenie 10:00-11:05, Dovolenka")
        self.assertEqual(self.volaj("TPriz", "NEUKONCENA_PRACA,ODCHOD_V_PRERUSENI", 1, 0, 0), "ODCHOD,HR")
        self.assertEqual(self.volaj("TPriz", "OPAKOVANE_PRERUSENIE,ODCHOD_V_PRERUSENI", 0, 0, 0), "NAVRAT")
        self.assertEqual(self.volaj("TPriz", "OPAKOVANE_PRERUSENIE,NEUKONCENE_PRERUSENIE", 0, 0, 0), "NAVRAT")
        self.assertEqual(self.volaj("TPriz", "", 0, 1, 1), "PRAZDNY,AUTO")

    def subor(self):
        r = ["DOCHSMESIAC;1", "oc=9000001", "vytvorene=2027-01-06T07:31:10",
             self.volaj("TMes", "2027-01", 0, "2027-01-05", 9000, 900, 480, -420, 8520, 0, 0),
             self.volaj("TDen", "2027-01-04", 450, 480, 30, 0, self.volaj("TPriz", "", 1, 0, 0), "7:00-15:30"),
             self.volaj("TDen", "2027-01-05", 450, 0, -450, 0, self.volaj("TPriz", "NEUKONCENA_PRACA", 0, 0, 0), "razenia: 7:02 Príchod"),
             self.volaj("TDen", "2027-01-22", 450, 450, 0, 0, "", "Dovolenka"),
             self.volaj("TMes", "2026-12", 1, "2026-12-31", 9450, 9450, 9480, 30, -30, 270, 60),
             self.volaj("TDen", "2026-12-08", 450, 450, 0, 270, "", "7:00-19:00"), "#END", "", ""]
        return "\r\n".join(r)

    def test_vybaveny_obed_bez_navratu(self):
        k = "ODCHOD_Z_OBEDU"
        self.assertEqual(self.volaj("TObed", k, 0, 450, 270), k)                 # nevybavené, chýba fond
        self.assertEqual(self.volaj("TObed", k, 1, 450, 270), "")                # HR potvrdila
        self.assertEqual(self.volaj("TObed", k, 0, 450, 450), "")                # plný deň
        self.assertEqual(self.volaj("TObed", k, 0, 0, 120), k)                   # voľný deň ostáva na kontrolu
        self.assertEqual(self.volaj("TObed", "DVOJITY_PRICHOD," + k + ",NEUKONCENA_PRACA", 1, 450, 270), "DVOJITY_PRICHOD,NEUKONCENA_PRACA")
        self.assertEqual(self.volaj("TObed", "NEUKONCENA_PRACA", 1, 450, 270), "NEUKONCENA_PRACA")   # iná chyba po HR sa neskryje
        self.assertEqual(self.volaj("TObed", "", 1, 450, 270), "")

    def test_klient_cita_subor_z_hr(self):
        t = self.subor()
        self.assertEqual(self.volaj("TPocet", t, "9000001"), 2)
        self.assertEqual(self.volaj("TPocet", t, "9000002"), -1)
        self.assertEqual(self.volaj("TPocet", t[:200], "9000001"), -1)
        a, n, s, d = self.volaj("TOkno", t, 0).split("|", 3)
        self.assertEqual((a, n), ("A", "Január 2027"))
        self.assertIn("Po deň 5. 1.: odpracované 8:00 z 15:00, saldo -7:00.", s)
        self.assertIn("Fond mesiaca 150:00, do konca mesiaca zostáva odpracovať 142:00.", s)
        self.assertIn("treba doriešiť s HR (1)", s)
        self.assertEqual(d.split("\r\n"), ["  Po  4. 1.    8:00   +0:30   opravila HR | 7:00-15:30",
                                           "! Ut  5. 1.    0:00   -7:30   CHÝBA ODCHOD | razenia: 7:02 Príchod",
                                           "  Pi 22. 1.    7:30    0:00   Dovolenka"])
        a, n, s, d = self.volaj("TOkno", t, 1).split("|", 3)
        self.assertEqual((n, s), ("December 2026 (uzavretý)", "Fond 157:30, odpracované 158:00, saldo +0:30. Nadčas s príkazom 4:30. Z neho na chýbajúci fond 1:00."))
        self.assertIn("7:00-19:00, nadčas 4:30", d)
        self.assertEqual(self.volaj("TOkno", t, 2)[0], "N")

    def test_mesiac_bez_udajov(self):
        t = "DOCHSMESIAC;1\noc=1\nvytvorene=x\n" + self.volaj("TMes", "2027-01", 0, "-", 9000, 0, 0, 0, 9000, 0, 0) + "\n#END\n"
        self.assertIn("ešte nie sú údaje", self.volaj("TOkno", t, 0))

    def test_skonceny_otvoreny_mesiac(self):
        def okno(chyba, stary=False):
            m = self.volaj("TMes", "2026-12", 0, "2026-12-31", 9450, 9450, 9450 - chyba, -chyba, chyba, 0, 0)
            if stary:
                m = m.rsplit(";", 1)[0]
            return self.volaj("TOkno", "DOCHSMESIAC;1\noc=1\nvytvorene=x\n" + m + "\n#END\n", 0)
        self.assertIn("Fond mesiaca 157:30, chýba 5:30.", okno(330))
        self.assertIn("Fond mesiaca 157:30.", okno(0))
        self.assertNotIn("do konca mesiaca", okno(330, True))

    def test_dlhy_den_sa_odsadi(self):
        dlhy = "7:00-9:00, " + ", ".join("Návšteva lekára 9:%02d-9:%02d" % (i, i + 1) for i in range(10, 20))
        t = "DOCHSMESIAC;1\noc=1\nvytvorene=x\n" + self.volaj("TMes", "2027-01", 0, "2027-01-05", 9000, 900, 480, 0, 0, 0, 0) + "\n" + \
            self.volaj("TDen", "2027-01-04", 450, 450, 0, 0, "", dlhy) + "\n#END\n"
        r = self.volaj("TOkno", t, 0).split("|", 3)[3].split("\r\n")
        self.assertGreater(len(r), 2)
        self.assertTrue(all(len(x) <= 98 for x in r), r)
        self.assertTrue(all(x[:30] == " " * 30 and x[30] != " " for x in r[1:]))
        self.assertEqual(" ".join(x[30:].strip() for x in r), dlhy)

    def test_stare_zalohy(self):
        def meno(d, druh="den"):
            return "dochadzka_%s-071500_%s.accdb" % (d.strftime("%Y%m%d"), druh)
        dnes = datetime.date(2027, 6, 15)
        vsetky = [dnes - datetime.timedelta(days=i) for i in range(600)]
        z = "\n".join([meno(d) for d in vsetky] + ["moja kopia.accdb", "dochadzka_zle.accdb"])
        zmaz = set(self.volaj("TZmaz", z, 2027, 6, 15, 30, 13).split("\n"))
        ostali = [d for d in vsetky if meno(d) not in zmaz]
        self.assertFalse({"moja kopia.accdb", "dochadzka_zle.accdb"} & zmaz)
        self.assertEqual([d for d in ostali if (dnes - d).days <= 30], [d for d in vsetky if (dnes - d).days <= 30])
        stare = [d for d in ostali if (dnes - d).days > 30]
        self.assertTrue(all((d + datetime.timedelta(days=1)).day == 1 for d in stare))
        self.assertEqual(min(stare), datetime.date(2026, 5, 31))
        # dlho sa nezálohovalo: tri najnovšie ostanú, hoci sú staré
        z = "\n".join(meno(datetime.date(2020, 1, i)) for i in range(1, 6))
        self.assertEqual(len(self.volaj("TZmaz", z, 2027, 6, 15, 30, 13).split("\n")), 2)
        self.assertEqual(self.volaj("TZmaz", "", 2027, 6, 15, 30, 13), "")

    def test_priecinok_zalohy(self):
        f = lambda p: self.volaj("TPriecinok", p, "C:\\hr", "\\\\server\\dochadzka\\")
        self.assertEqual(f("\\\\server\\hr-zalohy\\"), "")
        self.assertEqual(f("\\\\server\\dochadzka-zalohy"), "")
        self.assertIn("OneDrive", f("C:\\Users\\hr\\OneDrive - Firma\\zalohy"))
        self.assertIn("inde", f("c:\\HR\\"))
        self.assertIn("zamestnanci", f("\\\\SERVER\\dochadzka\\zalohy"))
        self.assertNotEqual(f(""), "")


if __name__ == "__main__":
    unittest.main()
