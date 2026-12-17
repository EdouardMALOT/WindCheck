# WindCheck

App macOS de barre de menus qui repère les créneaux de planche à voile adaptés à ton niveau
à l'Almanarre (Hyères), à partir des prévisions Open-Meteo (AROME HD, ARPEGE, vagues), et notifie.

> Aide à la décision. Vérifier sur place (vent réel, drapeaux, vigilance Météo-France).
> Téléphone en pochette étanche — urgence en mer : 196.

## Build

Aucune dépendance externe. Les Command Line Tools suffisent (Swift 6) ; Xcode n'est pas requis.

```sh
swift test                         # tests du moteur, du regroupement, du décodage, des notifications
./scripts/build-app.sh             # produit build/WindCheck.app (signé ad hoc)
./scripts/build-app.sh --install   # idem, puis copie dans ~/Applications
open build/WindCheck.app
```

Le `.app` est nécessaire pour les notifications : macOS les refuse à un exécutable nu
(`swift run` marche, mais les notifications sont alors seulement écrites dans la console).

Avec Xcode : *File › Open…* sur `Package.swift`. Le schéma `WindCheck` lance l'app,
*Product › Test* lance les tests. Pour les notifications, passer par le script.

Au premier lancement, macOS demande l'autorisation d'afficher des notifications.
Dans *Réglages › Actualisation et notifications* : bouton de notification de test et
« Lancer à l'ouverture de session » (l'app doit alors être dans `~/Applications` ou `/Applications`).

## Ce qu'il y a dans l'app

- **Icône de barre de menus** : pilule colorée selon le meilleur créneau des 48 h à venir
  (vert = navigation seul possible, orange = club uniquement, gris = rien ; dans la fenêtre : vert = planing ou vent d'est, bleu = manœuvres).
  Clic : créneaux des 72 h, heure de mise à jour, Actualiser, Ouvrir, Réglages.
- **Taille de voile** : affichée entre parenthèses après le vent de chaque créneau, seul ou club.
  Barème `sailChart` de rules.json (vent moyen → voile) quand tu sors seul, `clubSailChart` en créneau
  club (planche du club), une taille en dessous si les rafales dépassent
  le moyen de plus de `sailGustSpreadDown` nds, et une de plus par vent d'ouest avec vagues ≥ `limits.westWaveFrom`.
  Le créneau affiche la plus petite voile que demande l'une de ses heures.
- **Fenêtre** : liste des créneaux par jour, et vue détail d'un jour (vent moyen + rafales
  avec bandes de seuils, direction, vagues, nuit ombrée, créneaux colorés, tableau horaire
  avec le motif de chaque décision). Les 3 jours passés restent dans la liste des jours (grisés),
  avec la prévision Open-Meteo (`past_days=3`) et le vent mesuré winds-up, pour comparer.
- **Notifications** : nouveau créneau d'une catégorie cochée (par défaut « Seul – planing »)
  dans les 72 h, et créneau déjà notifié déclassé ou annulé. Un créneau qui s'allonge ou se décale
  d'une heure n'est pas renotifié (rapprochement par chevauchement).
- **Cours collectif** (Funboard Center) : le créneau réservé (par défaut vendredi 15–17 h) et ses
  alternatives (samedi 10–12, 13–15, 15–17, dimanche 10–12) sont notés de « Idéal : planing » à
  « Non navigable ». `clubIgnoresGustSpread` et `clubIgnoresSector` (rules.json) laissent le moniteur
  juger l'écart des rafales et un vent de nord ou de sud. Verdict : garder, décaler (vers la meilleure alternative, la plus tôt à note égale),
  attendre la prévision du week-end, ou mauvais partout. Notification quand le conseil passe à
  « décaler », puis s'il revient à « garder ». Créneaux modifiables dans Réglages.
