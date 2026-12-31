#!/usr/bin/env python3
"""Overenie súboru dochs_closures.json (uzávierky, neprítomnosti, razenia z klienta, príkazy na nadčas a dni upravené v HR z Accessu pre terminál, kontrakt 1.12.0, schema_version 1).

Použitie:  python3 -I verify_closures.py dochs_closures.json [--strict]

Kontroly (chyby ukončia program kódom 1; --strict zmení aj upozornenia na chyby):
  1. Platný JSON (UTF-8, môže mať BOM), schema_version == 1, všetky povinné kľúče, žiadne neznáme kľúče
     (zamestnanec je len osobné číslo, žiadne mená ani e-maily).
  2. Záznam uzávierky: osobné číslo, rok, platný mesiac, stav CLOSED alebo REOPENED, state_seq, platný čas zmeny.
     state_seq je počítadlo zmien stavu mesiaca zamestnanca (uzavretie = 1, otvorenie = 2, uzavretie = 3 …),
     preto CLOSED má nepárne a REOPENED párne číslo.
  3. CLOSED nesie totals (worked_min, expected_min, balance_min) a counted_punches (jedinečné uuid); REOPENED žiadne z nich
     ani report_code.
  4. Jedinečnosť: jeden záznam na zamestnanca a mesiac.
  5. Úplnosť: counts.closures a counts.counted_punches zodpovedajú obsahu (zachytí orezaný alebo poškodený súbor).
  6. days (1.7.0, voliteľné, len CLOSED): dni mesiaca vzostupne bez opakovania, súčet každého stĺpca sa rovná totals.
  7. absences (1.7.0, voliteľné): rozsah mesiacov, jeden záznam na zamestnanca a deň v rozsahu, prerušenie v dni raz,
     minúty dňa spolu najviac 1440; counts.absence_days zodpovedá počtu a je v súbore práve vtedy, keď je v ňom absences.
  8. client_punches (1.8.0, voliteľné): rozsah mesiacov, platný miestny čas v rozsahu, kód a smer, rovnaké razenie len raz;
     counts.client_punches zodpovedá počtu a je v súbore práve vtedy, keď je v ňom client_punches.
  9. overtime_orders (1.9.0, voliteľné): rozsah mesiacov, deň zamestnanca v rozsahu len raz, žiadny iný údaj;
     counts.overtime_order_days zodpovedá počtu a je v súbore práve vtedy, keď je v ňom overtime_orders.
 10. hr_days (1.12.0, voliteľné): rozsah mesiacov, deň zamestnanca v rozsahu len raz, minúty v rozsahu, razenia podľa času,
     external_id práve pri razení z terminálu a nie zároveň v rejected; counts.hr_days je v súbore práve vtedy, keď je v ňom hr_days.
Upozornenie: balance_min sa líši od worked_min − expected_min (Access smie uznávať nadčas inak, preto to nie je chyba);
mesiac neskorší než čas zostavenia súboru.
Výstup: kód 0 = v poriadku, 1 = chyba. Nič nemení, len číta. Používa len štandardnú knižnicu Pythonu.
"""
import calendar
import datetime
import json
import re
import sys

TOP_REQ = ["schema_version", "closures_version", "organization_id", "closures", "counts"]
TOP_OPT = ["generated_at", "absences", "client_punches", "overtime_orders", "hr_days"]
ENTRY_REQ = ["personnel_number", "year", "month", "state", "state_seq", "changed_at"]
ENTRY_OPT = ["report_code", "totals", "counted_punches", "days"]
TOTALS_KEYS = ["worked_min", "expected_min", "balance_min"]
STATES = {"CLOSED", "REOPENED"}
MAX_COUNTED = 5000
MAX_MIN = 44640   # 31 dní po 1440 minút

VERSION_RE = re.compile(r"^[0-9]{4}\.[0-9]{2}\.[0-9]{2}\.[0-9]{4}$")
LOCAL_RE = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}$")
UUID_RE = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
MONTH_RE = re.compile(r"^[0-9]{4}-(0[1-9]|1[0-2])$")
DATE_RE = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}$")
CODE_RE = re.compile(r"^[A-Z][A-Z0-9_]{0,19}$")
PN_RE = re.compile(r"^[0-9A-Za-z]{1,20}$")
TIME_RE = re.compile(r"^([01][0-9]|2[0-3]):[0-5][0-9]$")
HR_DAY_KEYS = ["personnel_number", "date", "worked_min", "expected_min", "balance_min", "overtime_min", "punches", "rejected"]


