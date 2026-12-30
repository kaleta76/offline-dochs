#!/usr/bin/env python3
"""Párovanie razení jedného dňa: referencia pre VBA mod_19_TerminalImport (SparujRazenia, PreparujDen). Len štandardná knižnica.

VBA sa nedá spustiť mimo Accessu, preto sú tu tie isté pravidlá a v tools/test_parovanie_dna.py skúšky, že deň s razeniami z kiosku
aj z klienta v Accesse vyjde rovnako bez ohľadu na to, v akých dávkach a v akom poradí prišli. Súčty dňa sú zjednodušený prepis
mod_08_UdalostiDna (bez zaokrúhľovania, okna práce a automatických opráv).
"""
OBED = 7
NADCAS = 3
MAPA = {"WORK": 1, "DOCTOR": 2, "PRER3": NADCAS, "ERRAND": 4, "LUNCH": OBED, "TRIP": 12, "PRIV": 13}


def sparuj(razenia, bez_dovodu_je_obed=True, mapa=None):
    """razenia = [(minuta, kod, smer)]; vráti [(minuta, cislo_prerusenia, 'Z' alebo 'K')] podľa času."""
    mapa = mapa or MAPA
    r = sorted(razenia, key=lambda x: x[0])
    posledny_prichod = max((i for i, x in enumerate(r) if x[1:] == ("WORK", "IN")), default=-1)
    otvorene, von = 0, []
    v_praci, nadcas_zvonku = False, None      # nadčas začatý, keď zamestnanec nebol v práci: príchod v tej istej minúte ho neukončí
    for i, (cas, kod, smer) in enumerate(r):
        if kod == "WORK" and smer == "IN":
            if otvorene == NADCAS and nadcas_zvonku == cas:
                von.append((cas, 1, "Z"))
                nadcas_zvonku = None
            else:
                von.append((cas, otvorene, "K") if otvorene else (cas, 1, "Z"))
                otvorene = 0
            v_praci = True
        elif kod == "WORK":
            if i < posledny_prichod and bez_dovodu_je_obed:
                von.append((cas, OBED, "Z"))
                otvorene = OBED
            else:
                von.append((cas, 1, "K"))
                otvorene, v_praci = 0, False
        else:
            cislo = mapa[kod]
            von.append((cas, cislo, "Z" if smer == "OUT" else "K"))
            if smer == "OUT":
                nadcas_zvonku = cas if cislo == NADCAS and (not v_praci or otvorene not in (0, NADCAS)) else None
                otvorene = cislo
            elif otvorene == cislo:
                otvorene, v_praci = 0, True
    return von


def den(udalosti, obed_od=360, obed_min=30):
    """Intervaly dňa z riadneho poradia udalostí: (práca po odpočte obeda, {prerušenie: minúty}, hlásenia)."""
    praca, prer, hlasenia, zac, otv = 0, {}, [], None, None
    for cas, cislo, smer in sorted(udalosti):
        if cislo == 1 and smer == "Z":
            if otv:
                hlasenia.append("PRICHOD_V_PRERUSENI")
                prer[otv[0]] = prer.get(otv[0], 0) + cas - otv[1]
                otv = None
            if zac is None:
                zac = cas
            else:
                hlasenia.append("DVOJITY_PRICHOD")
        elif cislo == 1:
            if zac is None:
                hlasenia.append("ODCHOD_BEZ_PRICHODU")
            else:
                praca += cas - zac
                zac = None
        elif smer == "Z":
            if zac is not None:
                praca += cas - zac
                zac = None
            otv = (cislo, cas)
        elif otv and otv[0] == cislo:
            prer[cislo] = prer.get(cislo, 0) + cas - otv[1]
            otv, zac = None, cas
        else:
            hlasenia.append("KONIEC_BEZ_ZACIATKU")
    if zac is not None:
        hlasenia.append("NEUKONCENA_PRACA")
    if otv:
        hlasenia.append("NEUKONCENE_PRERUSENIE")
    if praca >= obed_od and OBED not in prer:
        praca -= obed_min
    return praca, prer, hlasenia
