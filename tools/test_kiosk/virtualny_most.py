#!/usr/bin/env python3
"""Virtuálny most čítačky kariet pre skúšky kiosku (len na vývojovom alebo skúšobnom počítači).

Nahrádza skutočný most (tools/citacka/linux/citacka_most.py), keď pri počítači nie je čítačka. Stránka /kiosk sa k nemu pripája
ako k skutočnému mostu (WebSocket ws://127.0.0.1:8765/, protokol verzie 1, src/lib/card-reader.ts), ale kartu „prikladá“ a
„odkladá“ skúška cez malé riadiace rozhranie (HTTP, tiež len na 127.0.0.1, predvolene port 8766):

  GET /tap?karta=A1          priloží kartu s menom (UID sa pri prvom použití náhodne vymyslí a ostane len v pamäti mosta)
  GET /tap?uid=04A1B2C3D4E5F6 priloží kartu s daným UID (8, 14 alebo 20 hexadecimálnych znakov)
  GET /remove                odloží kartu
  GET /reader/off            čítačka „nie je pripojená“ (stránka dostane prázdny zoznam čítačiek a hlásenie)
  GET /reader/on             čítačka je späť
  GET /silence/on            most prestane posielať ping (skúška limitu 15 s v stránke); /silence/off ho obnoví
  GET /state                 stav: počet pripojených stránok, čítačka, karta, posledné správy (UID len posledné 4 znaky)

Bezpečnosť: oba porty počúvajú len na 127.0.0.1 a kontrolujú hlavičku Host; WebSocket navyše povolené stránky (Origin, ako skutočný
most); riadiace rozhranie odmieta požiadavky z prehliadača (hlavičky Origin a Sec-Fetch-Site), aby ho nemohla ovládať cudzia stránka.
UID kariet sú vymyslené, do záznamov sa píšu len posledné 4 znaky a na disk sa nezapisujú. Nič sa neukladá.

Bez cudzích knižníc (len štandardná knižnica Pythonu, beží na Linuxe aj vo Windows). Správy, kontrolu Host/Origin a texty preberá zo skutočného mosta, aby
sa skúšal ten istý protokol. Spustenie:

  python3 -I tools/test_kiosk/virtualny_most.py --povolene https://ADRESA-STRANKY-KIOSKU

Predvolene sú povolené len https://127.0.0.1 a https://localhost; adresu stránky, na ktorej beží kiosk, treba pridať cez --povolene
(adresa sa do repozitára nezapisuje).
"""
from __future__ import annotations

import argparse
import asyncio
import base64
import hashlib
import importlib.util
import json
import os
import re
import secrets
import signal
import sys
import time
import types
from collections import deque
from http import HTTPStatus
from urllib.parse import parse_qs, urlsplit


def _syslog_nahrada() -> types.ModuleType:
    """Windows nemá modul syslog, ktorý skutočný most importuje na úrovni modulu. Most z neho používa len zápis do záznamu systému
    (označenie lab-kiosk) a virtuálny most ho nepoužíva (píše na chybový výstup), preto stačí prázdna náhrada s rovnakými názvami."""
    modul = types.ModuleType("syslog")
    for meno, hodnota in (("LOG_ERR", 3), ("LOG_WARNING", 4), ("LOG_INFO", 6), ("LOG_PID", 1), ("LOG_LOCAL5", 168)):
        setattr(modul, meno, hodnota)
    modul.openlog = lambda *args, **kwargs: None
    modul.syslog = lambda *args, **kwargs: None
    return modul


def _nacitaj_skutocny_most():
    """Načíta tools/citacka/linux/citacka_most.py (jeho správy a kontrola požiadavky); nepotrebuje PC/SC ani websockets."""
    if "citacka_most" in sys.modules:
        return sys.modules["citacka_most"]
    cesta = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "citacka", "linux", "citacka_most.py")
    spec = importlib.util.spec_from_file_location("citacka_most", cesta)
    if spec is None or spec.loader is None:
        raise ImportError(f"Nenašiel som skutočný most: {cesta}")
    try:
        import syslog  # noqa: F401
    except ImportError:  # Windows
        sys.modules["syslog"] = _syslog_nahrada()
    modul = importlib.util.module_from_spec(spec)
    sys.modules["citacka_most"] = modul
    spec.loader.exec_module(modul)
    return modul


most = _nacitaj_skutocny_most()