- **Vent réel** : la page publique winds-up du spot (affichée avec ~2 h de retard sans abonnement)
  est relue à chaque actualisation. Points violets sur le graphique du jour, et écart moyen
  modèle − réel sur les 3 dernières heures (« le modèle sous-estime de 5 nds : prudence »).
  Affichage seulement : cet écart ne modifie jamais les décisions.
- **Aéroport en temps réel** : METAR de Hyères-Le Palyvestre (LFTH, la station qu'affichent
  infoclimat et meteociel) via l'API publique aviationweather.gov, toutes les 15 min. Carrés
  marron sur le graphique. Station dans les terres : par mistral elle lit souvent moitié moins
  que la plage, d'où son usage comme tendance (le vent tient-il, d'où vient-il) et pas pour
  juger le modèle. infoclimat interdit les robots d'IA dans son robots.txt et meteociel n'a pas
  d'API : leurs pages ne sont pas lues.
- **Webcam** : survol de l'icône 📹 du panneau → lecteur en direct ; il reste ouvert tant que la
  souris est dessus, clic ou 📌 pour le garder, ⤢ pour une fenêtre redimensionnable. Webcams
  « Almanarre » (direct YouTube de Webcams-Méditerranée-Var) et « Olbia » (vision-environnement),
  modifiables dans `webcams` du JSON. Un lien YouTube (`watch?v=`, `youtu.be/`, `live/`) est lu
  par le lecteur intégré YouTube, dans une page locale.
- **Mes sessions** (fenêtre › « Mes sessions ») : journal des sorties enregistrées avec Waterspeed.
  - Import : dans Waterspeed, exporter la session en **GPX** vers le dossier Waterspeed d'iCloud
    Drive (`Waterspeed-sync`) : surveillé par défaut, import à l'ouverture et à chaque actualisation.
    Aussi : glisser un GPX dans la liste, ou bouton « + Session » (import GPX ou saisie sans trace). Le bouton « Progression » trace Vmax, planing, virages réussis et chutes par heure sur toutes les sessions. La fenêtre rouvre le dernier onglet utilisé. Le bouton « Export IA » produit un fichier texte (ou copie dans le presse-papiers) avec toutes les sessions, la définition des chiffres, le profil du pratiquant (Réglages › Mes sessions) et les règles de l'app, à donner à une IA pour analyse.
  - Calculé depuis les positions GPS : durée, temps en mouvement (≥ 3 nds), temps de planing
    (≥ 12 nds, réglable), distance, Vmax 2 s et 10 s, vitesse moyenne. Points en double, trous
    > 30 s et sauts GPS > 40 nds sont écartés (le GPX de Waterspeed en contient).
  - Manœuvres (estimation, depuis la vitesse de la montre et le cap) : changements de direction
    (deux bords rectilignes d'au moins 15 s dont le cap diffère de 100° et plus), virages réussis
    (nouveau cap tenu en moins de 45 s, sans arrêt de plus de 20 s), virages sans arrêt (jamais
    sous 1 nd pendant 3 s, comme la « transition success » de Hoolan), chutes ou arrêts (moins de
    0,8 nd pendant 8 s juste après avoir navigué, hors virage réussi et à plus de 100 m du point de
    départ ou d'arrivée : le GPS ne distingue pas une chute d'une pause, ni d'un regroupement en
    cours club), virements et empannages (le cap passe face au vent ou vent arrière, avec la
    direction du vent réel, sinon du modèle).
  - Calories : les GPX n'en contiennent pas. Champ « Kcal (montre) » à remplir ; sinon estimation
    « ≈ » d'après le cardio moyen et la durée, calée sur les sessions où la valeur de la montre est
    notée (colonne Kcal de la liste).
  - Météo de la session ajoutée à l'import : modèle AROME/ARPEGE à l'heure et au lieu de la trace,
    vagues, et vent réel winds-up du jour si la trace est à moins de 5 km du spot. La page winds-up
    ne trace que les 4 dernières heures : pour le jour même, l'app lit la liste des relevés
    (`?loadMore=1`, depuis le matin) ; pour un jour passé, la page du jour (`?date=`) en entier.
    Une session récupérée le jour même est relue le lendemain (les 2 dernières heures sont masquées
    hors abonnement).
  - Sous la courbe de vitesse : vent prévu (moyen et rafales) et mesuré (winds-up, avec la zone des
    rafales), puis le cardio (moyennes 10 s).
  - À saisir : seul ou cours club, planche, voile (m² et modèle), harnais, ressenti (★ 1–5), notes.
  - Export CSV pour Excel (séparateur « ; », virgule décimale).
  - Planing : vitesse de la montre au-dessus du seuil de la planche (10 nds par défaut,
    réglable, avec une valeur propre possible par planche), avec le nombre de passages de 2 s et plus. Changer de planche
    recalcule la session. Un saut de position plus rapide que la montre de plus de 8 nds
    (souvent une chute) est écarté des vitesses et de la distance.
  - Sessions sans enregistrement : bouton « + », ou journal JSON déposé dans
    `journal-import.json` (fusionné au lancement : un jour déjà enregistré est complété,
    les autres deviennent des sessions « journal » ; le fichier est ensuite renommé).
  - **Ce que l'app aurait recommandé** : la prévision heure par heure de la session est gardée
    et rejouée avec les réglages actuels (heure la plus restrictive de la session, ou meilleur
    créneau de la journée quand l'heure n'est pas connue ; note du cours pour un cours club).
    Changer un seuil met à jour la colonne « L'app » : pratique pour régler les seuils.
  - Base : `sessions.json` ; copie des GPX dans `tracks/`.
- Actualisation toutes les 3 h + bouton ; dernière réponse en cache, affichée hors ligne.

## Où sont les seuils

`~/Library/Application Support/AlmanarreWind/rules.json`, créé au premier lancement avec les
valeurs par défaut. Éditable dans l'écran Réglages (⌘,) ou à la main (relancer l'app ensuite).
« Restaurer les valeurs par défaut » remet les valeurs ci-dessous. Un plafond relevé au-dessus
de sa valeur par défaut est signalé en orange. L'app ne modifie jamais les seuils d'elle-même.

