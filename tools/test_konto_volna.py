#!/usr/bin/env python3
"""Skúšky konta náhradného voľna (HR Access, od balíka 2.22.0): čistý výpočet z mod_26_KontoVolna spustený v LibreOffice Basic.
Neoveruje tabuľky, okná, zostavy ani uzávierku. Spustenie: python3 tools/test_konto_volna.py"""
import os
import re
import shutil
import sys
import unittest

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_nadcas as tn  # noqa: E402

# mesiace oddelené "|": ym;čerpanie;p1;p2;p3;všetko;vznik:druh:minúty,...
# výsledok mesiaca: nekryté/čerpané/preplatené 1,2,3/zostatok 1,2,3
VOLANIA = """
Public Function Konto(s As String) As String
Dim a, b, c, d, v() As TVklad, n As Long, i As Long, j As Long, lNek As Long, x As Long, p(1 To 3) As Long, k(1 To 3) As Long, t As String
ReDim v(1 To 2)
a = Split(s, "|")
For i = 0 To UBound(a)
b = Split(a(i), ";")
If Len(b(6)) > 0 Then
c = Split(b(6), ",")
For j = 0 To UBound(c)
d = Split(c(j), ":")
PridajVklad v, n, CLng(d(0)), CLng(d(1)), CLng(d(2))
Next j
End If
KontoMesiac v, n, CLng(b(0)), CLng(b(1)), CLng(b(2)), CLng(b(3)), CLng(b(4)), b(5) = "1", lNek
x = 0
For j = 1 To 3
p(j) = 0: k(j) = 0
Next j
For j = 1 To n
x = x + v(j).Cerp
p(v(j).Druh) = p(v(j).Druh) + v(j).Prep
k(v(j).Druh) = k(v(j).Druh) + v(j).Zost
Next j
t = t & lNek & "/" & x & "/" & p(1) & "," & p(2) & "," & p(3) & "/" & k(1) & "," & k(2) & "," & k(3) & " "
Next i
Konto = t
End Function
Public Function Mes(s As String) As Long
Mes = CitajMesiac(s)
End Function
Public Function Txt(l As Long) As String
Txt = MesYM(l) & "/" & RokYM(l)
End Function
"""


def zdroj():
    m = tn.modul("mod_26_KontoVolna")
    s = "Option VBASupport 1\n" + tn.cast(m, "Type", "TVklad")
    s += "".join(tn.cast(m, "Sub", n) for n in ("PridajVklad", "KontoMesiac"))
    s += "".join(tn.cast(m, "Function", n) for n in ("PoradieDruhu", "CitajMesiac", "RokYM", "MesYM"))
    return re.sub(r"\bNV_LEHOTA\b", re.search(r"NV_LEHOTA As Long = (\d+)", m).group(1), s + VOLANIA)


def ym(m, r=2026):
    return r * 12 + m


