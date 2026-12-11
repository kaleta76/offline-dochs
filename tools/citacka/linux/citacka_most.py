#!/usr/bin/env python3
"""Linuxový most medzi čítačkou bezkontaktných kariet (PC/SC) a terminálom Dochádzka.

Robí to isté ako tools/citacka/citacka-most.ps1 vo Windows a hovorí rovnakým protokolom (verzia 1,
src/lib/card-reader.ts): číta číslo karty (UID) cez pcscd a posiela ho stránke cez WebSocket na 127.0.0.1.

- počúva len na 127.0.0.1, kontroluje hlavičku Host a povolený pôvod stránky (Origin),
- posiela len UID, ATR a názov čítačky; od stránky neprijíma nič,
- UID sa neukladá a do záznamov sa píšu len posledné 4 znaky,
- záznamy idú do syslogu (značka lab-kiosk, local5), čítajú sa: journalctl -t lab-kiosk

Potrebuje: pcscd, python3-pyscard, python3-websockets (Ubuntu 24.04). Inštaluje instaluj.sh.
"""
from __future__ import annotations

import argparse
import asyncio
import json
import os
import signal
import socket
import sys
import syslog
import time
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from http import HTTPStatus

VERZIA = "0.1.0-linux"
PROTOKOL = 1
PREDVOLENY_PORT = 8765
PREDVOLENY_POVOD = "https://offline-dochs.lovable.app"

PING_S = 5.0
ZOZNAM_CITACIEK_S = 2.0
CAKANIE_NA_ZMENU_MS = 500
OPAKOVANIE_SLUZBY_S = 2.0
MAX_CITACIEK = 8
TEXT_BEZ_CITACKY = "Čítačka nie je pripojená"

# Stavové bity čítačky podľa PC/SC (SCARD_STATE_*); horných 16 bitov je počítadlo udalostí karty.
STAV_ZMENENY = 0x0002
STAV_NEZNAMY = 0x0004
STAV_NEDOSTUPNY = 0x0008
STAV_PRAZDNA = 0x0010
STAV_KARTA = 0x0020

# Slovenské texty k najčastejším kódom PC/SC (ostatné ostanú tak, ako ich vráti knižnica).
CHYBY_PCSC = {
    0x8010000B: "čítačku používa iný program výlučne",
    0x8010000C: "v čítačke nie je karta",
    0x80100013: "prerušené spojenie so službou kariet",
    0x8010001D: "služba kariet nebeží",
    0x8010001E: "služba kariet sa zastavila",
    0x8010002E: "nie je pripojená žiadna čítačka",
    0x80100065: "čítačka nepozná tento typ karty",
    0x80100066: "karta neodpovedá",
    0x80100069: "karta bola odobratá",
    0x8010006A: "prístup ku karte je odmietnutý (chýba pravidlo polkit?)",
}


def text_chyby(kod: int, povodny: str) -> str:
    kod &= 0xFFFFFFFF
    return f"{CHYBY_PCSC.get(kod, povodny)} (0x{kod:08X})"


# ---------------------------------------------------------------------------------------------------------------------
# Správy protokolu
# ---------------------------------------------------------------------------------------------------------------------
def sprava(typ: str, **polia) -> str:
    return json.dumps({"v": PROTOKOL, "type": typ, **polia}, ensure_ascii=False, separators=(",", ":"))


def msg_hello() -> str:
    return sprava("hello", bridge="citacka-most", version=VERZIA)


def msg_ping() -> str:
    return sprava("ping")


def msg_removed() -> str:
    return sprava("removed")


def msg_error(text: str) -> str:
    return sprava("error", message=text[:300])


def msg_status(citacky, karta: bool) -> str:
    return sprava("status", readers=list(citacky)[:MAX_CITACIEK], card=bool(karta))


def msg_card(uid: str, atr: str, citacka: str) -> str:
    polia = {"uid": uid}
    if atr:
        polia["atr"] = atr
    polia["reader"] = citacka
    return sprava("card", **polia)


