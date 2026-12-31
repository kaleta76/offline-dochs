#!/usr/bin/env python3
"""Skúšky šifrovaného obalu v HR Accesse (od balíka 2.30.0): skutočné textové funkcie z mod_29_Sifrovanie spustené v LibreOffice Basic nad
zlatými súbormi kontraktu 1.11.0. Volania šifrovania Windows sa tu nedajú spustiť, tie skúša Access. Spustenie: python3 tools/test_sifrovanie.py"""
import base64
import hashlib
import os
import random
import re
import shutil
import sys
import unittest

sys.dont_write_bytecode = True
TU = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, TU)
import test_nadcas as tn  # noqa: E402

VOLANIA = """
Public Function TObal(h As String) As String
TObal = ChybaObalu(h)
End Function
Public Function TKluc(h As String) As String
TKluc = ChybaKluca(h)
End Function
Public Function TOdtl(h As String) As String
TOdtl = OdtlacokZHash(h)
End Function
Public Function TPole(h As String, k As String) As String
TPole = Pole(h, k)
End Function
Public Function TB64(h As String) As String
Dim b, c, t As String
b = ZHex(h)
t = NaB64(b)
c = ZB64(t)
TB64 = t & "|" & NaHex(c)
End Function
"""


def zdroj():
    m = tn.modul("mod_29_Sifrovanie")
    s = "Option VBASupport 1\n"
    for meno, typ, hodnota in re.findall(r"^Private Const (\w+) As (String|Long) = (.+)$", m, re.M):
        s += "Const %s As %s = %s\n" % (meno, typ, hodnota)
    f = "".join(tn.cast(m, "Function", n) for n in ("NaHex", "ZHex", "NaB64", "ZB64", "LenZnaky", "JeHex", "JeUuid", "JeInst", "JeB64z384", "Prvy", "Pole", "ChybaObalu", "ChybaKluca", "OdtlacokZHash"))
    # LibreOffice nevie vrátiť pole bajtov z funkcie a CByte zo šestnástkového textu; vo VBA je to v poriadku
    f = re.sub(r"(Function \w+\([^\n]*\)) As Byte\(\)", r"\1 As Variant", f).replace("ByRef b() As Byte", "b As Variant")
    f = f.replace('CByte("&H" & Mid$(s, 2 * i + 1, 2))', 'CLng("&H" & Mid$(s, 2 * i + 1, 2))')
    return s + f + VOLANIA


def hlava(meno):
    with open(os.path.join(TU, "..", "contract", "examples", meno), "rb") as f:
        raw = f.read()
    return raw[:raw.index(b"\nsignature=") + 1].decode("ascii")


@unittest.skipUnless(tn.uno and shutil.which("soffice"), "LibreOffice s Pythonom (uno) nie je k dispozícii")
class Sifrovanie(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        povodny, tn.zdroj = tn.zdroj, zdroj
        try:
            tn.Nadcas.setUpClass.__func__(cls)
        finally:
            tn.zdroj = povodny
        cls.obal, cls.kluc = hlava("envelope_srv_hr_example.dochsx"), hlava("key_srv_example.dochsk")

    @classmethod
    def tearDownClass(cls):
        tn.Nadcas.tearDownClass.__func__(cls)

    volaj = tn.Nadcas.volaj

    def test_zlate_subory(self):
        self.assertEqual(self.volaj("TObal", self.obal), "")
        self.assertEqual(self.volaj("TKluc", self.kluc), "")
        self.assertEqual(self.volaj("TPole", self.obal, "direction"), "SRV_HR")
        self.assertEqual(self.volaj("TPole", self.obal, "niet"), "")

    def test_zly_obal(self):
        o = self.obal
        r = o.split("\n")
        prij = [i for i, x in enumerate(r) if x.startswith("recipient=")]
        self.assertEqual(len(prij), 2)

        def riadky(zmena):
            k = list(r)
            zmena(k)
            return "\n".join(k)

        zle = [
            o[:-1], o + "x=1\n", o.replace("#DOCHS-OBAL;1", "#DOCHS-OBAL;2"), o.replace("direction=SRV_HR", "direction=srv_hr"), o.replace("stream=HR1", "stream=hr1"),
            o.replace("stream=HR1", "stream=ABCDEFGHIJKLM"), o.replace("\nsize=", "\nsize=0"), re.sub(r"size=\d+", "size=52428801", o), re.sub(r"size=\d+", "size=1234567890", o),
            re.sub(r"size=\d+", "size=", o), re.sub(r"nonce=.", "nonce=G", o), re.sub(r"nonce=.", "nonce=", o), re.sub(r"signer=.", "signer=A", o), re.sub(r"envelope_id=.", "envelope_id=E", o),
            riadky(lambda k: k.__setitem__(slice(prij[0], prij[1] + 1), [k[prij[1]], k[prij[0]]])),
            riadky(lambda k: k.insert(prij[0], k[prij[0]])), riadky(lambda k: k.__delitem__(slice(prij[0], prij[1] + 1))),
            riadky(lambda k: k.__setitem__(prij[0], k[prij[0]][:-1])), riadky(lambda k: k.__setitem__(prij[0], k[prij[0]] + ";x")),
            riadky(lambda k: k.__setitem__(slice(1, 3), [k[2], k[1]])),
        ]
        for z in zle:
            self.assertNotEqual(z, o)
            self.assertNotEqual(self.volaj("TObal", z), "", z[:120])

    def test_zly_kluc(self):
        k = self.kluc
        sign = re.search(r"sign_key=(.*)", k).group(1)
        for z in (k[:-1], k + "x=1\n", k.replace("KLUC;1", "KLUC;2"), k.replace("side=SRV", "side=srv"), re.sub(r"created_at=.*", "created_at=dnes", k), re.sub(r"enc_key=.*", "enc_key=" + sign, k),
                  re.sub(r"enc_key=....", "enc_key=", k), self.obal):
            self.assertNotEqual(self.volaj("TKluc", z), "", z[:120])

    def test_odtlacok(self):
        abc = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"
        for i in range(20):
            h = hashlib.sha256(str(i).encode()).digest()
            t = "".join(abc[b % 32] for b in h[:16])
            self.assertEqual(self.volaj("TOdtl", h.hex()), "-".join(t[j:j + 4] for j in range(0, 16, 4)))

    def test_base64(self):
        g = random.Random(5)
        for n in list(range(1, 10)) + [384, 422]:
            d = bytes(g.randrange(256) for _ in range(n))
            self.assertEqual(self.volaj("TB64", d.hex()), base64.b64encode(d).decode() + "|" + d.hex())


if __name__ == "__main__":
    unittest.main()