def is_int(v):
    return isinstance(v, int) and not isinstance(v, bool)


def parse_local(s):
    try:
        return datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%S")
    except (TypeError, ValueError):
        return None


def check_totals(t, where, errs):
    if not isinstance(t, dict):
        errs.append(f"{where}: totals musí byť objekt")
        return None
    extra = sorted(set(t) - set(TOTALS_KEYS))
    missing = [k for k in TOTALS_KEYS if k not in t]
    if extra:
        errs.append(f"{where}: totals má neznáme kľúče {extra}")
    if missing:
        errs.append(f"{where}: totals nemá povinné kľúče {missing}")
        return None
    ok = True
    for k in TOTALS_KEYS:
        v = t[k]
        lo = -MAX_MIN if k == "balance_min" else 0
        if not is_int(v) or not (lo <= v <= MAX_MIN):
            errs.append(f"{where}: totals.{k} musí byť celé číslo {lo} až {MAX_MIN}")
            ok = False
    return t if ok else None


def in_range(v, lo, hi):
    return is_int(v) and lo <= v <= hi


def exact_keys(obj, keys, where, errs):
    if not isinstance(obj, dict) or set(obj) != set(keys):
        errs.append(f"{where}: musí mať presne kľúče {sorted(keys)}")
        return False
    return True


def check_days(days, totals, year, month, where, errs):
    if not isinstance(days, list) or not days:
        errs.append(f"{where}: days musí byť neprázdne pole")
        return
    sums = dict.fromkeys(TOTALS_KEYS, 0)
    last = 0
    for i, d in enumerate(days):
        w = f"{where}.days[{i}]"
        if not exact_keys(d, ["day"] + TOTALS_KEYS, w, errs):
            return
        if not (in_range(d["worked_min"], 0, 2880) and in_range(d["expected_min"], 0, 1440) and in_range(d["balance_min"], -1440, 2880)):
            errs.append(f"{w}: hodnoty v minútach sú mimo rozsahu")
            return
        if not in_range(d["day"], 1, 31) or d["day"] <= last:
            errs.append(f"{w}: day musí byť 1 až 31, vzostupne a bez opakovania")
            return
        last = d["day"]
        for k in TOTALS_KEYS:
            sums[k] += d[k]
    if in_range(year, 2000, 2100) and in_range(month, 1, 12) and last > calendar.monthrange(year, month)[1]:
        errs.append(f"{where}: days má deň {last}, ktorý v mesiaci {year}-{month:02d} nie je")
    if totals and any(sums[k] != totals[k] for k in TOTALS_KEYS):
        errs.append(f"{where}: súčet days {sums} sa nerovná totals")


def check_absences(a, errs):
    """Vráti počet záznamov (None, ak sa nedá určiť)."""
    if not exact_keys(a, ["from_month", "to_month", "days"], "absences", errs):
        return None
    lo, hi, days = a["from_month"], a["to_month"], a["days"]
    if not all(isinstance(m, str) and MONTH_RE.match(m) for m in (lo, hi)) or lo > hi:
        errs.append("absences: from_month a to_month musia mať tvar RRRR-MM a from_month nesmie byť neskôr")
        return None
    if not isinstance(days, list):
        errs.append("absences.days musí byť pole")
        return None
    seen = set()
    for i, d in enumerate(days):
        w = f"absences.days[{i}]"
        if not exact_keys(d, ["personnel_number", "date", "items"], w, errs):
            continue
        pn, date, items = d["personnel_number"], d["date"], d["items"]
        if not isinstance(pn, str) or not PN_RE.match(pn):
            errs.append(f"{w}: personnel_number musí byť text z 1 až 20 znakov 0-9 a písmen")
        ok = isinstance(date, str) and DATE_RE.match(date)
        if ok:
            try:
                datetime.date.fromisoformat(date)
            except ValueError:
                ok = False
        if not ok:
            errs.append(f"{w}: date musí byť platný dátum RRRR-MM-DD")
        elif not (lo <= date[:7] <= hi):
            errs.append(f"{w}: date {date} je mimo rozsahu {lo} až {hi}")
        if (str(pn), str(date)) in seen:
            errs.append(f"{w}: duplicitný záznam pre osobné číslo {pn} a deň {date}")
        seen.add((str(pn), str(date)))
        if not isinstance(items, list) or len(items) > 10:
            errs.append(f"{w}: items musí byť pole s najviac 10 položkami")
            continue
        total, codes = 0, set()
        for j, it in enumerate(items):
            if not exact_keys(it, ["interruption", "minutes"], f"{w}.items[{j}]", errs):
                continue
            if not in_range(it["interruption"], 2, 9999) or it["interruption"] in codes:
                errs.append(f"{w}.items[{j}]: interruption musí byť 2 až 9999 a v dni raz")
            else:
                codes.add(it["interruption"])
            if not in_range(it["minutes"], 0, 1440):
                errs.append(f"{w}.items[{j}]: minutes musí byť celé číslo 0 až 1440")
            else:
                total += it["minutes"]
        if total > 1440:
            errs.append(f"{w}: minúty spolu ({total}) sú viac než 1440")
    return len(days)


