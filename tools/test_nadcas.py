#!/usr/bin/env python3
"""Skúšky výpočtu nariadeného nadčasu (HR Access, od balíka 2.21.0).

VBA sa mimo Accessu spustiť nedá, čisté výpočtové funkcie (bez databázy a formulárov) však zvládne LibreOffice Basic. Test ich
vyberie priamo z modulov access/moduly, spustí ich a porovná výsledky s príkladmi zo zadania. Bez LibreOffice s Pythonom (uno) sa preskočí.
Neoveruje čítanie a zápis tabuliek, okná ani zostavu. Spustenie: python3 -I tools/test_nadcas.py"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

sys.dont_write_bytecode = True
MODULY = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "access", "moduly")
if "/usr/lib/python3/dist-packages" not in sys.path:
    sys.path.append("/usr/lib/python3/dist-packages")
try:
    import uno
    from com.sun.star.beans import PropertyValue
except ImportError:
    uno = None

STUBY = """
Private Function PrmOknoOd() As Long
PrmOknoOd = 390
End Function
Private Function PrmOknoDo() As Long
PrmOknoDo = 1020
End Function
Private Function PrmDuplicitaLimit() As Long
PrmDuplicitaLimit = 5
End Function
Private Function PrmPrahPrerusenia(ByVal l As Long) As Long
PrmPrahPrerusenia = 360
End Function
Private Function JeNezapocitavane(ByVal l As Long) As Boolean
End Function
Private Function JeDoZakladuObeda(ByVal l As Long) As Boolean
End Function
Private Sub Vymen(ByRef a As Variant, ByRef b As Variant)
Dim t As Variant
t = a: a = b: b = t
End Sub
' kópia celého typu (t = u(i)) sa v LibreOffice správa inak než vo VBA, preto triedenie po poliach s pôvodným porovnaním
Private Sub ZoradUdalosti(ByRef u() As TUdalost, ByVal n As Long)
Dim i As Long, j As Long
For i = 2 To n
For j = i To 2 Step -1
If PoradieMensie(u(j), u(j - 1)) Then
Vymen u(j).Datum, u(j - 1).Datum: Vymen u(j).Cas, u(j - 1).Cas: Vymen u(j).Smer, u(j - 1).Smer
Vymen u(j).Cislo, u(j - 1).Cislo: Vymen u(j).Zdroj, u(j - 1).Zdroj: Vymen u(j).ID, u(j - 1).ID
End If
Next j
Next i
End Sub
Private Sub NacitajParametre()
mObedAktivny = True: mObedLimit = 360: mObedMin = 30
End Sub
"""

# Vstup dňa: "deň:minúta:číslo:smer" oddelené čiarkou; deň 1 alebo 2 (polnoc). Výsledok sa vracia ako text.
VOLANIA = """
Public Function Den(s As String, lDen As Long, lFond As Long, lTyz As Long, lPrik As Long, lPred As Long, lObed As Long, lSv As Long) As String
Dim a, b, u() As TUdalost, n As Long, i As Long, i0 As Long, i1 As Long, m As Long, r As TVysledokDna, us() As TNadcasUsek, nUs As Long
Dim lOzn As Long, lNadc As Long, o As Long, p As Long, t As String
a = Split(s, ",")
ReDim u(1 To 20)
For i = 0 To UBound(a)
b = Split(a(i), ":")
n = n + 1
u(n).Datum = DateSerial(2026, 5, CLng(b(0))): u(n).Cas = CLng(b(1)): u(n).Cislo = CLng(b(2)): u(n).Smer = b(3): u(n).Zdroj = 0: u(n).ID = n
Next i
ZoradUdalosti u, n
If lDen = 2 Or lPred = 1 Then
i1 = HranicaDna(u, n, 1)
If i1 < n Then
If KonciNadcasom(u, 1, i1) Then RozdelPolnoc u, n, i1 + 1, DateSerial(2026, 5, 1), m
End If
n = n + m
ZoradUdalosti u, n
End If
i0 = 1
If lDen = 2 Then i0 = HranicaDna(u, n, 1) + 1
i1 = HranicaDna(u, n, i0)
SpracujDen u, i0, i1, r
mNadcasPrikaz = (lPrik = 1): mNadcasPredosly = (lPred = 1 And lDen = 2): mNadcasObed = (lPrik = 1 And lObed = 1)
SumarDna r, lFond, o, p
RozdelDen r, lFond, o + p, lPrik = 1, (lPred = 1 And lDen = 2), lObed = 1, lTyz, lSv = 1, 1320, 360, 390, 1020, 30, 360, us, nUs, lOzn, lNadc
t = "nadcas=" & lNadc & ";bezne=" & (o + p - lNadc) & ";ozn=" & lOzn & ";an="
For i = 1 To r.nAn
t = t & r.An(i).Kod & " "
Next i
t = t & ";useky="
For i = 1 To nUs
t = t & us(i).Druh & "/" & us(i).Zac & "-" & us(i).Kon & "/" & us(i).Minuty & "/" & us(i).Noc & "/" & us(i).SobNed & "/" & us(i).Sviatok & " "
Next i
Den = t
End Function
Public Function Mesiac(sal As Long, n1 As Long, n2 As Long, r2 As Long, nv As Long, z As Long) As String
Dim v As TVyrovnanie
VyrovnajMesiac sal, n1, n2, r2, nv, z, v
Mesiac = v.Chyba & "|" & v.Fond1 & "|" & v.Fond2 & "|" & (v.Cele1 - v.NV1) & "|" & (v.Cele2 - v.NV2) & "|" & v.NV1 & "|" & v.NV2
End Function
Public Function Volno(a As Long, b As Long) As Long
Volno = PouzitelneVolno(a, b)
End Function
Public Function HM(s As String) As Long
HM = CitajHM(s)
End Function

