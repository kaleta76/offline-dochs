#!/usr/bin/env python3
"""Testy overovača dávok (kontrakt 1.10.0). Spustenie: python3 -I contract/tools/test_verify_batch.py"""
import hashlib
import importlib.util
import os
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
_spec = importlib.util.spec_from_file_location("build_batch_examples", os.path.join(HERE, "build_batch_examples.py"))
ex = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ex)
vb = ex.vb
SRV, _CLI, HR, REC = ex.examples().values()
CSV = [("punches_202611.csv", ex.read("punches_example.csv")), ("voids_202611.csv", ex.read("voids_example.csv"))]
SHA = "a" * 64


def errors(raw):
    return vb.check(raw)[2]


def srv(files=CSV, sources=(), receipts=(), **zmeny):
    h = ex.head("BATCH", "SRV_HR", ex.GEN_SRV, 12, ex.B_SRV, "2026-12-01T05:30:00Z", "-")
    h.update(zmeny)
    return vb.build(h, files, sources, receipts)


def empty(name):
    raw = dict(CSV)[name].removeprefix(b"\xef\xbb\xbf").split(b"\r\n", 1)[0] + b"\r\n"
    return b"\xef\xbb\xbf" + raw + b"#END;rows=0;sha256=" + hashlib.sha256(raw).hexdigest().encode() + b"\r\n"


class Obal(unittest.TestCase):
    def test_zlate_subory(self):
        for raw in (SRV, HR, REC):
            self.assertEqual(errors(raw), [])
        self.assertEqual(vb.parse(SRV)[1], CSV)

    def test_kazdy_zmeneny_chybajuci_alebo_pridany_bajt_sa_zisti(self):
        for raw in (SRV, REC):
            for i in range(0, len(raw), 7):
                self.assertTrue(vb.parse(raw[:i] + bytes([raw[i] ^ 1]) + raw[i + 1:])[2], i)
                self.assertTrue(vb.parse(raw[:i])[2], i)
            self.assertTrue(vb.parse(raw + b"\n")[2])

    def test_prevod_koncov_riadkov_sa_zisti(self):
        self.assertTrue(errors(SRV.replace(b"\n", b"\r\n")))
        self.assertTrue(errors(SRV.replace(b"\r\n", b"\n")))

    def test_ina_verzia_a_cudzi_subor(self):
        self.assertIn("verzia", errors(SRV.replace(b"DAVKA;1", b"DAVKA;2", 1))[0])
        self.assertIn("nie je dávka", errors(CSV[0][1])[0])
        self.assertTrue(errors(b""))

    def test_hlavicka_ma_presne_kluce(self):
        def znova(a, b):
            text = SRV[:SRV.index(b"header_sha256=")]
            self.assertIn(a, text)
            text = text.replace(a, b, 1)
            return text + b"header_sha256=" + hashlib.sha256(text).hexdigest().encode() + SRV[SRV.index(b"\n", SRV.index(b"header_sha256=")):]
        self.assertEqual(errors(znova(b"seq=12", b"seq=13")), [])
        self.assertTrue(errors(znova(b"seq=12\n", b"seq=12\nmeno=x\n")))
        self.assertTrue(errors(znova(b"stream=HR1\n", b"")))
        self.assertTrue(errors(znova(b"kind=BATCH\n", b"kind=BATCH\nkind=BATCH\n")))
        self.assertTrue(errors(znova(b"stream=HR1", "stream=HRČ".encode())))

    def test_hodnoty(self):
        for zmena in ({"seq": 0}, {"seq": "012"}, {"seq": -1}, {"seq": 2147483648}, {"stream": "hr1"}, {"stream": "../X"}, {"direction": "X"}, {"kind": "X"},
                      {"batch_id": "x"}, {"organization_id": ex.ORG.upper()}, {"created_at": "2026-12-01T05:30:00"},
                      {"created_at": "2026-13-01T05:30:00Z"}, {"last_processed": "0"}, {"last_processed": f"{ex.GEN_HR};0;{ex.B_HR}"}):
            self.assertTrue(errors(srv(**zmena)), zmena)

    def test_nazvy_suborov(self):
        for files in ([], CSV[:1], CSV[1:], CSV + CSV[:1], CSV + [("..\\x.csv", b"")], [("punches_20261130_2030.csv", CSV[0][1])],
                      [("punches_202613.csv", b""), ("voids_202613.csv", b"")], CSV + [("dochs_config.json", b"{}")]):
            self.assertTrue(errors(srv(files)), [n for n, _ in files])
        self.assertTrue(errors(srv(direction="HR_SRV")))

    def test_zneplatnenia_razeni_z_klienta(self):
        raw = ex.read("client_voids_example.csv")
        text = raw[3:raw.index(b"#END;")]

        def subor(t, n=2):
            return ("client_voids.csv", t + f"#END;rows={n};sha256={hashlib.sha256(t).hexdigest()}\r\n".encode())

        self.assertEqual(errors(srv([subor(text)])), [])
        self.assertEqual(errors(srv(CSV + [subor(text)])), [])
        self.assertTrue(errors(srv([subor(text)] * 2)))
        self.assertTrue(errors(srv([subor(text, 3)])))
        self.assertTrue(errors(srv([("client_voids_202612.csv", raw)])))
        r = text.split(b"\r\n")
        self.assertTrue(errors(srv([subor(b"\r\n".join([r[0], r[1], r[1], b""]))])))
        for a, b in ((b"07:02:11", b"25:02:11"), (b'"IN"', b'"Z"'), (b'"WORK"', b'"work"'), (b"00123456", b"Jan Novak"), (b"T18:20:00Z", b"T18:20:00"), (b"0b6f2f0e", b"1b6f2f0e"),
                     (b"voided_at_utc", b"voided_at_utc;reason")):
            self.assertIn(a, text)
            self.assertTrue(errors(srv([subor(text.replace(a, b, 1))])), a)

    def test_potvrdenie_bez_suborov(self):
        r = (ex.B_HR, SHA, "RECEIVED", "2026-12-01T05:00:00Z", 0, 0, 0, 0, "-")
        self.assertEqual(errors(srv([], receipts=[r], kind="RECEIPT", seq=0)), [])
        self.assertTrue(errors(srv([], kind="RECEIPT", seq=0)))
        self.assertTrue(errors(srv([], receipts=[r], kind="RECEIPT", seq=1)))
        self.assertTrue(errors(srv(CSV, receipts=[r], kind="RECEIPT", seq=0)))
        self.assertTrue(errors(srv([], receipts=[r])))


