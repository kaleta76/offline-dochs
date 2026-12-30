#!/usr/bin/env python3
"""Skutočné párovanie razení dňa z HR Accessu (mod_19_TerminalImport.SparujRazenia) spustené v LibreOffice Basic a porovnané s referenciou
tools/parovanie_dna.py na náhodných dňoch. Neoveruje tabuľky ani import. Spustenie: python3 tools/test_parovanie_vba.py"""
import os
import random
import re
import shutil
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import parovanie_dna as pd  # noqa: E402
import test_nadcas as tn  # noqa: E402

VOLANIA = """
Function MapaMa(k As String) As Boolean
MapaMa = (InStr("DOCTOR ERRAND LUNCH TRIP PRIV PRER3 ", k & " ") > 0)
End Function
Function MapaC(k As String) As Long
Select Case k
Case "DOCTOR"
MapaC = 2
Case "PRER3"
MapaC = 3
Case "ERRAND"
MapaC = 4
Case "LUNCH"
MapaC = 7
Case "TRIP"
MapaC = 12
Case Else
MapaC = 13
End Select
End Function
Public Function TParuj(vstup As String, lObedRezim As Long) As String
Dim a, p, i As Long, n As Long, s As String
Dim r(0 To 60) As TRazenie, ix(0 To 60) As Long
a = Split(vstup, ",")
n = UBound(a) + 1
For i = 0 To n - 1
p = Split(a(i), ":")
r(i).Osc = "9000001"
r(i).Den = "2026-12-05"
r(i).Lokalny = DateSerial(2026, 12, 5) + TimeSerial(CLng(p(0)) \\ 60, CLng(p(0)) Mod 60, i Mod 60)
r(i).Kod = p(1)
r(i).Smer = p(2)
ix(i) = i
Next i
SparujRazenia r, ix, n, (lObedRezim = 1)
For i = 0 To n - 1
s = s & r(i).CisloPrer & r(i).SmerAccess & " "
Next i
TParuj = s
End Function
"""


def zdroj():
    m19 = tn.modul("mod_19_TerminalImport")
    s = "Option VBASupport 1\n" + tn.cast(m19, "Type", "TRazenie") + tn.cast(m19, "Function", "SkupinaKluc")
    t = tn.cast(m19, "Sub", "SparujRazenia")
    t = t.replace('CLng(Val(mod_00_Common.GetNastavenie("TerminalObedCislo", "7")))', "7").replace("mod_24_Nadcas.CISLO_NADCAS", "3")
    t = re.sub(r"KodRazeniaPre\([^)]*\)", "1", t).replace("mapa.Exists(", "MapaMa(").replace("CLng(mapa(", "CLng(MapaC(")
    t = re.sub(r"ByVal bObed As Boolean, _\s*ByRef mapa As Object, ByRef kodDic As Object\)", "ByVal bObed As Boolean)", t)
    return s + t + VOLANIA


@unittest.skipUnless(tn.uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class ParovanieVba(unittest.TestCase):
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

    def paruj(self, razenia, obed=True):
        return self.volaj("TParuj", ",".join("%d:%s:%s" % x for x in razenia), int(obed)).split()

    def test_prichod_a_nadcas(self):
        IN, OUT, NA = ("WORK", "IN"), ("WORK", "OUT"), ("PRER3", "OUT")
        self.assertEqual(self.paruj([(300, *NA), (300, *IN), (780, *OUT)]), ["3Z", "1Z", "1K"])
        self.assertEqual(self.paruj([(300, *IN), (300, *NA), (780, *OUT)]), ["1Z", "3Z", "1K"])
        self.assertEqual(self.paruj([(300, *NA), (301, *IN), (780, *OUT)]), ["3Z", "3K", "1K"])
        self.assertEqual(self.paruj([(420, *IN), (900, *NA), (900, *IN), (960, *OUT)]), ["1Z", "3Z", "3K", "1K"])

    def test_nahodne_dni_ako_referencia(self):
        g = random.Random(251)
        druhy = [("WORK", "IN")] * 4 + [("WORK", "OUT")] * 3 + [("PRER3", "OUT")] * 3 + [("PRER3", "IN"), ("DOCTOR", "OUT"), ("DOCTOR", "IN"), ("LUNCH", "OUT")]
        for _ in range(600):
            den = [(m, *g.choice(druhy)) for m in sorted(g.choice(range(300, 306)) for _ in range(g.randint(1, 7)))]
            obed = g.random() < 0.7
            self.assertEqual(self.paruj(den, obed), ["%d%s" % (c, s) for _, c, s in pd.sparuj(den, obed)], den)


if __name__ == "__main__":
    unittest.main()