def check_client_punches(a, errs):
    """Vráti počet razení (None, ak sa nedá určiť)."""
    if not exact_keys(a, ["from_month", "to_month", "items"], "client_punches", errs):
        return None
    lo, hi, items = a["from_month"], a["to_month"], a["items"]
    if not all(isinstance(m, str) and MONTH_RE.match(m) for m in (lo, hi)) or lo > hi:
        errs.append("client_punches: from_month a to_month musia mať tvar RRRR-MM a from_month nesmie byť neskôr")
        return None
    if not isinstance(items, list):
        errs.append("client_punches.items musí byť pole")
        return None
    seen = set()
    for i, p in enumerate(items):
        w = f"client_punches.items[{i}]"
        if not exact_keys(p, ["personnel_number", "at", "code", "direction"], w, errs):
            continue
        pn, at, code, direction = p["personnel_number"], p["at"], p["code"], p["direction"]
        if not isinstance(pn, str) or not PN_RE.match(pn):
            errs.append(f"{w}: personnel_number musí byť text z 1 až 20 znakov 0-9 a písmen")
        if not isinstance(at, str) or not LOCAL_RE.match(at) or parse_local(at) is None:
            errs.append(f"{w}: at musí mať tvar RRRR-MM-DDTHH:MM:SS a platný čas")
        elif not (lo <= at[:7] <= hi):
            errs.append(f"{w}: at {at} je mimo rozsahu {lo} až {hi}")
        if not isinstance(code, str) or not CODE_RE.match(code):
            errs.append(f"{w}: code musí byť kód razenia (veľké písmená, číslice, podčiarkovník, najviac 20 znakov)")
        if direction not in ("IN", "OUT"):
            errs.append(f"{w}: direction musí byť IN alebo OUT")
        key = (str(pn), str(at), str(code), str(direction))
        if key in seen:
            errs.append(f"{w}: rovnaké razenie je v zozname dvakrát")
        seen.add(key)
    return len(items)


def check_overtime_orders(a, errs):
    """Vráti počet dní (None, ak sa nedá určiť)."""
    if not exact_keys(a, ["from_month", "to_month", "days"], "overtime_orders", errs):
        return None
    lo, hi, days = a["from_month"], a["to_month"], a["days"]
    if not all(isinstance(m, str) and MONTH_RE.match(m) for m in (lo, hi)) or lo > hi:
        errs.append("overtime_orders: from_month a to_month musia mať tvar RRRR-MM a from_month nesmie byť neskôr")
        return None
    if not isinstance(days, list):
        errs.append("overtime_orders.days musí byť pole")
        return None
    seen = set()
    for i, d in enumerate(days):
        w = f"overtime_orders.days[{i}]"
        if not exact_keys(d, ["personnel_number", "date"], w, errs):
            continue
        pn, date = d["personnel_number"], d["date"]
        if not isinstance(pn, str) or not PN_RE.match(pn):
            errs.append(f"{w}: personnel_number musí byť text z 1 až 20 znakov 0-9 a písmen")
        try:
            ok = isinstance(date, str) and DATE_RE.match(date) and datetime.date.fromisoformat(date)
        except ValueError:
            ok = False
        if not ok:
            errs.append(f"{w}: date musí byť platný dátum RRRR-MM-DD")
        elif not (lo <= date[:7] <= hi):
            errs.append(f"{w}: date {date} je mimo rozsahu {lo} až {hi}")
        if (str(pn), str(date)) in seen:
            errs.append(f"{w}: duplicitný príkaz pre osobné číslo {pn} a deň {date}")
        seen.add((str(pn), str(date)))
    return len(days)