class Obsah(unittest.TestCase):
    def test_ina_organizacia(self):
        self.assertIn("iná organizácia", " ".join(errors(srv(organization_id=ex.GEN_HR))))
        h = ex.head("BATCH", "HR_SRV", ex.GEN_HR, 7, ex.B_HR, "2026-12-01T08:00:00Z", "-")
        h["organization_id"] = ex.GEN_HR
        self.assertIn("iná organizácia", " ".join(errors(vb.build(h, [("dochs_closures.json", ex.read("closures_example.json"))]))))

    def test_chyba_vo_vlozenom_subore(self):
        self.assertTrue(errors(srv([(CSV[0][0], CSV[0][1].replace(b"DOCTOR", b"TRIP__", 1).replace(b"WORK", b"PRIV", 1)), CSV[1]])))
        h = ex.head("BATCH", "HR_SRV", ex.GEN_HR, 7, ex.B_HR, "2026-12-01T08:00:00Z", "-")
        for b in (b"{", b"[]", b"{}", b"\xff"):
            self.assertTrue(errors(vb.build(h, [("dochs_closures.json", b)])), b)

    def test_mesiac_bez_razeni_je_platny(self):
        prazdne = [("punches_202612.csv", empty("punches_202611.csv")), ("voids_202612.csv", empty("voids_202611.csv"))]
        self.assertEqual(errors(srv(CSV + prazdne)), [])


