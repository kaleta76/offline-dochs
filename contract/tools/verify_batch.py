#!/usr/bin/env python3
"""Overenie dávky alebo potvrdenia medzi terminálom a Accessom (davka_*.dochs, kontrakt 1.10.0, doplnok 1.12.0, protokol 1).

Použitie:  python3 -I verify_batch.py davka_….dochs [--final RRRR-MM] [--code] [--extract PRIECINOK]

Kontroly (chyby ukončia program kódom 1):
  1. Obal: prvý riadok s verziou protokolu, kľúče v pevnom poradí, žiadny neznámy, header_sha256 sedí, len ASCII a LF.
  2. Každý súbor má presnú dĺžku a SHA-256; za posledným súborom už nič nie je.
  3. BATCH má seq aspoň 1 a aspoň jeden súbor; RECEIPT má seq 0, žiadny súbor a aspoň jedno potvrdenie.
  4. SRV_HR nesie za každý mesiac dvojicu punches_RRRRMM.csv a voids_RRRRMM.csv a najviac jeden client_voids.csv; HR_SRV dochs_closures.json a/alebo dochs_config.json.
  5. Vložené súbory prejdú svojimi overovačmi a sú z rovnakej organizácie ako dávka.
--final   vypíše, či je dávka záverečná za daný mesiac (kód 1, ak nie je).
--code    vypíše kódy na ručné potvrdenie (SPRACOVANÁ, ODMIETNUTÁ, PREKONANÁ).
--extract uloží vložené súbory do existujúceho priečinka, len keď je dávka bez chýb; existujúci súbor neprepíše.
Používa len štandardnú knižnicu Pythonu.
"""
import contextlib
import csv
import datetime
import hashlib
import importlib.util
import io
import json
import os
import re
import sys
import tempfile

sys.dont_write_bytecode = True
MAGIC = "#DOCHS-DAVKA;1"
KEYS = ["kind", "organization_id", "stream", "direction", "generation", "seq", "batch_id", "created_at", "last_processed"]
RESULTS = ("RECEIVED", "PROCESSED", "REJECTED", "SUPERSEDED")
REASONS = ("DAMAGED", "WRONG_ORGANIZATION", "WRONG_STREAM", "UNKNOWN_PROTOCOL", "BAD_SIGNATURE", "GENERATION", "DUPLICATE_SEQ", "CONTENT", "INTERNAL")
MAX_HEADER, MAX_TOTAL, MAX_LIST = 256 * 1024, 50 * 1024 * 1024, 200
MAX_NUM = 2147483647   # Long vo VBA
UUID = r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"
UUID_RE = re.compile(UUID)
SHA_RE = re.compile(r"[0-9a-f]{64}")
STREAM_RE = re.compile(r"[A-Z0-9]{1,12}")
MONTHLY_RE = re.compile(r"(punches|voids)_([0-9]{4})(0[1-9]|1[0-2])\.csv")
CLIENT_VOIDS = "client_voids.csv"
CLIENT_VOIDS_HEADER = ["contract_version", "organization_id", "personnel_number", "client_time_local", "code", "direction", "voided_at_utc"]
ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"   # bez I, L, O, U


def utc(s):
    if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z", s):
        return None
    try:
        return datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%SZ")
    except ValueError:
        return None


def number(s, lo=0):
    """Celé číslo bez úvodných núl, inak None."""
    if not re.fullmatch(r"0|[1-9][0-9]{0,9}", s):
        return None
    n = int(s)
    return n if lo <= n <= MAX_NUM else None


def receipt_code(batch_id, sha256, result):
    """Kód na ručné potvrdenie: 10 znakov z SHA-256, zviazaný s dávkou, jej obsahom a výsledkom."""
    d = hashlib.sha256(f"DOCHS-POTVRDENIE|1|{batch_id}|{sha256}|{result}".encode("ascii")).digest()
    s = "".join(ALPHABET[b % 32] for b in d[:10])
    return s[:5] + "-" + s[5:]


