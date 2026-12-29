#!/usr/bin/env python3
"""Skúšky párovania celého dňa zo všetkých zdrojov (kiosk/terminál + klient v Accesse), pozri tools/parovanie_dna.py."""
import itertools
import os
import re
import sys
import unittest

sys.dont_write_bytecode = True
TU = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, TU)
import parovanie_dna as pd  # noqa: E402

MODUL = os.path.join(TU, "..", "access", "moduly", "mod_19_TerminalImport.bas")


def raz(text):
    """'7:00 WORK/IN, 9:00 DOCTOR/OUT' -> zoznam razení"""
    von = []
    for p in text.split(", "):
        cas, k = p.split(" ")
        h, m = cas.split(":")
        von.append((int(h) * 60 + int(m), *k.split("/")))
    return von


# názov, kiosk, klient, práca, prerušenia, hlásenia
DNI = [
    ("ráno kiosk, odchody klient", "7:00 WORK/IN, 12:00 WORK/IN", "11:30 WORK/OUT, 15:30 WORK/OUT", 480, {7: 30}, []),
    ("presun medzi budovami", "7:00 WORK/IN, 11:00 WORK/OUT", "11:30 WORK/IN, 15:30 WORK/OUT", 480, {7: 30}, []),
    ("lekár z klienta, návrat kiosk", "10:30 WORK/IN, 15:30 WORK/OUT", "7:00 WORK/IN, 9:00 DOCTOR/OUT", 390, {2: 90}, []),
    ("lekár z kiosku, návrat klient", "7:00 WORK/IN, 9:00 DOCTOR/OUT", "10:30 WORK/IN, 15:30 WORK/OUT", 390, {2: 90}, []),
    ("obed tlačidlom na kiosku", "11:30 LUNCH/OUT", "7:00 WORK/IN, 12:15 WORK/IN, 15:30 WORK/OUT", 465, {7: 45}, []),
    ("návrat na kiosku a znova v klientovi", "7:00 WORK/IN, 11:30 WORK/OUT, 12:00 WORK/IN", "13:00 WORK/IN, 15:30 WORK/OUT", 480, {7: 30}, ["DVOJITY_PRICHOD"]),
    ("dvojitý príchod", "7:00 WORK/IN", "7:10 WORK/IN, 15:30 WORK/OUT", 480, {}, ["DVOJITY_PRICHOD"]),
]


class CelyDen(unittest.TestCase):
    def test_dva_zdroje_ako_jeden_den(self):
        for nazov, kiosk, klient, praca, prer, hlasenia in DNI:
            with self.subTest(den=nazov):
                spolu = pd.den(pd.sparuj(raz(kiosk) + raz(klient)))
                self.assertEqual(spolu, (praca, prer, hlasenia))

    def test_poradie_prijmu_nerozhoduje(self):
        for nazov, kiosk, klient, *_ in DNI:
            vsetky = raz(kiosk) + raz(klient)
            ocak = pd.sparuj(vsetky)
            for p in itertools.permutations(vsetky):
                self.assertEqual(pd.sparuj(list(p)), ocak, nazov)

    def test_oddelene_davky_boli_chybne(self):
        """Dôvod zmeny (H1): oddelené párovanie dávok stratí 30 minút bez hlásenia."""
        for nazov, kiosk, klient, praca, *_ in DNI[:2]:
            p, _, hlasenia = pd.den(pd.sparuj(raz(kiosk)) + pd.sparuj(raz(klient)))
            self.assertEqual((p, hlasenia), (praca - 30, []), nazov)

    def test_zneplatnene_razenie_neovplyvni_odchod(self):
        """H3: omylom zarazený príchod po odchode. Vyradenie až po spárovaní nechá odchod ako začiatok obeda."""
        vsetky = raz("7:00 WORK/IN, 15:30 WORK/OUT, 15:31 WORK/IN")
        stare = [u for u in pd.sparuj(vsetky) if u[0] != 15 * 60 + 31]
        self.assertIn("NEUKONCENE_PRERUSENIE", pd.den(stare)[2])
        self.assertEqual(pd.den(pd.sparuj(vsetky[:2])), (480, {}, []))

    def test_neskora_oprava_obeda(self):
        """H2: obed doplnený opravou po prevzatí dňa."""
        self.assertEqual(pd.den(pd.sparuj(raz("7:00 WORK/IN, 15:30 WORK/OUT, 11:30 WORK/OUT, 12:00 WORK/IN"))), (480, {7: 30}, []))


class ZhodaSVba(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with open(MODUL, encoding="utf-8") as f:
            cls.vba = f.read()

    def procedura(self, meno):
        m = re.search(r"(?:Public|Private) (?:Function|Sub) %s\(.*?\nEnd (?:Function|Sub)" % meno, self.vba, re.S)
        self.assertIsNotNone(m, meno)
        return m.group(0)

    def test_stlpce_csv_podla_kontraktu(self):
        """PovodneRazenie číta riadok CSV podľa poradia stĺpcov: musí sedieť s hlavičkou zlatého súboru kontraktu."""
        with open(os.path.join(TU, "..", "contract", "examples", "punches_example.csv"), encoding="utf-8-sig") as f:
            hlavicka = f.readline().strip().split(";")
        p = self.procedura("PovodneRazenie")
        for index, stlpec in ((0, "contract_version"), (2, "punch_id"), (3, "external_id"), (5, "code"), (6, "direction"), (8, "client_time_utc")):
            self.assertEqual(hlavicka[index], stlpec)
            self.assertIn("pole(%d)" % index, p)
        self.assertEqual(len(hlavicka), 17)
        self.assertIn("If n < 17 Then Exit Function", p)

    def test_poistky_dna(self):
        p = self.procedura("PreparujDen")
        for text in ("JeUzavretyDen", "DochadzkaUpraveneDni", "RucneUpravene = True", "ZdrojZapisu <> 'TERMINAL'", "BeginTrans", "CommitTrans", "Rollback"):
            self.assertIn(text, p)
        prvy_zapis = p.index("db.Execute")
        for kontrola in ("JeUzavretyDen", "DochadzkaUpraveneDni", "RucneUpravene = True", "If n <> nVsetky", "Len(r(i).Chyba) > 0"):
            self.assertLess(p.index(kontrola), prvy_zapis, kontrola)

    def test_vola_sa_po_prijme_aj_po_zneplatneni(self):
        self.assertIn("PreparujDni(db, dicDni)", self.procedura("SpracujZneplatnenia"))
        with open(os.path.join(os.path.dirname(MODUL), "mod_12_TerminalPriprava.bas"), encoding="utf-8") as f:
            self.assertIn("mod_19_TerminalImport.PreparujDni(db, dicDni)", f.read())


if __name__ == "__main__":
    unittest.main()
