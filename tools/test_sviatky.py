#!/usr/bin/env python3
"""Skúšky sviatkov po rokoch (HR Access, od balíka 2.20.0).

Zoznam sviatkov sa číta z mod_10_Konfiguracia a výnimky zákona z mod_23_Sviatky, takže test sleduje skutočné údaje v module.
Prednosť riadkov (rok pred každým rokom, úprava HR pred zákonom) je prepísaná z NacitajSviatky do Pythonu, VBA sa tu nespúšťa.
Spustenie: python3 -I tools/test_sviatky.py"""
import datetime
import os
import re
import unittest

MODULY = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "access", "moduly")


def modul(nazov):
    with open(os.path.join(MODULY, nazov + ".bas"), encoding="utf-8") as f:
        return f.read()


def pole(text, funkcia):
    telo = re.search(r"Private Function %s\(.*?End Function" % funkcia, text, re.S).group(0)
    return [r.split("|") for r in re.findall(r'"([^"]*\|[^"]*)"', telo)]


PEVNE = [(int(m), int(d)) for d, m, _ in pole(modul("mod_10_Konfiguracia"), "PevneSviatkyDef")]
VYNIMKY = [tuple(int(x) for x in r) for r in pole(modul("mod_23_Sviatky"), "VynimkyZakona")]


def zakon(rok, mes, den):
    """(voľný deň, príplatok) podľa zákona"""
    for d, m, od, do, volny, pripl in VYNIMKY:
        if (d, m) == (den, mes) and od <= rok <= do:
            return bool(volny), bool(pripl)
    return True, True


def velka_noc(r):
    a, b, c = r % 19, r // 100, r % 100
    h = (19 * a + b - b // 4 - (b - (b + 8) // 25 + 1) // 3 + 15) % 30
    x = (32 + 2 * (b % 4) + 2 * (c // 4) - h - c % 4) % 7
    m = (a + 11 * h + 22 * x) // 451
    return datetime.date(r, (h + x - 7 * m + 114) // 31, (h + x - 7 * m + 114) % 31 + 1)


def predvolene(roky):
    """Riadky tabuľky Sviatky po PridajSviatkyRokov: (rok, mes, den, volny, priplatok)"""
    t = [(None, m, d, None, None) for m, d in PEVNE]
    for r in roky:
        for posun in (-2, 1):
            x = velka_noc(r) + datetime.timedelta(posun)
            t.append((r, x.month, x.day, None, None))
    return t


def nacitaj(tabulka, rok):
    von = {}
    for r, m, d, v, p in tabulka:
        if r not in (None, rok):
            continue
        por = (1 if r is None else 3) + (v is not None or p is not None)
        if (m, d) in von and von[(m, d)][2] >= por:
            continue
        zv, zp = zakon(rok, m, d)
        von[(m, d)] = (zv if v is None else bool(v), zp if p is None else bool(p), por)
    return {k: x[:2] for k, x in von.items()}


class Sviatky(unittest.TestCase):
    T = predvolene(range(2023, 2030))

    def dni(self, rok, index):
        return {k for k, v in nacitaj(self.T, rok).items() if v[index]}

    def test_rok_2026(self):
        s = nacitaj(self.T, 2026)
        self.assertEqual(s[(5, 8)], (False, True))
        self.assertEqual(s[(9, 15)], (False, True))
        self.assertEqual(s[(9, 1)], (False, False))
        self.assertEqual(s[(11, 17)], (False, False))
        self.assertEqual(len(self.dni(2026, 0)), 11)

    def test_rok_2027(self):
        s = nacitaj(self.T, 2027)
        self.assertEqual(s[(5, 8)], (True, True))
        self.assertEqual(s[(9, 15)], (True, True))
        self.assertEqual(s[(9, 1)], (False, False))
        self.assertEqual(s[(11, 17)], (False, False))
        self.assertEqual(len(self.dni(2027, 0)), 13)
        self.assertIn((3, 26), self.dni(2027, 0))
        self.assertIn((3, 29), self.dni(2027, 0))

    def test_minule_roky_sa_nemenia(self):
        self.assertEqual(len(self.dni(2023, 0)), 15)
        self.assertEqual(self.dni(2023, 0) - self.dni(2024, 0) - {(4, 7), (4, 10)}, {(9, 1)})
        self.assertIn((11, 17), self.dni(2024, 0))
        self.assertNotIn((11, 17), self.dni(2025, 0))

    def test_uprava_hr_ma_prednost_len_v_roku(self):
        for tab in (self.T + [(2026, 5, 8, 1, 0)], [(2026, 5, 8, 1, 0)] + self.T):
            self.assertEqual(nacitaj(tab, 2026)[(5, 8)], (True, False))
            self.assertEqual(nacitaj(tab, 2027)[(5, 8)], (True, True))

    def test_uzavrety_mesiac_ostava_volny_a_priplatok_je_podla_zakona(self):
        tab = self.T + [(2026, 9, 15, 1, None)]
        self.assertEqual(nacitaj(tab, 2026)[(9, 15)], (True, True))


if __name__ == "__main__":
    unittest.main()
