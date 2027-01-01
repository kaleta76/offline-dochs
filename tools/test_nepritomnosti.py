#!/usr/bin/env python3
"""Skúšky celodennej neprítomnosti z aplikácie (HR Access, od balíka 2.23.0): skutočné funkcie z mod_08, mod_09 a mod_27 spustené
v LibreOffice Basic. Neoveruje tabuľky ani okná. Spustenie: python3 tools/test_nepritomnosti.py"""
import json
import os
import re
import shutil
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_nadcas as tn  # noqa: E402

# Celodenné druhy sú 8 (dovolenka) a 11 (nemoc). Deň: "minúta:číslo:smer,...". Opravy sa hľadajú a uplatnia tak ako v mesačnej
# analýze: trieda A vždy, trieda B len pri lRezim = 2. Výsledok: započítané/oprava/minúty 8/minúty 11/otvorené.
VOLANIA = """
Private Function CielAutoOpravy() As Long
End Function
Private Function PripadyAutoOpravy() As Long
PripadyAutoOpravy = 3
End Function
Private Function PrmObedMin() As Long
PrmObedMin = 30
End Function
Private Function PrmObedLimit() As Long
PrmObedLimit = 360
End Function
Private Function MinutyNaCasText(ByVal l As Long) As String
MinutyNaCasText = CStr(l)
End Function
Private Sub UplatniZaokruhlenie(ByRef r As TVysledokDna)
End Sub
Private Function JeAutoKoniec(ByVal l As Long) As Boolean
JeAutoKoniec = (l = 8 Or l = 11 Or l = 12 Or l = 18)
End Function
Private Function JeCelodenne(ByVal l As Long) As Boolean
JeCelodenne = (l = 8 Or l = 11)
End Function
Public Function DenN(s As String, lFond As Long, lRezim As Long) As String
Dim a, b, u() As TUdalost, n As Long, i As Long, r As TVysledokDna, nav As TNavrh, o As Long, p As Long, t As String
Dim m8 As Long, m11 As Long, bJe As Boolean, k As Long
a = Split(s, ",")
ReDim u(1 To 30)
For i = 0 To UBound(a)
b = Split(a(i), ":")
n = n + 1
u(n).Datum = DateSerial(2026, 5, 4): u(n).Cas = CLng(b(0)): u(n).Cislo = CLng(b(1)): u(n).Smer = b(2): u(n).Zdroj = 0: u(n).ID = n
Next i
ZoradUdalosti u, n
For k = 1 To 6
If Not JedenNavrh(u, n, lFond, nav) Then Exit For
t = t & nav.Trieda & nav.Cas
If nav.Trieda = "B" And lRezim < 2 Then Exit For
n = n + 1
u(n).Datum = DateSerial(2026, 5, 4): u(n).Cas = nav.Cas: u(n).Cislo = nav.Cislo: u(n).Smer = nav.Smer: u(n).Zdroj = nav.Zdroj: u(n).ID = 0
ZoradUdalosti u, n
Next k
SpracujDen u, 1, n, r
SumarDna r, lFond, o, p
m8 = MinutyCelodennych(r, 8, lFond, 0, bJe)
If Not bJe Then m8 = -1
If m8 > 0 Then k = m8 Else k = 0
m11 = MinutyCelodennych(r, 11, lFond, k, bJe)
If Not bJe Then m11 = -1
DenN = (o + p) & "/" & t & "/" & m8 & "/" & m11 & "/" & IIf(r.PrerOtvorene, 1, 0)
End Function
' Prerušenie pred nadčasom: navrhnutá minúta / započítané spolu / nariadený nadčas / hlási sa HR. lSchval = 0: návrh sa neuplatní.
Public Function PredN(s As String, lFond As Long, lPrik As Long, lSchval As Long) As String
Dim a, b, u() As TUdalost, n As Long, i As Long, r As TVysledokDna, nav As TNavrh, o As Long, p As Long, t As String
a = Split(s, ",")
ReDim u(1 To 30)
mNadcasPrikaz = (lPrik = 1): mNadcasPredosly = False: mNadcasObed = False
For i = 0 To UBound(a)
b = Split(a(i), ":")
n = n + 1
u(n).Datum = DateSerial(2026, 5, 4): u(n).Cas = CLng(b(0)): u(n).Cislo = CLng(b(1)): u(n).Smer = b(2): u(n).Zdroj = 0: u(n).ID = n
Next i
ZoradUdalosti u, n
If JedenNavrh(u, n, lFond, nav) Then
t = nav.Trieda & nav.Cas
If lSchval = 1 Then
n = n + 1
u(n).Datum = DateSerial(2026, 5, 4): u(n).Cas = nav.Cas: u(n).Cislo = nav.Cislo: u(n).Smer = nav.Smer: u(n).Zdroj = nav.Zdroj: u(n).ID = 0
ZoradUdalosti u, n
If JedenNavrh(u, n, lFond, nav) Then t = t & "+" & nav.Cas
End If
End If
SpracujDen u, 1, n, r
SumarDna r, lFond, o, p
PredN = t & "/" & (o + p) & "/" & NariadenyNadcasDna(r) & "/" & IIf(PridlhePredNadcasom(u, n, r, lFond) > 0, 1, 0)
mNadcasPrikaz = False
End Function
' Koniec prerušenia podľa fondu; v s je aj jeho začiatok
Public Function KonF(s As String, lCislo As Long, lOd As Long, lFond As Long, lPrik As Long) As Long
Dim a, b, u() As TUdalost, n As Long, i As Long
a = Split(s, ",")
ReDim u(1 To 30)
mNadcasPrikaz = (lPrik = 1)
For i = 0 To UBound(a)
b = Split(a(i), ":")
n = n + 1
u(n).Datum = DateSerial(2026, 5, 4): u(n).Cas = CLng(b(0)): u(n).Cislo = CLng(b(1)): u(n).Smer = b(2): u(n).Zdroj = 0: u(n).ID = n
Next i
ZoradUdalosti u, n
KonF = KoniecPodlaDna(u, n, lCislo, lOd, lFond)
mNadcasPrikaz = False
End Function
' Chyby dňa (kódy) pre udalosti v zadanom poradí
Public Function ChybyDna(s As String) As String
Dim a, b, u() As TUdalost, n As Long, i As Long, r As TVysledokDna, o As Long, p As Long
a = Split(s, ",")
ReDim u(1 To 30)
For i = 0 To UBound(a)
b = Split(a(i), ":")
n = n + 1
u(n).Datum = DateSerial(2026, 5, 4): u(n).Cas = CLng(b(0)): u(n).Cislo = CLng(b(1)): u(n).Smer = b(2): u(n).Zdroj = 0: u(n).ID = n
Next i
ZoradUdalosti u, n
SpracujDen u, 1, n, r
SumarDna r, 450, o, p
For i = 1 To r.nAn
ChybyDna = ChybyDna & r.An(i).Kod & ";"
Next i
ChybyDna = ChybyDna & (o + p) & "/" & IIf(JeDenPlny(u, n, 450), 1, 0)
End Function
' Chýbajúci odchod po návrate: udalosti cas:cislo:smer:zdroj, fond, upravila HR
Public Function BezOdchodu(s As String, lFond As Long, lHR As Long) As String
Dim a, b, u() As TUdalost, n As Long, i As Long, r As TVysledokDna
a = Split(s, ",")
ReDim u(1 To 30)
For i = 0 To UBound(a)
b = Split(a(i) & ":0", ":")
n = n + 1
u(n).Datum = DateSerial(2026, 5, 4): u(n).Cas = CLng(b(0)): u(n).Cislo = CLng(b(1)): u(n).Smer = b(2): u(n).Zdroj = CLng(b(3)): u(n).ID = n
Next i
SpracujDen u, 1, n, r
DoplnChybajuciOdchod r, u, 1, n, lFond, JeDenPlny(u, n, lFond), (lHR = 1)
For i = 1 To r.nAn
BezOdchodu = BezOdchodu & r.An(i).Kod & "@" & r.An(i).Cas & ";"
Next i
End Function
Public Function RiadokR(kod As String, smer As String) As String
RiadokR = RiadokRazenia("9000001", DateSerial(2026, 12, 1) + TimeSerial(12, 3, 20), kod, smer)
End Function
Public Function PrikazR() As String
PrikazR = RiadokPrikazu("9000001", DateSerial(2026, 12, 1))
End Function
Public Function EdDen(s As String, lOdpr As Long) As String
EdDen = EdDenX(s, lOdpr, False)
End Function
Public Function EdDenHR(s As String, lOdpr As Long) As String
EdDenHR = EdDenX(s, lOdpr, True)
End Function
Private Function EdDenX(s As String, lOdpr As Long, bHR As Boolean) As String
Dim a, b, i As Long, w As Boolean, p As Boolean, v As Boolean, t As String
a = Split(s, ",")
For i = 0 To UBound(a)
b = Split(a(i), ":")
Ed_KrokStavu CLng(b(1)), CStr(b(2)), CLng(b(0)), w, p, v, t
Next i
Ed_KonciDen w, p, Ed_JeCelodenny(p, UBound(a) + 1, lOdpr), bHR, t
EdDenX = t
End Function
"""


