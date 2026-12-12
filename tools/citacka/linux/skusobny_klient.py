#!/usr/bin/env python3
"""Skúšobný klient mosta: vypíše správy, aké dostáva terminál. Spúšťa sa na kiosku (aj cez SSH).

    python3 /opt/lab-citacka/skusobny_klient.py            # 60 s, číslo karty skrátene
    python3 /opt/lab-citacka/skusobny_klient.py --cele-uid # celé číslo karty (len na obrazovku)
"""
from __future__ import annotations

import argparse
import asyncio
import json
import sys


def riadok(raw: str, cele_uid: bool = False) -> str | None:
    """Jedna správa mosta ako veta pre človeka; ping sa nevypisuje."""
    m = json.loads(raw)
    typ = m.get("type")
    if typ == "hello":
        return f"Most beží: {m.get('bridge')} {m.get('version')}"
    if typ == "status":
        if not m.get("readers"):
            return "Čítačka nie je pripojená"
        return f"Čítačky: {', '.join(m['readers'])} | karta: {'priložená' if m.get('card') else 'žiadna'}"
    if typ == "card":
        uid = m.get("uid", "")
        if cele_uid:
            uid = ":".join(uid[i : i + 2] for i in range(0, len(uid), 2))
        else:
            uid = "…" + uid[-4:]
        return f"KARTA: UID {uid} ({len(m.get('uid', '')) // 2} B, ATR {m.get('atr', '-')})"
    if typ == "removed":
        return "Karta odložená"
    if typ == "error":
        return f"HLÁSENIE: {m.get('message')}"
    return None


async def sleduj(port: int, povod: str, sekundy: int, cele_uid: bool) -> None:
    from websockets.legacy.client import connect

    async with connect(f"ws://127.0.0.1:{port}/", origin=povod, compression=None) as spojenie:
        slucka = asyncio.get_running_loop()
        koniec = slucka.time() + sekundy
        while (zostava := koniec - slucka.time()) > 0:
            try:
                raw = await asyncio.wait_for(spojenie.recv(), zostava)
            except asyncio.TimeoutError:
                break
            text = riadok(raw, cele_uid)
            if text:
                print(text, flush=True)


def main() -> int:
    p = argparse.ArgumentParser(description="Skúšobný klient mosta pre čítačku.")
    p.add_argument("--port", type=int, default=8765)
    p.add_argument("--povod", default="https://offline-dochs.lovable.app", help="hlavička Origin")
    p.add_argument("--sekundy", type=int, default=60)
    p.add_argument("--cele-uid", action="store_true")
    a = p.parse_args()
    print(f"Počúvam {a.sekundy} s. Priložte a odložte kartu. Koniec: Ctrl+C.")
    try:
        asyncio.run(sleduj(a.port, a.povod, a.sekundy, a.cele_uid))
    except KeyboardInterrupt:
        return 0
    except Exception as chyba:  # noqa: BLE001 - výpis pre človeka namiesto zásobníka
        print(f"Spojenie s mostom zlyhalo: {chyba}", file=sys.stderr)
        print("Skontrolujte službu: systemctl status lab-citacka", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