# ---------------------------------------------------------------------------------------------------------------------
# Záznamy
# ---------------------------------------------------------------------------------------------------------------------
def ocisti(text: str, dlzka: int = 200) -> str:
    """Text do záznamu: bez riadiacich znakov (názov čítačky a Origin prichádzajú zvonku), skrátený."""
    return "".join(z if z.isprintable() else " " for z in str(text))[:dlzka]


def skratene_uid(uid: str) -> str:
    return "UID …" + uid[-4:]


class Zapis:
    def __init__(self) -> None:
        syslog.openlog("lab-kiosk", syslog.LOG_PID, syslog.LOG_LOCAL5)

    def __call__(self, text: str, uroven: int = syslog.LOG_INFO) -> None:
        text = ocisti(text, 400)
        syslog.syslog(uroven, "citacka: " + text)
        if sys.stderr.isatty():
            print(time.strftime("%H:%M:%S"), text, file=sys.stderr, flush=True)


# ---------------------------------------------------------------------------------------------------------------------
# PC/SC
# ---------------------------------------------------------------------------------------------------------------------
class PcscChyba(Exception):
    """Chyba volania PC/SC."""


class KartaPrec(Exception):
    """Kartu medzitým odložili; nie je to chyba."""


class ZoznamZastaral(Exception):
    """Čítačka zmizla medzi dvoma volaniami; treba znova načítať zoznam."""


def precitaj_uid(posli):
    """Príkaz FF CA 00 00 Le (PC/SC, časť 3).

    posli(apdu) vráti odpoveď vrátane SW1 SW2. Výsledok: (uid_hex, None) alebo (None, popis chyby).
    SW 6C xx znamená „zlá dĺžka, správna je xx“.
    """
    fronta = [0, 4, 7, 10]
    pokusy = 0
    sw = ""
    while fronta and pokusy < 6:
        le = fronta.pop(0)
        pokusy += 1
        try:
            odpoved = bytes(posli([0xFF, 0xCA, 0x00, 0x00, le]))
        except PcscChyba as chyba:
            return None, f"prenos zlyhal: {chyba}"
        if len(odpoved) < 2:
            return None, "čítačka vrátila príliš krátku odpoveď"
        sw1, sw2 = odpoved[-2], odpoved[-1]
        sw = f"{sw1:02X}{sw2:02X}"
        telo = odpoved[:-2]
        if sw1 == 0x90 and sw2 == 0x00 and telo:
            return telo.hex().upper(), None
        if sw1 == 0x6C:
            fronta = [sw2]
    return None, f"čítačka nevydala číslo karty (SW {sw})"


class PcscCitacky:
    """Tenká vrstva nad pyscard (smartcard.scard). Volá sa vždy z jedného vlákna."""

    def __init__(self) -> None:
        from smartcard import scard  # import až tu: testy a simulácia pyscard nepotrebujú

        self.s = scard
        self.kontext = None

    def _over(self, kod: int) -> None:
        if kod != self.s.SCARD_S_SUCCESS:
            raise PcscChyba(text_chyby(kod, self.s.SCardGetErrorMessage(kod)))

    def pripoj(self) -> None:
        kod, kontext = self.s.SCardEstablishContext(self.s.SCARD_SCOPE_SYSTEM)
        self._over(kod)
        self.kontext = kontext

    def odpoj(self) -> None:
        if self.kontext is not None:
            try:
                self.s.SCardReleaseContext(self.kontext)
            except Exception:  # noqa: BLE001 - pri páde služby sa kontext už uvoľniť nedá
                pass
        self.kontext = None

    def citacky(self) -> list[str]:
        kod, mena = self.s.SCardListReaders(self.kontext, [])
        if kod == self.s.SCARD_E_NO_READERS_AVAILABLE:
            return []
        self._over(kod)
        return list(mena)

    def zmeny(self, stavy, cakanie_ms: int):
        """stavy: [(meno, posledný stav)]. Vráti [(meno, stav, atr)]; prázdny zoznam = nič nové."""
        kod, nove = self.s.SCardGetStatusChange(self.kontext, cakanie_ms, stavy)
        if kod == self.s.SCARD_E_TIMEOUT:
            return []
        if kod == self.s.SCARD_E_UNKNOWN_READER:
            raise ZoznamZastaral()
        self._over(kod)
        return [(meno, stav, bytes(atr)) for meno, stav, atr in nove]

    def precitaj(self, meno: str):
        """Pripojí sa ku karte, prečíta UID a hneď sa odpojí (karta ostane napájaná)."""
        s = self.s
        kod, karta, protokol = s.SCardConnect(
            self.kontext, meno, s.SCARD_SHARE_SHARED, s.SCARD_PROTOCOL_T0 | s.SCARD_PROTOCOL_T1
        )
        if kod in (s.SCARD_E_NO_SMARTCARD, s.SCARD_W_REMOVED_CARD):
            raise KartaPrec()
        self._over(kod)
        try:
            pci = s.SCARD_PCI_T0 if protokol == s.SCARD_PROTOCOL_T0 else s.SCARD_PCI_T1

            def posli(apdu):
                kod_prenosu, odpoved = s.SCardTransmit(karta, pci, apdu)
                self._over(kod_prenosu)
                return bytes(odpoved)

            return precitaj_uid(posli)
        finally:
            s.SCardDisconnect(karta, s.SCARD_LEAVE_CARD)