def normalize_code(s):
    s = re.sub(r"[\s-]", "", s).upper().replace("O", "0").replace("I", "1").replace("L", "1")
    return s[:5] + "-" + s[5:]


def file_name(h):
    if h["kind"] == "RECEIPT":
        return f"potvrdenie_{h['stream']}_{h['direction']}_{h['batch_id'][:8]}.dochs"
    return f"davka_{h['stream']}_{h['direction']}_{h['seq']:06d}_{h['batch_id'][:8]}.dochs"


def month_end_utc(year, month):
    """Polnoc po poslednom dni mesiaca v Europe/Bratislava ako UTC. Prvý deň mesiaca má letný čas od apríla do októbra."""
    y, m = (year + 1, 1) if month == 12 else (year, month + 1)
    return datetime.datetime(y, m, 1) - datetime.timedelta(hours=2 if 4 <= m <= 10 else 1)


def build(head, files, sources=(), receipts=()):
    """Zostaví dávku. head = slovník podľa KEYS (hodnoty text alebo číslo), files = [(názov, bajty)]."""
    lines = [MAGIC] + [f"{k}={head[k]}" for k in KEYS]
    lines += ["source=" + ";".join(map(str, s)) for s in sources]
    lines += ["receipt=" + ";".join(map(str, r)) for r in receipts]
    lines += [f"file={n};{len(b)};{hashlib.sha256(b).hexdigest()}" for n, b in files]
    text = ("\n".join(lines) + "\n").encode("ascii")
    return text + f"header_sha256={hashlib.sha256(text).hexdigest()}\n".encode("ascii") + b"".join(b for _, b in files)


