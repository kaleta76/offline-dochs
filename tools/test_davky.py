#!/usr/bin/env python3
"""Skúšky prenosu dávkami (HR Access, od balíka 2.29.0): skutočné funkcie z mod_28_Davky a SHA-256 z mod_19 spustené v LibreOffice Basic
a porovnané s overovačom kontraktu (contract/tools/verify_batch.py). Neoveruje tabuľky, zápis súborov ani okná.
Spustenie: python3 tools/test_davky.py"""
import datetime
import hashlib
import importlib.util
import json
import os
import re
import shutil
import sys
import unittest
import zoneinfo

sys.dont_write_bytecode = True
TU = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, TU)
import test_nadcas as tn  # noqa: E402

KONTRAKT = os.path.join(TU, "..", "contract")
_s = importlib.util.spec_from_file_location("verify_batch", os.path.join(KONTRAKT, "tools", "verify_batch.py"))
vb = importlib.util.module_from_spec(_s)
_s.loader.exec_module(vb)
vc = vb.sibling("verify_closures")

VOLANIA = """
Public Function TChyba(h As String) As String
TChyba = ChybaHlavicky(h)
End Function
Public Function TPole(h As String, k As String) As String
TPole = PoleHlavicky(h, k)
End Function
Public Function TRiadky(h As String, k As String) As String
TRiadky = RiadkyHlavicky(h, k)
End Function
Public Function TKod(i As String, s As String, v As String) As String
TKod = KodPotvrdenia(i, s, v)
End Function
Public Function TUprav(k As String) As String
TUprav = UpravKod(k)
End Function
Public Function TKoniec(r As Long, m As Long) As String
TKoniec = KoniecMesiacaUtc(r, m)
End Function
Public Function TMiestny(u As String) As String
TMiestny = UtcNaMiestny(u)
End Function
Public Function TFinal(h As String, r As Long, m As Long) As String
TFinal = DovodNezaverecnej(h, r, m)
End Function
Public Function TZloz(b As Long, o As String, i As String, g As String, n As Long, d As String, c As String, l As String, p As String, f As String) As String
TZloz = ZlozHlavicku(b = 1, o, i, g, n, d, c, l, p, f)
End Function
Public Function TRazenie(c As Long, n As Long, s As String, x As String) As String
TRazenie = RazenieDna(c, n, s, x)
End Function
"""


def zdroj():
    m19, m27, m28 = tn.modul("mod_19_TerminalImport"), tn.modul("mod_27_UdajePreAplikaciu"), tn.modul("mod_28_Davky")
    s = "Option VBASupport 1\nDim mP2(0 To 30) As Long\nDim mK(0 To 63) As Long\nDim mInit As Boolean\n"
    for meno, typ, hodnota in re.findall(r"^Private Const (\w+) As (String|Long) = (.+)$", m28, re.M):
        s += "Const %s As %s = %s\n" % (meno, typ, hodnota)
    s += tn.cast(m19, "Sub", "InitSha") + tn.cast(m19, "Sub", "BlokSha")
    s += "".join(tn.cast(m19, "Function", n) for n in ("Sc", "ShrL", "ShlL", "RotR", "BajtSpravy", "Sha256Hex", "Sha256Text"))
    s += "".join(tn.cast(m28, "Function", n) for n in (
        "LenZnaky", "JeUuidMaly", "JeSha", "CisloH", "DniMesiaca", "JeUtc", "JeInstancia", "VZozname", "PoleHlavicky", "RiadkyHlavicky", "ChybaHlavicky", "MesiacSuboru",
        "ZlozHlavicku", "KodPotvrdenia", "UpravKod", "PoslednaNedela", "Dve", "CasUtc", "KoniecMesiacaUtc", "UtcNaMiestny", "DovodNezaverecnej"))
    s += "".join(tn.cast(m27, "Function", n) for n in ("JeUuid", "RazenieDna"))
    return s.replace("mod_19_TerminalImport.", "") + VOLANIA


def priklad(meno):
    with open(os.path.join(KONTRAKT, "examples", meno), "rb") as f:
        return f.read()


