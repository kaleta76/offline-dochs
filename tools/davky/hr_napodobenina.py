#!/usr/bin/env python3
"""Napodobenina HR Accessu na skúšky prenosu dávok (kontrakt 1.10.0). Nie je to súčasť prevádzky, používaj len vymyslené údaje.

python3 hr_napodobenina.py prijmi DAVKA.dochs            overí dávku zo servera, zapamätá si ju a vypíše kód potvrdenia
python3 hr_napodobenina.py prijmi DAVKA.dochs --zle      dávku odmietne (REJECTED, CONTENT)
python3 hr_napodobenina.py potvrd                        vyrobí samostatný súbor s potvrdeniami
python3 hr_napodobenina.py posli SUBOR.json [SUBOR.json] vyrobí dávku z HR (dochs_closures.json, dochs_config.json) aj s potvrdeniami
   --poradie N      použije dané poradie (stará alebo dvojitá dávka)
   --generacia      nová databáza HR (nové označenie, poradie od 1)
   --bez-pamate     tvári sa, že HR nespracovala nič (obnova zo zálohy)
   --pozna N        tvári sa, že spracovala dávku servera č. N, ktorú server nemá
   --poskod         zmení jeden bajt
Stav drží v hr_stav.json v aktuálnom priečinku. Kontroly súborov sú v contract/tools/verify_batch.py (musí byť vedľa alebo v contract/tools)."""
import datetime
import hashlib
import importlib.util
import json
import os
import sys
import uuid

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
_p = next(p for p in (os.path.join(HERE, "verify_batch.py"), os.path.join(HERE, "..", "..", "contract", "tools", "verify_batch.py")) if os.path.exists(p))
_s = importlib.util.spec_from_file_location("verify_batch", _p)
vb = importlib.util.module_from_spec(_s)
_s.loader.exec_module(vb)
STAV = "hr_stav.json"


def now():
    return datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def main(a):
    if not a or a[0] not in ("prijmi", "potvrd", "posli"):
        print(__doc__)
        return 1
    st = json.load(open(STAV, encoding="utf-8")) if os.path.exists(STAV) else {"generation": str(uuid.uuid4()), "seq": 0, "org": None, "last": None, "receipts": []}
    if a[0] == "prijmi":
        raw = open(a[1], "rb").read()
        h, files, errs = vb.check(raw)
        if errs:
            print("CHYBA:", *errs, sep="\n  ")
            return 1
        sha = hashlib.sha256(raw).hexdigest()
        print(f"dávka č. {h['seq']}, vznikla {h['created_at']}, súbory: {', '.join(n for n, _ in files) or 'žiadne'}")
        for r in h["receipts"]:
            print(f"  server potvrdzuje {r['batch_id'][:8]}: {r['result']} nové {r['new']} známe {r['known']} chybné {r['failed']} {r['reason']}")
        for s in h["sources"]:
            print(f"  kiosk {s['device_id'][:8]}: {s['last_contact']}, čakajúce {s['waiting']}")
        st["org"] = h["organization_id"]
        if h["kind"] == "BATCH":
            res = "REJECTED" if "--zle" in a else "PROCESSED"
            rows = sum(b.count(b"\r\n") - 2 for n, b in files if n.startswith("punches_"))
            st["receipts"] = [r for r in st["receipts"] if r[0] != h["batch_id"]] + [
                [h["batch_id"], sha, res, now(), rows if res == "PROCESSED" else 0, 0, 0, 0, "-" if res == "PROCESSED" else "CONTENT"]]
            if res == "PROCESSED":
                st["last"] = f"{h['generation']};{h['seq']};{h['batch_id']}"
            print("KÓD POTVRDENIA:", vb.receipt_code(h["batch_id"], sha, res))
        json.dump(st, open(STAV, "w", encoding="utf-8"), indent=1)
        return 0
    if not st["org"]:
        print("CHYBA: najprv prijmi aspoň jednu dávku zo servera")
        return 1
    if "--generacia" in a:
        st["generation"], st["seq"] = str(uuid.uuid4()), 0
    last = st["last"] or "-"
    if "--bez-pamate" in a:
        last = "-"
    if "--pozna" in a:
        last = f"{(st['last'] or '-').split(';')[0]};{a[a.index('--pozna') + 1]};{uuid.uuid4()}"
    files = []
    seq = 0
    if a[0] == "posli":
        for p in a[1:]:
            if p.endswith(".json"):
                b = open(p, "rb").read()
                files.append(("dochs_closures.json" if b'"closures_version"' in b else "dochs_config.json", b))
        seq = int(a[a.index("--poradie") + 1]) if "--poradie" in a else st["seq"] + 1
        st["seq"] = max(st["seq"], seq)
    h = dict(zip(vb.KEYS, ("BATCH" if files else "RECEIPT", st["org"], "HR1", "HR_SRV", st["generation"], seq, str(uuid.uuid4()), now(), last)))
    raw = vb.build(h, files, receipts=st["receipts"])
    name = vb.file_name(h)
    if "--poskod" in a:
        raw, name = raw[:-9] + bytes([raw[-9] ^ 1]) + raw[-8:], "poskodena_" + name
    else:
        errs = vb.check(raw)[2]
        if errs:
            print("CHYBA:", *errs, sep="\n  ")
            return 1
    with open(name, "wb") as fh:
        fh.write(raw)
    json.dump(st, open(STAV, "w", encoding="utf-8"), indent=1)
    print("Vyrobené:", name)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