| Catégorie | Secteur | Vent moyen | Rafales | Vagues |
|---|---|---|---|---|
| Seul – planing | Ouest 200–290° | 14 à 18 nds | ≤ 22 | < 1,0 m |
| Seul – manœuvres | Ouest | 10 à < 14 | ≤ 18 | < 0,5 m |
| Seul – vent d'est | Est 45–135° | 8 à < 15 | ≤ 18 | — (donnée requise) |
| Club uniquement | Est | ≥ 15 ou rafales > 18, ≤ 24 | ≤ 28 | — |
| Club uniquement | Ouest | 18 à 24 | ≤ 28 | < 1,0 m |
| À terre | tout le reste | | | |

**Deux niveaux d'alerte** sur une heure « seul », qui reste proposée (`limits` dans le JSON) :
- *limite haute* (jaune) : vent d'est de 15 à < 20 nds, ou rafales d'est > 18 nds ;
- *conditions limites* (orange) : vent d'est ≥ 20 nds (sans waterstart, rester près du bord),
  ou vagues ≥ 0,7 m par ouest.
Pour une session dont l'heure n'est pas connue, le verdict retient le créneau le plus calme
parmi les meilleurs de la journée.

Les valeurs ci-dessus sont les valeurs par défaut. Le 23/11/2026, les seuils du vent d'est ont été
relevés dans `rules.json` d'après les sessions réelles (03 et 04/10 faites seul). Depuis le 29/11/2026 :
seul par est de 10 à < 20 nds et rafales ≤ 25, club à partir de 20 nds ou rafales > 25, rafales
club ≤ 30, « conditions limites » dès 18 nds d'est. Les rafales d'est de l'app sont aussi corrigées
depuis le 30/11/2026 (environ 2 nds plus basses qu'avant), ce qui justifie le plafond solo à 25 plutôt que 27.
Réglages les signale comme plus permissifs que le défaut ; « Restaurer » revient au tableau.

Règles transverses :
- donnée manquante (vent, rafales, direction ou vagues) → à terre ;
- rafales − moyen > 10 nds → une catégorie en dessous (solo → club → à terre) ;
- si AROME et ARPEGE couvrent la même heure : vent max des deux, rafales d'AROME HD seul (le max
  avec ARPEGE les surestimait d'environ 2 nds à l'Almanarre), jamais sous le vent ; la direction
  d'AROME (1,3 km, voit le flux d'est local) décide, et si ARPEGE la place dans un autre secteur
  l'heure passe en « limite haute » avec « Direction incertaine » ;