VERZIA = "0.1.0-test"
NAZOV_MOSTA = "virtualny-most"
NAZOV_CITACKY = "Virtuálna čítačka (skúška)"
ATR = most.SimulovaneCitacky.ATR.hex().upper()
PREDVOLENY_PORT = most.PREDVOLENY_PORT
PREDVOLENY_RIADIACI_PORT = 8766
PREDVOLENE_POVODY = ("https://127.0.0.1", "https://localhost")

MAX_RAMEC = 1024  # ako skutočný most: od stránky sa nič nespracúva, väčšie správy sa odmietnu
MAX_HLAVICKY = 8192
CAS_HLAVICKY_S = 5.0
CAS_ZAPISU_S = 5.0
MAX_KLIENTOV = 16
GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"  # RFC 6455, časť 1.3

UID_VZOR = re.compile(r"^(?:[0-9A-F]{8}|[0-9A-F]{14}|[0-9A-F]{20})$")
MENO_VZOR = re.compile(r"^[A-Za-z0-9_-]{1,16}$")


# ---------------------------------------------------------------------------------------------------------------------
# Pomocné funkcie
# ---------------------------------------------------------------------------------------------------------------------
def normalizuj_uid(text: str) -> str | None:
    """UID veľkými hexadecimálnymi znakmi bez oddeľovačov; None, ak nemá 4, 7 alebo 10 bajtov."""
    uid = re.sub(r"[\s:]", "", str(text)).upper()
    return uid if UID_VZOR.match(uid) else None


def nahodne_uid() -> str:
    """Vymyslené UID (7 bajtov, prvý 04 ako pri bežných kartách); nikdy nepatrí skutočnej karte."""
    return "04" + secrets.token_hex(6).upper()


def skratka(uid: str) -> str:
    return "…" + uid[-4:]


def ramec(opcode: int, data: bytes = b"") -> bytes:
    """Rámec WebSocket od servera (bez maskovania), RFC 6455 časť 5.2."""
    n = len(data)
    if n < 126:
        hlava = bytes([0x80 | opcode, n])
    elif n < 65536:
        hlava = bytes([0x80 | opcode, 126]) + n.to_bytes(2, "big")
    else:
        hlava = bytes([0x80 | opcode, 127]) + n.to_bytes(8, "big")
    return hlava + data


def ramec_text(text: str) -> bytes:
    return ramec(0x1, text.encode("utf-8"))


def ramec_zatvorenia(kod: int | None = None) -> bytes:
    return ramec(0x8, kod.to_bytes(2, "big") if kod else b"")


class ChybaRamca(Exception):
    """Rámec od stránky porušuje pravidlá; spojenie sa zatvorí s daným kódom."""

    def __init__(self, kod: int) -> None:
        super().__init__(kod)
        self.kod = kod


async def precitaj_ramec(citac: asyncio.StreamReader) -> tuple[int, bytes]:
    """Jeden rámec od klienta: (opcode, dáta). Klient musí maskovať (RFC 6455 časť 5.3)."""
    h = await citac.readexactly(2)
    opcode = h[0] & 0x0F
    maskovane = bool(h[1] & 0x80)
    n = h[1] & 0x7F
    if n == 126:
        n = int.from_bytes(await citac.readexactly(2), "big")
    elif n == 127:
        n = int.from_bytes(await citac.readexactly(8), "big")
    if n > MAX_RAMEC:
        raise ChybaRamca(1009)
    if not maskovane:
        raise ChybaRamca(1002)
    kluc = await citac.readexactly(4)
    data = bytearray(await citac.readexactly(n))
    for i in range(n):
        data[i] ^= kluc[i % 4]
    return opcode, bytes(data)


def rozober_poziadavku(surove: bytes):
    """Surová hlavička HTTP → (metóda, cieľ, hlavičky s malými písmenami); None, ak je chybná."""
    try:
        text = surove.decode("latin-1")
        prve, *riadky = text.split("\r\n")
        metoda, ciel, verzia = prve.split(" ")
        if not verzia.startswith("HTTP/1."):
            return None
        hlavicky: dict[str, str] = {}
        for riadok in riadky:
            if not riadok:
                continue
            meno, dvojbodka, hodnota = riadok.partition(":")
            if not dvojbodka or not meno or meno != meno.strip():
                return None
            kluc = meno.lower()
            hodnota = hodnota.strip()
            hlavicky[kluc] = f"{hlavicky[kluc]},{hodnota}" if kluc in hlavicky else hodnota
        return metoda, ciel, hlavicky
    except ValueError:
        return None