def hlava(raw):
    return raw[:raw.index(b"\nheader_sha256=") + 1].decode("ascii")


@unittest.skipUnless(tn.uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class Davky(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        povodny, tn.zdroj = tn.zdroj, zdroj
        try:
            tn.Nadcas.setUpClass.__func__(cls)
        finally:
            tn.zdroj = povodny
        cls.srv = hlava(priklad("batch_srv_hr_example.dochs"))
        cls.klient = hlava(priklad("batch_srv_hr_client_voids_example.dochs"))
        cls.hr = hlava(priklad("batch_hr_srv_example.dochs"))
        cls.potv = hlava(priklad("batch_receipt_example.dochs"))

    @classmethod
    def tearDownClass(cls):
        tn.Nadcas.tearDownClass.__func__(cls)

    volaj = tn.Nadcas.volaj

    def python_prijme(self, h):
        """Čo o hlavičke povie overovač kontraktu (obsah súborov sa doplní nulami, takže sa posudzuje len hlavička)."""
        raw = h.encode("latin-1")
        raw += b"header_sha256=" + hashlib.sha256(raw).hexdigest().encode() + b"\n"
        errs = vb.parse(raw)[2]
        return not errs or all("súbor je neúplný" in e or "SHA-256 nesedí" in e for e in errs)

    def zhoda(self, h, prijme):
        vba = self.volaj("TChyba", h)
        self.assertEqual(self.python_prijme(h), prijme, h)
        self.assertEqual(vba == "", prijme, vba)

    def test_zlate_subory(self):
        for h in (self.srv, self.klient, self.hr, self.potv):
            self.zhoda(h, True)

    def test_zneplatnenia_klienta(self):
        r = "file=" + self.volaj("TRiadky", self.klient, "file") + "\n"
        self.zhoda(self.srv + r, True)
        self.zhoda(self.srv + r + r, False)
        self.zhoda(self.klient.replace("client_voids.csv", "client_voids_202612.csv"), False)
        self.zhoda(self.klient.replace("client_voids.csv", "Client_voids.csv"), False)
        self.zhoda(self.hr + r, False)

    def test_razenie_upraveneho_dna(self):
        """Riadok razenia z mod_27 prijme overovač kontraktu; neznáme prerušenie alebo smer sa vynechá."""
        ident = "A0000000-0000-4000-8000-000000000001"
        casy = ((-5, 1, "Z", ""), (420, 1, "Z", ident), (725, 7, "K", "KL-" + ident), (900, 12, "Z", "x"), (1440, 1, "K", ""))
        raz = [json.loads(self.volaj("TRazenie", *x)) for x in casy]
        self.assertEqual([x["time"] for x in raz], ["00:00", "07:00", "12:05", "15:00", "23:59"])
        self.assertEqual([x["origin"] for x in raz], ["HR", "TERMINAL", "CLIENT", "HR", "HR"])
        self.assertEqual(raz[1]["external_id"], ident.lower())
        errs = []
        den = dict(personnel_number="9000010", date="2026-12-01", worked_min=0, expected_min=0, balance_min=0, overtime_min=0, punches=raz, rejected=[])
        vc.check_hr_days({"from_month": "2026-12", "to_month": "2026-12", "days": [den]}, errs)
        self.assertEqual(errs, [])
        for x in ((420, 0, "Z", ""), (420, 1, "", ""), (420, 10000, "K", "")):
            self.assertEqual(self.volaj("TRazenie", *x), "")

    def test_zle_hlavicky(self):
        s = self.srv
        zdroj_r = "source=" + self.volaj("TRiadky", s, "source")
        for stare, nove in (
            ("#DOCHS-DAVKA;1", "#DOCHS-DAVKA;2"), ("kind=BATCH", "kind=batch"), ("kind=BATCH", "kind=RECEIPT"), ("stream=HR1", "stream=hr1"), ("stream=HR1", "stream="),
            ("stream=HR1", "stream=ABCDEFGHIJKLM"), ("seq=12", "seq=0"), ("seq=12", "seq=012"), ("seq=12", "seq=2147483648"), ("seq=12", "seq=99999999999"), ("seq=12", "seq=-1"),
            ("direction=SRV_HR", "direction=HR_SRV"), ("T05:30:00Z", "T25:30:00Z"), ("2026-12-01T05:30:00Z", "2026-02-30T05:30:00Z"), ("T05:30:00Z", "T05:30:00"),
            ("last_processed=-", "last_processed="), ("last_processed=-", "last_processed=x;1;y"), ("organization_id=0b", "organization_id=0B"), ("seq=12\n", "seq=12\nseq=12\n"),
            ("seq=12\n", ""), ("seq=12\n", "seq=12\r\n"), (zdroj_r, zdroj_r + "\n" + zdroj_r), (zdroj_r, zdroj_r[:-1] + "-1"), (zdroj_r + "\n", ""),
            ("file=voids_202611", "file=voids_202612"), ("file=voids_202611", "file=punches_202611"), ("file=punches_202611.csv", "file=punches_20261130_1000.csv"),
            ("file=punches", "neznamy=1\nfile=punches"), ("file=punches", "file=\nfile=punches"), ("stream=HR1", "stream=HR\xe1"),
        ):
            h = s.replace(stare, nove, 1)
            self.assertNotEqual(h, s, stare)
            prijme = (stare, nove) == (zdroj_r + "\n", "")   # dávka bez kiosku je platná
            with self.subTest(zmena=(stare[:40], nove[:40])):
                self.zhoda(h, prijme)
        self.zhoda(s + "file=dochs_config.json;1;" + "0" * 64 + "\n", False)
        self.zhoda(s[:-1], False)
        self.zhoda(self.hr.replace("\nfile=", "\nsource=5e000000-0000-4000-8000-000000000001;-;0\nfile=", 1), False)

    def test_potvrdenia(self):
        r = self.volaj("TRiadky", self.potv, "receipt").split("\n")[0]
        p = r.split(";")
        zaklad = p[:2]
        cas = p[3]
        for zvysok, prijme in (
            (["PROCESSED", cas, "5", "1", "2", "0", "-"], True), (["REJECTED", cas, "0", "0", "0", "0", "DAMAGED"], True), (["SUPERSEDED", cas, "0", "0", "0", "0", "-"], True),
            (["REJECTED", cas, "0", "0", "0", "0", "-"], False), (["REJECTED", cas, "0", "0", "0", "0", "NIECO"], False), (["PROCESSED", cas, "0", "0", "0", "0", "DAMAGED"], False),
            (["SUPERSEDED", cas, "1", "0", "0", "0", "-"], False), (["OK", cas, "0", "0", "0", "0", "-"], False), (["PROCESSED", "-", "0", "0", "0", "0", "-"], False),
            (["PROCESSED", cas, "01", "0", "0", "0", "-"], False),
        ):
            with self.subTest(zvysok=zvysok):
                self.zhoda(self.potv.replace(r, ";".join(zaklad + zvysok)), prijme)

    def test_citanie_poli(self):
        self.assertEqual(self.volaj("TPole", self.srv, "seq"), "12")
        self.assertEqual(self.volaj("TPole", self.srv, "nie"), "")
        self.assertEqual(self.volaj("TRiadky", self.srv, "file").count("\n"), 1)
        self.assertEqual(self.volaj("TRiadky", self.srv, "receipt"), "")

    def test_zlozenie(self):
        """Hlavička zložená vo VBA je presne tá, ktorú zloží nástroj kontraktu, a celý súbor prejde overovačom."""
        h, subory, errs = vb.check(priklad("batch_hr_srv_example.dochs"))
        self.assertEqual(errs, [])
        lp = h["last_processed"]
        pole = {**h, "last_processed": "%s;%s;%s" % (lp["generation"], lp["seq"], lp["batch_id"]) if lp else "-"}
        potv = [";".join(str(r[k]) for k in ("batch_id", "sha256", "result", "at", "new", "known", "waiting", "failed", "reason")) for r in h["receipts"]]
        fs = ["%s;%d;%s" % (n, len(b), hashlib.sha256(b).hexdigest()) for n, b in subory]
        ma = self.volaj("TZloz", 1, h["organization_id"], h["stream"], h["generation"], h["seq"], h["batch_id"], h["created_at"], "" if pole["last_processed"] == "-" else pole["last_processed"], "\n".join(potv), "\n".join(fs))
        self.assertEqual(ma, self.hr)
        raw = ma.encode() + b"header_sha256=" + hashlib.sha256(ma.encode()).hexdigest().encode() + b"\n" + b"".join(b for _, b in subory)
        self.assertEqual(vb.check(raw)[2], [])

    def test_kod(self):
        for i in range(12):
            bid, sha = "ba7c0000-0000-4000-8000-%012d" % i, hashlib.sha256(b"%d" % i).hexdigest()
            for v in vb.RESULTS:
                self.assertEqual(self.volaj("TKod", bid, sha, v), vb.receipt_code(bid, sha, v))
        for k in ("abcde fghjk", "OIL12-3456x", " 01l0o-ab cd e"):
            self.assertEqual(self.volaj("TUprav", k), vb.normalize_code(k))

    def test_cas(self):
        ba = zoneinfo.ZoneInfo("Europe/Bratislava")
        for r in (2026, 2027, 2028):
            for m in range(1, 13):
                self.assertEqual(self.volaj("TKoniec", r, m), vb.month_end_utc(r, m).strftime("%Y-%m-%dT%H:%M:%SZ"))
            for u in ("-01-01T00:00:00Z", "-03-24T12:00:00Z", "-03-25T00:59:59Z", "-03-25T01:00:00Z", "-03-26T01:00:00Z", "-03-28T00:59:59Z", "-03-28T01:00:00Z", "-03-29T00:59:59Z", "-03-29T01:00:00Z",
                      "-10-25T00:59:59Z", "-10-25T01:00:00Z", "-10-29T00:30:00Z", "-10-31T00:59:59Z", "-10-31T01:00:00Z", "-12-31T23:30:00Z"):
                d = datetime.datetime.strptime(str(r) + u, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc).astimezone(ba)
                self.assertEqual(self.volaj("TMiestny", str(r) + u), d.strftime("%Y-%m-%d %H:%M:%S"), str(r) + u)

    def test_zaverecna(self):
        def uprav(cas="2026-12-01T05:30:00Z", spojenie="2026-12-01T05:29:10Z", caka="0"):
            z = "source=d3a1c9e0-0000-4d11-9a11-ddddddddddd1;"
            h = re.sub(r"created_at=.*", "created_at=" + cas, self.srv)
            return re.sub(re.escape(z) + ".*", z + spojenie + ";" + caka, h)

        for h, m, ok in ((uprav(), 11, True), (uprav(), 12, False), (uprav(cas="2026-11-30T22:59:59Z", spojenie="2026-11-30T22:59:59Z"), 11, False),
                         (uprav(cas="2026-11-30T23:00:00Z", spojenie="2026-11-30T23:00:00Z"), 11, True), (uprav(spojenie="2026-11-30T20:00:00Z"), 11, False),
                         (uprav(spojenie="-"), 11, False), (uprav(caka="?"), 11, False), (uprav(caka="3"), 11, False)):
            raw = h.encode()
            raw += b"header_sha256=" + hashlib.sha256(raw).hexdigest().encode() + b"\n" + priklad("batch_srv_hr_example.dochs").split(b"\n", raw.count(b"\n") + 1)[-1]
            hl = vb.parse(raw)[0]
            self.assertIsNotNone(hl)
            self.assertEqual(not vb.final_problems(hl, 2026, m), ok)
            self.assertEqual(self.volaj("TFinal", h, 2026, m) == "", ok, self.volaj("TFinal", h, 2026, m))
        self.assertIn("neodoslané razenia: 3", self.volaj("TFinal", uprav(caka="3"), 2026, 11))


if __name__ == "__main__":
    unittest.main()