class Potvrdenia(unittest.TestCase):
    def test_riadok_potvrdenia(self):
        t = "2026-12-01T05:00:00Z"
        ok = [(ex.B_HR, SHA, "PROCESSED", t, 5, 2, 1, 1, "-"), (ex.B_HR, SHA, "REJECTED", t, 0, 0, 0, 0, "DAMAGED"), (ex.B_HR, SHA, "SUPERSEDED", t, 0, 0, 0, 0, "-")]
        zle = [(ex.B_HR, SHA, "REJECTED", t, 0, 0, 0, 0, "-"), (ex.B_HR, SHA, "PROCESSED", t, 1, 0, 0, 0, "CONTENT"),
               (ex.B_HR, SHA, "REJECTED", t, 0, 0, 0, 0, "volny text"), (ex.B_HR, SHA, "RECEIVED", t, 1, 0, 0, 0, "-"),
               (ex.B_HR, "x", "RECEIVED", t, 0, 0, 0, 0, "-"), (ex.B_HR, SHA, "RECEIVED", t, 0, 0, 0, 0)]
        for r in ok:
            self.assertEqual(errors(srv(receipts=[r])), [], r)
        for r in zle:
            self.assertTrue(errors(srv(receipts=[r])), r)
        self.assertTrue(errors(srv(receipts=ok[:2])))   # jedna dávka dvakrát

    def test_kod(self):
        # pevné hodnoty: rovnaké musí dať server aj Access
        self.assertEqual(vb.receipt_code(ex.B_SRV, SHA, "PROCESSED"), KODY[0])
        self.assertEqual(vb.receipt_code(ex.B_SRV, SHA, "REJECTED"), KODY[1])
        self.assertEqual(len({vb.receipt_code(b, s, r) for b in (ex.B_SRV, ex.B_HR) for s in (SHA, "b" * 64) for r in vb.RESULTS}), 16)
        self.assertEqual(vb.normalize_code(" o1il0 abcde"), "01110-ABCDE")


KODY = ("0S4PP-HDPXK", "44YM0-XT30K")


class Zaverecna(unittest.TestCase):
    K = ex.KIOSK

    def dovody(self, sources, **zmeny):
        return vb.final_problems(vb.parse(srv(sources=sources, **zmeny))[0], 2026, 11)

    def test_koniec_mesiaca_v_bratislave(self):
        self.assertEqual(str(vb.month_end_utc(2026, 12)), "2026-12-31 23:00:00")
        self.assertEqual(str(vb.month_end_utc(2026, 3)), "2026-03-31 22:00:00")
        self.assertEqual(str(vb.month_end_utc(2026, 9)), "2026-09-30 22:00:00")
        self.assertEqual(str(vb.month_end_utc(2026, 10)), "2026-10-31 23:00:00")

    def test_zaverecna(self):
        self.assertEqual(self.dovody([(self.K, "2026-11-30T23:00:00Z", 0)], created_at="2026-11-30T23:00:00Z"), [])
        self.assertEqual(self.dovody([]), [])   # organizácia bez kiosku

    def test_nie_je_zaverecna(self):
        for sources, zmeny in (([], {"created_at": "2026-11-30T22:59:59Z"}), ([(self.K, "-", 0)], {}), ([(self.K, "2026-11-30T22:59:59Z", 0)], {}),
                               ([(self.K, "2026-12-01T05:00:00Z", 2)], {}), ([(self.K, "2026-12-01T05:00:00Z", "?")], {})):
            self.assertEqual(len(self.dovody(sources, **zmeny)), 1, sources)
        self.assertTrue(vb.final_problems(vb.parse(SRV)[0], 2026, 12))
        self.assertTrue(vb.final_problems(vb.parse(HR)[0], 2026, 11))


class Prikaz(unittest.TestCase):
    def test_cli(self):
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "x.dochs")
            with open(p, "wb") as fh:
                fh.write(SRV)

            def run(*a):
                return subprocess.run([sys.executable, "-I", os.path.join(HERE, "verify_batch.py"), *a], capture_output=True).returncode
            self.assertEqual(run(p, "--final", "2026-11", "--code", "--extract", d), 0)
            with open(os.path.join(d, "punches_202611.csv"), "rb") as fh:
                self.assertEqual(fh.read(), CSV[0][1])
            self.assertEqual(run(p, "--final", "2026-12"), 1)
            self.assertEqual(run(p, "--final"), 1)
            with open(p, "ab") as fh:
                fh.write(b"x")
            self.assertEqual(run(p), 1)


if __name__ == "__main__":
    unittest.main()