def http_odpoved(stav: int, telo: bytes = b"", typ: str = "text/plain; charset=utf-8", extra=()) -> bytes:
    riadky = [f"HTTP/1.1 {stav} {HTTPStatus(stav).phrase}", f"Content-Type: {typ}", f"Content-Length: {len(telo)}", "Connection: close"]
    riadky += [f"{k}: {v}" for k, v in extra]
    return ("\r\n".join(riadky) + "\r\n\r\n").encode("latin-1") + telo


def json_odpoved(stav: int, obsah: dict) -> bytes:
    telo = json.dumps(obsah, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    return http_odpoved(stav, telo, "application/json; charset=utf-8", [("Cache-Control", "no-store")])


class Zapis:
    """Záznam na chybový výstup (nič sa neukladá). Text zvonku sa čistí, UID sa píše len skrátené."""

    def __call__(self, text: str) -> None:
        print(time.strftime("%H:%M:%S"), most.ocisti(text, 400), file=sys.stderr, flush=True)


# ---------------------------------------------------------------------------------------------------------------------
# Most
# ---------------------------------------------------------------------------------------------------------------------
class VirtualnyMost:
    def __init__(
        self,
        port: int = PREDVOLENY_PORT,
        riadiaci_port: int = PREDVOLENY_RIADIACI_PORT,
        povolene=PREDVOLENE_POVODY,
        zapis=None,
        ping_s: float = most.PING_S,
    ) -> None:
        self.port = port
        self.riadiaci_port = riadiaci_port
        self.povolene = tuple(p.strip().rstrip("/") for p in povolene if p.strip())
        self.zapis = zapis or (lambda text: None)
        self.ping_s = ping_s
        self.klienti: set[asyncio.Queue] = set()
        self.citacka_pripojena = True
        self.karta: str | None = None  # správa „card“, kým karta leží
        self.uid_karty: str | None = None
        self.ticho = False
        self.mena_kariet: dict[str, str] = {}
        self.posledne: deque = deque(maxlen=30)
        self.pingov = 0
        self._servery: list[asyncio.AbstractServer] = []
        self._spojenia: set[asyncio.StreamWriter] = set()
        self._ulohy: list[asyncio.Task] = []

    # --- správy ---------------------------------------------------------------------------------------------------
    def _citacky(self) -> tuple:
        return (NAZOV_CITACKY,) if self.citacka_pripojena else ()

    def uvodne_spravy(self) -> list[str]:
        """Čo dostane stránka, ktorá sa práve pripojila (rovnako ako pri skutočnom moste: hello, status, karta, hlásenie)."""
        spravy = [most.sprava("hello", bridge=NAZOV_MOSTA, version=VERZIA), most.msg_status(self._citacky(), self.karta is not None)]
        if self.karta:
            spravy.append(self.karta)
        if not self.citacka_pripojena:
            spravy.append(most.msg_error(most.TEXT_BEZ_CITACKY))  # až po „status“: ten hlásenie v paneli maže
        return spravy

    def _zaznamenaj(self, sprava: str) -> None:
        o = json.loads(sprava)
        typ = o.get("type")
        if typ == "ping":
            self.pingov += 1
            return
        zaznam = {"cas": time.strftime("%H:%M:%S"), "typ": typ}
        if typ == "card":
            zaznam["uid"] = skratka(o["uid"])
        elif typ == "status":
            zaznam["citacky"] = len(o["readers"])
            zaznam["karta"] = o["card"]
        elif typ == "error":
            zaznam["sprava"] = most.ocisti(o["message"], 120)
        self.posledne.append(zaznam)

    def rozposli(self, spravy: list[str]) -> None:
        for s in spravy:
            self._zaznamenaj(s)
        for fronta in list(self.klienti):
            for s in spravy:
                if fronta.full():
                    break  # stránka nestíha; zápis po 5 s spojenie zavrie a stránka sa pripojí znova
                fronta.put_nowait(s)

    # --- ovládanie (volá ho riadiace rozhranie, v tej istej slučke udalostí) ------------------------------------------
    def _uid_podla_mena(self, meno: str) -> str:
        if meno not in self.mena_kariet:
            self.mena_kariet[meno] = nahodne_uid()
        return self.mena_kariet[meno]

    def odloz(self) -> bool:
        if self.karta is None:
            return False
        self.karta = None
        self.uid_karty = None
        self.zapis("Karta odložená")
        self.rozposli([most.msg_removed(), most.msg_status(self._citacky(), False)])
        return True

    def prilož(self, uid: str) -> bool:
        """Priloží kartu; vráti True, ak ležala iná karta (vymenená, ako pri skutočnej čítačke: najprv „removed“)."""
        vymenena = self.odloz()
        self.uid_karty = uid
        self.karta = most.msg_card(uid, ATR, NAZOV_CITACKY)
        self.zapis(f"Karta priložená (UID {skratka(uid)})")
        self.rozposli([most.msg_status(self._citacky(), True), self.karta])
        return vymenena

    def citacka(self, zapnuta: bool) -> bool:
        if zapnuta == self.citacka_pripojena:
            return False
        spravy: list[str] = []
        if not zapnuta and self.karta is not None:
            self.karta = None
            self.uid_karty = None
            spravy.append(most.msg_removed())
        self.citacka_pripojena = zapnuta
        spravy.append(most.msg_status(self._citacky(), False))
        if not zapnuta:
            spravy.append(most.msg_error(most.TEXT_BEZ_CITACKY))
        self.zapis("Čítačka pripojená" if zapnuta else most.TEXT_BEZ_CITACKY)
        self.rozposli(spravy)
        return True

    def nastav_ticho(self, ticho: bool) -> bool:
        zmena = ticho != self.ticho
        self.ticho = ticho
        if zmena:
            self.zapis("Ticho: bez ping" if ticho else "Ping obnovený")
        return zmena

    def stav(self) -> dict:
        return {
            "most": NAZOV_MOSTA,
            "verzia": VERZIA,
            "pripojene": len(self.klienti),
            "citacka": self.citacka_pripojena,
            "karta": self.karta is not None,
            "posledna_karta": skratka(self.uid_karty) if self.uid_karty else None,
            "ticho": self.ticho,
            "pingov": self.pingov,
            "posledne": list(self.posledne),
        }

    def vykonaj(self, cesta: str, parametre: dict) -> tuple[int, dict]:
        """Jeden príkaz riadiaceho rozhrania → (stav HTTP, JSON odpoveď)."""

        def chyba(kod: int, text: str) -> tuple[int, dict]:
            return kod, {"ok": False, "chyba": text}

        if cesta == "/state":
            return 200, {"ok": True, **self.stav()}
        if cesta == "/tap":
            uid_text = parametre.get("uid", [])
            meno = parametre.get("karta", [])
            if len(uid_text) + len(meno) != 1 or len(uid_text) > 1 or len(meno) > 1:
                return chyba(400, "uveď práve jedno z: uid=HEX alebo karta=MENO")
            if uid_text:
                uid = normalizuj_uid(uid_text[0])
                if uid is None:
                    return chyba(400, "uid musí mať 8, 14 alebo 20 hexadecimálnych znakov")
            else:
                if not MENO_VZOR.match(meno[0]):
                    return chyba(400, "meno karty: 1 až 16 znakov (písmená, číslice, _ alebo -)")
                uid = self._uid_podla_mena(meno[0])
            if not self.citacka_pripojena:
                return chyba(409, "čítačka je vypnutá (najprv /reader/on)")
            vymenena = self.prilož(uid)
            return 200, {"ok": True, "uid": skratka(uid), "vymenena": vymenena}
        if cesta == "/remove":
            return 200, {"ok": True, "zmena": self.odloz()}
        if cesta in ("/reader/off", "/reader/on"):
            return 200, {"ok": True, "zmena": self.citacka(cesta.endswith("on"))}
        if cesta in ("/silence/on", "/silence/off"):
            return 200, {"ok": True, "zmena": self.nastav_ticho(cesta.endswith("on"))}
        return chyba(404, "neznámy príkaz")

    # --- WebSocket -----------------------------------------------------------------------------------------------
    async def _hlavicka(self, citac: asyncio.StreamReader):
        try:
            surove = await asyncio.wait_for(citac.readuntil(b"\r\n\r\n"), CAS_HLAVICKY_S)
        except (asyncio.IncompleteReadError, asyncio.LimitOverrunError, asyncio.TimeoutError, ConnectionError):
            return None
        return rozober_poziadavku(surove)

    async def _zavri(self, pisac: asyncio.StreamWriter) -> None:
        self._spojenia.discard(pisac)
        try:
            pisac.close()
            await asyncio.wait_for(pisac.wait_closed(), 2)
        except Exception:  # noqa: BLE001 - spadnuté spojenie nie je chyba mosta
            pass

    async def _ws_klient(self, citac: asyncio.StreamReader, pisac: asyncio.StreamWriter) -> None:
        self._spojenia.add(pisac)
        try:
            poziadavka = await self._hlavicka(citac)
            if poziadavka is None:
                pisac.write(http_odpoved(400))
                return
            metoda, _ciel, h = poziadavka
            if metoda != "GET":
                pisac.write(http_odpoved(405))
                return
            stav, je_ws = most.over_poziadavku(h.get("host", ""), h.get("upgrade", ""), h.get("origin", ""), self.port, self.povolene)
            if stav == 200:
                telo = f"{NAZOV_MOSTA} {VERZIA} beží (skúšobný most). Pripojenie je len cez WebSocket z terminálu.".encode()
                pisac.write(http_odpoved(200, telo))
                return
            if stav != 101:
                if je_ws:
                    self.zapis(f"Spojenie odmietnuté: stránka {most.ocisti(h.get('origin', ''), 120)} nie je povolená (--povolene)")
                pisac.write(http_odpoved(403))
                return
            kluc = h.get("sec-websocket-key", "")
            try:
                kluc_ok = len(base64.b64decode(kluc, validate=True)) == 16
            except ValueError:
                kluc_ok = False
            spojenie_ok = "upgrade" in [t.strip().lower() for t in h.get("connection", "").split(",")]
            if not kluc_ok or not spojenie_ok or h.get("sec-websocket-version") != "13":
                pisac.write(http_odpoved(400, extra=[("Sec-WebSocket-Version", "13")]))
                return
            if len(self.klienti) >= MAX_KLIENTOV:
                pisac.write(http_odpoved(503))
                return
            prijatie = base64.b64encode(hashlib.sha1((kluc + GUID).encode()).digest()).decode()
            pisac.write(
                (
                    "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                    f"Sec-WebSocket-Accept: {prijatie}\r\n\r\n"
                ).encode("latin-1")
            )
            await pisac.drain()
            await self._relacia(citac, pisac)
        except (ConnectionError, asyncio.CancelledError):
            pass
        finally:
            try:
                await pisac.drain()
            except Exception:  # noqa: BLE001
                pass
            await self._zavri(pisac)

    async def _relacia(self, citac: asyncio.StreamReader, pisac: asyncio.StreamWriter) -> None:
        fronta: asyncio.Queue = asyncio.Queue(maxsize=200)
        for s in self.uvodne_spravy():
            fronta.put_nowait(s)
        self.klienti.add(fronta)
        self.zapis(f"Stránka pripojená (pripojené: {len(self.klienti)})")
        pisar = asyncio.ensure_future(self._pis(pisac, fronta))
        try:
            while True:
                try:
                    opcode, data = await precitaj_ramec(citac)
                except ChybaRamca as e:
                    pisac.write(ramec_zatvorenia(e.kod))
                    return
                except (asyncio.IncompleteReadError, ConnectionError):
                    return
                if opcode == 0x8:  # zatvorenie: odpoveď a koniec
                    pisac.write(ramec_zatvorenia(1000 if data[:2] else None))
                    return
                if opcode == 0x9:  # ping od stránky: pong s rovnakými dátami
                    pisac.write(ramec(0xA, data[:125]))
                # všetko ostatné sa ticho zahodí (od stránky sa nič nespracúva)
        finally:
            pisar.cancel()
            self.klienti.discard(fronta)
            self.zapis(f"Stránka sa odpojila (pripojené: {len(self.klienti)})")

    async def _pis(self, pisac: asyncio.StreamWriter, fronta: asyncio.Queue) -> None:
        try:
            while True:
                pisac.write(ramec_text(await fronta.get()))
                await asyncio.wait_for(pisac.drain(), CAS_ZAPISU_S)
        except asyncio.CancelledError:
            raise
        except Exception:  # noqa: BLE001 - stránka nestíha alebo sa odpojila
            pisac.close()

    # --- riadiace rozhranie --------------------------------------------------------------------------------------
    async def _riadenie(self, citac: asyncio.StreamReader, pisac: asyncio.StreamWriter) -> None:
        self._spojenia.add(pisac)
        try:
            poziadavka = await self._hlavicka(citac)
            if poziadavka is None:
                pisac.write(json_odpoved(400, {"ok": False, "chyba": "chybná požiadavka"}))
                return
            metoda, ciel, h = poziadavka
            if h.get("host", "") not in (f"127.0.0.1:{self.riadiaci_port}", f"localhost:{self.riadiaci_port}"):
                pisac.write(json_odpoved(403, {"ok": False, "chyba": "nepovolená hlavička Host"}))
                return
            if "origin" in h or "sec-fetch-site" in h:
                pisac.write(json_odpoved(403, {"ok": False, "chyba": "požiadavky z prehliadača sa neprijímajú"}))
                return
            if metoda != "GET":
                pisac.write(json_odpoved(405, {"ok": False, "chyba": "povolené je len GET"}))
                return
            try:
                url = urlsplit(ciel)
                parametre = parse_qs(url.query, max_num_fields=8)
            except ValueError:
                pisac.write(json_odpoved(400, {"ok": False, "chyba": "chybné parametre"}))
                return
            kod, obsah = self.vykonaj(url.path, parametre)
            pisac.write(json_odpoved(kod, obsah))
        except (ConnectionError, asyncio.CancelledError):
            pass
        finally:
            await self._zavri(pisac)

    # --- beh ------------------------------------------------------------------------------------------------------
    async def _pingy(self) -> None:
        while True:
            await asyncio.sleep(self.ping_s)
            if not self.ticho:
                self.rozposli([most.msg_ping()])

    async def spusti(self) -> None:
        ws = await asyncio.start_server(self._ws_klient, "127.0.0.1", self.port, limit=MAX_HLAVICKY)
        self.port = ws.sockets[0].getsockname()[1]
        try:
            ri = await asyncio.start_server(self._riadenie, "127.0.0.1", self.riadiaci_port, limit=MAX_HLAVICKY)
        except OSError:
            ws.close()
            await ws.wait_closed()
            raise
        self.riadiaci_port = ri.sockets[0].getsockname()[1]
        self._servery = [ws, ri]
        self._ulohy = [asyncio.ensure_future(self._pingy())]
        self.zapis(
            f"Virtuálny most {VERZIA} beží na ws://127.0.0.1:{self.port}/, riadenie na http://127.0.0.1:{self.riadiaci_port}/, "
            f"povolené stránky: {', '.join(self.povolene)}"
        )

    async def zastav(self) -> None:
        for uloha in self._ulohy:
            uloha.cancel()
        for server in self._servery:
            server.close()
        for pisac in list(self._spojenia):
            await self._zavri(pisac)
        for server in self._servery:
            try:
                await asyncio.wait_for(server.wait_closed(), 3)
            except asyncio.TimeoutError:
                pass
        self._servery = []
        self.zapis("Virtuálny most zastavený")


def argumenty(argv=None) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Virtuálny most čítačky kariet pre skúšky kiosku (bez hardvéru, riadený cez HTTP).")
    p.add_argument("--port", type=int, default=PREDVOLENY_PORT, help="port WebSocketu na 127.0.0.1 (predvolene 8765)")
    p.add_argument("--riadiaci-port", type=int, default=PREDVOLENY_RIADIACI_PORT, help="port riadiaceho rozhrania na 127.0.0.1 (predvolene 8766)")
    p.add_argument(
        "--povolene",
        action="append",
        help="adresa stránky, ktorej smie most posielať karty (dá sa opakovať; predvolene " + ", ".join(PREDVOLENE_POVODY) + ")",
    )
    args = p.parse_args(argv)
    for meno in ("port", "riadiaci_port"):
        if not 1024 <= getattr(args, meno) <= 65535:
            p.error(f"--{meno.replace('_', '-')} musí byť 1024 až 65535")
    if args.port == args.riadiaci_port:
        p.error("--port a --riadiaci-port musia byť rôzne")
    args.povolene = args.povolene or list(PREDVOLENE_POVODY)
    return args


async def hlavna(args: argparse.Namespace) -> None:
    stop = asyncio.Event()
    slucka = asyncio.get_running_loop()
    for cislo in (signal.SIGTERM, signal.SIGINT):
        try:
            slucka.add_signal_handler(cislo, stop.set)
        except NotImplementedError:  # Windows: ukončenie cez Ctrl+C (KeyboardInterrupt v asyncio.run) alebo zastavením procesu
            pass
    vm = VirtualnyMost(args.port, args.riadiaci_port, args.povolene, Zapis())
    await vm.spusti()
    try:
        await stop.wait()
    finally:
        await vm.zastav()


if __name__ == "__main__":
    try:
        sys.stderr.reconfigure(errors="replace")  # konzola s inou znakovou sadou (Windows) nesmie zhodiť zápis diakritiky
    except (AttributeError, ValueError):
        pass
    try:
        asyncio.run(hlavna(argumenty()))
    except KeyboardInterrupt:
        pass
