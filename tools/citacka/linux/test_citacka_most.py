"""Testy linuxového mosta bez čítačky (PC/SC nahrádza atrapa).

    python3 -I tools/citacka/linux/test_citacka_most.py

Testy servera potrebujú knižnicu websockets (Ubuntu: python3-websockets); bez nej sa preskočia.
"""
from __future__ import annotations

import asyncio
import json
import os
import socket
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import citacka_most as most  # noqa: E402
import skusobny_klient as klient  # noqa: E402

try:
    import websockets  # noqa: F401

    MA_WEBSOCKETS = True
except ImportError:
    MA_WEBSOCKETS = False

CITACKA = "GHI NC001 (2019710) 00 00"
ATR = bytes.fromhex("3B8180018080")


def stav(karta: bool, pocitadlo: int = 0) -> int:
    return (most.STAV_KARTA if karta else most.STAV_PRAZDNA) | (pocitadlo << 16)


def typy(spravy):
    return [json.loads(s)["type"] for s in spravy]


class Atrapa:
    """Čítačky a karty, ktoré test mení medzi kolami."""

    def __init__(self):
        self.citacky_teraz = [CITACKA]
        self.stavy = {CITACKA: stav(False)}
        self.uid = ("04A1B2C3D4E5F6", None)
        self.chyba_pripojenia = None
        self.chyba_sluzby = None
        self.chyba_citania = None
        self.citania = 0

    def pripoj(self):
        if self.chyba_pripojenia:
            raise most.PcscChyba(self.chyba_pripojenia)

    def odpoj(self):
        pass

    def citacky(self):
        if self.chyba_sluzby:
            raise most.PcscChyba(self.chyba_sluzby)
        return list(self.citacky_teraz)

    def zmeny(self, stavy, cakanie_ms):
        if self.chyba_sluzby:
            raise most.PcscChyba(self.chyba_sluzby)
        return [
            (m, self.stavy[m], ATR if self.stavy[m] & most.STAV_KARTA else b"")
            for m, posledny in stavy
            if self.stavy[m] != posledny
        ]

    def precitaj(self, meno):
        self.citania += 1
        if self.chyba_citania:
            raise self.chyba_citania
        return self.uid