- direction d'AROME au nord-ouest (292,5°–337,5°) : vent et rafales relevés (vent = 0,49 + 1,16 × prévu,
  rafales d'AROME = 1,13 × prévu), car ce secteur est sous-estimé d'environ 3 nds à l'Almanarre
  (`analysis/model-vs-windsup/REPORT.md`) ;
- direction d'AROME à l'est (67,5°–112,5°) : rafales abaissées (0,69 + 0,88 × prévu, jamais sous le
  vent), car AROME les surestime d'environ 2 nds (3 nds au-delà de 16 nds) ; ECMWF n'est pas corrigé ;
- AROME HD est ignoré au-delà de 48 h ; ARPEGE s'arrête vers J+4/J+5 ; au-delà, ECMWF IFS sert
  de dernier recours (heures marquées « ECMWF (tendance) ») ;
- une heure couvre [h, h+1) rognée à [lever + 30 min, coucher − 1 h] ; un créneau dure au moins 90 min ;
- nord et sud restent hors secteur (mauvais à l'Almanarre).

Notes d'un cours collectif (avec moniteur et bateau), sur la plus mauvaise heure du créneau :

| Note | Condition |
|---|---|
| Idéal : planing | conditions « Seul – planing » |
| Planing encadré | ≥ 14 nds, dans les limites du club |
| Petit temps | 10–14 nds ouest, 8–15 nds est |
| Pas assez de vent | < 8 nds, ou < 10 nds par ouest |
| Non navigable | > 24 nds, rafales > 28, écart rafales > 10, vagues ≥ 1 m par ouest, nord ou sud |

Autres fichiers du même dossier : `forecast-cache.json` (dernière prévision) et
`notified-slots.json` (créneaux déjà notifiés), `lesson-advice.txt` (dernier conseil de cours notifié).
Un `rules.json` d'une version précédente est complété avec les nouvelles clés, sans perdre tes valeurs.

## Code

```
Sources/WindCore/            logique pure, testée
  Models.swift               SessionCategory, HourSample, Slot…
  RulesConfig.swift          seuils + lecture/écriture du JSON
  RulesEngine.swift          une heure → une catégorie (sans I/O)
  SlotBuilder.swift          regroupement en créneaux, fenêtre de jour
  ForecastService.swift      requêtes Open-Meteo, fusion des modèles, cache
  NotificationPlanner.swift  quoi notifier, sans doublon
  LessonPlanner.swift        notes des cours collectifs et conseil de décalage
  Observations.swift         vent réel winds-up, METAR aéroport, écart modèle − réel
  Sessions.swift             GPX, statistiques de trace, météo d'une session, base JSON, CSV
Sources/WindCheck/           app SwiftUI (MenuBarExtra, fenêtre, Swift Charts, réglages)
Tests/WindCoreTests/         Swift Testing
```

Les tests utilisent Swift Testing plutôt que XCTest : XCTest n'est livré qu'avec Xcode,
Swift Testing est inclus dans les Command Line Tools et tourne aussi dans Xcode.

Aide au développement : `.build/debug/WindCheck --snapshot <dossier>` rend le panneau et
chaque jour en PNG à partir du cache, et imprime les décisions heure par heure.
