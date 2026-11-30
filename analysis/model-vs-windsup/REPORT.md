# Fiabilité des prévisions de vent à L'Almanarre : modèles contre balise winds-up

Analyse autonome, qui ne change ni les règles ni le code de WindCheck. Toutes les vitesses sont en nœuds. L'erreur se lit toujours comme **prévu − réel** : une valeur positive veut dire que le modèle annonce trop fort.

## En bref

- **AROME HD est de loin le meilleur modèle**, et la combinaison de l'app (le plus fort d'AROME HD et d'ARPEGE) fait à peine mieux. Pour la combinaison de l'app :
  - le biais est quasi nul (+0,0 nd) ;
  - l'erreur typique est de 2,3 nds (MAE), soit 3,1 nds en RMSE ;
  - la corrélation est de 0,92 ;
  - 72 % des heures sont à ± 3 nds, et seulement 6 % s'écartent de plus de 6 nds.
- **ARPEGE et surtout ECMWF sous-estiment fortement le vent à ce spot**, de −3,7 et −6,9 nds en moyenne. L'écart va jusqu'à −10 et −16 nds au-dessus de 20 nds réels. Leur maille est trop grossière pour voir l'accélération du vent sur la presqu'île de Giens.
  - En pratique, la règle « le plus fort l'emporte » ne retient presque jamais ARPEGE : la combinaison se comporte comme AROME HD.
  - Le repli sur ECMWF, quand AROME n'est plus disponible, annonce en moyenne 7 nds de moins que la réalité.
- **La seule tendance nette et stable concerne le vent prévu de nord-ouest (NO).** Il est réellement plus fort qu'annoncé, d'environ 3 nds en moyenne, et de plus de 3 nds au-delà de 10 nds prévus. L'écart se retrouve en 2025 (−3,7) comme en 2026 (−3,0).
- Les autres directions n'ont pas de biais exploitable : il reste partout inférieur à ± 1,3 nd.
- **L'erreur est surtout aléatoire.** Tous les facteurs connus à l'avance réunis n'expliquent qu'environ 11 % de la variance de l'erreur en validation croisée : direction, force annoncée, mois et heure. La direction compte le plus. La saison et l'heure pèsent très peu.
- **Règle pratique pour un véliplanchiste sous 20 nds :** quand l'app annonce X nds, il y a en moyenne X nds réels, à ± 3 à 4 nds. Le P10–P90 couvre environ ± 4 nds.
  - Annonce de 12–14 nds : le vent réel atteint 12 nds dans 59 % des cas.
  - Annonce de 14–16 nds : 80 %.
  - Annonce de 16–18 nds : le vent réel dépasse 20 nds dans 14 % des cas.
  - Annonce de 18–20 nds : 42 %.

## Données et méthode

### Période

- **Vent réel :** balise winds-up 1709, « Almanarre – Plage des Estagnets – Spinout ». La page publique donne les journées passées avec `?date=` et sans abonnement.
  - **L'historique commence le 28/02/2025 à 10 h 44**, date d'installation de la balise. Avant, toutes les journées sont vides.
  - L'analyse couvre donc **le 28/02/2025 → le 29/11/2026, soit 631 jours avec relevés et 5 629 heures appariées**, et non 3 ans.
  - Il manque une panne du 04 au 09/02/2026 et le 16/03/2026.
- **Prévisions :** API d'archive Open-Meteo (`historical-forecast-api`), aux coordonnées de l'app (43,065 N ; 6,13 E), avec `wind_speed_unit=kn` et `timezone=Europe/Paris`.
  - Modèles : `meteofrance_arome_france_hd`, `meteofrance_arpege_europe` et `ecmwf_ifs025`.
  - Couverture vérifiée : les trois modèles sont complets sur toute la période. Hors période, ECMWF IFS 0,25° n'a pas de données le 01/12/2023, mais en a à partir du 01/06/2024. AROME HD et ARPEGE remontent au moins à décembre 2023.
