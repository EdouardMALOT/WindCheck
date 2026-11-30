#!/usr/bin/env python3
"""Apparie les relevés winds-up et les prévisions Open-Meteo, calcule les indicateurs,
produit paired_hours.csv, les graphiques PNG et tables.md (repris dans REPORT.md).

Usage : .venv/bin/python analyze.py
"""
import glob
import json
import os

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
from sklearn.model_selection import GroupKFold
from sklearn.tree import DecisionTreeRegressor, export_text

HERE = os.path.dirname(os.path.abspath(__file__))
TZ = "Europe/Paris"
HOURS = range(10, 19)  # 10 h à 18 h, heure de Paris
MODELS = {"arome_hd": "meteofrance_arome_france_hd", "arpege": "meteofrance_arpege_europe",
          "ecmwf": "ecmwf_ifs025"}
LABELS = {"arome_hd": "AROME HD", "arpege": "ARPEGE", "ecmwf": "ECMWF IFS", "app": "App (max AROME HD/ARPEGE)"}
ORDER = ["arome_hd", "arpege", "ecmwf", "app"]
SECTORS = ["N", "NE", "E", "SE", "S", "SO", "O", "NO"]
WIND_BINS = [0, 8, 12, 16, 20, 99]
WIND_LABELS = ["< 8", "8–12", "12–16", "16–20", "> 20"]
SEASONS = {12: "Hiver", 1: "Hiver", 2: "Hiver", 3: "Printemps", 4: "Printemps", 5: "Printemps",
           6: "Été", 7: "Été", 8: "Été", 9: "Automne", 10: "Automne", 11: "Automne"}
COLORS = {"arome_hd": "#2a6fdb", "arpege": "#e07b39", "ecmwf": "#3a9d5d", "app": "#7b4fc9"}

OUT = []  # lignes de tables.md


def md(df, floatfmt=".1f"):
    df = df.copy()
    for c in df.columns:
        if c in ("n", "heures"):
            df[c] = df[c].map(lambda v: "" if pd.isna(v) else str(int(v)))
    return df.to_markdown(floatfmt=floatfmt, colalign=None)


def sector(deg):
    return pd.cut((deg + 22.5) % 360, bins=np.arange(0, 361, 45), labels=SECTORS, right=False)


def circ_mean(deg):
    r = np.deg2rad(deg)
    return np.rad2deg(np.arctan2(np.sin(r).mean(), np.cos(r).mean())) % 360


# ---------- observations : une valeur par heure ----------
def load_obs():
    rows = []
    for f in sorted(glob.glob(os.path.join(HERE, "cache", "windsup", "*.json"))):
        rows += json.load(open(f))
    o = pd.DataFrame(rows)
    o["time"] = pd.to_datetime(o["t"], unit="s", utc=True).dt.tz_convert(TZ)
    o = o.drop(columns="t").sort_values("time").drop_duplicates("time")
    out = []
    for day, g in o.groupby(o["time"].dt.date):
        for h in HOURS:
            top = pd.Timestamp(day).tz_localize(TZ) + pd.Timedelta(hours=h)
            win = g[(g.time >= top - pd.Timedelta(minutes=30)) & (g.time < top + pd.Timedelta(minutes=30))]
            prev = g[(g.time > top - pd.Timedelta(hours=1)) & (g.time <= top)]
            if len(win) < 4 or len(prev) < 4:  # ~10 relevés/h attendus
                continue
            d = win["dir"].dropna()
            out.append({"time": top, "obs_wind": win["wind"].mean(), "obs_gust": prev["gust"].max(),
                        "obs_dir": circ_mean(d) if len(d) else np.nan, "obs_n": len(win)})
    return pd.DataFrame(out)