def check_hr_days(a, errs):
    """Vráti počet dní (None, ak sa nedá určiť)."""
    if not exact_keys(a, ["from_month", "to_month", "days"], "hr_days", errs):
        return None
    lo, hi, days = a["from_month"], a["to_month"], a["days"]
    if not all(isinstance(m, str) and MONTH_RE.match(m) for m in (lo, hi)) or lo > hi:
        errs.append("hr_days: from_month a to_month musia mať tvar RRRR-MM a from_month nesmie byť neskôr")
        return None
    if not isinstance(days, list):
        errs.append("hr_days.days musí byť pole")
        return None
    seen, ids = set(), set()
    for i, d in enumerate(days):
        w = f"hr_days.days[{i}]"
        if not exact_keys(d, HR_DAY_KEYS, w, errs):
            continue
        pn, date = d["personnel_number"], d["date"]
        if not isinstance(pn, str) or not PN_RE.match(pn):
            errs.append(f"{w}: personnel_number musí byť text z 1 až 20 znakov 0-9 a písmen")
        try:
            ok = isinstance(date, str) and DATE_RE.match(date) and datetime.date.fromisoformat(date)
        except ValueError:
            ok = False
        if not ok:
            errs.append(f"{w}: date musí byť platný dátum RRRR-MM-DD")
        elif not (lo <= date[:7] <= hi):
            errs.append(f"{w}: date {date} je mimo rozsahu {lo} až {hi}")
        if (str(pn), str(date)) in seen:
            errs.append(f"{w}: duplicitný deň {date} pre osobné číslo {pn}")
        seen.add((str(pn), str(date)))
        if not (in_range(d["worked_min"], 0, 2880) and in_range(d["expected_min"], 0, 1440)
                and in_range(d["balance_min"], -1440, 2880) and in_range(d["overtime_min"], 0, 1440)):
            errs.append(f"{w}: hodnoty v minútach sú mimo rozsahu")
        if not all(isinstance(d[k], list) and len(d[k]) <= 200 for k in ("punches", "rejected")):
            errs.append(f"{w}: punches a rejected musia byť polia s najviac 200 položkami")
            continue
        last = ""
        for j, p in enumerate(d["punches"]):
            wp = f"{w}.punches[{j}]"
            term = isinstance(p, dict) and p.get("origin") == "TERMINAL"
            if not exact_keys(p, ["time", "interruption", "phase", "origin"] + (["external_id"] if term else []), wp, errs):
                continue
            if not isinstance(p["time"], str) or not TIME_RE.match(p["time"]) or p["time"] < last:
                errs.append(f"{wp}: time musí byť HH:MM, vzostupne")
            else:
                last = p["time"]
            if not in_range(p["interruption"], 1, 9999) or p["phase"] not in ("START", "END") or p["origin"] not in ("TERMINAL", "CLIENT", "HR"):
                errs.append(f"{wp}: neplatné prerušenie, phase alebo origin")
        for x in [p["external_id"] for p in d["punches"] if isinstance(p, dict) and "external_id" in p] + d["rejected"]:
            if not isinstance(x, str) or not UUID_RE.match(x):
                errs.append(f"{w}: external_id musí byť uuid")
            elif x.lower() in ids:
                errs.append(f"{w}: razenie {x} je v súbore dvakrát")
            else:
                ids.add(x.lower())
    return len(days)


