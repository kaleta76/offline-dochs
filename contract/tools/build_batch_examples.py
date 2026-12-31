#!/usr/bin/env python3
"""Zostaví zlaté súbory dávok z ostatných zlatých súborov kontraktu (vymyslené údaje). Použitie: python3 -I build_batch_examples.py [--check]"""
import hashlib
import importlib.util
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
EX = os.path.join(HERE, "..", "examples")
_spec = importlib.util.spec_from_file_location("verify_batch", os.path.join(HERE, "verify_batch.py"))
vb = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(vb)

ORG = "0b6f2f0e-5a7e-4b8e-9a43-2c1d5e7a9f01"
GEN_SRV, GEN_HR = "5e000000-0000-4000-8000-000000000001", "42000000-0000-4000-8000-000000000001"
B_CLI = "ba7c0000-0000-4000-8000-000000000013"
B_SRV, B_HR, B_REC = "ba7c0000-0000-4000-8000-000000000012", "ba7c0001-0000-4000-8000-000000000007", "ba7c0002-0000-4000-8000-000000000001"
KIOSK = "d3a1c9e0-0000-4d11-9a11-ddddddddddd1"


def read(name):
    with open(os.path.join(EX, name), "rb") as fh:
        return fh.read()


def head(kind, direction, gen, seq, batch, at, last):
    return dict(zip(vb.KEYS, (kind, ORG, "HR1", direction, gen, seq, batch, at, last)))


def examples():
    srv = vb.build(head("BATCH", "SRV_HR", GEN_SRV, 12, B_SRV, "2026-12-01T05:30:00Z", "-"),
                   [("punches_202611.csv", read("punches_example.csv")), ("voids_202611.csv", read("voids_example.csv"))],
                   sources=[(KIOSK, "2026-12-01T05:29:10Z", 0)])
    client = vb.build(head("BATCH", "SRV_HR", GEN_SRV, 13, B_CLI, "2026-12-02T05:30:00Z", "-"),
                      [("client_voids.csv", read("client_voids_example.csv"))], sources=[(KIOSK, "2026-12-02T05:29:10Z", 0)])
    done = (B_SRV, hashlib.sha256(srv).hexdigest(), "PROCESSED", "2026-12-01T07:15:00Z", 7, 1, 0, 0, "-")
    last = f"{GEN_SRV};12;{B_SRV}"
    hr = vb.build(head("BATCH", "HR_SRV", GEN_HR, 7, B_HR, "2026-12-01T08:00:00Z", last),
                  [("dochs_closures.json", read("closures_example.json")), ("dochs_config.json", read("config_example.json"))], receipts=[done])
    rec = vb.build(head("RECEIPT", "HR_SRV", GEN_HR, 0, B_REC, "2026-12-01T07:15:05Z", last), [], receipts=[done])
    return {"batch_srv_hr_example.dochs": srv, "batch_srv_hr_client_voids_example.dochs": client,
            "batch_hr_srv_example.dochs": hr, "batch_receipt_example.dochs": rec}


def main(argv):
    bad = 0
    for name, raw in examples().items():
        path = os.path.join(EX, name)
        if "--check" in argv:
            same = os.path.exists(path) and read(name) == raw
            print(("OK: " if same else "CHYBA: nesedí ") + name)
            bad += not same
        else:
            with open(path, "wb") as fh:
                fh.write(raw)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