def parse(raw):
    """Vráti (hlavička, [(názov, bajty)], chyby). Pri chybe obalu je hlavička None a obsah sa nesmie použiť."""
    if len(raw) > MAX_TOTAL:
        return None, [], ["súbor je väčší než 50 MB"]
    first = raw.split(b"\n", 1)[0]
    if first != MAGIC.encode():
        if first.startswith(b"#DOCHS-DAVKA;"):
            return None, [], ["neznáma verzia protokolu"]
        return None, [], ["súbor nie je dávka (chýba prvý riadok #DOCHS-DAVKA)"]
    mark = raw.find(b"\nheader_sha256=", 0, MAX_HEADER)
    end = raw.find(b"\n", mark + 1) if mark >= 0 else -1
    if end < 0:
        return None, [], ["hlavička je neúplná (chýba header_sha256)"]
    head = raw[:mark + 1]
    if raw[mark + 1:end] != b"header_sha256=" + hashlib.sha256(head).hexdigest().encode():
        return None, [], ["header_sha256 nesedí, hlavička je poškodená"]
    if any(b != 10 and not 32 <= b <= 126 for b in head):
        return None, [], ["hlavička smie mať len znaky ASCII a riadky ukončené LF"]
    errs = []
    lines = [ln.partition("=")[::2] for ln in head.decode("ascii").split("\n")[1:-1]]
    names = [k for k, _ in lines]
    rest = names[len(KEYS):]
    order = {"source": 0, "receipt": 1, "file": 2}
    if names[:len(KEYS)] != KEYS or any(k not in order for k in rest) or rest != sorted(rest, key=lambda k: order.get(k, 9)):
        return None, [], ["hlavička nemá presne určené kľúče v určenom poradí"]
    h = dict(lines[:len(KEYS)])
    seq = number(h["seq"])
    if h["kind"] not in ("BATCH", "RECEIPT"):
        errs.append("kind musí byť BATCH alebo RECEIPT")
    if h["direction"] not in ("SRV_HR", "HR_SRV"):
        errs.append("direction musí byť SRV_HR alebo HR_SRV")
    if not STREAM_RE.fullmatch(h["stream"]):
        errs.append("stream musí mať 1 až 12 veľkých písmen alebo číslic")
    for k in ("organization_id", "generation", "batch_id"):
        if not UUID_RE.fullmatch(h[k]):
            errs.append(f"{k} musí byť uuid malými písmenami")
    if seq is None:
        errs.append("seq musí byť celé číslo")
    h["seq"] = seq
    if utc(h["created_at"]) is None:
        errs.append("created_at musí byť platný čas RRRR-MM-DDTHH:MM:SSZ (UTC)")
    # posledná spracovaná dávka druhej strany: generácia;poradie;batch_id, alebo "-"
    if h["last_processed"] == "-":
        h["last_processed"] = None
    else:
        p = h["last_processed"].split(";")
        if len(p) != 3 or not UUID_RE.fullmatch(p[0]) or number(p[1], 1) is None or not UUID_RE.fullmatch(p[2]):
            errs.append("last_processed musí byť „-“ alebo generácia;poradie;batch_id")
        else:
            h["last_processed"] = {"generation": p[0], "seq": int(p[1]), "batch_id": p[2]}
    h["sources"], h["receipts"], h["files"] = [], [], []
    for k, v in lines[len(KEYS):]:
        p = v.split(";")
        if k == "source":
            if len(p) != 3 or not UUID_RE.fullmatch(p[0]) or (p[1] != "-" and utc(p[1]) is None) or (p[2] != "?" and number(p[2]) is None):
                errs.append("source musí byť zariadenie;posledné spojenie (UTC alebo -);počet čakajúcich razení (číslo alebo ?)")
                continue
            h["sources"].append({"device_id": p[0], "last_contact": None if p[1] == "-" else p[1], "waiting": None if p[2] == "?" else int(p[2])})
        elif k == "receipt":
            r = check_receipt(p, errs)
            if r:
                h["receipts"].append(r)
        else:
            if len(p) != 3 or number(p[1]) is None or not SHA_RE.fullmatch(p[2]):
                errs.append("file musí byť názov;počet bajtov;SHA-256")
                continue
            h["files"].append({"name": p[0], "size": int(p[1]), "sha256": p[2]})
    for k, ident in (("sources", "device_id"), ("receipts", "batch_id"), ("files", "name")):
        ids = [x[ident] for x in h[k]]
        if len(ids) != len(set(ids)):
            errs.append(f"{k}: rovnaká položka je v hlavičke dvakrát")
        if len(ids) > MAX_LIST:
            errs.append(f"{k}: najviac {MAX_LIST} položiek")
    if h["kind"] == "BATCH" and (seq == 0 or not h["files"]):
        errs.append("BATCH musí mať seq aspoň 1 a aspoň jeden súbor")
    if h["kind"] == "RECEIPT" and (seq != 0 or h["files"] or h["sources"] or not h["receipts"]):
        errs.append("RECEIPT má seq 0, aspoň jedno potvrdenie a žiadny súbor ani zdroj")
    if h["direction"] == "HR_SRV" and h["sources"]:
        errs.append("source smie byť len v smere SRV_HR")
    check_names(h, errs)
    if errs:
        return None, [], errs
    pos, files = end + 1, []
    for f in h["files"]:
        b = raw[pos:pos + f["size"]]
        pos += f["size"]
        if len(b) != f["size"]:
            return None, [], [f"{f['name']}: súbor je neúplný"]
        if hashlib.sha256(b).hexdigest() != f["sha256"]:
            return None, [], [f"{f['name']}: SHA-256 nesedí"]
        files.append((f["name"], b))
    if pos != len(raw):
        return None, [], ["za posledným súborom sú údaje navyše"]
    return h, files, []