@unittest.skipUnless(tn.uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class Konto(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        povodny, tn.zdroj = tn.zdroj, zdroj
        try:
            tn.Nadcas.setUpClass.__func__(cls)
        finally:
            tn.zdroj = povodny

    tearDownClass = classmethod(tn.Nadcas.tearDownClass.__func__)
    volaj = tn.Nadcas.volaj

    def konto(self, *mesiace):
        """mesiac = (ym, čerpanie, vklady [(vznik, druh, min)], pokyn HR (p1, p2, p3), preplatiť všetko)"""
        r = []
        for m in mesiace:
            y, cerp, vkl = m[0], m[1], m[2] if len(m) > 2 else []
            p = m[3] if len(m) > 3 else (0, 0, 0)
            r.append("%d;%d;%d;%d;%d;%d;%s" % (y, cerp, p[0], p[1], p[2], 1 if len(m) > 4 and m[4] else 0, ",".join("%d:%d:%d" % x for x in vkl)))
        v = []
        for x in self.volaj("Konto", "|".join(r)).split():
            a = x.split("/")
            v.append((int(a[0]), int(a[1]), tuple(int(z) for z in a[2].split(",")), tuple(int(z) for z in a[3].split(","))))
        return v

    def test_priklad_z_planu(self):
        # máj 2:00 / 3:00 / 8:00, jún deň voľna 7:30, júl 2:00 -> júlový výkaz 0:30 a 3:00
        self.assertEqual(self.konto((ym(5), 0, [(ym(5), 1, 120), (ym(5), 2, 180), (ym(5), 3, 480)]), (ym(6), 450), (ym(7), 120)), [
            (0, 0, (0, 0, 0), (120, 180, 480)), (0, 450, (0, 0, 0), (120, 180, 30)), (0, 120, (30, 180, 0), (0, 0, 0))])

    def test_cerpanie_v_mesiaci_vzniku(self):
        self.assertEqual(self.konto((ym(5), 180, [(ym(5), 1, 240)])), [(0, 180, (0, 0, 0), (60, 0, 0))])
        self.assertEqual(self.konto((ym(5), 300, [(ym(5), 1, 240)])), [(60, 240, (0, 0, 0), (0, 0, 0))])

    def test_najstarsi_mesiac_ma_prednost_pred_druhom(self):
        # apríl 60 % sa minie pred májovým sviatkom
        self.assertEqual(self.konto((ym(4), 0, [(ym(4), 2, 60)]), (ym(5), 90, [(ym(5), 1, 60), (ym(5), 3, 60)])), [
            (0, 0, (0, 0, 0), (0, 60, 0)), (0, 90, (0, 0, 0), (60, 0, 30))])

    def test_lehota_cez_novy_rok(self):
        v = self.konto((ym(11), 0, [(ym(11), 1, 60)]), (ym(12), 0, [(ym(12), 1, 120)]), (ym(1, 2027), 0), (ym(2, 2027), 0), (ym(3, 2027), 0))
        self.assertEqual([x[2][0] for x in v], [0, 0, 60, 120, 0])
        self.assertEqual([x[3][0] for x in v], [60, 180, 120, 0, 0])

    def test_pociatocny_stav_po_lehote_sa_neda_cerpat(self):
        # konto od júna, hodiny z marca (lehota do 31. 5.) sa v júni len preplatia
        self.assertEqual(self.konto((ym(6), 60, [(ym(3), 1, 120), (ym(4), 1, 90)])), [(0, 60, (150, 0, 0), (0, 0, 0))])
        self.assertEqual(self.konto((ym(6), 60, [(ym(3), 1, 120)])), [(60, 0, (120, 0, 0), (0, 0, 0))])

    def test_skorsie_preplatenie(self):
        vkl = [(ym(5), 1, 120), (ym(5), 2, 180)]
        self.assertEqual(self.konto((ym(5), 0, vkl, (60, 0, 0))), [(0, 0, (60, 0, 0), (60, 180, 0))])
        self.assertEqual(self.konto((ym(5), 0, vkl, (0, -1, 0))), [(0, 0, (0, 180, 0), (120, 0, 0))])
        self.assertEqual(self.konto((ym(5), 0, vkl, (999, 0, 0))), [(0, 0, (120, 0, 0), (0, 180, 0))])
        # pokyn sa neminie na hodiny, ktoré by sa preplatili aj tak
        self.assertEqual(self.konto((ym(5), 0, [(ym(3), 1, 60), (ym(4), 1, 60), (ym(5), 1, 60)], (90, 0, 0))), [(0, 0, (150, 0, 0), (30, 0, 0))])

    def test_vyradenie(self):
        self.assertEqual(self.konto((ym(5), 60, [(ym(5), 1, 120), (ym(5), 3, 480)], (0, 0, 0), True)), [(0, 60, (120, 0, 420), (0, 0, 0))])

    def test_oprava(self):
        self.assertEqual(self.konto((ym(5), 0, [(ym(5), 1, 120)]), (ym(6), 0, [(ym(5), 1, -30)])), [(0, 0, (0, 0, 0), (120, 0, 0)), (0, 0, (0, 0, 0), (90, 0, 0))])
        self.assertEqual(self.konto((ym(5), 0, [(ym(5), 1, 120), (ym(5), 1, -180)])), [(60, 0, (0, 0, 0), (0, 0, 0))])

    def test_nic_sa_nestrati(self):
        import random
        random.seed(1)
        for _ in range(60):
            m, vlozene = [], 0
            for i in range(8):
                vkl = [(ym(1) + i, random.randint(1, 3), random.randint(1, 10) * 60) for _ in range(random.randint(0, 3))]
                vlozene += sum(x[2] for x in vkl)
                m.append((ym(1) + i, random.choice([0, 0, 120, 450]), vkl, (random.choice([0, 0, 60, -1]), 0, 0)))
            v = self.konto(*m)
            self.assertEqual(vlozene, sum(x[1] + sum(x[2]) for x in v) + sum(v[-1][3]))
            self.assertEqual([x[1] for x in m], [a[0] + a[1] for a in v])

    def test_mesiac_text(self):
        for t, v in (("5.2026", ym(5)), ("05/2026", ym(5)), ("12. 2026", ym(12)), ("13.2026", -1), ("0.2026", -1), ("5.26", -1), ("", -1), ("a.2026", -1), ("1.5.2026", -1)):
            self.assertEqual(self.volaj("Mes", t), v, t)
        self.assertEqual([self.volaj("Txt", ym(m)) for m in (1, 12)], ["1/2026", "12/2026"])


if __name__ == "__main__":
    unittest.main(argv=[sys.argv[0], "Konto"] + sys.argv[1:])
