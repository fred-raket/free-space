#!/usr/bin/env python3
# Free Space - catalogus van schijven, kaarten en projecten
# Copyright (C) 2026 Fred Raket
# Vrije software onder de GNU GPL v3.0 of later, zie LICENSE.
"""Maakt plaatsen.xz uit de lijsten van GeoNames (CC BY 4.0). Alleen nodig om de lijst te vernieuwen:
  python3 maak.py <map met cities500.txt, BE.txt en NL.txt van https://download.geonames.org/export/dump/>

Per regel: breedte, lengte, land, naam, andere namen (|), nummer van de gemeente (of leeg).
Eerst de gemeentes (elders de grote steden): '#', nummer, naam, andere namen. België en Nederland volledig (ook gehuchten), de rest vanaf 500 inwoners."""
import lzma
import math
import os
import re
import sys

latin = re.compile(r"^[A-Za-z\u00c0-\u024f' .\-]+$")
WEG = ("PPLH", "PPLCH", "PPLQ", "PPLW")          # verdwenen plaatsen


def alts(c, n):
    out = []
    for a in c[3].split(","):
        if latin.match(a) and a[0].isupper() and 3 < len(a) < 30 and a.lower() != c[1].lower() and a.lower() not in [x.lower() for x in out]:
            out.append(a)
    return out[:n]


def read(d, f):
    with open(os.path.join(d, f), encoding="utf8") as h:
        return [l.rstrip("\n").split("\t") for l in h]


def main(d, dest):
    munis, places = [], []
    for land, soort, code in (("BE", "ADM4", 13), ("NL", "ADM2", 11)):
        rows, nr, seat = read(d, land + ".txt"), {}, {}
        for c in rows:
            if c[6] == "A" and c[7] == soort:
                name = re.sub(r"^(Gemeente|Stad|Commune de|Ville de) ", "", c[1])
                nr[c[code]] = len(munis)
                munis.append([name, alts(c, 12)])
            if c[6] == "P" and int(c[14] or 0) > int(seat.get(c[code], [0] * 15)[14] or 0):
                seat[c[code]] = c
        for k, c in seat.items():                # de grootste kern: Kieldrecht vind je ook onder Beveren
            if k in nr:
                m = munis[nr[k]]
                m[1] += [a for a in [c[1]] + alts(c, 12) if a not in m[1] and a != m[0]]
        for c in rows:
            if c[6] == "P" and c[7] not in WEG:
                m = nr.get(c[code], "")
                name, al = c[1], alts(c, 12)
                if m != "" and munis[m][0] != name and munis[m][0] in c[3].split(","):       # Antwerp > Antwerpen
                    al = [name] + [a for a in al if a != munis[m][0]]
                    name = munis[m][0]
                places.append((c[4], c[5], land, name, al, m))
    # Buiten België en Nederland: wat dicht bij een grote stad ligt, hoort bij die stad (Passy > Paris)
    rows = [c for c in read(d, "cities500.txt") if c[8] not in ("BE", "NL") and c[7] not in WEG + ("PPLX",)]
    grid = {}
    for c in rows:
        pop = int(c[14] or 0)
        if pop >= 100000:
            km = 15 if pop >= 1000000 else 10 if pop >= 500000 else 6
            a, o = float(c[4]), float(c[5])
            munis.append([c[1], alts(c, 30)])
            for i in (-1, 0, 1):
                for j in (-1, 0, 1):
                    grid.setdefault((math.floor(a * 2) + i, math.floor(o * 2) + j), []).append((pop, a, o, km, len(munis) - 1))
    for c in rows:
        a, o, m = float(c[4]), float(c[5]), ""
        for pop, a2, o2, km, n in sorted(grid.get((math.floor(a * 2), math.floor(o * 2)), []), reverse=True):
            if math.hypot((a - a2) * 111.2, (o - o2) * 111.2 * math.cos(math.radians(a))) <= km:
                m = n
                break
        places.append((c[4], c[5], c[8], c[1], alts(c, 6), m))
    out = [f"#\t{i}\t{n}\t{'|'.join(a)}" for i, (n, a) in enumerate(munis)]
    out += [f"{float(a):.4f}\t{float(o):.4f}\t{l}\t{n}\t{'|'.join(al)}\t{m}" for a, o, l, n, al, m in
            sorted(places, key=lambda p: (p[2], float(p[0])))]
    data = "\n".join(out).encode()
    with open(dest, "wb") as h:
        h.write(lzma.compress(data, preset=9))
    print(len(munis), "gemeentes,", len(places), "plaatsen,", len(data), "bytes, ingepakt", os.path.getsize(dest))


main(sys.argv[1], os.path.join(os.path.dirname(os.path.abspath(__file__)), "plaatsen.xz"))