def check(doc, strict=False):
    errs, warns = [], []
    if not isinstance(doc, dict):
        return ["súbor musí byť JSON objekt"], warns
    extra = sorted(set(doc) - set(TOP_REQ) - set(TOP_OPT))
    if extra:
        errs.append(f"neznáme kľúče najvyššej úrovne: {extra}")
    for k in TOP_REQ:
        if k not in doc:
            errs.append(f"chýba povinný kľúč {k}")
    if errs:
        return errs, warns

    if doc["schema_version"] != 1 or not is_int(doc["schema_version"]):
        errs.append("schema_version musí byť 1")
    if not isinstance(doc["closures_version"], str) or not VERSION_RE.match(doc["closures_version"]):
        errs.append("closures_version musí mať tvar rrrr.mm.dd.hhmm")
    gen = None
    if "generated_at" in doc:
        gen = parse_local(doc["generated_at"]) if isinstance(doc["generated_at"], str) and LOCAL_RE.match(doc["generated_at"]) else None
        if gen is None:
            errs.append("generated_at musí mať tvar RRRR-MM-DDTHH:MM:SS a platný čas")
    if not isinstance(doc["organization_id"], str) or not UUID_RE.match(doc["organization_id"]):
        errs.append("organization_id musí byť uuid")

    closures = doc["closures"]
    if not isinstance(closures, list):
        errs.append("closures musí byť pole")
        return errs, warns

    seen = set()
    total_counted = 0
    for i, c in enumerate(closures):
        where = f"closures[{i}]"
        if not isinstance(c, dict):
            errs.append(f"{where}: musí byť objekt")
            continue
        extra = sorted(set(c) - set(ENTRY_REQ) - set(ENTRY_OPT))
        if extra:
            errs.append(f"{where}: neznáme kľúče {extra}")
        missing = [k for k in ENTRY_REQ if k not in c]
        if missing:
            errs.append(f"{where}: chýbajú povinné kľúče {missing}")
            continue

        pn, year, month = c["personnel_number"], c["year"], c["month"]
        if not isinstance(pn, str) or not PN_RE.match(pn):
            errs.append(f"{where}: personnel_number musí byť text z 1 až 20 znakov 0-9 a písmen")
        if not is_int(year) or not (2000 <= year <= 2100):
            errs.append(f"{where}: year musí byť celé číslo 2000 až 2100")
        if not is_int(month) or not (1 <= month <= 12):
            errs.append(f"{where}: month musí byť celé číslo 1 až 12")
        key = (pn, year, month)
        if key in seen:
            errs.append(f"{where}: duplicitný záznam pre osobné číslo {pn} a mesiac {year}-{month}")
        seen.add(key)

        state, seq = c["state"], c["state_seq"]
        if state not in STATES:
            errs.append(f"{where}: state musí byť CLOSED alebo REOPENED")
        if not is_int(seq) or not (1 <= seq <= 1000000):
            errs.append(f"{where}: state_seq musí byť celé číslo 1 až 1000000")
        elif state == "CLOSED" and seq % 2 == 0:
            errs.append(f"{where}: CLOSED musí mať nepárne state_seq (uzavretie je 1., 3., … zmena stavu), má {seq}")
        elif state == "REOPENED" and seq % 2 == 1:
            errs.append(f"{where}: REOPENED musí mať párne state_seq (otvorenie je 2., 4., … zmena stavu), má {seq}")

        if not isinstance(c["changed_at"], str) or not LOCAL_RE.match(c["changed_at"]) or parse_local(c["changed_at"]) is None:
            errs.append(f"{where}: changed_at musí mať tvar RRRR-MM-DDTHH:MM:SS a platný čas")

        if "report_code" in c:
            rc = c["report_code"]
            if not isinstance(rc, str) or not (1 <= len(rc) <= 25):
                errs.append(f"{where}: report_code musí byť text z 1 až 25 znakov")

        if state == "CLOSED":
            for k in ("totals", "counted_punches"):
                if k not in c:
                    errs.append(f"{where}: CLOSED musí mať {k}")
            totals = check_totals(c["totals"], where, errs) if "totals" in c else None
            if totals and totals["balance_min"] != totals["worked_min"] - totals["expected_min"]:
                warns.append(f"{where}: balance_min ({totals['balance_min']}) sa líši od worked_min − expected_min "
                             f"({totals['worked_min'] - totals['expected_min']})")
            if "days" in c:
                check_days(c["days"], totals, year, month, where, errs)
            if "counted_punches" in c:
                cp = c["counted_punches"]
                if not isinstance(cp, list):
                    errs.append(f"{where}: counted_punches musí byť pole")
                else:
                    if len(cp) > MAX_COUNTED:
                        errs.append(f"{where}: counted_punches má {len(cp)} položiek, najviac {MAX_COUNTED}")
                    bad = [x for x in cp if not isinstance(x, str) or not UUID_RE.match(x)]
                    if bad:
                        errs.append(f"{where}: counted_punches obsahuje {len(bad)} hodnôt, ktoré nie sú uuid")
                    ok = [x.lower() for x in cp if isinstance(x, str) and UUID_RE.match(x)]
                    if len(set(ok)) != len(ok):
                        errs.append(f"{where}: counted_punches obsahuje duplicity")
                    total_counted += len(cp)
        elif state == "REOPENED":
            for k in ENTRY_OPT:
                if k in c:
                    errs.append(f"{where}: REOPENED nesmie mať {k}")

        if gen is not None and is_int(year) and is_int(month) and (year, month) > (gen.year, gen.month):
            warns.append(f"{where}: mesiac {year}-{month:02d} je neskorší než čas zostavenia súboru")

    want = {"closures", "counted_punches"}
    n_abs = None
    if "absences" in doc:
        want = want | {"absence_days"}
        n_abs = check_absences(doc["absences"], errs)
    n_cli = None
    if "client_punches" in doc:
        want = want | {"client_punches"}
        n_cli = check_client_punches(doc["client_punches"], errs)
    n_ord = None
    if "overtime_orders" in doc:
        want = want | {"overtime_order_days"}
        n_ord = check_overtime_orders(doc["overtime_orders"], errs)
    n_hrd = None
    if "hr_days" in doc:
        want = want | {"hr_days"}
        n_hrd = check_hr_days(doc["hr_days"], errs)
    counts = doc["counts"]
    if not isinstance(counts, dict) or set(counts) != want:
        errs.append(f"counts musí mať presne kľúče {sorted(want)}")
    else:
        if counts["closures"] != len(closures):
            errs.append(f"counts.closures ({counts['closures']}) nezodpovedá počtu záznamov ({len(closures)})")
        if counts["counted_punches"] != total_counted:
            errs.append(f"counts.counted_punches ({counts['counted_punches']}) nezodpovedá súčtu counted_punches ({total_counted})")
        if n_abs is not None and counts["absence_days"] != n_abs:
            errs.append(f"counts.absence_days ({counts['absence_days']}) nezodpovedá počtu záznamov ({n_abs})")

        if n_cli is not None and counts["client_punches"] != n_cli:
            errs.append(f"counts.client_punches ({counts['client_punches']}) nezodpovedá počtu razení ({n_cli})")
        if n_ord is not None and counts["overtime_order_days"] != n_ord:
            errs.append(f"counts.overtime_order_days ({counts['overtime_order_days']}) nezodpovedá počtu dní ({n_ord})")
        if n_hrd is not None and counts["hr_days"] != n_hrd:
            errs.append(f"counts.hr_days ({counts['hr_days']}) nezodpovedá počtu upravených dní ({n_hrd})")

    if strict:
        errs.extend(f"(--strict) {w}" for w in warns)
        warns = []
    return errs, warns