- **Combinaison « App » :** pour chaque heure, le maximum d'AROME HD et d'ARPEGE pour le vent moyen comme pour les rafales, comme dans `ForecastService.swift`. La direction retenue est celle du modèle le plus fort.
  - Dans l'archive, toutes les échéances sont courtes : la limite d'échéance d'AROME de l'app ne s'applique donc pas ici.

> **Avertissement important :** l'archive Open-Meteo assemble les **runs les plus récents** disponibles pour chaque heure. Ce sont des prévisions à **courte échéance** (quelques heures), pas celles de la veille ou de l'avant-veille, qui servent à décider d'une sortie. L'erreur réelle à J-1 et J-2 est donc **plus grande** que celle mesurée ici : ces chiffres sont une borne basse. Les biais systématiques (NO, ARPEGE, ECMWF) devraient en revanche persister.

### Une valeur par heure de 10 h à 18 h (heure de Paris)

La balise publie un relevé toutes les 2 à 3 minutes, soit une médiane de 24 relevés par fenêtre d'une heure. Pour l'heure H :
- **vent moyen :** moyenne des relevés entre H − 30 min et H + 30 min. Le vent à 10 m d'Open-Meteo est une valeur instantanée à H, ce qui justifie une fenêtre centrée ;
- **direction :** moyenne vectorielle des directions de la même fenêtre. Winds-up donne la direction sur 16 points cardinaux, d'où une résolution de 22,5° ;
- **rafale :** maximum des rafales (`high`) entre H − 1 h et H, comme la rafale d'Open-Meteo, qui est le maximum de l'heure précédente ;
- une heure est gardée seulement si chaque fenêtre contient au moins 4 relevés.

Le parsing reprend en Python `ObservationParser.parse` (`Sources/WindCore/Observations.swift`) : séries Highcharts `moy` et `minmax`, en ignorant les points masqués où low = high = 0.

### Fichiers

| Fichier | Contenu |
|---|---|
| `fetch_windsup.py` | Téléchargement des relevés, un fichier par jour dans `cache/windsup/`, avec reprise et 1,5 s entre deux requêtes, User-Agent `WindCheck/1.0` |
| `fetch_openmeteo.py` | Archive des prévisions, un fichier par modèle et par mois dans `cache/openmeteo/` |
| `analyze.py` | Appariement, indicateurs, graphiques ; écrit `paired_hours.csv` et `tables.md` |
| `paired_hours.csv` | Les 5 629 heures appariées : mesures, prévisions des 4 variantes, erreurs |
| `tables.md` | Toutes les tables, dont celles qui ne sont pas reprises ici |

Pour relancer : `python3 fetch_windsup.py 2025-02-28 2026-11-29`, puis `python3 fetch_openmeteo.py 2025-02-28 2026-11-29`, puis `.venv/bin/python analyze.py`. L'environnement `.venv` contient pandas, matplotlib, scikit-learn et tabulate.

## 1. Résultats globaux

### Vent moyen

| Modèle | heures | corrélation | biais | MAE | RMSE |
|:--|--:|--:|--:|--:|--:|
| AROME HD | 5629 | 0,92 | −0,28 | 2,37 | 3,16 |
| ARPEGE | 5629 | 0,84 | −3,72 | 4,36 | 5,94 |
| ECMWF IFS | 5629 | 0,75 | −6,92 | 7,10 | 9,06 |
| **App (max AROME HD/ARPEGE)** | 5629 | **0,92** | **+0,03** | **2,29** | **3,06** |

### Rafales

| Modèle | corrélation | biais | MAE | RMSE |
|:--|--:|--:|--:|--:|
| AROME HD | 0,92 | +0,73 | 2,92 | 3,94 |
| ARPEGE | 0,84 | −0,74 | 3,99 | 5,21 |
| ECMWF IFS | 0,77 | −0,34 | 4,88 | 6,14 |
| App | 0,92 | +1,93 | 3,31 | 4,24 |

- Sur les rafales, ARPEGE et ECMWF sont presque sans biais, alors qu'ils sous-estiment nettement le vent moyen. Leur rapport rafale/moyen est donc beaucoup trop élevé à ce spot.
- La combinaison de l'app **surestime les rafales d'environ 2 nds**. Prendre le maximum de deux modèles fait monter mécaniquement la valeur retenue, et ARPEGE pousse les rafales vers le haut. AROME HD seul est meilleur sur les rafales.