# ---------- prévisions ----------
def load_fc():
    frames = []
    for key, m in MODELS.items():
        parts = []
        for f in sorted(glob.glob(os.path.join(HERE, "cache", "openmeteo", f"{m}_*.json"))):
            h = json.load(open(f))
            parts.append(pd.DataFrame({"time": h["time"], f"{key}_wind": h["wind_speed_10m"],
                                       f"{key}_gust": h["wind_gusts_10m"], f"{key}_dir": h["wind_direction_10m"]}))
        df = pd.concat(parts)
        df["time"] = pd.to_datetime(df["time"]).dt.tz_localize(TZ, ambiguous="NaT", nonexistent="NaT")
        frames.append(df.dropna(subset=["time"]).set_index("time"))
    fc = pd.concat(frames, axis=1)
    # Combinaison de l'app : le plus fort des modèles Météo-France l'emporte.
    fc["app_wind"] = fc[["arome_hd_wind", "arpege_wind"]].max(axis=1)
    fc["app_gust"] = fc[["arome_hd_gust", "arpege_gust"]].max(axis=1)
    pick_arome = fc["arome_hd_wind"] >= fc["arpege_wind"]
    fc["app_dir"] = np.where(pick_arome, fc["arome_hd_dir"], fc["arpege_dir"])
    return fc.reset_index()


def metrics(fc, ob):
    ok = fc.notna() & ob.notna()
    fc, ob = fc[ok], ob[ok]
    e = fc - ob
    return pd.Series({"n": len(e), "corr": fc.corr(ob) if len(e) > 2 else np.nan, "biais": e.mean(),
                      "MAE": e.abs().mean(), "RMSE": np.sqrt((e ** 2).mean())})


def dir_err(a, b):
    return ((a - b + 180) % 360) - 180