def load(path):
    with open(path, "rb") as fh:
        raw = fh.read()
    if raw.startswith(b"\xef\xbb\xbf"):
        raw = raw[3:]
    return json.loads(raw.decode("utf-8"))


def main(argv):
    if not argv or argv[0].startswith("-"):
        print(__doc__)
        return 1
    try:
        doc = load(argv[0])
    except (OSError, UnicodeDecodeError, ValueError) as ex:
        print(f"CHYBA: súbor sa nedá prečítať ako JSON: {ex}")
        return 1
    errs, warns = check(doc, strict="--strict" in argv)
    for w in warns:
        print("UPOZORNENIE:", w)
    for e in errs:
        print("CHYBA:", e)
    if errs:
        print(f"Nevyhovuje: {len(errs)} chýb, {len(warns)} upozornení.")
        return 1
    n_closed = sum(1 for c in doc["closures"] if c["state"] == "CLOSED")
    print(f"V poriadku: {len(doc['closures'])} záznamov ({n_closed} uzavretých, {len(doc['closures']) - n_closed} znova otvorených), "
          f"{doc['counts']['counted_punches']} zarátaných razení, "
          f"{doc['counts'].get('absence_days', 0)} dní neprítomností, "
          f"{doc['counts'].get('client_punches', 0)} razení z klienta, "
          f"{doc['counts'].get('overtime_order_days', 0)} dní s príkazom na nadčas, "
          f"{doc['counts'].get('hr_days', 0)} dní upravených v HR, verzia {doc['closures_version']}"
          + (f", {len(warns)} upozornení." if warns else "."))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