class SimulovaneCitacky:
    """Bez hardvéru: jedna vymyslená čítačka, skúšobná karta sa každé 3 s priloží a odloží."""

    NAZOV = "Simulovaná čítačka (bez hardvéru)"
    ATR = bytes.fromhex("3B8F8001804F0CA0000003060300010000000068")

    def __init__(self, cas=time.monotonic, spi=time.sleep) -> None:
        self.cas = cas
        self.spi = spi
        self.zaciatok = cas()

    def _faza(self) -> int:
        return int((self.cas() - self.zaciatok) // 3)

    def pripoj(self) -> None:
        pass

    def odpoj(self) -> None:
        pass

    def citacky(self) -> list[str]:
        return [self.NAZOV]

    def zmeny(self, stavy, cakanie_ms: int):
        faza = self._faza()
        stav = (STAV_KARTA if faza % 2 else STAV_PRAZDNA) | ((faza & 0xFFFF) << 16)
        if stavy and stavy[0][1] == stav:
            self.spi(cakanie_ms / 1000)
            return []
        return [(self.NAZOV, stav, self.ATR if faza % 2 else b"")]

    def precitaj(self, meno: str):
        return f"08{0x123400 + self._faza():06X}", None


# ---------------------------------------------------------------------------------------------------------------------
# Sledovanie čítačiek a kariet
# ---------------------------------------------------------------------------------------------------------------------
@dataclass(frozen=True)
class Obraz:
    """Čo má dostať stránka, ktorá sa práve pripojila."""

    citacky: tuple = ()
    karta: bool = False
    posledna: str | None = None  # správa „card“, kým karta leží
    chyba: str | None = None  # trvajúci problém (služba kariet, chýbajúca čítačka)

    def uvodne_spravy(self) -> list[str]:
        spravy = [msg_hello(), msg_status(self.citacky, self.karta)]
        if self.posledna:
            spravy.append(self.posledna)
        if self.chyba:
            spravy.append(msg_error(self.chyba))  # až po „status“: ten hlásenie v paneli maže
        return spravy


class Sledovac:
    def __init__(self, zdroj, zapis, cas=time.monotonic, spi=time.sleep) -> None:
        self.zdroj = zdroj
        self.zapis = zapis
        self.cas = cas
        self.spi = spi
        self.pripojene = False
        self.chyba_sluzby: str | None = None
        self._vynuluj()

    def _vynuluj(self) -> None:
        self.mena: list[str] = []
        self.stav: dict[str, int] = {}
        self.atr: dict[str, str] = {}
        self.karty: dict[str, tuple[int, str | None]] = {}  # meno -> (počítadlo, správa „card“)
        self.chyby: dict[str, str] = {}  # meno -> posledné hlásenie, aby sa neopakovalo
        self.bez_citacky = False
        self.dalsi_zoznam = 0.0

    def obraz(self) -> Obraz:
        posledna = next((s for _, s in reversed(list(self.karty.values())) if s), None)
        chyba = self.chyba_sluzby or (TEXT_BEZ_CITACKY if self.bez_citacky else None)
        return Obraz(tuple(self.mena), bool(self.karty), posledna, chyba)

    def krok(self) -> list[str]:
        """Jedno kolo sledovania (blokuje najviac pár sekúnd). Vráti správy pre stránku."""
        von: list[str] = []
        if not self.pripojene:
            try:
                self.zdroj.pripoj()
            except PcscChyba as chyba:
                text = f"PC/SC sa nepodarilo spustiť: {chyba}"
                if text != self.chyba_sluzby:
                    self.chyba_sluzby = text
                    self.zapis(text, syslog.LOG_ERR)
                    von.append(msg_error(text))
                self.spi(OPAKOVANIE_SLUZBY_S)
                return von
            self.pripojene = True
            if self.chyba_sluzby:
                self.zapis("Služba kariet znova odpovedá")
                self.chyba_sluzby = None
        try:
            if self.cas() >= self.dalsi_zoznam:
                self.dalsi_zoznam = self.cas() + ZOZNAM_CITACIEK_S
                self._zoznam(von)
            if not self.mena:
                self.spi(CAKANIE_NA_ZMENU_MS / 1000)
                return von
            stavy = [(m, self.stav.get(m, 0)) for m in self.mena]
            for meno, stav, atr in self.zdroj.zmeny(stavy, CAKANIE_NA_ZMENU_MS):
                self._zmena(meno, stav, atr, von)
            for meno in list(self.mena):
                if self.stav.get(meno, 0) & STAV_KARTA and meno not in self.karty:
                    self._citaj(meno, von)
        except ZoznamZastaral:
            self.dalsi_zoznam = 0.0
            self.spi(0.1)
        except PcscChyba as chyba:
            self._strata_sluzby(chyba, von)
        return von

    def _zoznam(self, von: list[str]) -> None:
        mena = self.zdroj.citacky()
        if mena != self.mena:
            for meno in [m for m in self.mena if m not in mena]:
                self.stav.pop(meno, None)
                self.atr.pop(meno, None)
                self.chyby.pop(meno, None)
                if self.karty.pop(meno, None) is not None:
                    von.append(msg_removed())
            self.mena = mena
            if mena:
                self.bez_citacky = False
                self.zapis("Čítačky: " + ", ".join(mena))
            von.append(msg_status(mena, bool(self.karty)))
        if not mena and not self.bez_citacky:
            self.bez_citacky = True
            self.zapis(TEXT_BEZ_CITACKY, syslog.LOG_WARNING)
            von.append(msg_error(TEXT_BEZ_CITACKY))

    def _zmena(self, meno: str, stav: int, atr: bytes, von: list[str]) -> None:
        stav &= ~STAV_ZMENENY
        self.stav[meno] = stav
        if stav & (STAV_NEZNAMY | STAV_NEDOSTUPNY):
            self.dalsi_zoznam = 0.0
        if stav & STAV_KARTA:
            self.atr[meno] = atr.hex().upper()
            stara = self.karty.get(meno)
            if stara is not None and stara[0] != stav >> 16:
                self._odlozena(meno, von)  # medzi dvoma kolami kartu vymenili
        else:
            self.chyby.pop(meno, None)
            if meno in self.karty:
                self._odlozena(meno, von)

    def _odlozena(self, meno: str, von: list[str]) -> None:
        del self.karty[meno]
        self.zapis("Karta odložená")
        von.append(msg_removed())
        von.append(msg_status(self.mena, bool(self.karty)))

    def _citaj(self, meno: str, von: list[str]) -> None:
        try:
            uid, chyba = self.zdroj.precitaj(meno)
        except KartaPrec:
            return
        except PcscChyba as e:
            # napr. karta neodpovedá alebo ju drží iný program: skúša sa znova, hlási sa raz
            text = f"Čítačka „{meno}“: {e}"
            if self.chyby.get(meno) != text:
                self.chyby[meno] = text
                self.zapis(text, syslog.LOG_WARNING)
                von.append(msg_error(text))
            return
        self.chyby.pop(meno, None)
        pocitadlo = self.stav.get(meno, 0) >> 16
        if uid is not None and len(uid) // 2 in (4, 7, 10):
            karta = msg_card(uid, self.atr.get(meno, ""), meno)
            self.karty[meno] = (pocitadlo, karta)
            self.zapis(f"Karta priložená ({skratene_uid(uid)})")
            von.append(msg_status(self.mena, True))
            von.append(karta)
            return
        self.karty[meno] = (pocitadlo, None)
        text = (
            f"Neobvyklá dĺžka čísla karty ({len(uid) // 2} bajtov), terminál ju neprijme"
            if uid is not None
            else f"Kartu sa nepodarilo prečítať: {chyba}"
        )
        self.zapis(text, syslog.LOG_WARNING)
        von.append(msg_status(self.mena, True))
        von.append(msg_error(text))

    def _strata_sluzby(self, chyba: Exception, von: list[str]) -> None:
        mala_kartu = bool(self.karty)
        self.zdroj.odpoj()
        self.pripojene = False
        self._vynuluj()
        text = f"Služba kariet prestala odpovedať, pripájam znova: {chyba}"
        self.chyba_sluzby = text
        self.zapis(text, syslog.LOG_ERR)
        if mala_kartu:
            von.append(msg_removed())
        von.append(msg_status([], False))
        von.append(msg_error(text))
        self.spi(OPAKOVANIE_SLUZBY_S)

    def skonci(self) -> None:
        self.zdroj.odpoj()
        self.pripojene = False


# ---------------------------------------------------------------------------------------------------------------------
# WebSocket server na 127.0.0.1
# ---------------------------------------------------------------------------------------------------------------------
def over_poziadavku(host: str, upgrade: str, origin: str, port: int, povolene) -> tuple[int, bool]:
    """Rozhodne o HTTP požiadavke. Vráti (stav, je_websocket); stav 101 = prijať."""
    if host not in (f"127.0.0.1:{port}", f"localhost:{port}"):
        return 403, False
    if upgrade.lower() != "websocket":
        return 200, False
    if origin and origin.rstrip("/") not in povolene:
        return 403, True
    return 101, True


class Server:
    def __init__(self, port: int, povolene, zapis) -> None:
        self.port = port
        self.povolene = tuple(p.strip().rstrip("/") for p in povolene if p.strip())
        self.zapis = zapis
        self.obraz = Obraz()
        self.klienti: set[asyncio.Queue] = set()

    async def poziadavka(self, path, hlavicky):
        """process_request knižnice websockets: None = pokračovať v nadviazaní spojenia."""
        host = ",".join(hlavicky.get_all("Host"))
        upgrade = ",".join(hlavicky.get_all("Upgrade"))
        origin = ",".join(hlavicky.get_all("Origin"))
        stav, websocket = over_poziadavku(host, upgrade, origin, self.port, self.povolene)
        if stav == 101:
            return None
        if stav == 200:
            telo = f"citacka-most {VERZIA} beží. Pripojenie je len cez WebSocket z terminálu.".encode()
            return HTTPStatus.OK, [("Content-Type", "text/plain; charset=utf-8")], telo
        if websocket:
            self.zapis(
                f"Spojenie odmietnuté: stránka {ocisti(origin, 120)} nie je povolená (--povolene)",
                syslog.LOG_WARNING,
            )
        return HTTPStatus.FORBIDDEN, [], b""

    async def obsluz(self, spojenie, path=None) -> None:
        fronta: asyncio.Queue = asyncio.Queue(maxsize=200)
        for s in self.obraz.uvodne_spravy():
            fronta.put_nowait(s)
        self.klienti.add(fronta)
        self.zapis(f"Stránka pripojená (pripojené: {len(self.klienti)})")
        pisar = asyncio.ensure_future(self._pis(spojenie, fronta))
        try:
            async for _ in spojenie:  # od stránky sa nič nespracúva
                pass
        except Exception:  # noqa: BLE001 - spadnuté spojenie nie je chyba mosta
            pass
        finally:
            pisar.cancel()
            self.klienti.discard(fronta)
            self.zapis(f"Stránka sa odpojila (pripojené: {len(self.klienti)})")

    async def _pis(self, spojenie, fronta: asyncio.Queue) -> None:
        try:
            while True:
                await asyncio.wait_for(spojenie.send(await fronta.get()), 5)
        except asyncio.CancelledError:
            raise
        except Exception:  # noqa: BLE001
            await spojenie.close()

    def rozposli(self, spravy) -> None:
        for fronta in list(self.klienti):
            for s in spravy:
                if fronta.full():
                    break  # stránka nestíha; _pis po 5 s spojenie zavrie a stránka sa pripojí znova
                fronta.put_nowait(s)


def oznam_systemd(text: str) -> None:
    """sd_notify bez ďalšej knižnice (READY=1, WATCHDOG=1). Mimo služby nerobí nič."""
    adresa = os.environ.get("NOTIFY_SOCKET")
    if not adresa:
        return
    if adresa.startswith("@"):
        adresa = "\0" + adresa[1:]
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as s:
            s.sendto(text.encode(), adresa)
    except OSError:
        pass


async def bez(sledovac: Sledovac, server: Server, stop: asyncio.Event, pripraveny: asyncio.Event | None = None):
    from websockets.legacy.server import serve

    slucka = asyncio.get_running_loop()
    vlakno = ThreadPoolExecutor(max_workers=1)  # PC/SC volania blokujú a majú ostať v jednom vlákne
    try:
        async with serve(
            server.obsluz,
            "127.0.0.1",
            server.port,
            process_request=server.poziadavka,
            max_size=1024,
            compression=None,
        ):
            server.zapis(
                f"Most {VERZIA} beží na ws://127.0.0.1:{server.port}/, povolené stránky: {', '.join(server.povolene)}"
            )
            oznam_systemd("READY=1")
            if pripraveny:
                pripraveny.set()
            posledny_ping = time.monotonic()
            while not stop.is_set():
                spravy = await slucka.run_in_executor(vlakno, sledovac.krok)
                server.obraz = sledovac.obraz()
                server.rozposli(spravy)
                if time.monotonic() - posledny_ping >= PING_S:
                    posledny_ping = time.monotonic()
                    server.rozposli([msg_ping()])
                oznam_systemd("WATCHDOG=1")  # ak sa PC/SC volanie zasekne, systemd službu reštartuje
    finally:
        await slucka.run_in_executor(vlakno, sledovac.skonci)
        vlakno.shutdown()
        server.zapis("Most zastavený")


def argumenty(argv=None) -> argparse.Namespace:
    p = argparse.ArgumentParser(description="Most medzi čítačkou kariet (PC/SC) a terminálom Dochádzka.")
    p.add_argument("--port", type=int, default=PREDVOLENY_PORT, help="port na 127.0.0.1 (predvolene 8765)")
    p.add_argument(
        "--povolene",
        action="append",
        help=f"adresa stránky, ktorej smie most posielať karty (dá sa opakovať; predvolene {PREDVOLENY_POVOD})",
    )
    p.add_argument("--simulacia", action="store_true", help="bez čítačky: skúšobná karta každé 3 s")
    args = p.parse_args(argv)
    if not 1024 <= args.port <= 65535:
        p.error("--port musí byť 1024 až 65535")
    args.povolene = args.povolene or [PREDVOLENY_POVOD]
    return args


async def hlavna(args: argparse.Namespace) -> None:
    zapis = Zapis()
    stop = asyncio.Event()
    slucka = asyncio.get_running_loop()
    for signal_cislo in (signal.SIGTERM, signal.SIGINT):
        slucka.add_signal_handler(signal_cislo, stop.set)
    zdroj = SimulovaneCitacky() if args.simulacia else PcscCitacky()
    await bez(Sledovac(zdroj, zapis), Server(args.port, args.povolene, zapis), stop)


if __name__ == "__main__":
    asyncio.run(hlavna(argumenty()))
