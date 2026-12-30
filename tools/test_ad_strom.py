#!/usr/bin/env python3
"""Skúška stromu podriadených z AD (HR Access, od balíka 2.31.0): skutočná PostavStrom z mod_03_ADSync spustená v LibreOffice Basic.
Slovník Windows tu nie je, nahrádza ho jednoduchý zoznam. Čítanie z domény a zápis do tabuliek sa tu neoverujú.
Spustenie: python3 tools/test_ad_strom.py"""
import os
import re
import shutil
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_nadcas as tn  # noqa: E402

SLOVNIK = """Option VBASupport 1
Const U_MGRDN As Long = 11
Dim SK(3, 200) As String
Dim SV(3, 200) As Variant
Dim SN(3) As Long
Function Kde(d As Long, k As String) As Long
Dim i As Long
Kde = -1
For i = 0 To SN(d) - 1
If LCase(SK(d, i)) = LCase(k) Then Kde = i
Next i
End Function
Function Je(d As Long, k As String) As Boolean
Je = (Kde(d, k) >= 0)
End Function
Function Daj(d As Long, k As String) As Variant
Daj = SV(d, Kde(d, k))
End Function
Sub Uloz(d As Long, k As String, v As Variant)
Dim i As Long
i = Kde(d, k)
If i < 0 Then
i = SN(d)
SN(d) = i + 1
SK(d, i) = k
End If
SV(d, i) = v
End Sub
Public Function TStrom(vstup As String, top As String) As String
Dim r, p, i As Long, s As String
SN(0) = 0
SN(1) = 0
SN(2) = 0
r = Split(vstup, ";")
For i = 0 To UBound(r)
p = Split(r(i), ">")
Uloz 0, CStr(p(0)), CStr(p(1))
Next i
PostavStrom top, 0, 2
For i = 0 To SN(2) - 1
s = s & SK(2, i) & ":" & SV(2, i) & " "
Next i
TStrom = Trim(s)
End Function
"""
ZAMENY = [
    ("ByVal dicDN As Object, ByVal dicStrom As Object", "ByVal dicDN As Long, ByVal dicStrom As Long"),
    ("Dim dicDeti As Object, k As Variant, u As Variant,", "Dim dicDeti As Long, k As Long, u As String,"),
    ('Set dicDeti = CreateObject("Scripting.Dictionary")', "dicDeti = 1"),
    ("dicDeti.CompareMode = 1", ""),
    ("For Each k In dicDN.Keys", "For k = 0 To SN(0) - 1"),
    ("u = dicDN(k)", "u = SV(0, k)"),
    ("CStr(u(U_MGRDN))", "u"),
    ("If dicDeti.Exists(strM) Then dicDeti(strM) = dicDeti(strM) & vbLf & CStr(k) Else dicDeti(strM) = CStr(k)",
     "If Je(1, strM) Then\nUloz 1, strM, Daj(1, strM) & Chr(10) & SK(0, k)\nElse\nUloz 1, strM, SK(0, k)\nEnd If"),
    ("dicDN.Count", "SN(0)"),
    ("Not dicStrom.Exists(strDN)", "Not Je(2, strDN)"),
    ("dicStrom(strDN) = zUr(n)", "Uloz 2, strDN, zUr(n)"),
    ("dicDeti.Exists(strDN)", "Je(1, strDN)"),
    ("Split(dicDeti(strDN), vbLf)", "Split(Daj(1, strDN), Chr(10))"),
    ("dicStrom(strDN) + 1", "Daj(2, strDN) + 1"),
]


def zdroj():
    f = tn.cast(tn.modul("mod_03_ADSync"), "Sub", "PostavStrom")
    for a, b in ZAMENY:
        assert a in f, "zmenil sa text v PostavStrom: " + a
        f = f.replace(a, b)
    assert not re.search(r"dic\w+[.(]", f), "nenahradený slovník v PostavStrom"
    return SLOVNIK + f


@unittest.skipUnless(tn.uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class Strom(unittest.TestCase):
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

    def strom(self, vstup, top="TOP"):
        return self.volaj("TStrom", vstup, top)

    def test_urovne_a_poradie(self):
        self.assertEqual(self.strom("TOP>;V1>TOP;V2>TOP;A>V1;B>V2;C>A;MIMO>;X>MIMO"), "TOP:0 V1:1 A:2 C:3 V2:1 B:2")

    def test_velkost_pismen_a_nadriadeny_topu(self):
        self.assertEqual(self.strom("SEF>;TOP>SEF;V1>top;A>v1"), "TOP:0 V1:1 A:2")

    def test_kruhova_vazba_skonci(self):
        self.assertEqual(self.strom("TOP>A;A>TOP;B>A;S>S"), "TOP:0 A:1 B:2")

    def test_top_bez_ludi(self):
        self.assertEqual(self.strom("TOP>;A>V"), "TOP:0")

    def test_vela_priamych(self):
        ludia = ["P%03d" % i for i in range(150)]
        self.assertEqual(self.strom("TOP>;" + ";".join(p + ">TOP" for p in ludia)), "TOP:0 " + " ".join(p + ":1" for p in ludia))


if __name__ == "__main__":
    unittest.main()