class SledovacTest(unittest.TestCase):
    def setUp(self):
        self.t = 0.0
        self.zdroj = Atrapa()
        self.zapisy = []
        self.sledovac = most.Sledovac(
            self.zdroj, lambda text, uroven=6: self.zapisy.append(text), cas=lambda: self.t, spi=lambda s: None
        )

    def krok(self, posun=3.0):
        self.t += posun
        return self.sledovac.krok()

    def test_karta_priloha_a_odlozenie(self):
        self.assertEqual(typy(self.krok()), ["status"])
        self.zdroj.stavy[CITACKA] = stav(True, 1)
        spravy = self.krok()
        self.assertEqual(typy(spravy), ["status", "card"])
        karta = json.loads(spravy[1])
        self.assertEqual(karta, {"v": 1, "type": "card", "uid": "04A1B2C3D4E5F6", "atr": "3B8180018080", "reader": CITACKA})
        self.assertEqual(self.sledovac.obraz().posledna, spravy[1])
        self.assertEqual(self.krok(), [])  # tá istá karta sa neohlási dvakrát
        self.zdroj.stavy[CITACKA] = stav(False, 2)
        self.assertEqual(typy(self.krok()), ["removed", "status"])
        self.assertIsNone(self.sledovac.obraz().posledna)

    def test_zaznam_nema_cele_uid(self):
        self.zdroj.stavy[CITACKA] = stav(True, 1)
        self.krok()
        vsetko = " ".join(self.zapisy)
        self.assertIn("UID …E5F6", vsetko)
        self.assertNotIn("04A1B2C3D4E5F6", vsetko)

    def test_vymena_karty_medzi_kolami(self):
        self.zdroj.stavy[CITACKA] = stav(True, 1)
        self.krok()
        self.zdroj.stavy[CITACKA] = stav(True, 3)
        self.zdroj.uid = ("11223344", None)
        spravy = self.krok()
        self.assertEqual(typy(spravy), ["removed", "status", "status", "card"])
        self.assertEqual(json.loads(spravy[-1])["uid"], "11223344")

    def test_chyba_karty_sa_hlasi_raz_a_skusa_znova(self):
        self.krok()
        self.zdroj.stavy[CITACKA] = stav(True, 1)
        self.zdroj.chyba_citania = most.PcscChyba("karta neodpovedá")
        self.assertEqual(typy(self.krok()), ["error"])
        self.assertEqual(self.krok(), [])
        self.assertEqual(self.zdroj.citania, 2)
        self.zdroj.chyba_citania = None
        self.assertEqual(typy(self.krok()), ["status", "card"])

    def test_karta_odlozena_pocas_citania(self):
        self.krok()
        self.zdroj.stavy[CITACKA] = stav(True, 1)
        self.zdroj.chyba_citania = most.KartaPrec()
        self.assertEqual(self.krok(), [])

    def test_necitatelne_uid(self):
        self.krok()
        self.zdroj.stavy[CITACKA] = stav(True, 1)
        self.zdroj.uid = (None, "čítačka nevydala číslo karty (SW 6A81)")
        self.assertEqual(typy(self.krok()), ["status", "error"])
        self.assertEqual(self.krok(), [])  # znova až po odložení karty
        self.assertEqual(self.zdroj.citania, 1)

    def test_neobvykla_dlzka(self):
        self.zdroj.stavy[CITACKA] = stav(True, 1)
        self.zdroj.uid = ("0102030405", None)
        spravy = self.krok()
        self.assertIn("Neobvyklá dĺžka", json.loads(spravy[-1])["message"])

    def test_vytiahnuta_citacka(self):
        self.zdroj.stavy[CITACKA] = stav(True, 1)
        self.krok()
        self.zdroj.citacky_teraz = []
        spravy = self.krok()
        # „status“ pred „error“: správa o stave hlásenie v paneli maže
        self.assertEqual(typy(spravy), ["removed", "status", "error"])
        self.assertEqual(json.loads(spravy[-1])["message"], most.TEXT_BEZ_CITACKY)
        self.assertEqual(self.sledovac.obraz().chyba, most.TEXT_BEZ_CITACKY)
        self.assertEqual(self.krok(), [])
        self.zdroj.citacky_teraz = [CITACKA]
        self.zdroj.stavy[CITACKA] = stav(False, 5)
        self.assertEqual(typy(self.krok()), ["status"])
        self.assertIsNone(self.sledovac.obraz().chyba)

    def test_citacka_chyba_uz_pri_starte(self):
        self.zdroj.citacky_teraz = []
        self.assertEqual(typy(self.krok()), ["error"])
        self.assertEqual(typy(self.sledovac.obraz().uvodne_spravy()), ["hello", "status", "error"])

    def test_pad_a_navrat_sluzby_kariet(self):
        self.zdroj.stavy[CITACKA] = stav(True, 1)
        self.krok()
        self.zdroj.chyba_sluzby = "Service not available."
        self.assertEqual(typy(self.krok()), ["removed", "status", "error"])
        self.zdroj.chyba_sluzby = None
        self.zdroj.stavy[CITACKA] = stav(False, 0)
        spravy = self.krok()
        self.assertEqual(typy(spravy), ["status"])
        self.assertEqual(json.loads(spravy[-1])["readers"], [CITACKA])
        self.assertIsNone(self.sledovac.obraz().chyba)

    def test_sluzba_nebezi_hlasi_raz(self):
        self.zdroj.chyba_pripojenia = "Service not available."
        self.assertEqual(typy(self.krok()), ["error"])
        self.assertEqual(self.krok(), [])
        self.zdroj.chyba_pripojenia = None
        self.assertEqual(typy(self.krok()), ["status"])

    def test_simulacia(self):
        sim = most.SimulovaneCitacky(cas=lambda: self.t, spi=lambda s: None)
        self.sledovac.zdroj = sim
        self.assertEqual(typy(self.krok(0.5)), ["status"])
        self.assertEqual(typy(self.krok(3.0)), ["status", "card"])
        self.assertEqual(typy(self.krok(3.0)), ["removed", "status"])


class ChybyTest(unittest.TestCase):
    def test_text_chyby(self):
        # pyscard vracia kód ako kladné alebo záporné číslo podľa platformy
        for kod in (0x8010006A, 0x8010006A - 0x100000000):
            self.assertIn("polkit", most.text_chyby(kod, "Access denied."))
        self.assertEqual(most.text_chyby(0x80100001, "Internal error."), "Internal error. (0x80100001)")


class UidTest(unittest.TestCase):
    def odpovede(self, *hex_odpovede):
        poslane = []
        zoznam = [bytes.fromhex(h) for h in hex_odpovede]

        def posli(apdu):
            poslane.append(apdu)
            return zoznam.pop(0)

        return posli, poslane

    def test_ok(self):
        posli, poslane = self.odpovede("04A1B2C39000")
        self.assertEqual(most.precitaj_uid(posli), ("04A1B2C3", None))
        self.assertEqual(poslane, [[0xFF, 0xCA, 0, 0, 0]])

    def test_zla_dlzka_6c(self):
        posli, poslane = self.odpovede("6C07", "04A1B2C3D4E5F69000")
        self.assertEqual(most.precitaj_uid(posli)[0], "04A1B2C3D4E5F6")
        self.assertEqual(poslane[1][4], 7)

    def test_odmietnutie(self):
        posli, _ = self.odpovede("6A81", "6A81", "6A81", "6A81")
        uid, chyba = most.precitaj_uid(posli)
        self.assertIsNone(uid)
        self.assertIn("6A81", chyba)

    def test_kratka_odpoved_a_chyba_prenosu(self):
        posli, _ = self.odpovede("90")
        self.assertIsNone(most.precitaj_uid(posli)[0])

        def zlyha(apdu):
            raise most.PcscChyba("karta odpojená")

        self.assertIn("prenos zlyhal", most.precitaj_uid(zlyha)[1])