Public Function TSkratka(ByVal s As String) As String
    TSkratka = SkratkaUpozornenia(s)
End Function
Public Function TPodZoznam(ByVal s As String) As String
    TPodZoznam = TextPodZoznam(s)
End Function
"""


def modul(n):
    with open(os.path.join(MODULY, n + ".bas"), encoding="utf-8") as f:
        return f.read()


def cast(t, druh, n):
    return re.search(r"^(?:Public|Private) %s %s\b.*?^End %s" % (druh, n, druh), t, re.M | re.S).group(0) + "\n"


def zdroj():
    m8, m24 = modul("mod_08_UdalostiDna"), modul("mod_24_Nadcas")
    s = "Option VBASupport 1\n"
    s += "".join(cast(m8, "Type", n) for n in ("TUdalost", "TInterval", "TAnomalia", "TVysledokDna"))
    s += "".join(cast(m24, "Type", n) for n in ("TNadcasUsek", "TVyrovnanie"))
    s += "Dim mNadcasPrikaz As Boolean\nDim mNadcasPredosly As Boolean\nDim mNadcasObed As Boolean\nDim mObedAktivny As Boolean\n"
    s += "Dim mObedLimit As Long\nDim mObedMin As Long\nDim mObedRezim As Long\nDim mObedMinZazn As Long\n" + STUBY
    for n in ("PridajInterval", "PridajAnomaliu", "SpracujDen", "SumarDna"):
        s += cast(m8, "Sub", n)
    for n in ("PoradieMensie", "HranicaDna", "TrvanieIntervalu", "NariadenyNadcasDna"):
        s += cast(m8, "Function", n)
    for n in ("PridajUsek", "RozdelDen", "VyrovnajMesiac", "RozdelPolnoc"):
        s += cast(m24, "Sub", n)
    for n in ("CitajHM", "Prekryv", "NocneMinuty", "CeleHodiny", "PouzitelneVolno", "KonciNadcasom"):
        s += cast(m24, "Function", n)
    m_ui = modul("mod_UI_Nadcas")
    for n in ("SkratkaUpozornenia", "TextPodZoznam"):
        s += cast(m_ui, "Function", n)
    s += VOLANIA
    for meno, hodnota in re.findall(r"^Public Const (\w+) As Long = (\d+)", m24, re.M):
        s = re.sub(r"\b%s\b" % meno, hodnota, s)
    # LibreOffice nevie meniť veľkosť poľa vo vnútri typu; výsledok dňa je tu vždy len jeden, preto sú jeho polia na úrovni modulu
    s = re.sub(r"\br\.Iv\b", "gIv", re.sub(r"\br\.An\b", "gAn", s))
    s = re.sub(r"(?m)^(.*?)ReDim (?:Preserve )?g(?:Iv|An)\(.*$", lambda m: "" if not m.group(1).strip() else "' " + m.group(0).strip(), s)
    # ďalšie dve odlišnosti: príkaz za jednoriadkovým "If ... Then ReDim" by sa preskočil, vynechaný voliteľný text je chyba typu
    s = re.sub(r"(?m)^(\s*If .* Then) (ReDim .*)$", r"\1\n\2\nEnd If", s)
    s = re.sub(r"(?m)^\s*gAn\(.*\)\.Info = strInfo$", "", s)
    return s.replace("Dim mObedLimit", "Dim gIv(1 To 60) As TInterval\nDim gAn(1 To 60) As TAnomalia\nDim mObedLimit", 1)


@unittest.skipUnless(uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class Nadcas(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.profil = tempfile.mkdtemp()
        rura = "nadcas%d" % os.getpid()
        cls.proc = subprocess.Popen(["soffice", "--headless", "--norestore", "-env:UserInstallation=file://" + cls.profil,
                                     "--accept=pipe,name=%s;urp;" % rura], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        ctx = uno.getComponentContext()
        res = ctx.ServiceManager.createInstanceWithContext("com.sun.star.bridge.UnoUrlResolver", ctx)
        for pokus in range(90):
            try:
                c = res.resolve("uno:pipe,name=%s;urp;StarOffice.ComponentContext" % rura)
                break
            except Exception:
                if pokus == 89:
                    raise
                time.sleep(1)
        cls.desk = c.ServiceManager.createInstanceWithContext("com.sun.star.frame.Desktop", c)
        skryt = PropertyValue()
        skryt.Name, skryt.Value = "Hidden", True
        cls.doc = cls.desk.loadComponentFromURL("private:factory/scalc", "_blank", 0, (skryt,))
        libs = cls.doc.BasicLibraries
        if not libs.hasByName("Standard"):
            libs.createLibrary("Standard")
        libs.getByName("Standard").insertByName("M", zdroj())

    @classmethod
    def tearDownClass(cls):
        try:
            cls.doc.close(True)
            cls.desk.terminate()
        except Exception:
            pass
        try:
            cls.proc.wait(20)
        except subprocess.TimeoutExpired:
            cls.proc.kill()
        shutil.rmtree(cls.profil, ignore_errors=True)

    def volaj(self, meno, *arg):
        f = self.doc.getScriptProvider().getScript("vnd.sun.star.script:Standard.M.%s?language=Basic&location=document" % meno)
        return f.invoke(tuple(arg), (), ())[0]

    def den(self, razenia, fond=450, tyz=1, prikaz=1, predosly=0, obed=0, sviatok=0, den=1):
        """razenia: 'Prichod 6:30, Nadcas 13:00, Odchod 18:00'; '+' pred časom = ďalší deň"""
        kody = {"Prichod": (1, "Z"), "Odchod": (1, "K"), "Nadcas": (3, "Z"), "NadcasKoniec": (3, "K"), "Obed": (7, "Z"), "ObedKoniec": (7, "K"), "Lekar": (2, "Z"), "LekarKoniec": (2, "K")}
        u = []
        for x in razenia.split(", "):
            k, t = x.split(" ")
            d, t = (2, t[1:]) if t[0] == "+" else (1, t)
            h, m = t.split(":")
            u.append("%d:%d:%d:%s" % ((d, int(h) * 60 + int(m)) + kody[k]))
        t = self.volaj("Den", ",".join(u), den, fond, tyz, prikaz, predosly, obed, sviatok)
        v = dict(x.split("=") for x in t.split(";"))
        useky = [tuple([int(y[0])] + [int(z) for z in y[1].split("-")] + [int(z) for z in y[2:]]) for y in (x.split("/") for x in v["useky"].split())]
        return int(v["nadcas"]), int(v["bezne"]), v["an"].split(), useky

    # --- príklady zo zadania (fond 7:30, okno 6:30-17:00, obed 30 min od 6 h); úsek = druh, od, do, minúty, noc, SO/NE, sviatok
    def test_pracovny_den(self):
        self.assertEqual(self.den("Prichod 6:30, Nadcas 13:00, Odchod 18:00"), (210, 450, [], [(1, 870, 1080, 210, 0, 0, 0)]))

    def test_vecerny_nadcas(self):
        self.assertEqual(self.den("Prichod 6:30, Odchod 13:00, Nadcas 18:00, Odchod 21:00"), (90, 450, [], [(1, 1170, 1260, 90, 0, 0, 0)]))

    def test_druhy_prichod_po_navrate_nezmaze_cas(self):
        # nález D1: návrat na kiosku a neskôr príchod v klientovi; predtým práca začínala až druhým príchodom a bez hlásenia
        self.assertEqual(self.den("Prichod 7:00, Obed 11:30, ObedKoniec 12:00, Prichod 13:00, Odchod 15:30", prikaz=0)[1:3], (480, ["DVOJITY_PRICHOD"]))
        self.assertEqual(self.den("Prichod 7:00, Obed 11:30, ObedKoniec 12:00, Prichod 12:04, Odchod 15:30", prikaz=0)[1:3], (480, ["DUPLICITA"]))
        self.assertEqual(self.den("Prichod 7:00, Obed 11:30, ObedKoniec 12:00, Prichod 12:00, Odchod 15:30", prikaz=0)[1:3], (480, []))

    def test_sobota(self):
        self.assertEqual(self.den("Nadcas 8:00, Odchod 13:00", fond=0, tyz=6), (300, 0, [], [(2, 480, 780, 300, 0, 300, 0)]))

    def test_sobota_bez_prikazu(self):
        self.assertEqual(self.den("Nadcas 8:00, Odchod 13:00", fond=0, tyz=6, prikaz=0), (0, 300, [], []))

    def test_bez_prikazu_plati_okno(self):
        self.assertEqual(self.den("Prichod 6:30, Nadcas 13:00, Odchod 18:00", prikaz=0), (0, 600, [], []))

    # --- opravené chyby
    def test_prichod_a_nadcas_v_tej_istej_minute(self):
        for r in ("Prichod 8:00, Nadcas 8:00, Odchod 13:00", "Nadcas 8:00, Prichod 8:00, Odchod 13:00"):
            self.assertEqual(self.den(r, fond=0, tyz=6), (300, 0, [], [(2, 480, 780, 300, 0, 300, 0)]))

    def test_navrat_na_nadcas_v_opacnom_poradi_v_tej_istej_minute(self):
        # párovanie dá príchodu za nadčasom význam príchod (mod_19); predošlé prerušenie ním končí a nie je to prekryv
        for zac, kon in (("Obed 15:00", "ObedKoniec 17:00"), ("Lekar 10:00", "LekarKoniec 17:00")):
            spravne = self.den("Prichod 7:00, %s, %s, Nadcas 17:00, Odchod 19:00" % (zac, kon))
            self.assertEqual(self.den("Prichod 7:00, %s, Nadcas 17:00, Prichod 17:00, Odchod 19:00" % zac), spravne)
            self.assertEqual(spravne[2], [])
        self.assertIn("PREKRYV_PRERUSENI", self.den("Prichod 7:00, Lekar 10:00, Nadcas 17:00, Odchod 19:00")[2])

    def test_odchod_z_ineho_prerusenia_sa_hlasi_ako_doteraz(self):
        self.assertEqual(self.den("Prichod 7:00, Lekar 9:00, Odchod 10:00", prikaz=0)[2], ["ODCHOD_V_PRERUSENI"])

    def test_to_iste_prerusenie_dvakrat_je_chyba(self):
        # zvyk zo starého systému: Obed aj po návrate. Čas sa nemení, deň sa ale musí hlásiť HR ako chyba (mod_09)
        self.assertEqual(self.den("Prichod 7:00, Obed 11:30, Obed 12:00, Odchod 15:30", prikaz=0)[1:3], (270, ["OPAKOVANE_PRERUSENIE", "ODCHOD_Z_OBEDU"]))
        # Odchod namiesto návratu z obeda (nález P0): dlhý obed až do odchodu je chyba, krátky nie
        self.assertEqual(self.den("Prichod 7:00, Obed 11:30, Odchod 14:18", prikaz=0)[2], ["ODCHOD_Z_OBEDU"])
        self.assertEqual(self.den("Prichod 7:00, Obed 14:30, Odchod 15:00", prikaz=0)[2], ["ODCHOD_V_PRERUSENI"])
        self.assertEqual(self.den("Prichod 7:00, Lekar 9:00, Lekar 11:00, Prichod 12:00, Odchod 15:30", prikaz=0)[2][0], "OPAKOVANE_PRERUSENIE")
        self.assertNotIn("OPAKOVANE_PRERUSENIE", self.den("Prichod 7:00, Obed 11:30, Lekar 12:00, Odchod 15:30", prikaz=0)[2])
        self.assertNotIn("OPAKOVANE_PRERUSENIE", self.den("Prichod 7:00, Lekar 9:00, LekarKoniec 10:00, Lekar 13:00, LekarKoniec 14:00, Odchod 15:30", prikaz=0)[2])
        self.assertNotIn("OPAKOVANE_PRERUSENIE", self.den("Prichod 7:00, Nadcas 15:30, Nadcas 17:00, Odchod 18:00")[2])
        with open(os.path.join(MODULY, "mod_09_AutoOprava.bas"), encoding="utf-8") as f:
            blok = f.read().split('Case "OPAKOVANE_PRERUSENIE"')[1].split("Case ")[0]
        self.assertNotIn("strZavaznost", blok)

    def test_dlhy_nadcas_nie_je_cely_den(self):
        self.assertEqual(self.den("Nadcas 8:00, Odchod 15:00", fond=0, tyz=7)[0], 420)

    def test_nadcas_ukonceny_tlacidlom(self):
        self.assertEqual(self.den("Nadcas 5:00, NadcasKoniec 6:30, Odchod 15:00")[0], 90)

    # --- prestávka, sviatok, noc
    def test_prestavka_vo_volny_den_podla_nastavenia(self):
        self.assertEqual(self.den("Nadcas 8:00, Odchod 16:00", fond=0, tyz=6, obed=0)[0], 480)
        self.assertEqual(self.den("Nadcas 8:00, Odchod 16:00", fond=0, tyz=6, obed=1), (450, 0, [], [(2, 480, 960, 450, 0, 450, 0)]))

    def test_sviatok_v_pracovny_den_bez_nadcasu(self):
        n, bezne, an, useky = self.den("Prichod 6:50, Odchod 14:50", tyz=5, sviatok=1)
        self.assertEqual((n, bezne, an, useky), (0, 450, [], [(0, 410, 890, 0, 0, 0, 480)]))
        self.assertEqual(self.den("Prichod 6:50, Odchod 14:50", tyz=5, sviatok=1, obed=1)[3], [(0, 410, 890, 0, 0, 0, 450)])
        self.assertEqual(self.den("Prichod 6:50, Odchod 14:50", tyz=5, sviatok=1, prikaz=0)[3], [])

    def test_sviatok_v_pracovny_den_s_nadcasom(self):
        n, bezne, _, useky = self.den("Prichod 6:30, Nadcas 13:00, Odchod 18:00", tyz=5, sviatok=1)
        self.assertEqual((n, bezne), (210, 450))
        self.assertEqual(sum(u[6] for u in useky), 690)            # 6:30-18:00 bez odpočtu prestávky
        self.assertEqual(useky[-1], (1, 870, 1080, 210, 0, 0, 210))

    def test_sviatok_oznaceny_cas_len_doplnil_fond(self):
        n, _, _, useky = self.den("Prichod 7:00, Nadcas 12:00, Odchod 14:00", tyz=5, sviatok=1)
        self.assertEqual((n, sum(u[6] for u in useky)), (0, 420))

    def test_volny_sviatok_v_tyzdni(self):
        self.assertEqual(self.den("Nadcas 8:00, Odchod 12:00", fond=0, tyz=5, sviatok=1)[3], [(1, 480, 720, 240, 0, 0, 240)])

    def test_polnoc(self):
        r = "Nadcas 20:00, Odchod +4:00"
        self.assertEqual(self.den(r, fond=0, tyz=6, prikaz=1, predosly=1, den=1), (240, 0, [], [(2, 1200, 1440, 240, 120, 240, 0)]))
        self.assertEqual(self.den(r, fond=0, tyz=7, prikaz=0, predosly=1, den=2), (240, 0, [], [(2, 0, 240, 240, 240, 240, 0)]))

    def test_polnoc_s_prichodom_v_tej_istej_minute_a_neskorsim_prichodom(self):
        # odchod 2:00 a príchod 7:00 párovanie dňa spojilo do obeda
        r = "Prichod 22:00, Nadcas 22:00, Obed +2:00, ObedKoniec +7:00, Odchod +15:00"
        self.assertEqual(self.den(r, fond=0, tyz=7, prikaz=1, predosly=1, den=1)[0], 120)
        n, bezne, an, useky = self.den(r, tyz=1, prikaz=0, predosly=1, den=2)
        self.assertEqual((n, bezne, an), (120, 450, []))
        self.assertEqual(useky, [(1, 0, 120, 120, 120, 0, 0)])

    # --- mesiac: chýba | z PD | zo SO/NE | preplatiť PD | SO/NE | náhradné voľno PD | SO/NE
    def test_mesiac(self):
        m = lambda *a: self.volaj("Mesiac", *a)
        self.assertEqual(m(-60, 300, 0, -1, 0, 0), "60|60|0|4|0|0|0")
        self.assertEqual(m(0, 165, 0, -1, 0, 0), "0|0|0|2|0|0|0")
        self.assertEqual(m(0, 165, 0, -1, 0, 1), "0|0|0|3|0|0|0")
        self.assertEqual(m(30, 165, 165, -1, 0, 0), "0|0|0|2|2|0|0")
        self.assertEqual(m(-240, 180, 300, -1, 0, 0), "240|180|60|0|4|0|0")
        self.assertEqual(m(-240, 180, 300, 240, 0, 0), "240|0|240|3|1|0|0")
        self.assertEqual(m(-600, 120, 60, -1, 0, 0), "600|120|60|0|0|0|0")
        self.assertEqual(m(0, 180, 300, -1, 4, 0), "0|0|0|0|4|3|1")
        self.assertEqual(m(0, 180, 300, -1, 99, 0), "0|0|0|0|0|3|5")

    def test_volno_za_sviatok(self):
        self.assertEqual([self.volaj("Volno", *x) for x in ((0, 8), (3, 8), (8, 8), (9, 8), (-1, 8), (2, 0))], [0, 3, 8, 8, 0, 0])

    def test_kratke_upozornenie(self):
        dni = "  označený nadčas bez príkazu: 5. 5. (5:00) - platia bežné pravidlá\r\n"
        self.assertEqual(self.volaj("TSkratka", ""), "")
        self.assertEqual(self.volaj("TSkratka", dni), "bez príkazu: 5. 5. (5:00)")
        self.assertEqual(self.volaj("TSkratka", dni + "  druhé\r\n  tretie\r\n"), "bez príkazu: 5. 5. (5:00) (+2)")
        dlhe = self.volaj("TSkratka", "Príkaz na nadčas od 1. 5. 2026 nemá číslo spisu (karta 6, Príkazy na nadčas).")
        self.assertEqual((dlhe[-3:], len(dlhe) <= 42), ("...", True))

    def test_text_pod_zoznamom(self):
        r = "  " + "x" * 100
        koniec = " ... (celý text: Kontrola pred uzávierkou)"
        self.assertEqual(self.volaj("TPodZoznam", ""), "")
        self.assertEqual(self.volaj("TPodZoznam", (r + "\r\n") * 4), "\r\n".join([r] * 4))
        for text in ((r + "\r\n") * 5, "y" * 2000, r + "\r\n" + "y" * 900):
            v = self.volaj("TPodZoznam", text)
            self.assertTrue(v.endswith(koniec))
            self.assertLessEqual(sum((len(x) - 1) // 170 + 1 for x in v.split("\r\n")), 4)

    def test_citanie_casu(self):
        for t, v in (("22:00", 1320), ("1:30", 90), ("4", 240), ("", -1), ("1:5", -1), ("1,5", -1), ("-1:00", -1), ("a", -1), ("1:75", -1)):
            self.assertEqual(self.volaj("HM", t), v, t)


if __name__ == "__main__":
    unittest.main()