def main():
    obs = load_obs()
    fc = load_fc()
    p = obs.merge(fc, on="time", how="inner")
    p["sector"] = sector(p["obs_dir"])
    p["wind_bin"] = pd.cut(p["obs_wind"], WIND_BINS, labels=WIND_LABELS, right=False)
    p["month"] = p["time"].dt.month
    p["season"] = p["month"].map(SEASONS)
    p["hour"] = p["time"].dt.hour
    p["day"] = p["time"].dt.date
    for k in ORDER:
        p[f"{k}_err"] = p[f"{k}_wind"] - p["obs_wind"]
        p[f"{k}_gerr"] = p[f"{k}_gust"] - p["obs_gust"]
    p.drop(columns=["day"]).to_csv(os.path.join(HERE, "paired_hours.csv"), index=False, float_format="%.2f")

    OUT.append(f"Période : {p.time.min():%d/%m/%Y} → {p.time.max():%d/%m/%Y}, "
               f"{p.time.dt.date.nunique()} jours, {len(p)} heures appariées (10 h–18 h).\n")
    OUT.append(f"Relevés winds-up par fenêtre d'une heure : médiane {p.obs_n.median():.0f}.\n")

    # 1. Global
    for var, lab in [("wind", "Vent moyen"), ("gust", "Rafales")]:
        t = pd.DataFrame({LABELS[k]: metrics(p[f"{k}_{var}"], p[f"obs_{var}"]) for k in ORDER}).T
        t["n"] = t["n"].astype(int)
        OUT.append(f"\n### Global : {lab} (nds, prévu − réel)\n\n" + md(t, ".2f") + "\n")
    t = pd.DataFrame({LABELS[k]: (lambda e: pd.Series({"n": e.notna().sum(), "biais (°)": e.mean(),
                                                         "erreur abs. (°)": e.abs().mean(),
                                                         "% > 45°": (e.abs() > 45).mean() * 100}))(
        dir_err(p[f"{k}_dir"], p["obs_dir"])[p.obs_wind >= 8]) for k in ORDER}).T
    OUT.append("\n### Direction (heures où le vent mesuré ≥ 8 nds)\n\n" + md(t) + "\n")

    # 2. Par secteur mesuré
    for var, lab in [("wind", "vent moyen"), ("gust", "rafales")]:
        rows = {}
        for s in SECTORS:
            g = p[p.sector == s]
            r = {"heures": len(g), f"réel moyen": g[f"obs_{var}"].mean()}
            for k in ORDER:
                m = metrics(g[f"{k}_{var}"], g[f"obs_{var}"])
                r[f"{LABELS[k].split(' (')[0]} biais"] = m["biais"]
                r[f"{LABELS[k].split(' (')[0]} MAE"] = m["MAE"]
            rows[s] = r
        t = pd.DataFrame(rows).T
        t["heures"] = t["heures"].astype(int)
        OUT.append(f"\n### Par secteur de direction mesuré : {lab} (nds)\n\n" + md(t) + "\n")
    rows = {s: metrics(p.loc[p.sector == s, "app_wind"], p.loc[p.sector == s, "obs_wind"]) for s in SECTORS}
    t = pd.DataFrame(rows).T
    t["n"] = t["n"].astype(int)
    OUT.append("\n### Par secteur, combinaison de l'app, vent moyen : détail\n\n" + md(t, ".2f") + "\n")

    # 3. Histogramme
    fig, ax = plt.subplots(figsize=(8, 4.5))
    bins = np.arange(-20, 20.5, 1)
    for k in ORDER:
        ax.hist(p[f"{k}_err"].dropna(), bins=bins, histtype="step", lw=1.8, color=COLORS[k], label=LABELS[k])
    ax.axvline(0, color="k", lw=0.8)
    ax.set(xlabel="Erreur sur le vent moyen, prévu − réel (nds)", ylabel="Heures",
           title="Répartition de l'erreur (10 h–18 h)")
    ax.legend(fontsize=8)
    fig.tight_layout()
    fig.savefig(os.path.join(HERE, "hist_erreur.png"), dpi=130)
    plt.close(fig)
    q = pd.DataFrame({LABELS[k]: p[f"{k}_err"].quantile([.05, .25, .5, .75, .95]) for k in ORDER}).T
    q.columns = ["P5", "P25", "médiane", "P75", "P95"]
    q["% |err| ≤ 3"] = [(p[f"{k}_err"].abs() <= 3).mean() * 100 for k in ORDER]
    q["% |err| > 6"] = [(p[f"{k}_err"].abs() > 6).mean() * 100 for k in ORDER]
    OUT.append("\n### Quantiles de l'erreur sur le vent moyen (nds)\n\n" + md(q) + "\n")

    # 4. Par facteur : force mesurée, mois, saison, heure
    def by(col, order, title, fname, xlabel):
        rows = {}
        for v in order:
            g = p[p[col] == v]
            r = {"heures": len(g)}
            for k in ORDER:
                m = metrics(g[f"{k}_wind"], g["obs_wind"])
                r[f"{LABELS[k].split(' (')[0]} biais"] = m["biais"]
                r[f"{LABELS[k].split(' (')[0]} MAE"] = m["MAE"]
            rows[v] = r
        t = pd.DataFrame(rows).T
        t["heures"] = t["heures"].astype(int)
        OUT.append(f"\n### {title}\n\n" + md(t) + "\n")
        fig, axes = plt.subplots(1, 2, figsize=(11, 4))
        x = np.arange(len(order))
        for k in ORDER:
            axes[0].plot(x, t[f"{LABELS[k].split(' (')[0]} biais"], "o-", color=COLORS[k], label=LABELS[k])
            axes[1].plot(x, t[f"{LABELS[k].split(' (')[0]} MAE"], "o-", color=COLORS[k], label=LABELS[k])
        for ax, yl in zip(axes, ["Biais, prévu − réel (nds)", "MAE (nds)"]):
            ax.set_xticks(x, [str(v) for v in order])
            ax.set(xlabel=xlabel, ylabel=yl)
            ax.grid(alpha=.3)
        axes[0].axhline(0, color="k", lw=.8)
        axes[1].legend(fontsize=8)
        fig.suptitle(title)
        fig.tight_layout()
        fig.savefig(os.path.join(HERE, fname), dpi=130)
        plt.close(fig)

    by("wind_bin", WIND_LABELS, "Erreur selon la force du vent mesuré", "erreur_par_force.png", "Vent mesuré (nds)")
    by("month", sorted(p.month.unique()), "Erreur selon le mois", "erreur_par_mois.png", "Mois")
    by("season", ["Hiver", "Printemps", "Été", "Automne"], "Erreur selon la saison", "erreur_par_saison.png", "Saison")
    by("hour", list(HOURS), "Erreur selon l'heure", "erreur_par_heure.png", "Heure (Paris)")
    by("sector", SECTORS, "Erreur selon le secteur mesuré", "erreur_par_secteur.png", "Secteur mesuré")

    # 5. Qu'est-ce qui explique l'erreur ? (combinaison de l'app, vent moyen)
    # Facteurs connus avant la séance : prévision (force, secteur), mois, heure.
    # On évite la force *mesurée* comme variable explicative : la régression vers la moyenne
    # fabriquerait une dépendance artificielle (on l'indique dans le rapport).
    for k in ["app", "arome_hd"]:
        d = p.dropna(subset=[f"{k}_err", f"{k}_dir"]).copy()
        d["fc_sector"] = sector(d[f"{k}_dir"])
        d["fc_bin"] = pd.cut(d[f"{k}_wind"], WIND_BINS, labels=WIND_LABELS, right=False)
        y = d[f"{k}_err"].values
        groups = d["day"].astype(str).values
        facs = {"secteur prévu": d["fc_sector"].astype(str), "force prévue": d["fc_bin"].astype(str),
                "saison": d["season"], "mois": d["month"].astype(str), "heure": d["hour"].astype(str)}
        base = ((y - y.mean()) ** 2).sum()
        rows = {}
        for name, col in facs.items():  # part de variance expliquée, un facteur à la fois
            means = pd.Series(y).groupby(col.values).transform("mean").values
            rows[name] = {"R² seul (%)": 100 * (1 - ((y - means) ** 2).sum() / base)}
        X = pd.get_dummies(pd.DataFrame({n: c.values for n, c in facs.items() if n != "saison"}), drop_first=True).astype(float)
        X.insert(0, "const", 1.0)
        beta, *_ = np.linalg.lstsq(X.values, y, rcond=None)
        r2_all = 1 - ((y - X.values @ beta) ** 2).sum() / base
        # Validation croisée par jour (5 plis) : R² hors échantillon
        cv = []
        for tr, te in GroupKFold(5).split(X, y, groups):
            b, *_ = np.linalg.lstsq(X.values[tr], y[tr], rcond=None)
            cv.append(1 - ((y[te] - X.values[te] @ b) ** 2).sum() / ((y[te] - y[te].mean()) ** 2).sum())
        t = pd.DataFrame(rows).T
        OUT.append(f"\n### Facteurs de l'erreur, {LABELS[k]} : part de la variance expliquée\n\n" + md(t) +
                   f"\n\nRégression linéaire (secteur + force prévus + mois + heure) : R² = {100 * r2_all:.1f} % "
                   f"en apprentissage, {100 * np.mean(cv):.1f} % en validation croisée par jour.\n")
        # Arbre peu profond
        Xt = pd.DataFrame({"vent_prevu": d[f"{k}_wind"], "dir_sin": np.sin(np.deg2rad(d[f"{k}_dir"])),
                           "dir_cos": np.cos(np.deg2rad(d[f"{k}_dir"])), "mois_sin": np.sin(2 * np.pi * d.month / 12),
                           "mois_cos": np.cos(2 * np.pi * d.month / 12), "heure": d.hour})
        cvt = []
        for tr, te in GroupKFold(5).split(Xt, y, groups):
            tree = DecisionTreeRegressor(max_depth=3, min_samples_leaf=100).fit(Xt.iloc[tr], y[tr])
            pr = tree.predict(Xt.iloc[te])
            cvt.append(1 - ((y[te] - pr) ** 2).sum() / ((y[te] - y[te].mean()) ** 2).sum())
        tree = DecisionTreeRegressor(max_depth=3, min_samples_leaf=100).fit(Xt, y)
        imp = pd.Series(tree.feature_importances_, index=Xt.columns).sort_values(ascending=False)
        OUT.append(f"\nArbre de décision (profondeur 3, ≥ 100 h par feuille) : R² = "
                   f"{100 * tree.score(Xt, y):.1f} % en apprentissage, {100 * np.mean(cvt):.1f} % en validation "
                   f"croisée. Importances : " + ", ".join(f"{i} {v:.2f}" for i, v in imp.items() if v > 0.01) +
                   "\n\n```\n" + export_text(tree, feature_names=list(Xt.columns), decimals=1) + "```\n")
        # Même régression, avec en plus la force mesurée (pour montrer l'effet « régression vers la moyenne »)
        means = pd.Series(y).groupby(d["wind_bin"].astype(str).values).transform("mean").values
        OUT.append(f"\nPour comparaison, la force *mesurée* seule explique {100 * (1 - ((y - means) ** 2).sum() / base):.1f} % "
                   "de la variance, mais elle n'est pas connue avant la séance.\n")

    # 6. « Quand le modèle annonce X nds, il y a en réalité Y » par secteur prévu
    for k in ["app", "arome_hd"]:
        d = p.dropna(subset=[f"{k}_wind", f"{k}_dir"]).copy()
        d["fc_sector"] = sector(d[f"{k}_dir"])
        d["fc_bin"] = pd.cut(d[f"{k}_wind"], WIND_BINS, labels=WIND_LABELS, right=False)
        g = d.groupby(["fc_sector", "fc_bin"], observed=True)
        t = g["obs_wind"].agg(["mean", "count"]).unstack("fc_bin")
        cells = pd.DataFrame(index=SECTORS, columns=WIND_LABELS, dtype=object)
        for s in SECTORS:
            for b in WIND_LABELS:
                try:
                    n = int(t.loc[s, ("count", b)])
                    cells.loc[s, b] = f"{t.loc[s, ('mean', b)]:.1f} ({n})" if n >= 10 else (f"({n})" if n else "")
                except (KeyError, ValueError):
                    cells.loc[s, b] = ""
        cells["toutes"] = [f"{d.loc[d.fc_sector == s, 'obs_wind'].mean():.1f} / {d.loc[d.fc_sector == s, f'{k}_wind'].mean():.1f} ({(d.fc_sector == s).sum()})" for s in SECTORS]
        OUT.append(f"\n### {LABELS[k]} : vent réel moyen selon le secteur et la force *prévus*\n\n"
                   "Cellule : vent réel moyen (nombre d'heures), seulement si ≥ 10 heures. "
                   "Colonne « toutes » : réel moyen / prévu moyen (heures).\n\n" + cells.to_markdown() + "\n")

        # Correction linéaire par secteur prévu : réel ≈ a + b × prévu, sur prévu < 25 nds
        rows = {}
        groups = d["day"].astype(str).values
        pred_lin = np.full(len(d), np.nan)
        for tr, te in GroupKFold(5).split(d, groups=groups):
            dtr, dte = d.iloc[tr], d.iloc[te]
            for s in SECTORS:
                a_ = dtr[dtr.fc_sector == s]
                mte = (dte.fc_sector == s).values
                if len(a_) < 30 or not mte.any():
                    if mte.any():
                        pred_lin[te[mte]] = dte.loc[mte, f"{k}_wind"]
                    continue
                b1, b0 = np.polyfit(a_[f"{k}_wind"], a_["obs_wind"], 1)
                pred_lin[te[mte]] = b0 + b1 * dte.loc[mte, f"{k}_wind"]
        d["corr_pred"] = pred_lin
        for s in SECTORS:
            a_ = d[d.fc_sector == s]
            if len(a_) < 30:
                rows[s] = {"heures": len(a_)}
                continue
            b1, b0 = np.polyfit(a_[f"{k}_wind"], a_["obs_wind"], 1)
            raw = (a_[f"{k}_wind"] - a_["obs_wind"]).abs().mean()
            cor = (a_["corr_pred"] - a_["obs_wind"]).abs().mean()
            rows[s] = {"heures": len(a_), "a": b0, "b": b1, "réel si 10 prévus": b0 + 10 * b1,
                       "réel si 15 prévus": b0 + 15 * b1, "réel si 20 prévus": b0 + 20 * b1,
                       "MAE brute": raw, "MAE corrigée (validation croisée)": cor}
        t = pd.DataFrame(rows).T
        t["heures"] = t["heures"].astype(int)
        tot_raw = (d[f"{k}_wind"] - d.obs_wind).abs().mean()
        tot_cor = (d.corr_pred - d.obs_wind).abs().mean()
        OUT.append(f"\n### {LABELS[k]} : correction linéaire par secteur prévu (réel ≈ a + b × prévu)\n\n" + md(t, ".2f") +
                   f"\n\nToutes directions : MAE brute {tot_raw:.2f} nds → corrigée {tot_cor:.2f} nds (validation croisée par jour).\n")

        # Graphique prévu vs réel par secteur
        fig, axes = plt.subplots(2, 4, figsize=(14, 7), sharex=True, sharey=True)
        for ax, s in zip(axes.flat, SECTORS):
            a_ = d[d.fc_sector == s]
            ax.scatter(a_[f"{k}_wind"], a_["obs_wind"], s=4, alpha=.25, color=COLORS[k])
            if len(a_) >= 30:
                mb = a_.groupby(pd.cut(a_[f"{k}_wind"], np.arange(0, 32, 2)), observed=True)["obs_wind"].agg(["mean", "count"])
                mb = mb[mb["count"] >= 10]
                ax.plot([i.mid for i in mb.index], mb["mean"], "k.-", lw=1.5, label="réel moyen")
            ax.plot([0, 30], [0, 30], "r--", lw=.8, label="prévu = réel")
            ax.set_title(f"{s} ({len(a_)} h)")
            ax.set_xlim(0, 30)
            ax.set_ylim(0, 30)
            ax.grid(alpha=.3)
        for ax in axes[1]:
            ax.set_xlabel("Prévu (nds)")
        for ax in axes[:, 0]:
            ax.set_ylabel("Réel (nds)")
        axes[0, 0].legend(fontsize=7)
        fig.suptitle(f"{LABELS[k]} : vent prévu et vent réel, par secteur prévu")
        fig.tight_layout()
        fig.savefig(os.path.join(HERE, f"prevu_vs_reel_{k}.png"), dpi=120)
        plt.close(fig)

    # 7. Seuils pratiques : planer / ne pas sortir
    d = p.dropna(subset=["app_wind"])
    rows = {}
    for lo, hi in [(0, 8), (8, 10), (10, 12), (12, 14), (14, 16), (16, 18), (18, 20), (20, 25), (25, 99)]:
        g = d[(d.app_wind >= lo) & (d.app_wind < hi)]
        if len(g):
            rows[f"{lo}–{hi}" if hi < 99 else f"≥ {lo}"] = {
                "heures": len(g), "réel moyen": g.obs_wind.mean(), "réel P10": g.obs_wind.quantile(.1),
                "réel P90": g.obs_wind.quantile(.9), "% réel ≥ 12": (g.obs_wind >= 12).mean() * 100,
                "% réel ≥ 20": (g.obs_wind >= 20).mean() * 100}
    t = pd.DataFrame(rows).T
    t["heures"] = t["heures"].astype(int)
    OUT.append("\n### App : distribution du vent réel selon la force annoncée (toutes directions)\n\n" + md(t) + "\n")

    with open(os.path.join(HERE, "tables.md"), "w") as f:
        f.write("# Tables générées par analyze.py\n\n" + "\n".join(OUT))
    print("\n".join(OUT))


if __name__ == "__main__":
    main()