def zdroj():
    m9, m27 = tn.modul("mod_09_AutoOprava"), tn.modul("mod_27_UdajePreAplikaciu")
    s = tn.zdroj()
    pred = tn.cast(m9, "Type", "TNavrh")
    s = s.replace("Option VBASupport 1\n", "Option VBASupport 1\n" + pred, 1)
    dopln = VOLANIA + tn.cast(m9, "Function", "KoniecCelodennej") + tn.cast(m9, "Function", "DaSaOdhadnut") + "".join(tn.cast(m9, "Function", n) for n in ("JePredNadcasom", "CasBezIntervalu", "PridlhePredNadcasom", "JeDenPlny", "KoniecPodlaDna")) + tn.cast(m9, "Function", "JedenNavrh") + tn.cast(tn.modul("mod_08_UdalostiDna"), "Sub", "DoplnChybajuciOdchod") + tn.cast(m27, "Function", "MinutyCelodennych")
    m5 = tn.modul("mod_05_UI_AttendanceEditor")
    # LibreOffice nepozná „nn“ (minúty v Accesse)
    dopln += "".join(tn.cast(m27, "Function", n) for n in ("CasText", "RiadokRazenia", "RiadokPrikazu")).replace(r"hh\:nn", r"hh\:mm") + tn.cast(tn.modul("mod_19_TerminalImport"), "Function", "JeTvarKodu")
    s = s.replace("Dim mNadcasPrikaz As Boolean\n", "Dim mNadcasPrikaz As Boolean\nDim mEdPrer As Long\nDim mEdCaka As Long\nDim mEdUkon As Long\nDim mEdObed As Boolean\n", 1)
    dopln += "".join(tn.cast(m5, "Sub", n) for n in ("Ed_KrokStavu", "Ed_KonciDen", "Ed_Varuj")) + tn.cast(m5, "Function", "Ed_JeCelodenny")
    dopln = re.sub(r"\bCISLO_NADCAS\b", "3", dopln)
    dopln = re.sub(r"\bmod_\d\d_\w+\.", "", dopln)
    return s + re.sub(r"\br\.Iv\b", "gIv", re.sub(r"\br\.An\b", "gAn", dopln))