class PristupTest(unittest.TestCase):
    POVOLENE = ("https://offline-dochs.lovable.app",)

    def stav_pre(self, host="127.0.0.1:8765", upgrade="websocket", origin=POVOLENE[0]):
        return most.over_poziadavku(host, upgrade, origin, 8765, self.POVOLENE)[0]

    def test_pravidla(self):
        self.assertEqual(self.stav_pre(), 101)
        self.assertEqual(self.stav_pre(host="localhost:8765"), 101)
        self.assertEqual(self.stav_pre(origin=""), 101)  # nie prehliadač, rovnako ako vo Windows
        self.assertEqual(self.stav_pre(origin=self.POVOLENE[0] + "/"), 101)
        self.assertEqual(self.stav_pre(origin="https://zla.example"), 403)
        self.assertEqual(self.stav_pre(origin="null"), 403)
        self.assertEqual(self.stav_pre(host="zla.example:8765"), 403)  # presmerovanie DNS
        self.assertEqual(self.stav_pre(host=""), 403)
        self.assertEqual(self.stav_pre(upgrade="", origin=""), 200)

    def test_argumenty(self):
        self.assertEqual(most.argumenty([]).povolene, [most.PREDVOLENY_POVOD])
        self.assertEqual(most.argumenty(["--povolene", "https://a.example"]).povolene, ["https://a.example"])


class KlientVypisTest(unittest.TestCase):
    def test_uid_skratene(self):
        s = most.msg_card("04A1B2C3", "3B80", "X")
        self.assertIn("…B2C3", klient.riadok(s))
        self.assertNotIn("04:A1", klient.riadok(s))
        self.assertIn("04:A1:B2:C3", klient.riadok(s, cele_uid=True))
        self.assertIsNone(klient.riadok(most.msg_ping()))


@unittest.skipUnless(MA_WEBSOCKETS, "chýba knižnica websockets")
class ServerTest(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        self.zdroj = Atrapa()
        zapis = lambda text, uroven=6: None  # noqa: E731
        self.server = most.Server(self.port, ["https://offline-dochs.lovable.app"], zapis)
        self.stop = asyncio.Event()
        pripraveny = asyncio.Event()
        sledovac = most.Sledovac(self.zdroj, zapis, spi=lambda s: __import__("time").sleep(min(s, 0.02)))
        self.uloha = asyncio.ensure_future(most.bez(sledovac, self.server, self.stop, pripraveny))
        await asyncio.wait_for(pripraveny.wait(), 5)

    async def asyncTearDown(self):
        self.stop.set()
        await asyncio.wait_for(self.uloha, 10)

    def pripoj(self, **kw):
        from websockets.legacy.client import connect

        kw.setdefault("origin", "https://offline-dochs.lovable.app")
        return connect(f"ws://127.0.0.1:{self.port}/", **kw)

    async def dalsia(self, spojenie, typ):
        while True:
            m = json.loads(await asyncio.wait_for(spojenie.recv(), 8))
            if m["type"] == typ:
                return m

    async def test_uvod_karta_a_ping(self):
        async with self.pripoj() as a:
            self.assertEqual((await self.dalsia(a, "hello"))["version"], most.VERZIA)
            self.zdroj.stavy[CITACKA] = stav(True, 1)
            self.assertEqual((await self.dalsia(a, "card"))["uid"], "04A1B2C3D4E5F6")
            # neskôr pripojená stránka dostane ležiacu kartu
            async with self.pripoj() as b:
                self.assertEqual((await self.dalsia(b, "card"))["uid"], "04A1B2C3D4E5F6")
            await a.send("čokoľvek")  # od stránky sa nič nespracúva
            await self.dalsia(a, "ping")

    async def test_cudzia_stranka_a_host(self):
        from websockets.exceptions import InvalidStatusCode

        for kw in ({"origin": "https://zla.example"}, {"extra_headers": {"Host": "zla.example"}}):
            with self.assertRaises((InvalidStatusCode, ValueError, OSError)):
                async with self.pripoj(**kw):
                    pass

    async def test_obycajne_get(self):
        citaj, pis = await asyncio.open_connection("127.0.0.1", self.port)
        pis.write(f"GET / HTTP/1.1\r\nHost: 127.0.0.1:{self.port}\r\nConnection: close\r\n\r\n".encode())
        odpoved = await asyncio.wait_for(citaj.read(), 5)
        pis.close()
        self.assertTrue(odpoved.startswith(b"HTTP/1.1 200"))
        self.assertIn("beží".encode(), odpoved)

    async def test_len_slucka(self):
        try:
            adresy = [a for a in socket.gethostbyname_ex(socket.gethostname())[2] if not a.startswith("127.")]
        except OSError:
            adresy = []
        if not adresy:
            self.skipTest("počítač nemá inú adresu ako slučku")
        for adresa in adresy:
            with self.assertRaises(OSError):
                await asyncio.wait_for(asyncio.open_connection(adresa, self.port), 2)


if __name__ == "__main__":
    unittest.main()