def check_receipt(p, errs):
    """batch_id;SHA-256 prijatého súboru;výsledok;čas;nové;už známe;čakajúce;chybné;dôvod"""
    ok = len(p) == 9 and UUID_RE.fullmatch(p[0]) and SHA_RE.fullmatch(p[1]) and p[2] in RESULTS and utc(p[3]) is not None
    nums = [number(x) for x in p[4:8]] if ok else []
    if not ok or None in nums:
        errs.append("receipt musí byť batch_id;SHA-256;výsledok;čas;nové;už známe;čakajúce;chybné;dôvod")
        return None
    if (p[8] in REASONS) != (p[2] == "REJECTED") or (p[2] != "REJECTED" and p[8] != "-"):
        errs.append("receipt: dôvod zo zoznamu má mať práve REJECTED, inak „-“")
        return None
    if p[2] != "PROCESSED" and any(nums):
        errs.append("receipt: počty má len PROCESSED, inak sú 0")
        return None
    return dict(zip(("batch_id", "sha256", "result", "at", "new", "known", "waiting", "failed", "reason"), p[:4] + nums + p[8:]))


def check_names(h, errs):
    names = [f["name"] for f in h["files"]]
    if h["direction"] == "HR_SRV":
        if any(n not in ("dochs_closures.json", "dochs_config.json") for n in names):
            errs.append("HR_SRV smie niesť len dochs_closures.json a dochs_config.json")
        return
    got = {"punches": set(), "voids": set()}
    for n in names:
        if n == CLIENT_VOIDS:
            continue
        m = MONTHLY_RE.fullmatch(n)
        if not m:
            errs.append("SRV_HR smie niesť len punches_RRRRMM.csv a voids_RRRRMM.csv (celé mesiace, nie prírastok) a client_voids.csv")
            return
        got[m[1]].add(m[2] + m[3])
    if got["punches"] != got["voids"]:
        errs.append("SRV_HR musí mať za každý mesiac punches_ aj voids_ (aj keď je zoznam prázdny)")


def sibling(name):
    spec = importlib.util.spec_from_file_location(name, os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def check_csv(name, b, org):
    """Pätička a organizácia; pri razeniach aj celý verify_export."""
    body, sep, foot = b.removeprefix(b"\xef\xbb\xbf").rpartition(b"#END;")
    m = re.fullmatch(rb"rows=([0-9]+);sha256=([0-9a-f]{64})\s*", foot)
    if not sep or not m or hashlib.sha256(body).hexdigest() != m[2].decode():
        return [f"{name}: pätička #END nesedí"]
    try:
        rows = list(csv.DictReader(io.StringIO(body.decode("utf-8")), delimiter=";"))
    except (UnicodeDecodeError, csv.Error):
        return [f"{name}: súbor sa nedá prečítať"]
    errs = []
    if len(rows) != int(m[1]):
        errs.append(f"{name}: počet riadkov nesedí s pätičkou")
    if any((r.get("organization_id") or "").lower() != org for r in rows):
        errs.append(f"{name}: iná organizácia než v hlavičke dávky")
    if name == CLIENT_VOIDS and not errs:
        errs += check_client_voids(name, body, rows)
    if name.startswith("punches_") and not errs:
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, name)
            with open(p, "wb") as fh:
                fh.write(b)
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                bad = sibling("verify_export").main([p])
        if bad:
            errs.append(f"{name}: neprešiel overením razení")
    return errs


def check_client_voids(name, body, rows):
    if body.split(b"\r\n", 1)[0].decode("utf-8") != ";".join(CLIENT_VOIDS_HEADER):
        return [f"{name}: hlavička nemá presne stĺpce {CLIENT_VOIDS_HEADER}"]
    errs, seen = [], set()
    for i, r in enumerate(rows, 1):
        try:
            datetime.datetime.strptime(r["client_time_local"] or "", "%Y-%m-%d %H:%M:%S")
            ok = re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}", r["client_time_local"])
        except ValueError:
            ok = False
        if not (ok and None not in r and r["contract_version"] == "1" and re.fullmatch(r"[0-9A-Za-z]{1,20}", r["personnel_number"] or "")
                and re.fullmatch(r"[A-Z][A-Z0-9_]{0,19}", r["code"] or "") and r["direction"] in ("IN", "OUT") and utc(r["voided_at_utc"] or "")):
            errs.append(f"{name}: riadok {i} má neplatné údaje")
            continue
        key = tuple(r[k] for k in ("personnel_number", "client_time_local", "code", "direction"))
        if key in seen:
            errs.append(f"{name}: riadok {i} je v súbore dvakrát")
        seen.add(key)
    return errs


