"""Testy virtuálneho mosta (bez čítačky, bez cudzích knižníc).

    python3 -I tools/test_kiosk/test_virtualny_most.py

Klient WebSocketu je v teste vlastný (štandardná knižnica), preto sa navyše, ak je nainštalovaná knižnica websockets
(Ubuntu: python3-websockets), skúša spojenie jej klientom, ktorý skúšobné nástroje skutočného mosta používajú aj inak.
"""
from __future__ import annotations

import asyncio
import base64
import json
import os
import re
import subprocess
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import virtualny_most as vm  # noqa: E402

try:
    import websockets  # noqa: F401

    MA_WEBSOCKETS = True
except ImportError:
    MA_WEBSOCKETS = False

POVOD = "https://kiosk.example"
UID = "04A1B2C3D4E5F6"


# ---------------------------------------------------------------------------------------------------------------------
# Pomôcky: klient WebSocketu a HTTP z asyncio streamov
# ---------------------------------------------------------------------------------------------------------------------
KLUC = base64.b64encode(b"0123456789abcdef").decode()


async def otvor(port, hlavicky=None, host=None, povod=POVOD, cesta="/"):
    """Pošle požiadavku a vráti (stav, hlavičky, citac, pisac) po prečítaní hlavičky odpovede."""
    citac, pisac = await asyncio.open_connection("127.0.0.1", port)
    h = {
        "Host": host or f"127.0.0.1:{port}",
        "Upgrade": "websocket",
        "Connection": "Upgrade",
        "Sec-WebSocket-Key": KLUC,
        "Sec-WebSocket-Version": "13",
    }
    if povod is not None:
        h["Origin"] = povod
    h.update(hlavicky or {})
    h = {k: v for k, v in h.items() if v is not None}
    pisac.write((f"GET {cesta} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h.items()) + "\r\n").encode())
    surove = await asyncio.wait_for(citac.readuntil(b"\r\n\r\n"), 3)
    riadky = surove.decode("latin-1").split("\r\n")
    stav = int(riadky[0].split(" ")[1])
    odpoved = {r.split(":", 1)[0].lower(): r.split(":", 1)[1].strip() for r in riadky[1:] if ":" in r}
    return stav, odpoved, citac, pisac


async def cakaj_ramec(citac, cas=3):
    """Rámec od servera (nemaskovaný) → (opcode, dáta)."""
    h = await asyncio.wait_for(citac.readexactly(2), cas)
    assert h[1] & 0x80 == 0, "server nesmie maskovať"
    n = h[1] & 0x7F
    if n == 126:
        n = int.from_bytes(await citac.readexactly(2), "big")
    elif n == 127:
        n = int.from_bytes(await citac.readexactly(8), "big")
    return h[0] & 0x0F, await citac.readexactly(n)


async def cakaj_spravu(citac, cas=3):
    opcode, data = await cakaj_ramec(citac, cas)
    assert opcode == 0x1, f"očakával sa text, prišlo {opcode}"
    return json.loads(data.decode())


async def cakaj_spravy(citac, pocet, cas=3):
    return [await cakaj_spravu(citac, cas) for _ in range(pocet)]


def klientsky_ramec(opcode, data=b"", maskovat=True, dlzka=None):
    n = len(data) if dlzka is None else dlzka
    h = bytes([0x80 | opcode])
    maska = b"\x01\x02\x03\x04"
    if n < 126:
        h += bytes([(0x80 if maskovat else 0) | n])
    elif n < 65536:
        h += bytes([(0x80 if maskovat else 0) | 126]) + n.to_bytes(2, "big")
    else:
        h += bytes([(0x80 if maskovat else 0) | 127]) + n.to_bytes(8, "big")
    if maskovat:
        return h + maska + bytes(b ^ maska[i % 4] for i, b in enumerate(data))
    return h + data


async def http_get(port, cesta, hlavicky=None, host=None, metoda="GET"):
    citac, pisac = await asyncio.open_connection("127.0.0.1", port)
    h = {"Host": host or f"127.0.0.1:{port}", "Connection": "close"}
    h.update(hlavicky or {})
    pisac.write((f"{metoda} {cesta} HTTP/1.1\r\n" + "".join(f"{k}: {v}\r\n" for k, v in h.items()) + "\r\n").encode())
    surove = await asyncio.wait_for(citac.read(), 3)
    pisac.close()
    hlava, _, telo = surove.partition(b"\r\n\r\n")
    stav = int(hlava.split(b" ")[1])
    try:
        return stav, json.loads(telo.decode())
    except ValueError:
        return stav, telo.decode()


def typy(spravy):
    return [s["type"] for s in spravy]


class ZakladTestu(unittest.IsolatedAsyncioTestCase):
    ping_s = 5.0

    async def asyncSetUp(self):
        self.most = vm.VirtualnyMost(0, 0, [POVOD], ping_s=self.ping_s)
        await self.most.spusti()
        self.ws = self.most.port
        self.ri = self.most.riadiaci_port
        self.spojenia = []

    async def asyncTearDown(self):
        for pisac in self.spojenia:
            pisac.close()
        await self.most.zastav()

    async def pripoj(self, **kw):
        stav, hlavicky, citac, pisac = await otvor(self.ws, **kw)
        self.spojenia.append(pisac)
        self.assertEqual(stav, 101, hlavicky)
        return citac, pisac

    async def riad(self, cesta, *a, **kw):
        return await http_get(self.ri, cesta, *a, **kw)


# ---------------------------------------------------------------------------------------------------------------------
# Čisté funkcie
# ---------------------------------------------------------------------------------------------------------------------
class PomocneFunkcie(unittest.TestCase):
    def test_uid(self):
        self.assertEqual(vm.normalizuj_uid("04:a1:b2:c3:d4:e5:f6"), UID)
        self.assertEqual(vm.normalizuj_uid(" 04a1b2c3 "), "04A1B2C3")
        self.assertEqual(len(vm.normalizuj_uid("0" * 20)), 20)
        for zle in ("", "0123", "04A1B2C3D4", "04A1B2C3D4E5F6A7", "ZZ" * 4, "0" * 22):
            self.assertIsNone(vm.normalizuj_uid(zle), zle)

    def test_nahodne_uid(self):
        a, b = vm.nahodne_uid(), vm.nahodne_uid()
        self.assertRegex(a, r"^04[0-9A-F]{12}$")
        self.assertNotEqual(a, b)

    def test_rovnaka_kontrola_ako_stranka(self):
        # src/lib/card-reader.ts: /^(?:[0-9A-F]{2}){4,10}$/ a dĺžka 8, 14 alebo 20
        for uid in (vm.nahodne_uid(), "04A1B2C3", "0" * 20):
            self.assertTrue(re.match(r"^(?:[0-9A-F]{2}){4,10}$", uid) and len(uid) in (8, 14, 20))

    def test_ramce(self):
        self.assertEqual(vm.ramec_text("ahoj"), b"\x81\x04ahoj")
        self.assertEqual(vm.ramec_text("x" * 125)[:2], b"\x81\x7d")
        self.assertEqual(vm.ramec_text("x" * 126)[:4], b"\x81\x7e\x00\x7e")
        self.assertEqual(vm.ramec_text("x" * 70000)[:10], b"\x81\x7f" + (70000).to_bytes(8, "big"))
        self.assertEqual(vm.ramec_zatvorenia(1009), b"\x88\x02\x03\xf1")

    def test_rozbor_poziadavky(self):
        metoda, ciel, h = vm.rozober_poziadavku(b"GET /tap?karta=A1 HTTP/1.1\r\nHost: a\r\nX-Test:  1 \r\n\r\n")
        self.assertEqual((metoda, ciel, h), ("GET", "/tap?karta=A1", {"host": "a", "x-test": "1"}))
        for zle in (b"GET /\r\n\r\n", b"GET / HTTP/2\r\n\r\n", b"GET / HTTP/1.1\r\nbez dvojbodky\r\n\r\n", b"GET / HTTP/1.1\r\n Host: a\r\n\r\n"):
            self.assertIsNone(vm.rozober_poziadavku(zle), zle)


# ---------------------------------------------------------------------------------------------------------------------
# WebSocket: podanie ruky a správy
# ---------------------------------------------------------------------------------------------------------------------
class PodanieRuky(ZakladTestu):
    async def test_povoleny_povod_dostane_hello_a_status(self):
        citac, _ = await self.pripoj()
        hello, status = await cakaj_spravy(citac, 2)
        self.assertEqual(hello, {"v": 1, "type": "hello", "bridge": "virtualny-most", "version": vm.VERZIA})
        self.assertEqual(status, {"v": 1, "type": "status", "readers": [vm.NAZOV_CITACKY], "card": False})
        self.assertLessEqual(len(hello["bridge"]), 40)
        self.assertLessEqual(len(hello["version"]), 20)

    async def test_accept_sedi_s_rfc(self):
        # príklad z RFC 6455 časť 1.3: kľúč dGhlIHNhbXBsZSBub25jZQ== → s3pPLMBiTxaQ9kYGzzhZRbK+xOo=
        stav, h, _, pisac = await otvor(self.ws, {"Sec-WebSocket-Key": "dGhlIHNhbXBsZSBub25jZQ=="})
        self.spojenia.append(pisac)
        self.assertEqual((stav, h["sec-websocket-accept"]), (101, "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="))

    async def test_bez_hlavicky_origin_je_povolene_ako_pri_skutocnom_moste(self):
        stav, *_rest, pisac = await otvor(self.ws, povod=None)
        self.spojenia.append(pisac)
        self.assertEqual(stav, 101)

    async def test_cudzi_povod_sa_odmietne(self):
        stav, *_ = await otvor(self.ws, povod="https://cudzia.example")
        self.assertEqual(stav, 403)

    async def test_povod_s_lomkou_na_konci_je_povoleny(self):
        stav, *_rest, pisac = await otvor(self.ws, povod=POVOD + "/")
        self.spojenia.append(pisac)
        self.assertEqual(stav, 101)

    async def test_cudzi_host_sa_odmietne(self):
        for host in ("evil.example", f"evil.example:{self.ws}", "127.0.0.1", f"127.0.0.1:{self.ws + 1}"):
            stav, *_ = await otvor(self.ws, host=host)
            self.assertEqual(stav, 403, host)

    async def test_localhost_je_povoleny_host(self):
        stav, *_rest, pisac = await otvor(self.ws, host=f"localhost:{self.ws}")
        self.spojenia.append(pisac)
        self.assertEqual(stav, 101)

    async def test_bez_websocketu_je_len_text(self):
        stav, h, citac, _ = await otvor(self.ws, {"Upgrade": None, "Connection": "close", "Sec-WebSocket-Key": None, "Sec-WebSocket-Version": None})
        self.assertEqual(stav, 200)
        self.assertIn("virtualny-most", (await citac.read()).decode())

    async def test_chybny_kluc_alebo_verzia_je_400(self):
        for zle in ({"Sec-WebSocket-Key": "nie-je-base64!"}, {"Sec-WebSocket-Key": base64.b64encode(b"kratky").decode()}, {"Sec-WebSocket-Version": "8"}, {"Connection": "keep-alive"}):
            stav, *_ = await otvor(self.ws, zle)
            self.assertEqual(stav, 400, zle)

    async def test_post_je_405(self):
        citac, pisac = await asyncio.open_connection("127.0.0.1", self.ws)
        pisac.write(f"POST / HTTP/1.1\r\nHost: 127.0.0.1:{self.ws}\r\n\r\n".encode())
        self.assertIn(b" 405 ", await asyncio.wait_for(citac.readline(), 3))
        pisac.close()


class Spravy(ZakladTestu):
    async def uvod(self):
        citac, pisac = await self.pripoj()
        await cakaj_spravy(citac, 2)
        return citac, pisac

    async def test_priloz_a_odloz(self):
        citac, _ = await self.uvod()
        stav, o = await self.riad(f"/tap?uid={UID}")
        self.assertEqual((stav, o["ok"], o["uid"], o["vymenena"]), (200, True, "…E5F6", False))
        status, karta = await cakaj_spravy(citac, 2)
        self.assertEqual(status, {"v": 1, "type": "status", "readers": [vm.NAZOV_CITACKY], "card": True})
        self.assertEqual(karta, {"v": 1, "type": "card", "uid": UID, "atr": vm.ATR, "reader": vm.NAZOV_CITACKY})
        stav, o = await self.riad("/remove")
        self.assertEqual((stav, o["zmena"]), (200, True))
        self.assertEqual(typy(await cakaj_spravy(citac, 2)), ["removed", "status"])
        stav, o = await self.riad("/remove")
        self.assertEqual((stav, o["zmena"]), (200, False))  # už nič neleží

    async def test_vymena_karty_najprv_odlozi_povodnu(self):
        citac, _ = await self.uvod()
        await self.riad("/tap?uid=04A1B2C3")
        await cakaj_spravy(citac, 2)
        stav, o = await self.riad("/tap?uid=04FFEEDD")
        self.assertTrue(o["vymenena"])
        spravy = await cakaj_spravy(citac, 4)
        self.assertEqual(typy(spravy), ["removed", "status", "status", "card"])
        self.assertEqual(spravy[3]["uid"], "04FFEEDD")

    async def test_pomenovana_karta_ma_stale_uid(self):
        citac, _ = await self.uvod()

        async def uid_karty(meno):
            await self.riad(f"/tap?karta={meno}")
            _status, karta = await cakaj_spravy(citac, 2)
            await self.riad("/remove")
            await cakaj_spravy(citac, 2)
            return karta["uid"]

        a1, a1_znova, a2 = await uid_karty("A1"), await uid_karty("A1"), await uid_karty("A2")
        self.assertEqual(a1, a1_znova)
        self.assertNotEqual(a1, a2)
        for uid in (a1, a2):
            self.assertRegex(uid, r"^04[0-9A-F]{12}$")

    async def test_nova_stranka_dostane_aktualnu_kartu(self):
        await self.riad(f"/tap?uid={UID}")
        citac, _ = await self.pripoj()
        hello, status, karta = await cakaj_spravy(citac, 3)
        self.assertEqual((hello["type"], status["card"], karta["uid"]), ("hello", True, UID))

    async def test_citacka_off_a_on(self):
        citac, _ = await self.uvod()
        await self.riad(f"/tap?uid={UID}")
        await cakaj_spravy(citac, 2)
        stav, o = await self.riad("/reader/off")
        self.assertEqual(o["zmena"], True)
        removed, status, chyba = await cakaj_spravy(citac, 3)
        self.assertEqual(typy([removed, status, chyba]), ["removed", "status", "error"])
        self.assertEqual((status["readers"], status["card"]), ([], False))
        self.assertEqual(chyba["message"], "Čítačka nie je pripojená")
        # nová stránka počas výpadku: hello, status bez čítačiek, až potom hlásenie
        novy, _ = await self.pripoj()
        self.assertEqual(typy(await cakaj_spravy(novy, 3)), ["hello", "status", "error"])
        # priloženie pri vypnutej čítačke sa odmietne
        stav, o = await self.riad("/tap?karta=A1")
        self.assertEqual((stav, o["ok"]), (409, False))
        stav, o = await self.riad("/reader/off")
        self.assertEqual(o["zmena"], False)
        stav, o = await self.riad("/reader/on")
        self.assertEqual(o["zmena"], True)
        status, = await cakaj_spravy(citac, 1)
        self.assertEqual((status["type"], status["readers"], status["card"]), ("status", [vm.NAZOV_CITACKY], False))

    async def test_od_stranky_sa_nic_nespracuje(self):
        citac, pisac = await self.uvod()
        pred = (await self.riad("/state"))[1]["posledne"]
        pisac.write(klientsky_ramec(0x1, b'{"v":1,"type":"card","uid":"04A1B2C3"}'))
        await pisac.drain()
        await asyncio.sleep(0.1)
        po = (await self.riad("/state"))[1]
        self.assertEqual(po["posledne"], pred)
        self.assertFalse(po["karta"])

    async def test_ping_od_stranky_dostane_pong(self):
        citac, pisac = await self.uvod()
        pisac.write(klientsky_ramec(0x9, b"abc"))
        await pisac.drain()
        self.assertEqual(await cakaj_ramec(citac), (0xA, b"abc"))

    async def test_zatvorenie_od_stranky(self):
        citac, pisac = await self.uvod()
        pisac.write(klientsky_ramec(0x8, (1000).to_bytes(2, "big")))
        await pisac.drain()
        self.assertEqual((await cakaj_ramec(citac))[0], 0x8)
        self.assertEqual(await asyncio.wait_for(citac.read(), 3), b"")
        await asyncio.sleep(0.05)
        self.assertEqual((await self.riad("/state"))[1]["pripojene"], 0)

    async def test_velky_alebo_nemaskovany_ramec_zatvori_spojenie(self):
        citac, pisac = await self.uvod()
        pisac.write(klientsky_ramec(0x1, b"", dlzka=vm.MAX_RAMEC + 1))
        await pisac.drain()
        self.assertEqual(await cakaj_ramec(citac), (0x8, (1009).to_bytes(2, "big")))
        citac2, pisac2 = await self.uvod()
        pisac2.write(klientsky_ramec(0x1, b"x", maskovat=False))
        await pisac2.drain()
        self.assertEqual(await cakaj_ramec(citac2), (0x8, (1002).to_bytes(2, "big")))

    async def test_dlha_sprava_ide_ako_16_bitova_dlzka(self):
        # „error“ s textom nad 125 bajtov (skutočný most ich reže na 300 znakov)
        text = "č" * 200
        citac, _ = await self.uvod()
        self.most.rozposli([vm.most.msg_error(text)])
        opcode, data = await cakaj_ramec(citac)
        self.assertEqual(json.loads(data.decode())["message"], text)


class Ping(ZakladTestu):
    ping_s = 0.1

    async def test_ping_a_ticho(self):
        citac, _ = await self.pripoj()
        await cakaj_spravy(citac, 2)
        self.assertEqual((await cakaj_spravu(citac))["type"], "ping")
        stav, o = await self.riad("/silence/on")
        self.assertEqual((stav, o["zmena"]), (200, True))
        await asyncio.sleep(0.15)  # dobehne ping, ktorý už bol v rade
        while True:
            try:
                await cakaj_spravu(citac, 0.05)
            except asyncio.TimeoutError:
                break
        with self.assertRaises(asyncio.TimeoutError):
            await cakaj_spravu(citac, 0.4)
        # karta počas ticha sa doručí (ticho = bez ping, nič iné)
        await self.riad(f"/tap?uid={UID}")
        self.assertEqual(typy(await cakaj_spravy(citac, 2)), ["status", "card"])
        stav, o = await self.riad("/silence/off")
        self.assertEqual(o["zmena"], True)
        self.assertEqual((await cakaj_spravu(citac))["type"], "ping")
        self.assertTrue((await self.riad("/state"))[1]["pingov"] >= 2)


# ---------------------------------------------------------------------------------------------------------------------
# Riadiace rozhranie
# ---------------------------------------------------------------------------------------------------------------------
class Riadenie(ZakladTestu):
    async def test_chybne_vstupy(self):
        for cesta, kod in (
            ("/tap", 400),
            ("/tap?uid=0123", 400),
            ("/tap?uid=ZZZZZZZZ", 400),
            (f"/tap?uid={UID}&karta=A1", 400),
            ("/tap?karta=", 400),
            ("/tap?karta=" + "A" * 17, 400),
            ("/tap?karta=A%201", 400),
            ("/tap?karta=A1&karta=A2", 400),
            ("/neexistuje", 404),
        ):
            stav, o = await self.riad(cesta)
            self.assertEqual((stav, o["ok"]), (kod, False), cesta)

    async def test_host_origin_a_metoda(self):
        stav, o = await self.riad("/state", host="evil.example")
        self.assertEqual(stav, 403)
        stav, o = await self.riad("/state", host=f"evil.example:{self.ri}")
        self.assertEqual(stav, 403)
        # stránka z prehliadača (aj cez DNS rebinding s dobrým Host) nesmie ovládať most
        stav, o = await self.riad("/tap?karta=A1", {"Origin": POVOD})
        self.assertEqual(stav, 403)
        stav, o = await self.riad("/tap?karta=A1", {"Sec-Fetch-Site": "cross-site"})
        self.assertEqual(stav, 403)
        stav, o = await self.riad("/tap?karta=A1", {"Sec-Fetch-Site": "same-origin"})
        self.assertEqual(stav, 403)
        stav, o = await self.riad("/remove", metoda="POST")
        self.assertEqual(stav, 405)
        self.assertFalse(self.most.karta)  # nič z toho nič neurobilo
        self.assertEqual(self.most.mena_kariet, {})
        stav, o = await self.riad("/state", host=f"localhost:{self.ri}")
        self.assertEqual(stav, 200)

    async def test_stav_nikdy_neukaze_cele_uid(self):
        citac, _ = await self.pripoj()
        await cakaj_spravy(citac, 2)
        await self.riad(f"/tap?uid={UID}")
        stav, s = await self.riad("/state")
        self.assertEqual((s["pripojene"], s["citacka"], s["karta"], s["posledna_karta"], s["ticho"]), (1, True, True, "…E5F6", False))
        text = json.dumps(s, ensure_ascii=False)
        self.assertNotIn(UID, text)
        self.assertNotIn(UID[:10], text)
        karty = [z for z in s["posledne"] if z["typ"] == "card"]
        self.assertEqual(karty[0]["uid"], "…E5F6")
        self.assertEqual([z["typ"] for z in s["posledne"]], ["status", "card"])  # úvodné hello a status sa nezaznamenávajú

    async def test_pamat_posledne_je_obmedzena(self):
        for _ in range(60):
            await self.riad("/tap?karta=A1")
        self.assertLessEqual(len((await self.riad("/state"))[1]["posledne"]), 30)


class Obmedzenia(ZakladTestu):
    async def test_najviac_klientov(self):
        for _ in range(vm.MAX_KLIENTOV):
            await self.pripoj()
        stav, *_ = await otvor(self.ws)
        self.assertEqual(stav, 503)

    async def test_porty_su_len_na_loopbacku(self):
        for server in self.most._servery:
            for sock in server.sockets:
                self.assertEqual(sock.getsockname()[0], "127.0.0.1")


class BezSyslogu(unittest.TestCase):
    def test_nacita_sa_aj_tam_kde_nie_je_syslog(self):
        """Windows nemá modul syslog: most sa musí načítať a poslať rovnaké správy ako inde."""
        kod = (
            "import importlib.util, sys\n"
            "sys.modules['syslog'] = None\n"  # import syslog vyvolá ImportError, ako vo Windows
            "s = importlib.util.spec_from_file_location('virtualny_most', sys.argv[1])\n"
            "m = importlib.util.module_from_spec(s); sys.modules['virtualny_most'] = m; s.loader.exec_module(m)\n"
            "assert m.NAZOV_CITACKY in m.most.msg_status((m.NAZOV_CITACKY,), False)\n"
            "assert m.most.TEXT_BEZ_CITACKY\n"
            "print('OK')\n"  # len ASCII: výstup podprocesu sa vo Windows kóduje podľa národného nastavenia, nie UTF-8
        )
        vysledok = subprocess.run([sys.executable, "-I", "-c", kod, vm.__file__], capture_output=True, timeout=30)
        self.assertEqual(vysledok.returncode, 0, vysledok.stderr.decode("utf-8", "replace"))
        self.assertEqual(vysledok.stdout.strip(), b"OK")


class Argumenty(unittest.TestCase):
    def test_predvolene_hodnoty(self):
        a = vm.argumenty([])
        self.assertEqual((a.port, a.riadiaci_port, a.povolene), (8765, 8766, ["https://127.0.0.1", "https://localhost"]))

    def test_povolene_sa_opakuje(self):
        self.assertEqual(vm.argumenty(["--povolene", "https://a", "--povolene", "https://b"]).povolene, ["https://a", "https://b"])

    def test_zle_porty(self):
        for zle in (["--port", "80"], ["--riadiaci-port", "70000"], ["--port", "9000", "--riadiaci-port", "9000"]):
            with self.assertRaises(SystemExit):
                vm.argumenty(zle)

    def test_v_zdrojaku_nie_je_sukromna_adresa(self):
        # verejný repozitár: žiadne súkromné adresy (povolená stránka sa zadáva pri spustení)
        zdroj = open(vm.__file__, encoding="utf-8").read() + open(__file__, encoding="utf-8").read()
        self.assertIsNone(re.search(r"\b(?:10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(?:1[6-9]|2\d|3[01])\.\d+\.\d+)\b", zdroj))


# ---------------------------------------------------------------------------------------------------------------------
# Knižnica websockets (ak je): ten istý druh klienta, aký používa skusobny_klient.py skutočného mosta
# ---------------------------------------------------------------------------------------------------------------------
@unittest.skipUnless(MA_WEBSOCKETS, "knižnica websockets nie je nainštalovaná")
class SKniznicou(ZakladTestu):
    async def test_klient_knižnice_dostane_spravy(self):
        from websockets.legacy.client import connect

        async with connect(f"ws://127.0.0.1:{self.ws}/", origin=POVOD, compression=None) as c:
            self.assertEqual(json.loads(await asyncio.wait_for(c.recv(), 3))["type"], "hello")
            self.assertEqual(json.loads(await asyncio.wait_for(c.recv(), 3))["readers"], [vm.NAZOV_CITACKY])
            await self.riad(f"/tap?uid={UID}")
            self.assertEqual(json.loads(await asyncio.wait_for(c.recv(), 3))["card"], True)
            self.assertEqual(json.loads(await asyncio.wait_for(c.recv(), 3))["uid"], UID)
            await c.ping()  # pong vybaví knižnica; spojenie ostane živé
            await self.riad("/remove")
            self.assertEqual(json.loads(await asyncio.wait_for(c.recv(), 3))["type"], "removed")

    async def test_cudzi_povod_odmietne_aj_knizny_klient(self):
        from websockets.exceptions import InvalidStatusCode
        from websockets.legacy.client import connect

        with self.assertRaises(InvalidStatusCode) as ctx:
            async with connect(f"ws://127.0.0.1:{self.ws}/", origin="https://cudzia.example", compression=None):
                pass
        self.assertEqual(ctx.exception.status_code, 403)


if __name__ == "__main__":
    unittest.main(verbosity=2)
