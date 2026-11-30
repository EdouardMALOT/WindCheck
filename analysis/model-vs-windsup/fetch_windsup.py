#!/usr/bin/env python3
"""Télécharge les relevés winds-up passés (spot 1709, L'Almanarre), un fichier par jour.

Port Python de ObservationParser.parse (Sources/WindCore/Observations.swift) :
on lit les séries Highcharts "moy" (vent moyen + direction en lettres) et "minmax"
(low/high, high = rafale). Les points masqués (low = high = 0) sont ignorés.

Cache : cache/windsup/YYYY-MM-DD.json (liste de relevés). Relancer reprend où on en était.
Politesse : une requête toutes les 1,5 s, User-Agent générique.

Usage : python3 fetch_windsup.py 2025-02-28 2026-11-29
"""
import datetime as dt
import json
import os
import re
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "cache", "windsup")
URL = "https://www.winds-up.com/spot/1709/?date={day}"
DELAY = 1.5

COMPASS = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
           "S", "SSO", "SO", "OSO", "O", "ONO", "NO", "NNO"]


def section(s, start, end):
    a = s.find(start)
    if a < 0:
        return None
    rest = s[a + len(start):]
    if end is None:
        return rest
    b = rest.find(end)
    return rest[:b] if b >= 0 else None


def parse(html):
    moy = section(html, 'name:"moy"', 'name:"minmax"')
    minmax = section(html, 'name:"minmax"', 'name:"previs"') or section(html, 'name:"minmax"', None)
    if moy is None or minmax is None:
        return []
    ranges = {m[0]: (float(m[1]), float(m[2])) for m in
              re.findall(r"\{x:(\d+),low:(\d+(?:\.\d+)?),high:(\d+(?:\.\d+)?)", minmax)}
    out = []
    for x, y, o in re.findall(r'\{x:(\d+),y:(\d+(?:\.\d+)?),o:"([A-Z]*)"', moy):
        if x not in ranges:
            continue
        low, high = ranges[x]
        if high <= 0 and low <= 0:
            continue
        out.append({"t": int(x) // 1000, "wind": float(y), "gust": high,
                    "dir": COMPASS.index(o) * 22.5 if o in COMPASS else None})
    return sorted(out, key=lambda r: r["t"])


def main():
    start = dt.date.fromisoformat(sys.argv[1])
    end = dt.date.fromisoformat(sys.argv[2])
    os.makedirs(CACHE, exist_ok=True)
    day = start
    done = fetched = 0
    while day <= end:
        path = os.path.join(CACHE, f"{day.isoformat()}.json")
        if not os.path.exists(path):
            req = urllib.request.Request(URL.format(day=day.isoformat()), headers={"User-Agent": "WindCheck/1.0"})
            for attempt in range(3):
                try:
                    html = urllib.request.urlopen(req, timeout=30).read().decode("utf-8", "ignore")
                    break
                except Exception as e:  # réseau : on réessaie plus tard
                    print(f"{day} erreur {e}, nouvel essai", flush=True)
                    time.sleep(10 * (attempt + 1))
            else:
                day += dt.timedelta(days=1)
                continue
            rows = parse(html)
            with open(path + ".tmp", "w") as f:
                json.dump(rows, f)
            os.replace(path + ".tmp", path)
            fetched += 1
            if fetched % 20 == 0:
                print(f"{day} : {len(rows)} relevés ({fetched} jours téléchargés)", flush=True)
            time.sleep(DELAY)
        done += 1
        day += dt.timedelta(days=1)
    print(f"Terminé : {done} jours en cache, {fetched} téléchargés cette fois.", flush=True)


if __name__ == "__main__":
    main()