### Direction (heures où le vent mesuré atteint au moins 8 nds)

| Modèle | biais | erreur absolue moyenne | % d'heures à plus de 45° |
|:--|--:|--:|--:|
| AROME HD | −4° | 15° | 4 % |
| ARPEGE | −6° | 21° | 9 % |
| ECMWF IFS | 0° | 31° | 22 % |
| App | −5° | 15° | 4 % |

AROME HD donne bien la direction. L'erreur de 15° est proche de la résolution de 22,5° de la balise.

### Répartition de l'erreur

![Histogramme de l'erreur](hist_erreur.png)

| Modèle | P5 | P25 | médiane | P75 | P95 | % \|err\| ≤ 3 | % \|err\| > 6 |
|:--|--:|--:|--:|--:|--:|--:|--:|
| AROME HD | −5,4 | −2,1 | −0,3 | +1,5 | +4,8 | 71 % | 6 % |
| ARPEGE | −12,9 | −6,3 | −2,7 | −0,5 | +2,2 | 50 % | 27 % |
| ECMWF IFS | −18,3 | −10,8 | −5,7 | −2,3 | +0,5 | 31 % | 49 % |
| App | −5,1 | −1,7 | 0,0 | +1,8 | +5,0 | 72 % | 6 % |

## 2. Par secteur de direction mesuré (8 secteurs de 45°)

### Biais et MAE sur le vent moyen

| Secteur | heures | réel moyen | AROME HD biais / MAE | ARPEGE biais / MAE | ECMWF biais / MAE | App biais / MAE | App corrélation |
|:--|--:|--:|--:|--:|--:|--:|--:|
| N | 230 | 8,6 | +0,2 / 2,7 | −1,8 / 3,3 | −3,0 / 3,6 | +0,7 / 2,7 | 0,88 |
| NE | 275 | 6,8 | +1,5 / 2,5 | −0,9 / 2,2 | −2,8 / 3,4 | +1,8 / 2,5 | 0,89 |
| E | 1355 | 14,9 | +0,2 / 2,3 | −4,4 / 4,8 | −8,3 / 8,4 | +0,3 / 2,3 | 0,93 |
| SE | 688 | 9,8 | −0,2 / 1,9 | −1,7 / 2,4 | −5,2 / 5,2 | +0,2 / 1,7 | 0,81 |
| S | 483 | 6,6 | +0,4 / 1,7 | −0,4 / 1,5 | −1,6 / 2,0 | +0,9 / 1,6 | 0,61 |
| SO | 593 | 9,1 | +0,2 / 2,0 | −1,4 / 2,2 | −3,9 / 4,2 | +0,6 / 1,8 | 0,80 |
| O | 1780 | 16,8 | −1,1 / 2,6 | −6,0 / 6,3 | −10,0 / 10,1 | −0,8 / 2,5 | 0,92 |
| NO | 225 | 17,5 | −2,1 / 3,8 | −6,8 / 7,5 | −7,8 / 8,1 | −1,8 / 3,9 | 0,93 |

![Erreur par secteur](erreur_par_secteur.png)

- **Est (E) et ouest (O), les deux régimes dominants, sont très bien prévus par AROME HD.** Ce sont 56 % des heures et presque toutes les heures ventées.
- Les vents de **sud et sud-ouest** (brises thermiques) ont une faible MAE, mais une corrélation plus faible, de 0,6 à 0,8. Leurs vents faibles sont difficiles à prévoir en détail.
- Le **nord-ouest** est le secteur le moins bien prévu : le vent réel est plus fort qu'annoncé.
- Les rafales par secteur sont dans `tables.md`. L'app y surestime de +1 à +3 nds partout, sauf au NO, où elle est à −1,1.

## 3. Selon la force, la saison et l'heure

### Selon la force du vent mesuré

| Vent mesuré | heures | AROME HD biais / MAE | ARPEGE biais / MAE | ECMWF biais / MAE | App biais / MAE |
|:--|--:|--:|--:|--:|--:|
| < 8 | 1837 | +0,8 / 2,0 | −0,1 / 1,6 | −1,5 / 2,1 | +1,4 / 2,0 |
| 8–12 | 1248 | −0,1 / 2,1 | −2,1 / 2,6 | −4,7 / 4,7 | +0,3 / 1,9 |
| 12–16 | 836 | −0,3 / 2,4 | −4,1 / 4,2 | −7,9 / 7,9 | −0,1 / 2,2 |
| 16–20 | 612 | −0,5 / 2,4 | −5,9 / 5,9 | −10,8 / 10,8 | −0,4 / 2,3 |
| > 20 | 1096 | −2,3 / 3,4 | −10,2 / 10,2 | −15,6 / 15,6 | −2,2 / 3,3 |

![Erreur selon la force](erreur_par_force.png)

- Dans la plage utile de 8 à 20 nds, AROME HD et l'app sont **sans biais**, avec une MAE de 2 à 2,4 nds.
- Le biais positif sous 8 nds et le biais négatif au-dessus de 20 nds sont en grande partie un **artefact de régression vers la moyenne**. Classer les heures selon la valeur *mesurée* sélectionne les cas où la mesure est extrême, donc où l'erreur est forcément de signe opposé.
- La lecture utile se fait à partir de la valeur **prévue** : voir la section 5.
- Pour ARPEGE et ECMWF, en revanche, la sous-estimation croissante avec la force est bien réelle.

### Selon la saison et le mois

| Saison | heures | AROME HD biais / MAE | App biais / MAE | ARPEGE biais | ECMWF biais |
|:--|--:|--:|--:|--:|--:|
| Hiver | 751 | −1,1 / 2,7 | −0,8 / 2,7 | −6,0 | −9,4 |
| Printemps | 1621 | −0,0 / 2,5 | +0,3 / 2,4 | −3,2 | −6,5 |
| Été | 1646 | −0,1 / 2,1 | +0,3 / 2,0 | −2,3 | −5,7 |
| Automne | 1611 | −0,3 / 2,4 | −0,2 / 2,3 | −4,6 | −7,4 |

![Erreur selon le mois](erreur_par_mois.png)

- Pour AROME HD et l'app, la saison change peu le biais. L'été est un peu plus précis, avec une MAE de 2,0 contre 2,7 en hiver.
- La seule anomalie mensuelle est **mars**, avec un biais de +1,5 pour l'app. Elle vient presque entièrement de mars 2025 (+3,7 quand plus de 12 nds sont prévus, contre +0,7 en mars 2026). Ce sont les premières semaines de la balise et quelques épisodes d'est.
- Ce n'est **pas un effet saisonnier robuste**.
- La sous-estimation d'ARPEGE et d'ECMWF est plus forte en hiver, quand les régimes de vent fort sont les plus fréquents.

### Selon l'heure

![Erreur selon l'heure](erreur_par_heure.png)

L'effet de l'heure est faible. L'app passe de +0,7 nd à 10 h à −0,5 nd à 18 h : en fin d'après-midi, le vent réel tient un peu mieux que prévu. La MAE reste stable, entre 2,1 et 2,5 nds.

## 4. Qu'est-ce qui explique l'erreur ?

Les facteurs testés pour la combinaison de l'app sont tous connus avant la séance.

| Facteur | part de la variance de l'erreur expliquée |
|:--|--:|
| Secteur prévu | 8,2 % |
| Mois | 4,3 % (gonflé par mars 2025) |
| Saison | 1,7 % |
| Force prévue | 1,6 % |
| Heure | 1,3 % |

- **Régression linéaire** (secteur + force prévus + mois + heure) : R² de 13,4 % en apprentissage, mais **11,2 % en validation croisée par jour**.
- **Arbre de décision** (profondeur 3, au moins 100 h par feuille) : R² de 14,7 % en apprentissage et **10,1 % en validation croisée**. Il coupe d'abord sur la direction prévue. Sa feuille la plus marquée est « vent prévu de NO à ONO », avec un biais de −2 à −4 nds. Sa seconde est « mars avec plus de 12 nds prévus », à +3,2, que la section 3 montre peu fiable.
- Les résultats pour AROME HD seul sont équivalents : 10,9 % et 11,5 % en validation croisée.
- La force *mesurée* explique 17,5 % de la variance, mais elle n'est pas connue à l'avance et une partie de cet effet est l'artefact de régression vers la moyenne décrit plus haut.

**Conclusion :** près de 90 % de l'erreur d'AROME HD est **aléatoire** vis-à-vis de ces facteurs. Elle dépend du jour : calage d'une brise, timing d'une rotation, force exacte d'un coup de mistral. Le seul facteur systématique utile est la **direction prévue**, avec le nord-ouest sous-estimé.

## 5. Ce que veut dire une prévision : « le modèle annonce X, il y a en réalité Y »

C'est le tableau le plus utile en pratique. Il est classé selon le **secteur et la force prévus**, ce que l'on voit dans l'app.

### App (max AROME HD/ARPEGE) : vent réel moyen

Chaque cellule donne le vent réel moyen, avec le nombre d'heures entre parenthèses. La valeur n'est affichée qu'à partir de 10 heures.

| Secteur prévu | prévu < 8 | 8–12 | 12–16 | 16–20 | > 20 |
|:--|:--|:--|:--|:--|:--|
| N | 4,5 (175) | 9,0 (76) | 12,8 (32) | – | – |
| NE | 5,9 (89) | 9,4 (40) | 13,9 (17) | 18,2 (18) | – |
| E | 6,2 (174) | 9,7 (363) | 13,3 (370) | 16,5 (284) | 25,3 (332) |
| SE | 6,0 (286) | 9,7 (205) | 12,1 (35) | – | – |
| S | 5,8 (302) | 7,9 (73) | **8,6** (13) | – | – |
| SO | 6,2 (390) | 8,8 (379) | 12,8 (161) | 16,3 (43) | – |
| O | 6,0 (186) | 9,8 (211) | 14,3 (233) | 19,1 (307) | 25,5 (615) |
| NO | 6,1 (39) | **13,4** (24) | **16,5** (32) | **22,5** (26) | **28,3** (70) |

![Prévu contre réel par secteur](prevu_vs_reel_app.png)

Le même tableau pour AROME HD seul est dans `tables.md`, avec des valeurs presque identiques.

### Vent réel selon la force annoncée par l'app (toutes directions)

| Annoncé | heures | réel moyen | P10 | P90 | % réel ≥ 12 | % réel ≥ 20 |
|:--|--:|--:|--:|--:|--:|--:|
| 8–10 | 784 | 8,6 | 5,3 | 11,6 | 9 % | 0 % |
| 10–12 | 587 | 10,5 | 7,0 | 13,8 | 29 % | 0 % |
| 12–14 | 472 | 12,5 | 7,9 | 16,6 | 59 % | 2 % |
| 14–16 | 421 | 14,6 | 10,4 | 18,6 | 80 % | 5 % |
| 16–18 | 363 | 16,4 | 12,1 | 20,8 | 90 % | 14 % |
| 18–20 | 329 | 19,5 | 14,8 | 24,1 | 96 % | 42 % |
| 20–25 | 635 | 22,9 | 17,4 | 28,4 | 99 % | 76 % |

### Correction proposée

> **Appliquée dans l'app le 30/11/2026 (`Sources/WindCore/SpotCorrection.swift`)**, pour le nord-ouest seulement. L'app classe le secteur avec la direction d'AROME, pas avec celle du modèle le plus fort. Avec cette convention (218 h), l'ajustement devient réel ≈ 0,49 + 1,16 × prévu pour le vent (biais brut −2,8 nds ; MAE 3,9 → 3,0 nds en validation croisée) et, depuis que l'app prend les rafales d'AROME HD seul (même jour), réel ≈ 1,13 × prévu pour les rafales (biais brut −3,0 nds ; MAE 4,9 → 4,0 nds en validation croisée). Le biais est stable : −3,3 nds en 2025, −2,5 en 2026. ECMWF n'est pas corrigé, et la correction ne fait jamais baisser une valeur.

J'ai ajusté une droite réel ≈ a + b × prévu pour chaque secteur prévu, puis vérifié le gain en validation croisée par jour (5 plis). Les tableaux complets (a, b, MAE avant et après) sont dans `tables.md`.

- **NO (nord-ouest) prévu : correction justifiée.** Réel ≈ 1,5 + 1,11 × prévu.
  - En pratique, il faut **ajouter environ 3 nds** à l'annonce, et un peu plus quand elle est forte : 10 → 12,6, 15 → 18,2, 20 → 23,8.
  - La MAE passe de 4,2 à 3,0 nds en validation croisée.
  - Le biais est stable d'une année à l'autre : −3,7 en 2025 (36 jours) et −3,0 en 2026 (38 jours).
  - C'est le mistral qui tourne au NO. AROME semble mal rendre l'accélération du vent sur la presqu'île par ce secteur.
- **S (sud) prévu : effet de saturation**, avec une pente de 0,58. Quand l'app annonce plus de 12 nds de sud, il n'y a en moyenne que 8 à 9 nds réels. Cela repose sur peu d'heures, 13 seulement au-delà de 12 nds annoncés.
  - La MAE passe de 1,6 à 1,4 nd. Ce sujet compte peu pour la navigation, car le sud reste faible.
- **O (ouest) prévu : léger renforcement en vent fort** (b = 1,08) : 20 nds annoncés donnent environ 21 nds réels. Le gain est faible, de 2,70 à 2,57 nds de MAE.
- **Autres secteurs (N, NE, E, SE, SO) : aucune correction utile.** La droite est proche de y = x, et le gain en validation croisée est inférieur à 0,1 nd.
- Sur l'ensemble, la correction par secteur fait passer la MAE de **2,29 à 2,17 nds**. Presque tout le gain vient du nord-ouest.

Côté rafales, il faudrait plutôt afficher la rafale d'AROME HD seule (biais +0,7) que le maximum AROME HD/ARPEGE (biais +1,9). **Appliqué dans l'app le 30/11/2026.** Par vent d'est prévu, la rafale d'AROME HD reste trop forte d'environ 1,8 nd (contre 2,5 nds avec le maximum). **Corrigé aussi dans l'app le 30/11/2026** : par direction d'AROME à l'est, rafale ≈ 0,69 + 0,88 × prévu (1 545 h ; stable, +1,8 nd de biais en 2025 comme en 2026 ; MAE 3,1 → 2,65 nds en validation croisée par jour). Les rafales ne sont jamais relevées par cette correction, ni placées sous le vent moyen.

## 6. Conclusions pour l'utilisateur

1. **Faire confiance à AROME HD, et donc à l'app, dans la plage de 8 à 20 nds.** Il n'y a pas de biais, et l'erreur typique est de ± 2 à 3 nds. Une fois sur dix, l'écart dépasse environ 4 à 5 nds dans un sens ou dans l'autre.
2. **Se méfier des prévisions longues qui reposent sur ECMWF :** il annonce environ 7 nds de moins que la réalité en moyenne, et 10 nds de moins par vent d'ouest ou d'est établi. ARPEGE seul sous-estime d'environ 4 nds.
3. **Par nord-ouest prévu, compter environ 3 nds de plus qu'annoncé.** Annoncé 16–17 nds, cela peut faire 20 nds réels et plus : une limite pour une voile de moins de 20 nds.
4. Pour aller sur l'eau avec plus de 12 nds réels, une annonce de 14 nds ou plus donne environ 80 % de chances. Une annonce de 12 à 14 nds n'en donne qu'environ 60 %.
5. Les rafales de l'app sont un peu pessimistes, d'environ +2 nds.
6. Ces chiffres valent pour des prévisions à courte échéance. À J-1 ou J-2, l'erreur est plus grande. Il faudrait archiver les prévisions de l'app au moment où elles sont faites pour la mesurer.