@unittest.skipUnless(tn.uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class Nepritomnosti(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        povodny, tn.zdroj = tn.zdroj, zdroj
        try:
            # zdroj() volá pôvodnú funkciu, preto sa počas skladania vráti späť
            tn.zdroj = povodny
            text = zdroj()
            tn.zdroj = lambda: text
            tn.Nadcas.setUpClass.__func__(cls)
        finally:
            tn.zdroj = povodny

    @classmethod
    def tearDownClass(cls):
        tn.Nadcas.tearDownClass.__func__(cls)

    volaj = tn.Nadcas.volaj

    def den(self, razenia, fond=450, rezim=1):
        return self.volaj("DenN", razenia, fond, rezim)

    def test_cely_den_je_fond_pri_kazdom_rezime(self):
        for rezim in (0, 1, 2):
            self.assertEqual(self.den("480:11:Z", rezim=rezim), "450/A930/-1/450/0")
            self.assertEqual(self.den("480:8:Z", rezim=rezim), "450/A930/450/-1/0")

    def test_kratsi_a_dlhsi_fond(self):
        self.assertEqual(self.den("480:8:Z", fond=225), "225/A705/225/-1/0")
        self.assertEqual(self.den("480:8:Z", fond=720), "720/A1200/720/-1/0")

    def test_volny_den_nic_nezapocita(self):
        self.assertEqual(self.den("480:11:Z", fond=0), "0/A480/-1/0/0")

    def test_zmiesany_den_caka_na_schvalenie(self):
        v = self.den("420:1:Z,660:11:Z")
        self.assertIn("/B", v)
        self.assertTrue(v.endswith("/1"), v)

    def test_ine_prerusenie_bez_navratu_ostava_odhad(self):
        self.assertIn("/B", self.den("480:12:Z"))

    def test_pol_dna(self):
        # dopoludnie dovolenka a potom práca; práca a popoludní dovolenka; nič sa neopravuje
        self.assertEqual(self.den("480:8:Z,705:8:K,705:1:Z,930:1:K"), "450//225/-1/0")
        self.assertEqual(self.den("480:1:Z,705:1:K,705:8:Z,930:8:K"), "450//225/-1/0")

    def test_pol_dna_samotne(self):
        self.assertEqual(self.den("480:8:Z,705:8:K"), "225//225/-1/0")

    def test_dva_druhy_spolu_najviac_fond(self):
        self.assertEqual(self.den("480:8:Z,705:8:K,706:11:Z,1100:11:K").split("/")[2:4], ["225", "225"])

    def test_razenie_z_klienta_do_suboru(self):
        r = json.loads(self.volaj("RiadokR", "WORK", "IN"))
        self.assertEqual(r, {"personnel_number": "9000001", "at": "2026-12-01T12:03:20", "code": "WORK", "direction": "IN"})
        for kod, smer in (("work", "IN"), ("", "IN"), ("WORK", "Z"), ('A"B', "OUT")):
            self.assertEqual(self.volaj("RiadokR", kod, smer), "")

    def test_prikaz_na_nadcas_do_suboru(self):
        self.assertEqual(json.loads(self.volaj("PrikazR")), {"personnel_number": "9000001", "date": "2026-12-01"})

    def oprava(self, s, fond=450, rezim=1):
        """Čo sa navrhlo: trieda a minúta, prázdne = nič."""
        return self.volaj("DenN", s, fond, rezim).split("/")[1]

    def test_zabudnuty_odchod_sa_odhadne(self):
        self.assertEqual(self.oprava("480:1:Z"), "B960")  # 8:00 + 7:30 + obed
        self.assertEqual(self.oprava("900:1:Z"), "B1020")  # najneskôr koniec okna práce

    def test_prichod_po_konci_okna_sa_neodhaduje(self):
        for cas in (1020, 1134, 1430):
            for rezim in (1, 2):
                self.assertEqual(self.oprava(f"{cas}:1:Z", rezim=rezim), "")

    def test_volny_den_sa_neodhaduje(self):
        self.assertEqual(self.oprava("433:1:Z", fond=0), "")
        self.assertEqual(self.oprava("433:12:Z", fond=0, rezim=2), "")

    def test_prerusenie_bez_navratu(self):
        self.assertEqual(self.oprava("480:1:Z,900:12:Z"), "B960")  # 6:30 práce po obede, do fondu chýba hodina
        # do konca dňa sa nezmestí: na posúdenie, nie koniec po polnoci
        self.assertEqual(self.oprava("1100:12:Z"), "")

    def test_volno_pred_nadcasom(self):
        n = lambda s, prikaz=1, schval=1, fond=450: self.volaj("PredN", s, fond, prikaz, schval)
        # nález z etapy 1: 7:00, Služobné voľno 13:00, Nadčas 18:00, odchod 21:00. Voľno 2:00, fond plný, nadčas 3:00
        s = "420:1:Z,780:18:Z,1080:3:Z,1260:1:K"
        self.assertEqual(n(s), "B900/630/180/0")
        self.assertEqual(n(s, schval=0), "B900/810/180/1")  # neschválené alebo zamietnuté: hlási sa
        self.assertEqual(n(s, prikaz=0), "B900/450/0/0")  # nadčas bez príkazu mimo okna sa nepočíta
        # príchod v 8:00: aj s nadčasom vyjde presne fond
        self.assertEqual(n("480:1:Z,780:18:Z,1080:3:Z,1260:1:K").split("/")[1:], ["630", "180", "0"])
        # nadčas začatý aj Príchodom v tej istej minúte (párovanie dá príchodu za nadčasom číslo 1)
        self.assertEqual(n("420:1:Z,780:18:Z,1080:3:Z,1080:1:Z,1260:1:K"), "B900/630/180/0")

    def test_pred_nadcasom_sa_nemeni_skutocny_koniec(self):
        n = lambda s: self.volaj("PredN", s, 450, 1, 1)
        # Príchod 17:55 a potom Nadčas: návrat je skutočný, čas sa nemení, len sa hlási
        self.assertEqual(n("420:1:Z,780:18:Z,1075:18:K,1080:3:Z,1260:1:K").split("/")[0::3], ["", "1"])
        # koniec o 15:00 aj odchod o 15:00 sú v poriadku
        self.assertEqual(n("420:1:Z,780:18:Z,900:1:K,1080:3:Z,1260:1:K"), "/630/180/0")
        # lekár nemá príznak do konca smeny: neskráti sa, ale hlási; voľno do 14:00 fond neprekročí
        self.assertEqual(n("420:1:Z,780:2:Z,1080:3:Z,1260:1:K").split("/")[0::3], ["", "1"])
        self.assertEqual(n("420:1:Z,690:7:Z,1080:3:Z,1260:1:K").split("/")[0::3], ["", "0"])
        self.assertEqual(n("420:1:Z,780:18:Z,840:3:Z,1020:1:K").split("/")[0::3], ["", "0"])
        # voľný deň sa neposudzuje
        self.assertEqual(self.volaj("PredN", "420:18:Z,780:3:Z,900:1:K", 0, 1, 1).split("/")[0::3], ["", "0"])

    def test_chyba_odchod_po_navrate(self):
        b = lambda u, fond=450, hr=0: self.volaj("BezOdchodu", u, fond, hr)
        # z obeda sa vrátil a zabudol odchod (aj keď deň upravila HR, aj v sobotu)
        for fond, hr in ((450, 0), (450, 1), (0, 0)):
            self.assertEqual(b("420:1:Z,690:7:Z,720:7:K", fond, hr), "NEUKONCENA_PRACA@720;")
        # návrat doplnila oprava, po obede už nič (nález 4 z generálky)
        self.assertEqual(b("420:1:Z,690:7:Z,720:7:K:1"), "NEUKONCENA_PRACA@720;")
        # Obed namiesto Odchodu na konci plnej zmeny nevadí; skutočný návrat po plnom dni áno
        self.assertEqual(b("390:1:Z,900:7:Z,930:7:K:1"), "")
        self.assertEqual(b("390:1:Z,900:7:Z,930:7:K"), "NEUKONCENA_PRACA@930;")
        # lekár: vrátil sa a chýba fond; HR deň posúdila; plný deň; odhad do konca zmeny
        self.assertEqual(b("420:1:Z,600:2:Z,660:2:K"), "NEUKONCENA_PRACA@660;")
        self.assertEqual(b("420:1:Z,600:2:Z,660:2:K", 450, 1), "")
        self.assertEqual(b("420:1:Z,780:2:Z,900:2:K"), "")
        self.assertEqual(b("420:1:Z,780:2:Z,900:2:K:2"), "")
        # neprítomnosť bez príchodu, riadny deň, chýbajúci odchod bez prestávky (len raz)
        self.assertEqual(b("420:2:Z,540:2:K"), "")
        self.assertEqual(b("420:1:Z,690:7:Z,720:7:K,900:1:K"), "")
        self.assertEqual(b("420:1:Z"), "NEUKONCENA_PRACA@420;")
        # po návrate z obeda ďalšie otvorené prerušenie: hlási sa to, nie odchod
        self.assertEqual(b("420:1:Z,690:7:Z,720:7:K,780:2:Z"), "NEUKONCENE_PRERUSENIE@780;")

    def test_koniec_v_minute_odchodu(self):
        # pár zadaný v editore po odchode: 7:00 až 15:00, Služobné voľno 13:00 - 15:00. Poradie v minúte určuje ID
        self.assertEqual(self.volaj("ChybyDna", "420:1:Z,900:1:K,780:18:Z,900:18:K"), "ODCHOD_V_PRERUSENI;450/1")
        self.assertEqual(self.volaj("ChybyDna", "420:1:Z,900:1:K"), "450/1")  # plný deň
        self.assertEqual(self.volaj("ChybyDna", "420:1:Z,780:1:K"), "330/0")
        # skutočný koniec bez začiatku sa hlási ďalej
        self.assertTrue(self.volaj("ChybyDna", "420:1:Z,780:18:K,900:1:K").startswith("KONIEC_BEZ_ZACIATKU"))
        self.assertIn("KONIEC_BEZ_ZACIATKU", self.volaj("ChybyDna", "420:1:Z,780:18:Z,900:1:K,905:18:K"))

    def test_koniec_podla_fondu(self):
        k = lambda s, cislo=18, od=780, fond=450, prikaz=0: self.volaj("KonF", s, cislo, od, fond, prikaz)
        self.assertEqual(k("420:1:Z,780:1:K,780:18:Z"), 900)  # Odchod 13:00, doplní sa do 15:00
        self.assertEqual(k("420:1:Z,780:18:Z"), 900)
        self.assertEqual(k("420:18:Z", od=420), 870)  # celý deň
        self.assertEqual(k("420:1:Z,780:1:K,780:18:Z,1080:3:Z,1260:1:K", prikaz=1), 900)
        self.assertEqual(k("420:1:Z,900:1:K,900:18:Z", od=900), -1)  # fond je plný
        self.assertEqual(k("420:18:Z", od=420, fond=0), -1)
        self.assertEqual(k("1200:18:Z", od=1200), -1)  # po polnoci

    def test_editor_neupozorni_na_zapocitanu_celodennu(self):
        self.assertEqual(self.volaj("EdDen", "480:8:Z", 450), "")
        self.assertEqual(self.volaj("EdDen", "480:11:Z", 450), "")

    def test_editor_navrat_na_nadcas(self):
        # odchod (obed) alebo lekár, potom Nadčas a Príchod v tej istej minúte: predošlé prerušenie končí príchodom
        dvakrat = "prerušenie začaté dvakrát"
        for zac in ("900:7:Z", "600:2:Z"):
            self.assertEqual(self.volaj("EdDen", "420:1:Z,%s,1020:3:Z,1020:1:Z,1140:1:K" % zac, 480), "")
            self.assertEqual(self.volaj("EdDen", "420:1:Z,%s,1020:3:Z,1021:1:Z,1140:1:K" % zac, 480), dvakrat)
            self.assertEqual(self.volaj("EdDen", "420:1:Z,%s,1020:3:Z,1140:1:K" % zac, 480), dvakrat)
            self.assertEqual(self.volaj("EdDen", "420:1:Z,%s,1020:3:Z" % zac, 480), dvakrat + "; chýba koniec prerušenia")
        self.assertEqual(self.volaj("EdDen", "540:3:Z,540:1:Z,720:1:K", 180), "")
        self.assertEqual(self.volaj("EdDen", "420:1:Z,600:2:Z,1020:4:Z,1020:1:Z,1140:1:K", 480).split(";")[0], dvakrat)

    def test_editor_odchod_ukonci_prerusenie(self):
        # opravený deň zo skúšky A6: voľno 13:00, Odchod 15:00, Nadčas 18:00
        self.assertEqual(self.volaj("EdDen", "420:1:Z,780:18:Z,900:1:K,1080:3:Z,1260:1:K", 480), "")
        self.assertEqual(self.volaj("EdDen", "420:1:Z,780:18:Z,900:1:K,900:18:K", 450), "")
        self.assertEqual(self.volaj("EdDen", "420:1:Z,780:18:Z,900:1:K,905:18:K", 450), "koniec prerušenia bez začiatku")
        self.assertEqual(self.volaj("EdDen", "420:1:Z,690:7:Z,858:1:K", 270), "chýba koniec prerušenia")  # Odchod namiesto návratu z obeda
        self.assertEqual(self.volaj("EdDenHR", "420:1:Z,690:7:Z,858:1:K", 270), "")                         # HR ho potvrdila
        self.assertEqual(self.volaj("EdDenHR", "420:1:Z,690:7:Z", 270), "chýba koniec prerušenia")          # bez odchodu je to chyba aj po HR
        self.assertEqual(self.volaj("EdDenHR", "420:1:Z,690:7:Z,858:1:K,900:1:Z", 270), self.volaj("EdDen", "420:1:Z,690:7:Z,858:1:K,900:1:Z", 270))

    def test_editor_stale_upozorni(self):
        chyba = "chýba koniec prerušenia"
        self.assertEqual(self.volaj("EdDen", "480:11:Z", 0), chyba)  # nezapočítaná (zamietnutá oprava)
        self.assertEqual(self.volaj("EdDen", "480:12:Z", 450), chyba)  # nie je celodenné
        self.assertEqual(self.volaj("EdDen", "420:1:Z,660:11:Z", 240), chyba)  # zmiešaný deň
        self.assertEqual(self.volaj("EdDen", "480:1:Z", 450), "chýba odchod z práce")


if __name__ == "__main__":
    unittest.main()