def check_content(h, files):
    errs = []
    for name, b in files:
        if name.endswith(".csv"):
            errs += check_csv(name, b, h["organization_id"])
            continue
        try:
            doc = json.loads(b.decode("utf-8-sig"))
        except ValueError:
            errs.append(f"{name}: neplatný JSON")
            continue
        if not isinstance(doc, dict):
            errs.append(f"{name}: súbor musí byť objekt JSON")
            continue
        errs += [f"{name}: {e}" for e in sibling("verify_closures" if "closures" in name else "verify_config").check(doc)[0]]
        # dochs_config.json organizáciu nenesie, chráni ho hlavička dávky
        if "closures" in name and str(doc.get("organization_id", "")).lower() != h["organization_id"]:
            errs.append(f"{name}: iná organizácia než v hlavičke dávky")
    return errs


def check(raw):
    h, files, errs = parse(raw)
    return h, files, errs or check_content(h, files)


def final_problems(h, year, month):
    """Prečo dávka nie je záverečná za mesiac; prázdny zoznam = je."""
    if h["kind"] != "BATCH" or h["direction"] != "SRV_HR":
        return ["nie je to dávka razení zo servera"]
    out, end = [], month_end_utc(year, month)
    if f"punches_{year:04d}{month:02d}.csv" not in [f["name"] for f in h["files"]]:
        out.append("dávka tento mesiac nenesie")
    if utc(h["created_at"]) < end:
        out.append("dávka vznikla pred koncom mesiaca")
    for s in h["sources"]:
        if s["last_contact"] is None or utc(s["last_contact"]) < end:
            out.append(f"kiosk {s['device_id'][:8]} sa po konci mesiaca nespojil")
        elif s["waiting"] is None:
            out.append(f"kiosk {s['device_id'][:8]} nehlási počet čakajúcich razení")
        elif s["waiting"] > 0:
            out.append(f"kiosk {s['device_id'][:8]} má čakajúce razenia: {s['waiting']}")
    return out


def main(argv):
    if not argv or argv[0].startswith("-"):
        print(__doc__)
        return 1
    month = target = None
    try:
        if "--final" in argv:
            month = re.fullmatch(r"([0-9]{4})-(0[1-9]|1[0-2])", argv[argv.index("--final") + 1])
            if not month:
                raise IndexError
        if "--extract" in argv:
            target = argv[argv.index("--extract") + 1]
    except IndexError:
        print("CHYBA: --final potrebuje mesiac RRRR-MM a --extract priečinok")
        return 1
    with open(argv[0], "rb") as fh:
        raw = fh.read(MAX_TOTAL + 1)
    h, files, errs = check(raw)
    for e in errs:
        print("CHYBA:", e)
    if errs:
        return 1
    sha = hashlib.sha256(raw).hexdigest()
    print(f"OK: {file_name(h)}, vznikla {h['created_at']}, súborov {len(files)}, potvrdení {len(h['receipts'])}, SHA-256 {sha}")
    if "--code" in argv and h["kind"] == "BATCH":
        for r in RESULTS[1:]:
            print(f"kód {r}: {receipt_code(h['batch_id'], sha, r)}")
    if target:
        for n, b in files:
            with open(os.path.join(target, n), "xb") as fh:
                fh.write(b)
    if month:
        why = final_problems(h, int(month[1]), int(month[2]))
        print("Záverečná dávka za mesiac: " + ("áno" if not why else "NIE (" + "; ".join(why) + ")"))
        return 1 if why else 0
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
