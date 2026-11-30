#!/usr/bin/env python3
"""Télécharge l'archive des prévisions Open-Meteo (Historical Forecast API) pour L'Almanarre.

Un fichier par modèle et par mois : cache/openmeteo/<modèle>_YYYY-MM.json.
Modèles : ceux de l'app (Sources/WindCore/ForecastService.swift).

Usage : python3 fetch_openmeteo.py 2025-02-28 2026-11-29
"""
import calendar
import datetime as dt
import json
import os
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "cache", "openmeteo")
MODELS = ["meteofrance_arome_france_hd", "meteofrance_arpege_europe", "ecmwf_ifs025"]
URL = ("https://historical-forecast-api.open-meteo.com/v1/forecast?latitude=43.065&longitude=6.13"
       "&start_date={a}&end_date={b}&hourly=wind_speed_10m,wind_gusts_10m,wind_direction_10m"
       "&models={m}&wind_speed_unit=kn&timezone=Europe/Paris")


def main():
    start = dt.date.fromisoformat(sys.argv[1])
    end = dt.date.fromisoformat(sys.argv[2])
    os.makedirs(CACHE, exist_ok=True)
    for m in MODELS:
        y, mo = start.year, start.month
        while (y, mo) <= (end.year, end.month):
            a = max(start, dt.date(y, mo, 1))
            b = min(end, dt.date(y, mo, calendar.monthrange(y, mo)[1]))
            path = os.path.join(CACHE, f"{m}_{y:04d}-{mo:02d}.json")
            if not os.path.exists(path):
                req = urllib.request.Request(URL.format(a=a, b=b, m=m), headers={"User-Agent": "WindCheck/1.0"})
                data = json.load(urllib.request.urlopen(req, timeout=60))
                with open(path, "w") as f:
                    json.dump(data["hourly"], f)
                n = sum(v is not None for v in data["hourly"]["wind_speed_10m"])
                print(f"{m} {y}-{mo:02d} : {n}/{len(data['hourly']['time'])} heures", flush=True)
                time.sleep(1.5)
            mo += 1
            if mo == 13:
                y, mo = y + 1, 1


if __name__ == "__main__":
    main()
