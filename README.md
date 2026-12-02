# animots-web

Lecteur en ligne (Chrome ou Edge, pour le MIDI) :

- **version figée v1.4**, à donner à une machine d'installation : https://grame-cncm.github.io/animots-web/v1.4/ui/
- version figée v1.3 (la boucle s'arrêtait sur une partie vide, à peu près toutes les cinq heures) : https://grame-cncm.github.io/animots-web/v1.3/ui/
- version figée v1.2 (Démarrer restait utilisable pendant un essai) : https://grame-cncm.github.io/animots-web/v1.2/ui/
- version figée v1.1 (anciens boutons Démarrer / Arrêter) : https://grame-cncm.github.io/animots-web/v1.1/ui/
- version figée v1.0 (sans le diagnostic du superviseur) : https://grame-cncm.github.io/animots-web/v1.0/ui/
- version de développement (branche `main`) : https://grame-cncm.github.io/animots-web/

Après une première visite, les deux restent jouables hors ligne.

Portage en JavaScript d'**Animots**, l'installation sonore du Parc de Gerland (2013) : le langage de composition CLCE/Prorythme et les 36 séquences de `Gerland2013-4.lsp`, avec une sortie MIDI vers Kontakt 8, ou un échantillonneur intégré (RustySynth en WebAssembly, prototype). L'analyse de faisabilité et le plan complet sont dans un document tenu hors de ce dépôt (`Animots-Gerland-JS-analyse-et-plan.md`). Les consignes pour les agents de programmation sont dans [AGENTS.md](AGENTS.md).

## État

| Phase | Contenu | État |
|---|---|---|
| 1 | Noyau des générateurs, rythmes, outils et données de Gerland, tests | **fait** |
| 2 | `prorythme`, `gnotes`, `n-prorythme`, `n-gnotes`, partition, export `.mid` | **fait** |
| 3 | Transpileur, 36 séquences et 6 essais générés, enchaînement des parties | **fait** |
| 4 | Validation contre le Lisp d'origine exécuté dans SBCL | **fait** : 1 456 072 notes identiques, sauf la séquence 29 (flottants, ≤ 3,6 ms) |
| 5 | Lecteur Web MIDI et interface | **fait** ; essayé en sortie simulée, pas encore avec Kontakt |
| 6 | Exploitation continue : exécuteur Node headless, launchd, chien de garde | **exécuteur fait** ; essais accélérés faits (450 h de parties, 12 h de son, voir « Robustesse ») ; essai réel de 72 h et essai avec Kontakt à faire |
| — | Échantillonneur intégré (RustySynth), à la place de Kontakt | **prototype** : page et exécuteur, SoundFont du multi ; 299 échantillons du multi introuvables, pas encore essayé sur une carte 16 voies |
| — | Code Lisp d'origine sur une émulation de MidiShare (`lisp/`), dans LispWorks, sortie CoreMIDI | **étapes 1 à 5 et 7 faites, étape 6 en cours** : tout CLCE, Prorythme et Gerland se charge ; noyau MidiShare, partition (`CLCE.framework`) et lecteur émulés ; sur 860 cas, `*out*` est identique au banc de la phase 4 ; pilote CoreMIDI essayé sous SBCL ; session répétée sous SBCL ; Gerland joue dans LispWorks (`lisp/lance-gerland.lisp`) ; endurance accélérée de 10 000 parties sans problème ; marge de 50 ms en fin de partie (« Endurance accélérée ») |

La suite compte 284 tests (`npm test`).

## Lancer les tests

Il faut Node 20 ou plus récent. Les deux dépendances sont facultatives et ne servent qu'à l'exécuteur headless :

- `@julusian/midi` (module natif RtMidi) pour la sortie MIDI ;
- `node-web-audio-api` pour l'échantillonneur intégré sous Node.

`npm install` les installe. Les tests n'en ont pas besoin : ceux qui en dépendent sont sautés quand elles manquent.

```bash
npm test
```

## Raccourcis (Makefile)

`make` (ou `make help`) liste les cibles et les variables :

| Cible | Effet |
|---|---|
| `make web` | serveur local de la page, sur http://localhost:8080/ui/ |
| `make web-auto` | serveur local, puis Chrome (profil dédié, autoplay permis) qui charge le SoundFont et démarre seul l'installation |
| `make echantillonneur` | exécuteur headless par l'échantillonneur intégré, sur la sortie audio par défaut |
| `make muet` | la même chose, sans son |
| `make endurance`, `make endurance-lisp`, `make endurance-audio` | essais accélérés (voir « Robustesse ») |
| `make essai-long`, `make rapport` | essai réel de longue durée et son bilan |
| `make rustysynth` | reconstruit le module WebAssembly depuis le sous-module `vendor/rustysynth`, puis recopie le `.wasm`, le worklet et la licence dans `output/rustysynth/` |

Variables : `SF2` (par défaut `../conversion-multi/gerland.sf2`, fabriqué par `scripts/soundfont.js`), `GRAINE` (2013), `PORT` (8080). Exemple : `make web-auto GRAINE=7`.

## Validation contre le Lisp d'origine (phase 4)

```bash
npm run check:lisp
```

La commande lance le **code Lisp de 2013 lui-même** dans SBCL : les sources CLCE de `source/clce/` et `source/Gerland2013-4.lsp`, chargés sans modification. Elle calcule les mêmes cas que le portage et compare les deux partitions note à note : date, port, canal, hauteur, durée et vélocité, ainsi que les CC9 et le tempo. Les cas couvrent les 36 séquences, les 6 essais et des enchaînements de parties par `g-parties`, sur 20 graines. Il faut SBCL (MacPorts : `sudo port install sbcl`). Sans SBCL, la comparaison est sautée dans `npm test`.

Le banc (`validation/lisp/harness.lisp`) remplace seulement ce qui n'existe plus :

- **MidiShare** : des bouchons qui enregistrent les événements, avec la sémantique de curseur de CLCE (`midi-move`, `midi-write-ev`, `midi-send-im`) ;
- **CAPI et MP** : la fenêtre et les minuteries de LispWorks, réduites à des fonctions vides ;
- **`random`** : le même générateur que `core/random.js`. Si le portage est fidèle, les deux programmes font donc les mêmes tirages, dans le même ordre.

Deux adaptations à SBCL :

- `reverse` est masqué, parce que CLCE déclare `special` une variable de ce nom, ce que SBCL refuse pour un symbole de Common Lisp ;
- `lisp-image-name`, propre à LispWorks, est remplacé par un chemin factice.

**Résultat** (20 graines, 860 cas, 1 456 072 notes) :

- Les 35 autres séquences, les 6 essais et les 20 enchaînements de parties sont **identiques au tick près**.
- La **séquence 29** ajoute aux dates des décimales (`transf-dat`, ±0.05…), qui sont des flottants simple précision en Lisp et des doubles en JavaScript. Ses notes ont les mêmes hauteurs et les mêmes vélocités, mais leurs dates dérivent de 18 ticks au plus (3,6 ms). Sur les 20 graines, une seule note a franchi une limite de `seq` et changé de hauteur. Cette séquence est déclarée dans `FLOAT_SENSITIVE` (`validation/compare.js`), avec sa raison.

**Le comparateur détecte bien les vraies infidélités.** Trois erreurs subtiles ont été introduites puis retirées, et toutes ont été repérées :

| Erreur introduite | Cas en écart, sur 126 |
|---|---|
| `laccord` évalué une seule fois dans `gnotes` | 24 |
| `sel-al` de Gerland non borné | 3 |
| `rep` qui tire la valeur avant le nombre de répétitions | 81 |

### Sources CLCE de 2013

Les fichiers compilés de l'installation datent du 28 mars 2013. Pour chaque fichier, `source/clce/` contient la source la plus récente antérieure à cette date :

| Fichier | Version | Provenance |
|---|---|---|
| 1-TimeGenerators.lisp | 1er octobre 2012 | `CLCE/Tools/3-Music/3-XTD-CLCE/3-TimeGenerator/` |
| 1MidiShare-Tempi.lisp | 10 octobre 2011 | `LispMidi-move/Tools/4-Prorythme/` |
| 2GenerateursPAJ.lisp | 21 septembre 2010 | idem |
| 3Note-Midi-Finale.lisp | 14 décembre 2012 | idem, `3Note-Midi-Finale.lisp~` |
| 4Processus.lisp | 28 mars 2013 | idem |
| 6Enigma.lisp | 4 décembre 2012 | idem |
| 7Rythmes.lisp | 9 octobre 2011 | idem, `7Rythmes.lisp~` |

Les versions plus récentes (2015, 2017), d'où le portage était parti, n'en diffèrent que par des ajouts inutilisés par Gerland (`ggnot`, `gmod`, `vrai-dur`) et par une réécriture équivalente (`p-abs` au lieu de `midi-move`).

## Le code Lisp d'origine sur une émulation de MidiShare (`lisp/`)

Une seconde voie, décidée le 2 décembre 2026 : faire jouer Animots par le code Lisp de 2013 lui-même, dans **LispWorks Personal 8.1**, sans aucune partie native. MidiShare, le framework C de la partition (`CLCE.framework`) et la bibliothèque Player sont remplacés par une émulation en Lisp, qui garde les noms de leurs fonctions C. Tous les fichiers Lisp de CLCE qui les appellent se chargent donc sans modification. La sortie MIDI passera par CoreMIDI, appelé par la FLI de LispWorks. L'analyse et le plan sont hors du dépôt (`analyse-clce-lisp-sans-natif.md`, à côté du plan du portage).

**État : étapes 1 à 5 et 7 faites, étape 6 en cours.** Tout se charge. Le noyau MidiShare, la partition de `CLCE.framework` (fonctions `S…`) et la bibliothèque Player sont émulés (sections suivantes). Gerland calcule ses partitions sur cette émulation, à l'identique du banc de la phase 4, et `player1` les joue. Le pilote CoreMIDI envoie la sortie sur deux sources virtuelles ou sur deux bus IAC. Il a été essayé pour de vrai sous SBCL. Une session complète, lancée comme par l'image de 2013, a été répétée sous SBCL en temps réel, puis jouée dans LispWorks ; la session longue et l'écoute dans Kontakt restent à faire (« Essais d'une session »). L'endurance accélérée a fait jouer 10 000 parties en horloge simulée, sans problème. Elle a mis au jour une course entre la fin du lecteur et la partie suivante, que la marge de `msh-seq-all-duration` supprime (« Endurance accélérée »). Les fonctions encore en bouchon signalent une erreur qui les nomme.

**Charger dans LispWorks.** L'édition Personal n'a pas de fichier d'initialisation. À chaque session, charger `lisp/charge-animots.lisp` depuis l'IDE (menu File > Load…, ou `(load "…/lisp/charge-animots.lisp")` dans le Listener). Pour jouer Gerland, charger plutôt `lisp/lance-gerland.lisp` (« Essais d'une session »). Le code est chargé dans le paquet `ANIMOTS`, qui tient lieu de `CL-USER`.

**Compilation.** LispWorks n'a pas de compilateur automatique : il interprète les fonctions qu'il lit dans un fichier source. Elles sont alors dix fois plus lentes et prennent bien plus de pile : un calcul de Prorythme lancé par un bouton de Gerland débordait la pile du processus des fenêtres. En 2013, Gerland tournait depuis une image de code compilé. Sous LispWorks, `charge-animots.lisp` compile donc chaque fichier dans `out/fasl/<Lisp>-<version>/`, puis charge le fichier compilé. Le premier chargement compile les 28 fichiers ; les suivants ne recompilent qu'un fichier modifié, ceux qui le suivent dans l'ordre de chargement, ou tout si le chargeur a changé. Une seule forme est évaluée avant la compilation : le `(use-package :midishare)` de `2-MidiShare-Extension.lisp`, que `compile-file` n'appliquerait qu'au chargement. SBCL compile déjà ce qu'il charge ; `cl-user::*animots-compiler*`, vrai avant le chargement, lui fait prendre le chemin de LispWorks.

**Vérifier sous SBCL** (aussi lancé par `npm test`, sauté sans SBCL) :

```bash
sbcl --script lisp/sbcl-charge.lisp
sbcl --script lisp/sbcl-midishare.lisp
sbcl --script lisp/sbcl-score.lisp
sbcl --script lisp/sbcl-player.lisp
node validation/compare-emulation.js --seeds 20
node validation/coremidi-essai.js --avance 30 --charge
```

- `sbcl-charge.lisp` charge tout. Il vérifie ensuite que l'application « clce » est ouverte et connectée, que `*out*` existe, et que Prorythme, Gerland et le lecteur de 2013 sont chargés. Il fait enfin jouer l'émulation à travers CLCE, en horloge simulée : une note envoyée par `clce`, et une fonction différée par `midi-funcall`.
- `sbcl-midishare.lisp` lance les tests unitaires de l'émulation de MidiShare.
- `sbcl-score.lisp` lance ceux de l'émulation de `CLCE.framework`.
- `sbcl-player.lisp` lance ceux de la bibliothèque Player, puis fait jouer 16 parties de Gerland par `player1`, en horloge simulée.
- `coremidi-essai.js` essaie le pilote CoreMIDI pour de vrai, sans son (macOS, avec `@julusian/midi`). `npm test` en lance deux essais courts.
- `sbcl-session.lisp` répète une session de Gerland en temps réel, sans sortie (« Essais d'une session »). `npm test` en lance une de 9 s.
- `sbcl-endurance.lisp` fait jouer des milliers de parties en horloge simulée (« Endurance accélérée »). `npm test` en lance 120, puis trois pannes simulées.
- `compare-emulation.js` compare la partition `*out*` calculée sur l'émulation à celle du banc de la phase 4. `npm test` n'en lance qu'une graine, en 2 s ; les 20 graines prennent 10 s.

### L'émulation de MidiShare

`emul/midishare.lisp` suit le source C de MidiShare (`~/Developpements/midishare`, GRAME, licence MPL 2.0), et non sa documentation. Chaque fonction cite le fichier C qu'elle reproduit.

- **Événements.** Ce sont des cellules de 16 octets, disposées comme sur i386 en 2013 et comme le déclare l'interface CFFI. La partie `info` fait 4 octets, que chaque type lit à sa façon : `pitch` et `vel` sont des octets, `dur` un entier de 16 bits. Les champs se lisent et s'écrivent avec les tables de `msEvents.c`, anomalies comprises :
  - un petit événement rend sa durée pour tout index à partir de 2 ;
  - un décalage SMPTE ajoute ses bits par un OU, sans effacer les anciens ;
  - un index hors des champs est ignoré à l'écriture et lu 0.
  
  Les valeurs sont tronquées comme en C : une date sur 32 bits sans signe, un octet modulo 256.
- **Durée d'une note sur 16 bits.** Dans le C de MidiShare, c'est un `unsigned short` : `MidiGetField`, le pilote et le Player la lisent sans signe, de 0 à 65 535. L'interface CFFI la déclarait `:short`, si bien que l'accesseur Lisp `dur` la lit avec son signe (40 000 donne −25 536). Les deux lectures portent sur les mêmes 16 bits, et l'émulation garde chacune. Une durée plus longue est réduite modulo 65 536 à l'écriture. La fin d'une note est datée de `date + dur`, la durée lue sans signe, comme dans le pilote de MidiShare. Gerland produit de telles notes (voir « Écarts connus avec le Lisp »).
- **Séquences** (`msSeq.c`). `MidiAddSeq` insère après les événements de même date.
- **Ordonnanceur** (`msHandler.c`, `msSorter.c`). Chaque date est traitée comme un tic de MidiShare :
  - un événement en retard part au tic suivant, avant ceux déjà prévus pour ce tic ;
  - à date égale, l'ordre d'envoi est gardé ;
  - chaque destination reçoit une copie si son filtre l'accepte (le canal n'est vérifié que jusqu'au pitch-bend) ;
  - un événement privé va à l'application elle-même ;
  - après chaque tic, les alarmes de réception sont appelées.
- **Tâches** (`msTasks.c`). `MidiTask` et `MidiCall` sont appelées par l'horloge, avec `(date refnum a1 a2 a3)`, et `MidiGetTime` y vaut la date du tic. `MidiDTask` dépose la tâche dans la file de l'application, qui l'exécute par `MidiExec1DTask`. Une tâche oubliée devient `typeDead`.
- **Horloge.**
  - Par défaut, elle est réelle : un processus « horloge MidiShare » attend la prochaine date.
  - `(midishare::simulated-clock)` arrête le temps. Il n'avance plus que par `(midishare::advance-to date)`, qui traite tous les tics dans le processus appelant. Les tests et l'endurance accélérée (`sbcl-endurance.lisp`) s'en servent.
  - Les dates restent sur 32 bits, soit 49,7 jours.
- **Sortie** (`EventToMidiStream.c`, `msMidiInOut.c`). Ce que reçoit MidiShare (numéro 0) est traduit en octets MIDI et remis à la fonction `midishare::*output*`, de `(date port octets)`. Sans elle, rien ne sort. Une note part en key-on, puis en key-on de vélocité nulle après sa durée. Les messages sont complets (pas de statut courant), et les octets de données ne sont pas masqués à 7 bits. Il faut poser `*output*` par `setf` : une liaison par `let` ne serait pas vue du processus de l'horloge. Le pilote CoreMIDI de l'étape 5 s'y branchera.
- **Erreurs.** Une erreur dans une tâche, une alarme ou le pilote est attrapée et comptée (`midishare::*errors*`). Elle est signalée par une ligne « ATTENTION », et l'horloge continue.
- **Mémoire.** Le ramasse-miettes tient lieu des cellules de MidiShare : libérer ne fait rien, et `MidiFreeSpace` rend une grande constante.
- **Bouchons.** Il en reste pour la synchronisation, le SMPTE, les pilotes et les « slots » de MidiShare 1.9. CLCE ne fait que les référencer.

### L'émulation de `CLCE.framework`

`emul/score.lisp` traduit en Lisp, fonction par fonction, le C reconstitué d'après le binaire i386 du framework (`reference/clce-framework/Score.c`, dont le README décrit chaque fonction). Les fonctions de piste (`Trk…`) ne sont pas traduites : aucun fichier chargé ne les appelle.

- **La partition** est un curseur en « fermeture éclair » :
  - les événements avant le curseur forment une liste chaînée à rebours, par leur `link` ;
  - ceux d'après forment une liste dans l'ordre ;
  - le curseur porte aussi sa position et la date courante.
- **Anomalies du binaire.** Elles sont reproduites, comme les marque le C (SIC). En particulier :
  - `SCut` passe à la sélection l'événement qui précède le candidat ;
  - `SBackwardRead` prend la date du nouvel événement précédent ;
  - `SRemoveEv` laisse le `link` de l'événement retiré ;
  - `SMatchKeyOff` laisse la date courante à 0.
- **Tri (`SSort`).** Sur i386, le tri radix du binaire ordonne les dates aux octets inversés : 256 passe avant 1. La variable `*i386-sort*` choisit entre ce tri, par défaut, et le tri correct de la tranche ppc. Le binaire de 2011 contient les deux tranches. Celle qu'exécutait la machine de Gerland en 2013 n'est pas établie, mais ce devait être un Mac Intel.
- **Entiers.** Les arguments `long` arrivent de Lisp comme par l'interface CFFI de 2011 : tronqués à 32 bits signés. Seule exception, `most-positive-fixnum`, que `5-Midi-Score.lisp` passe pour « sans limite » : il vaut 536 870 911, sa valeur dans LispWorks 32 bits.
- **Pointeurs.** La partition nulle et la sélection nulle sont NIL. Là où le binaire plantait (`SSplice` sans événement après le curseur), une erreur Lisp est signalée.
- **Rappels.** Une sélection rend un entier, dont seul l'octet bas compte, comme le `%al` du binaire. Une sélection qui ne rend pas d'entier compte pour 0. C'est le cas de `c-select-int` quand une erreur y est rattrapée.

**Validation.**
- `sbcl-score.lisp` reprend une à une les vérifications des fonctions `S…` du programme d'essai du C (`reference/clce-framework/essai/`), avec les mêmes valeurs attendues, auxquelles s'ajoutent celles propres à la traduction (99 en tout).
- `validation/compare-emulation.js` fait calculer à Gerland, sur l'émulation, les cas du banc de la phase 4 : les 36 séquences, les 6 essais et 12 parties enchaînées, sur 20 graines, avec le même aléa. Il compare ensuite les événements bruts de `*out*`, comme multiensembles. Résultat : les 860 cas sont identiques, soit 2 869 685 événements. Seules 407 notes de la séquence 12 diffèrent, parce que leur durée dépasse 16 bits. Gerland ne se sert toutefois de `*out*` que pour écrire, déplacer le curseur et effacer. Les autres fonctions ne sont vérifiées que par les tests unitaires.

### L'émulation de la bibliothèque Player

`emul/player.lisp` suit le source C++ du Player 2.14 (`~/Developpements/midishare/libraries/player/src`, GRAME, LGPL). Le lecteur est une application MidiShare, construite sur l'émulation de la section précédente. Chaque fonction cite la classe qu'elle reproduit.

- **La partition** (`SetAllTrackPlayer`). Chaque note devient un key-on et un key-off de vélocité 64, daté de `date + durée`, la durée lue sans signe. Un tempo et une mesure à la date 0 deviennent le tempo et la mesure initiaux (sinon 120 à la noire et 4/4). Un événement privé `typeScoreEnd` ferme la partition, 10 ticks après le dernier événement. Pendant le jeu, la partition est refusée (`PLAYERerrSequencer`) et l'ancienne reste.
- **Le jeu.** Chaque tranche, c'est-à-dire les événements d'une même date, est une tâche MidiShare à sa date en millisecondes. La tâche envoie des copies des événements et prévoit la tranche suivante. Les ticks deviennent des millisecondes par l'arithmétique entière du C++ (`TTempoConverter`, en unités de 10 µs). Deux tranches qui tombent à la même milliseconde se suivent d'un tic, comme dans MidiShare. Avec `player1`, le premier key-on part donc 3 ms après `StartPlayer`.
- **La fin.** L'événement `typeScoreEnd` revient au lecteur, qui s'arrête de lui-même.
- **L'arrêt** (`StopPlayer`) envoie aussitôt un key-off pour chaque note tenue, et relâche la pédale (`ChaseOff`). `PausePlayer` s'arrête sans rien envoyer, et `ContPlayer` reprend à la position courante.
- **L'état** (`GetStatePlayer`, `GetEndScorePlayer`) donne la date en millisecondes, la position en mesure, temps et unité, la mesure, le tempo et l'état.
- **Pistes.** Une piste se rend muette ou soliste (`SetParamPlayer`). La piste d'un événement est son `refnum`, que `player1` pose à `16 × port + canal + 1`.
- **Non émulé.** L'enregistrement, les boucles, la synchronisation externe et le SMPTE, `SetTempoPlayer`, le pas à pas, les pistes séparées et les fichiers MIDI restent des bouchons. Gerland n'en appelle aucun.

**Restauration de `msh-seq-all-duration` et `msh-seq-duration`** (décision de l'utilisateur, 2 décembre 2026). Gerland les appelle, mais leur source est perdue. `emul/restorations.lisp` les réécrit d'après leur usage :
- `msh-seq-all-duration` rend la fin de la partition du lecteur (`GetEndScorePlayer`), en millisecondes : le dernier key-off, plus les 10 ticks de `typeScoreEnd`, plus une marge de 50 ms (`*end-margin*`, décision de l'utilisateur, 3 décembre 2026). `start-sequence` prévoit la partie suivante après cette durée. La marge laisse au lecteur le temps de s'arrêter : sans elle, la partie suivante pouvait être refusée et devenir un silence (« Endurance accélérée », course de fin de partie).
- `msh-seq-duration` rend la date courante du lecteur (`GetStatePlayer`), que `print-sequence` affiche chaque seconde.

Au tempo 60 de Gerland, `player1` joue à 504 ticks par noire. Une partie dure donc la fin de `*out*` (5 040 ticks par noire), plus 60 à 80 ms.

**Validation.** `sbcl-player.lisp` vérifie les dates en millisecondes, la fin de partition, le refus pendant le jeu, l'arrêt sur `typeScoreEnd`, `ChaseOff`, la pause et la reprise, la piste muette et la durée lue sans signe. Il fait ensuite calculer à Gerland 16 parties, que `player1` joue l'une après l'autre. Chaque partie doit s'arrêter seule à `msh-seq-all-duration`, chaque key-on doit avoir son key-off, et aucune erreur ne doit être attrapée.

Une durée de 14 ticks au plus, à 5 040 par noire, deviendrait négative dans `player1`, puis longue de 65 535 ticks une fois lue sans signe. Elle allongerait sa partie de plus d'une minute. Ce cas n'arrive pas : sur 1 000 parties de 5 graines, soit 412 676 notes, la plus courte dure 314 ticks.

### Le pilote CoreMIDI

`emul/coremidi.lisp` reçoit les messages MIDI que le noyau MidiShare destine au numéro 0 (`midishare::*output*`), et les envoie à CoreMIDI. Le port de chaque message choisit sa destination :

- par défaut, une source virtuelle par port : « Animots A » pour le port 0, « Animots B » pour le port 1. Ce sont les noms du portage JavaScript : la configuration de Kontakt reste valable, mais il ne faut pas faire tourner les deux versions à la fois ;
- ou une destination existante, désignée par une partie de son nom, comme les bus IAC de l'installation déployée.

Un message d'un autre port est abandonné. Une erreur de CoreMIDI est attrapée par le noyau (ligne « ATTENTION », `midishare::*errors*`), et l'horloge continue.

```lisp
(midishare::coremidi-open)                                         ; sources virtuelles
(midishare::coremidi-open :targets '("IAC Bus 1" "IAC Bus 2"))     ; bus IAC
(midishare::coremidi-open :advance 30)                             ; horodatage avec 30 ms d'avance
(midishare::coremidi-destinations)                                 ; noms des destinations
(midishare::coremidi-close)
```

Le chargement n'ouvre pas le pilote : sans `coremidi-open`, rien ne sort.

- **Appels C.** La macro `define-c` produit la FLI de LispWorks, ou `sb-alien` sous SBCL. Le même pilote tourne donc dans les deux, et SBCL l'essaie pour de vrai. Les paquets passent par `MIDIPacketList`, déprécié depuis macOS 11 mais toujours disponible.
- **Horodatage.** Chaque paquet porte l'heure machine (`mach_absolute_time`) de sa date MidiShare, plus `*coremidi-advance*` millisecondes. Sans avance, il part avec l'horodatage « maintenant », quand l'horloge atteint sa date. Avec une avance, toute la sortie est décalée d'autant, et un retard de l'horloge plus court que l'avance ne s'entend plus.
- **Mesures** (`validation/coremidi-essai.js`, sous SBCL, le 2 décembre 2026). Le moniteur date chaque réception sur la même horloge que la date prévue :

  | Conditions | Médiane | 99 % | Maximum |
  |---|---|---|---|
  | sources virtuelles, sans avance | 0,6 ms | 1,8 ms | 1,8 ms |
  | ramasse-miettes saturé, sans avance | 0,8 ms | 4,2 ms | 5,1 ms |
  | ramasse-miettes saturé, avance de 30 ms | 30,04 ms | 30,10 ms | 30,17 ms |
  | bus IAC, avance de 50 ms | 50,10 ms | 50,45 ms | 50,45 ms |

  CoreMIDI respecte donc un horodatage futur, sur une source virtuelle comme sur un bus IAC : il ne livre le message qu'à son heure. Avec une avance, Kontakt reçoit chaque note à l'heure même si l'horloge de l'émulation a pris du retard. L'avance reste à 0 par défaut, comme le pilote de MidiShare en 2013 ; le choix se fera dans LispWorks (étape 6), d'après le retard de l'horloge que donne le journal d'essai.
- **Bus IAC.** Le gestionnaire IAC de macOS change un key-on de vélocité nulle, la fin de note de MidiShare, en key-off de vélocité 64. Les sources virtuelles transmettent les octets tels quels.
- **Octets de données.** Le noyau ne les masque pas à 7 bits, comme le C. Une valeur de 128 ou plus donnerait un message invalide, que CoreMIDI déforme. Gerland n'en produit pas.

### Essais d'une session (étape 6)

En 2013, l'image enregistrée de LispWorks appelait `restart-function` à son démarrage : `open-play-session` ouvre le journal de session, crée le générateur de parties et la fenêtre de commande, puis le bouton Démarrer lance la première partie. Gerland enchaîne ensuite ses parties de lui-même, par ses minuteries. L'édition Personal n'enregistre pas d'image : `lisp/lance-gerland.lisp` en tient lieu.

**Dans LispWorks.** Régler en tête de `lisp/lance-gerland.lisp` les destinations (sources virtuelles « Animots A » et « Animots B » par défaut, ou bus IAC), l'avance de l'horodatage et la période du journal, puis charger le fichier depuis l'IDE (File > Load…). Il charge Animots s'il ne l'est pas déjà, ouvre CoreMIDI, puis appelle `restart-function`. Pour finir et écrire le bilan, évaluer dans le Listener :

```lisp
(animots::arreter-essai)
```

Le bouton Arrèter de Gerland arrête la musique, mais sans bilan. L'édition Personal se ferme d'elle-même au bout de 5 heures : il faut appeler `arreter-essai` avant.

**Le journal d'essai** (`lisp/essai-session.lisp`, commun à LispWorks et SBCL) est `out/essai-AAAAMMJJ-HHMMSS.log`. Il reçoit une ligne par période (60 s par défaut) :

- le temps écoulé et le nombre de parties jouées ;
- le tas (dans LispWorks, avec la génération 2, où une fuite se voit d'abord) ;
- le retard de l'horloge MidiShare : le plus grand retard d'un tic sur la période, et le nombre de tics traités à plus de 2 ms de leur date ;
- les erreurs attrapées par MidiShare émulé, les partitions refusées par le lecteur (`refus`, « Endurance accélérée »), les messages MIDI envoyés et les notes tenues.

Les lignes « ATTENTION » du noyau y sont aussi écrites. Le bilan final donne l'évolution du tas : le minimum du premier tiers de l'essai et celui du dernier tiers, qui suivent le tas vivant. Une erreur attrapée, une partition refusée, ou une note encore tenue après l'arrêt, ajoute une ligne « ATTENTION ». Le journal de Gerland lui-même, une entrée par partie, s'écrit dans `out/animots-session` : le dossier `/Documents/PAJ/` de 2013 ne peut plus être créé à la racine du disque (`emul/environment.lisp`).

**Répétition sous SBCL**, en temps réel et sans aucune sortie (le pilote compte les messages et suit les notes tenues) :

```bash
sbcl --script lisp/sbcl-session.lisp --minutes 60
```

Le code de sortie vaut 1 si le journal contient une ligne « ATTENTION » ou si aucune partie n'a été jouée. `npm test` en lance une de 9 s. La répétition éprouve l'enchaînement des parties par les minuteries, l'horloge réelle et le lecteur. Elle laisse de côté les fenêtres CAPI, le tas et le ramasse-miettes de LispWorks, et la sortie CoreMIDI : c'est l'objet de l'essai dans LispWorks, avec l'écoute dans Kontakt.

**Premier lancement dans LispWorks** (2 décembre 2026, LispWorks Personal 8.1.2, macOS 26, sources virtuelles, sans avance). Il a mis au jour quatre points, corrigés depuis :

- le lecteur des types C de `coremidi.lisp` rencontrait des symboles de `SB-ALIEN`, paquet que LispWorks n'a pas : chaque Lisp a maintenant sa table ;
- depuis macOS 11, les bibliothèques du système ne sont plus des fichiers sur le disque (cache partagé de dyld) : `CoreMIDI.framework/CoreMIDI` est un lien vers rien, et `probe-file` de LispWorks répond NIL. Le pilote teste le dossier du framework ;
- la fenêtre du lecteur de 2013 (`2-Player-Window.lisp`) écrit sa position dans quatre champs depuis une minuterie, que LispWorks exécute dans le processus courant. AppKit se bloquait (curseur qui tourne, toutes les fenêtres figées : le fil principal et celui de la minuterie s'attendaient). `emul/environment.lisp` redéfinit `start-timer` pour que la minuterie passe `update-pos` au processus de la fenêtre (`capi:execute-with-interface-if-alive`), comme LispWorks le recommande. Gerland faisait déjà ainsi pour ses propres champs ;
- le code interprété débordait la pile (point précédent) : il est maintenant compilé.

Une fois compilé, Gerland enchaîne ses parties. Les deux premières minutes : aucune erreur, tas stable (environ 50 Mo, dont 3 Mo en génération 2). L'horloge de l'émulation prend en revanche du retard : 212 tics sur 720 à plus de 2 ms de leur date, 5 ms au plus, quand SBCL n'en a aucun. La cause (attente avec délai ou résolution de l'horloge de LispWorks) reste à mesurer. Une avance de l'horodatage CoreMIDI de 10 ms ou plus l'absorberait (« Le pilote CoreMIDI »).

**Répétition sous SBCL** (2 décembre 2026, graine 2013, une heure) : 24 parties, 37 269 messages, aucune erreur ni ligne « ATTENTION », aucune note tenue à l'arrêt. Le tas oscille entre 52 et 102 Mo au gré du ramasse-miettes, et son minimum ne bouge pas : 52,5 Mo sur le premier tiers, 52,6 Mo sur le dernier. L'horloge a traité 10 tics sur 29 752 à plus de 2 ms de leur date (9 ms au plus), tous pendant quatre courtes fenêtres où d'autres essais SBCL tournaient sur la même machine.

### Endurance accélérée (étape 7)

Dans LispWorks Personal, une session dure 5 heures au plus. L'endurance accélérée vérifie sous SBCL ce que des semaines d'installation demandent, en quelques minutes :

```bash
make endurance-lisp
sbcl --script lisp/sbcl-endurance.lisp --graines 50 --parties 200 --retard 0
```

`lisp/sbcl-endurance.lisp` fait tourner la chaîne de la session réelle : `restart-function`, puis `start-sequence` (calcul de la partie dans `ignore-errors`, `player1`), `next-sequence` et sa minuterie, le lecteur émulé, la minuterie de la fenêtre du lecteur (`update-pos`, toutes les 0,5 s) et celle de `print-sequence` (chaque seconde). Le code de 2013 n'est pas modifié ; seul le temps change. L'horloge de MidiShare est simulée, et les minuteries de `mp` sont remplacées par des minuteries datées sur cette horloge. Le script saute d'une échéance à la suivante : `advance-to` traite les événements de MidiShare jusque-là, puis la minuterie est déclenchée. Pour chaque graine, `*random-state*` est semé et un générateur de parties neuf est créé ; à la fin, Gerland est arrêté comme par le bouton Arrèter. Le tas est mesuré après un ramasse-miettes complet toutes les 250 parties. Rien ne sort : le pilote vérifie l'ordre des messages et suit les notes tenues.

Une ligne « ATTENTION » et le code de sortie 1 signalent :

- un arrêt de la chaîne (plus de minuterie pour la partie suivante) ;
- une boucle à vide (plus de 100 parties de suite de moins de 100 ms) ;
- une partie qui ne commence pas à la fin de la précédente, ou pendant que le lecteur joue encore ;
- une erreur, dans le calcul d'une partie, dans MidiShare émulé ou dans une minuterie ;
- un message daté avant le précédent ;
- des notes tenues entre deux parties ou après l'arrêt ;
- un tas vivant qui grandit de plus de 10 % et de 2 Mo, entre le premier et le dernier tiers des mesures.

`--retard` retarde chaque minuterie de quelques millisecondes sur sa date ; 0, le défaut, est le cas le plus défavorable. `--panne arret`, `--panne vide` et `--panne notes` rendent la chaîne fautive, pour vérifier l'outil, et `--marge 0` retire la marge de fin de partie : il trouve chaque fois le problème. `npm test` lance 120 parties, puis ces vérifications.

**Résultat du 3 décembre 2026** (50 graines de 200 parties, minuteries sans retard, marge de 50 ms) : 10 000 parties, 448,7 h d'installation (18,7 jours), calculées en 2 min (13 000 fois le temps réel). Aucun problème : aucun arrêt ni trou, aucune partition refusée, aucune erreur, 14 091 619 messages dans l'ordre, 94 notes tenues au plus et aucune entre deux parties. Les parties durent de 70 ms à 600 s. 85 sont vides : sans note, elles durent 70 ms, les 10 ticks de `typeScoreEnd` et la marge (les parties vides du portage durent 0 s) ; il n'y en a jamais deux de suite. Calcul et lancement d'une partie : 1,2 ms en moyenne, 34 ms au plus. Le tas vivant ne grandit pas : 41,1 Mo au minimum sur le premier tiers des mesures, 41,2 Mo sur le dernier. À la fin, la file de MidiShare est vide, et les applications ouvertes sont les trois du début (MidiShare, `clce`, le lecteur).

**Course de fin de partie, et sa marge.** Le lecteur envoie l'événement `typeScoreEnd` à la date de fin de la partition. MidiShare le lui rend au tic suivant : une date déjà atteinte part au tic suivant (`msSorter.c`). Le lecteur ne s'arrête donc qu'une milliseconde après la fin de sa partition, et plus tard encore quand l'horloge est en retard. Avec la `msh-seq-all-duration` restaurée le 2 décembre (la fin de la partition, sans marge), la minuterie de `next-sequence` pouvait expirer avant. Dans ce cas :

1. `SetAllTrackPlayer` refuse la nouvelle partition, puisque le lecteur joue encore (`TPlayer::SetAllTrack`) ;
2. `StartPlayer` relance l'ancienne ;
3. le `typeScoreEnd` en retard l'arrête aussitôt (`TEventReceiver::ReceiveStop` arrête sans condition).

La partie était alors un silence de la durée de la précédente. C'est le comportement du C++ du Player 2.14, reproduit par l'émulation. En temps simulé, une minuterie sans retard perdait la course une partie sur deux. **Dans LispWorks**, la session du 2 décembre 2026 en montre trois sur 68 parties : 211 s, 389 s et 323 s de silence en 3 h, repérables dans `out/animots-session` à deux durées consécutives égales. L'installation de 2013 avait la même course si sa `msh-seq-all-duration`, perdue, n'avait pas de marge.

**Décision du 3 décembre 2026 :** `msh-seq-all-duration` ajoute une marge de 50 ms (`*end-margin*`, `emul/restorations.lisp`). Elle doit dépasser le retard de l'horloge de MidiShare, qui traite le tic de fin : jusqu'à 6 ms mesurés dans LispWorks, 9 ms sous SBCL chargé, 17 ms avec un fil qui sature le ramasse-miettes (« Précision temporelle » du document d'analyse). Chaque partie commence donc 50 ms plus tard, ce qui ne s'entend pas. L'endurance le vérifie dans le cas le plus défavorable, minuteries sans retard ; avec `--marge 0`, elle retrouve une partie sur deux refusée. Le lecteur émulé compte toujours les partitions refusées (`midishare::*refused-scores*`) : le journal d'essai les donne à chaque ligne (`refus`), et son bilan ajoute une ligne « ATTENTION » s'il y en a eu.

### Fichiers

| Fichier | Rôle |
|---|---|
| `charge-animots.lisp` | chargement, commun à LispWorks et SBCL : ordre des fichiers, ISO-8859-1, fins de ligne d'origine (CR ou LF), compilation dans `out/fasl/` sous LispWorks |
| `sbcl-charge.lisp` | chargement et vérification sous SBCL |
| `sbcl-midishare.lisp` | tests unitaires de l'émulation de MidiShare, sous SBCL |
| `sbcl-score.lisp` | tests unitaires de l'émulation de `CLCE.framework` (essai du C reconstitué), sous SBCL |
| `sbcl-player.lisp` | tests de l'émulation de la bibliothèque Player et parties de Gerland jouées par `player1`, sous SBCL |
| `sbcl-coremidi.lisp` | essai réel du pilote CoreMIDI sous SBCL, piloté par `validation/coremidi-essai.js` |
| `lance-gerland.lisp` | lance Gerland dans LispWorks, à la place de l'image de 2013 : CoreMIDI, journal d'essai, `restart-function` |
| `essai-session.lisp` | journal d'essai d'une session (tas, retard de l'horloge, erreurs, partitions refusées, notes tenues) et bilan, pour LispWorks et SBCL |
| `sbcl-session.lisp` | répétition d'une session en temps réel sous SBCL, sortie muette |
| `sbcl-endurance.lisp` | endurance accélérée sous SBCL : des milliers de parties en horloge simulée, minuteries comprises (`make endurance-lisp`) |
| `sbcl-banc.lisp` | calcule les cas du banc de la phase 4 sur l'émulation, pour `validation/compare-emulation.js` |
| `cales/sbcl.lisp` | sous SBCL, ce que LispWorks fournit : `mp` (processus, minuteries) et `capi` (fenêtres sans effet ; une interface devient une classe vide, dont les accesseurs de panneaux rendent NIL) |
| `emul/paquets.lisp` | paquets `MIDISHARE` (exports d'origine) et `ANIMOTS` ; `quit` et `lisp-image-name` de LispWorks |
| `emul/midishare.lisp` | à la place de `0-MidiShare-CFFI.lisp` : noyau MidiShare (section précédente) |
| `emul/coremidi.lisp` | pilote de sortie CoreMIDI, FLI de LispWorks ou `sb-alien` de SBCL (section précédente) |
| `emul/midi-appl-interface.lisp` | à la place de `2-Midi-Appl-Interface.lisp` : texte d'origine, rappels C devenus fonctions Lisp |
| `emul/score.lisp` | à la place de `4-Midi-Score-Interface.lisp` : fonctions `S…` de `CLCE.framework` (section précédente) |
| `emul/player.lisp` | à la place de `0-Player.lisp` : bibliothèque Player (section précédente) |
| `emul/restorations.lisp` | `msh-seq-all-duration` et `msh-seq-duration`, perdues, réécrites (section précédente) |
| `emul/environment.lisp` | journal de session de Gerland dans `out/` au lieu de `/Documents/PAJ/` ; minuterie de la fenêtre du lecteur passée au processus de la fenêtre ; taille du tas |
| `emul/midifile.lisp` | à la place de `0-MidiFile-Interface.lisp` : fichiers MIDI, hors du plan (Gerland n'en lit ni n'en écrit) |
| `clce/` | les fichiers CLCE de 2013 chargés sans modification (ci-dessous) |
| `reference/clce-framework/` | le C de `CLCE.framework`, reconstitué d'après le désassemblage i386 : référence de `emul/score.lisp` (voir son README) |

Les fichiers de `lisp/clce/` sont copiés sans modification. Ils sont en ISO-8859-1 : `.gitattributes` les fait stocker en UTF-8 par git et rendre tels quels dans le dossier de travail, pour que les diffs restent lisibles. Les deux arbres de 2013 en ont des copies identiques, sauf pour `2-Player-Window.lisp` :

| Fichier | Version | Provenance |
|---|---|---|
| 1-Clos-extension.lisp, 2-Case-of.lisp, 3-Tuples.lisp | 2009-2010 | `Tools/2-Libraries/` |
| 2-MidiShare-Extension.lisp, 3-MidiShare-Predicat.lisp | 21 septembre 2010, 18 juin 2009 | `Tools/3-Music/1-MidiShare/` |
| 1-Midi-Actor.lisp, 3-Midi-Appl.lisp, 5-Midi-Score.lisp | 2009, 2009, 11 octobre 2011 | `Tools/3-Music/2-CLCE/` |
| 2-Player-Window.lisp | 26 août 2011 | `CLCE/Tools/3-Music/3-XTD-CLCE/1-MidiFilePlayer/` (celle de `LispMidi-move/` date de 2015) |
| 5-Sessions.lisp | 21 septembre 2010 | `Tools/3-Music/3-XTD-CLCE/` : déclare `*session-mf-player*`, la variable du lecteur |
| 8Player.lisp | 21 septembre 2010 | `LispMidi-move/Tools/4-Prorythme/` |

Prorythme et Gerland sont lus directement dans `source/`, comme pour le portage.

### Ce qui manque dans le code de 2013

Une fois tout chargé, quelques fonctions restent indéfinies. Elles l'étaient déjà en 2013, ou elles venaient de fichiers que Gerland n'utilise pas :

- `msh-seq-all-duration` et `msh-seq-duration`, appelées par Gerland (`play-sequence`, `start-sequence`, `print-sequence`) : perdues, puis restaurées à l'étape 4 (voir « L'émulation de la bibliothèque Player »).
- `%null-ptr-p` (`1MidiShare-Tempi.lisp`) : un nom de MCL, remplacé ailleurs par `nullptrp` en 2001. Les conversions de tempo qui l'appellent ne pouvaient pas fonctionner, et Gerland ne les appelle pas.
- `midi-load`, `midi-save`, `est-nolet?`, `eval-dur-rythme` : fichiers non chargés, inutilisés par Gerland.
- Dans `place-all-note-off` (Gerland), `ctrl-change` reçoit `:val` au lieu de `:value` : la fonction aurait échoué en 2013. Gerland ne l'appelle pas.

## Jouer l'installation vers Kontakt 8

1. **Bus MIDI.** Dans Configuration audio et MIDI (fenêtre Studio MIDI), ouvrir le pilote IAC, cocher « Le gestionnaire est en ligne », et créer deux ports : `Animots A` et `Animots B`.
2. **Kontakt 8 en mode autonome** (pas en greffon, qui ne reçoit que 16 canaux) : charger le multi. Dans Options, onglet MIDI, rubrique Inputs, mettre `Animots A` sur le port A et `Animots B` sur le port B.
3. **Lecteur** : ouvrir **https://grame-cncm.github.io/animots-web/** (GitHub Pages) dans **Chrome ou Edge**. On peut aussi le servir en local :

   ```bash
   npm run serve
   ```

   puis ouvrir `http://localhost:8080/ui/`. Dans les deux cas, accepter l'accès MIDI, puis choisir `Animots A` pour le port A et `Animots B` pour le port B. Le choix est mémorisé.
4. Dans l'onglet **Installation**, **Démarrer** lance la boucle des parties, avec une graine aléatoire ou celle saisie. **Cercle1**, **Cercle2**, **Tutti** et **Alterne** jouent les essais de réglage. **Arrêter** coupe tout.

Sans sortie choisie, la lecture est simulée : rien ne sonne, mais l'écran montre quand même les 16 enceintes. Chacune reste colorée tant qu'une note y est tenue (vert : port A, orange : port B), et clignote à chaque attaque de note. Le clignotement apparaît même quand la note précédente n'est pas finie, comme dans Tutti où les notes s'enchaînent sans silence. Si le système demande de réduire les animations, seul l'anneau coloré apparaît, sans agrandissement. Le journal note chaque partie avec l'état de l'aléa au moment de son calcul. **Exporter la partie en cours** télécharge le `.mid` de ce qui joue.

### Fonctionnement du lecteur

- **Anticipation.** L'ordonnanceur (`output/player.js`) envoie les messages une seconde à l'avance, avec leur heure exacte : le Web MIDI les joue à l'heure, même si le battement prend du retard. Le battement vient d'un Worker, qui résiste mieux au bridage des onglets en arrière-plan qu'un `setInterval` de la page.
- **Enchaînement.** La partie suivante est calculée dès le début de la partie courante, puis placée exactement à sa fin.
- **Arrêt.** L'ordonnanceur envoie un note-off pour chaque note active, puis CC123 et CC120 sur tous les canaux, deux fois : tout de suite, puis après la fenêtre d'anticipation, pour couper aussi les notes déjà programmées.
- **Essais.** Ils remplacent ce qui joue et s'arrêtent à leur fin. En 2013, le bouton remplaçait la partie, mais la minuterie de la partie suivante restait armée.

### Prototype : l'échantillonneur intégré (RustySynth), à la place de Kontakt

La page peut jouer elle-même un SoundFont (`.sf2`), sans MIDI ni Kontakt. Le moteur est RustySynth, compilé en WebAssembly et joué dans un AudioWorklet (`output/rustysynth/`, construit depuis le sous-module `vendor/rustysynth`, branche `wasm` de [sletz/rustysynth](https://github.com/sletz/rustysynth) ; licence MIT de RustySynth dans `output/rustysynth/LICENSE.txt`). Dans le panneau Sortie, cocher **Échantillonneur intégré** et choisir un SoundFont. Le fichier reste dans le cache du navigateur, ce qui permet au démarrage automatique de le retrouver. `ui/?sf2=<adresse>` donne le SoundFont par une adresse sur le même site, et active l'échantillonneur.

**Le sous-module `vendor/rustysynth`** fixe le commit exact d'où vient le module. Il ne sert qu'à le reconstruire : la page et l'exécuteur utilisent les fichiers déjà construits dans `output/rustysynth/`. Le workflow Pages n'a ni Rust ni les sous-modules, et `scripts/build-pages.js` extrait les versions figées par `git archive`, qui n'inclut pas le contenu des sous-modules. Pour reconstruire :

```bash
git submodule update --init      # une fois, après un clonage
make rustysynth                  # Rust et la cible wasm32-unknown-unknown (rustup target add wasm32-unknown-unknown)
```

Construit depuis le commit `066d4f5`, le module est identique à l'octet près au fichier livré. Quand le sous-module est présent, `tests/rustysynth.test.js` vérifie que le worklet et la licence copiés sont ceux du sous-module.

La sortie `output/rustysynth.js` reprend la correspondance du multi Kontakt :

- une instance par enceinte : port p, canal c → instance c, canal MIDI p. Au démarrage, elle choisit sur ce canal la banque de l'instrument : 0 à 15 pour A1 à A16, 16 à 31 pour B1 à B16 ;
- le CC9 de valeur v (groupe P1 à P6) devient le *program change* v − 1 ;
- avec chaque CC9, elle règle l'étendue du pitch-bend du groupe : ±7 demi-tons pour P5 et P6, ±2 ailleurs, comme dans le multi. CLCE calcule toujours le pitch-bend pour 7 demi-tons : en 2013, une hauteur fractionnaire jouée dans P1 à P4 sonnait donc réduite aux 2/7, et la sortie le reproduit ;
- elle applique le gain de sortie noté dans le SoundFont (voir plus bas) ;
- elle ignore le port C.

#### Le SoundFont du multi

ConvertWithMoss convertit le multi `MultiGerland2013-16sorties-levels.nkm` en 32 SF2, un par instrument. Chacun pèse 100 Mo, avec les mêmes échantillons, et son unique preset superpose les groupes : la sélection du groupe par le CC9 est perdue. `scripts/soundfont.js` les fusionne en un seul fichier :

```bash
node scripts/soundfont.js <dossier des ProgXn.sf2> gerland.sf2
```

Le fichier produit garde :

- les échantillons une seule fois (101,6 Mo au lieu de 3 Go) ;
- un instrument SF2 par groupe et par jeu de niveaux (10 jeux distincts pour les 32 instruments) ;
- 192 presets : en banque, l'instrument du multi ; en programme, le groupe. P4, dont tous les échantillons manquent, joue un instrument muet. RustySynth refuse un preset sans zone, et un programme absent ferait jouer un autre groupe.

RustySynth n'applique que 40 % de l'atténuation SF2, et il ne dépasse pas 0 dB de gain. Le script écrit donc 2,5 fois l'atténuation voulue, puis décale toutes les valeurs pour que la plus petite soit nulle. Il note dans le commentaire du fichier le gain à rendre (`animots-gain-db=6.28` pour le multi), et la sortie l'applique au volume général. Une variante d'échantillon de Kontakt ne diffère que par sa boucle (`A_ 14` : 14 trames). Le script la recale par les décalages de boucle de la zone. Le SoundFont n'est pas dans le dépôt : il se fabrique à partir de la conversion.

**Échantillons manquants.** Le multi en référence 753, et 299 sont introuvables sur cette machine. Toute la couche P4 est perdue (Voix et Cecilia2), ainsi que les voix de P5, les sons Rivière et la moitié du Guiro de P1. Les quatre essais jouent des touches perdues de P1 (Cercle1 : 69, Cercle2 : 72, Tutti : 48, Alterne : 7) : ils restent muets tant que ces fichiers n'ont pas été retrouvés.

L'instance n sort sur la voie n de la carte son. Si la carte a moins de 16 voies, les enceintes sont repliées en stéréo, et le journal le signale. Arrêter vide aussi la file du worklet.

Le diagnostic (`animotsDiagnostic`) ajoute deux champs : `echantillonneur` (« en marche », ou l'état du contexte audio) et `niveau`. Le superviseur accepte une page dont l'échantillonneur est en marche, même sans sortie MIDI. Il refuse une page dont l'échantillonneur est suspendu : le navigateur attend alors un geste. En kiosque, il faudra lancer Chrome avec `--autoplay-policy=no-user-gesture-required`, ce qui n'est pas encore fait dans `deploy/web-kiosk.sh`.

**Essayé** dans Chromium, sur une sortie stéréo :

- avec un SF2 de test (14 presets) :
  - le SoundFont est chargé, puis retrouvé dans le cache après un rechargement ;
  - Cercle1 sonne : la crête de sortie atteint 0,084 dès la première note ;
  - Arrêter rend le silence en moins de 200 ms, et rien ne rejoue après la fenêtre d'anticipation ;
- avec le SoundFont du multi (192 presets), graine 2013 :
  - la séquence 1 garde ses 25 s de silence ;
  - la séquence 29 sonne ;
  - la console ne montre aucune erreur.

Les tests (`tests/soundfont.test.js`) font jouer à RustySynth un SoundFont fusionné. Banques et programmes répondent, P4 reste muet, et les écarts de niveau sont rendus à 0,3 dB près, gains positifs compris.

**Pas encore essayé :**

- une carte à 16 voies ;
- l'écoute du résultat, comparée à Kontakt ;
- l'endurance.

#### Sous Node : l'exécuteur headless avec l'échantillonneur

L'exécuteur headless peut jouer par l'échantillonneur intégré au lieu du MIDI. Il n'a alors besoin ni de Chrome, ni de Kontakt, ni des bus IAC, et aucun clic n'est nécessaire pour lancer le son. Il charge le même worklet et le même module WebAssembly que la page, dans [node-web-audio-api](https://github.com/ircam-ismm/node-web-audio-api) (IRCAM, BSD-3). Comme `@julusian/midi`, ce paquet est une dépendance facultative, installée par `npm install` (`output/rustysynth-node.js`).

```bash
npm run headless -- --cartes                                          # sorties audio du système
npm run headless -- --echantillonneur gerland.sf2 --carte "MOTU"      # joue sur la carte dont le nom contient MOTU
npm run headless -- --echantillonneur gerland.sf2 --muet --duree 45   # essai sans son
```

| Option | Effet |
|---|---|
| `--echantillonneur FICHIER.sf2` | joue par l'échantillonneur intégré, avec le SoundFont fabriqué par `scripts/soundfont.js` |
| `--carte NOM` | carte son dont le nom contient NOM (la sortie par défaut du système sinon) |
| `--muet` | aucune sortie audio : le rendu tourne quand même (essais) |
| `--cartes` | affiche les sorties audio et s'arrête |

`--simule` et `--echantillonneur` s'excluent. Le journal indique la carte, puis soit « 16 voies séparées », soit un avertissement quand la carte en a moins et que les enceintes sont repliées en stéréo. Il note aussi la crête de chaque partie, ce qui permet de repérer une partie restée muette. À l'arrêt, il donne le nombre de messages envoyés.

**Essayé** sous Node 22, avec une sortie muette :

```bash
node scripts/headless.js --echantillonneur ../conversion-multi/gerland.sf2 --muet --graine 2013 --duree 45
```

- 32 voies annoncées, donc 16 voies séparées ;
- la séquence 1 reste muette (crête 0,0000), puis la séquence 29 sonne (crête 0,0396) ;
- 248 messages envoyés en 45 s.

Le test `tests/headless.test.js` joue de la même façon un SoundFont fabriqué. Il est sauté si node-web-audio-api manque. node-web-audio-api ne sait pas encore donner `getOutputTimestamp` : l'heure se cale alors sur `currentTime`.

**Pas encore essayé :**

- une vraie carte à 16 voies : cette machine n'a que des sorties stéréo ;
- l'écoute par les haut-parleurs ;
- l'endurance ;
- les pauses du ramasse-miettes : le worklet tourne dans un fil JavaScript. Le module WebAssembly n'alloue rien pendant le rendu, mais le worklet crée de petits tableaux (file des messages, relevés de niveau).

## Exploitation sans navigateur : l'exécuteur headless (phase 6)

L'exécuteur joue l'installation sous Node.js, sans interface. C'est la forme prévue pour une installation qui tourne en continu. Il reprend le noyau, les séquences, `g-parties` et l'ordonnanceur du lecteur web, avec une sortie MIDI native (`@julusian/midi`, CoreMIDI).

```bash
npm install                      # une fois : installe @julusian/midi
npm run headless -- --liste      # sorties MIDI du système
npm run headless                 # crée les ports virtuels « Animots A » et « Animots B » et joue
```

Dans Kontakt 8 en mode autonome (Options, onglet MIDI, rubrique Inputs), relier « Animots A » au port A et « Animots B » au port B. Les ports virtuels évitent les bus IAC. Pour passer quand même par des sorties existantes, il suffit d'indiquer une partie de leur nom : `npm run headless -- --sortie-a "IAC Bus 1" --sortie-b "IAC Bus 2"`.

| Option | Effet |
|---|---|
| `--graine N` | graine de l'aléa (aléatoire par défaut) |
| `--sortie-a NOM`, `--sortie-b NOM` | sortie existante dont le nom contient NOM, au lieu d'un port virtuel |
| `--essai NOM` | joue un essai (`cercle1`, `cercle2`, `tutti`, `alterne`…) puis s'arrête |
| `--duree S` | s'arrête après S secondes |
| `--journal FICHIER` | une ligne par partie : date, numéro, séquence, durée, état de l'aléa |
| `--battement FICHIER` | fichier réécrit toutes les 10 s, surveillé par le chien de garde |
| `--eveille` | empêche la mise en veille tant que l'exécuteur tourne (`caffeinate`) |
| `--simule` | aucune sortie MIDI |

**Précision.** RtMidi envoie chaque message dès qu'on le lui donne. La sortie Node (`output/node-midi.js`) garde donc les messages dans une file datée, qu'elle vide toutes les millisecondes ; le retard mesuré à l'envoi est de 1 ms au plus. Contrairement au Web MIDI, elle peut annuler ce qui est programmé : l'arrêt est immédiat. Ctrl-C ou SIGTERM coupent le son, laissent partir les derniers messages et ferment les ports.

**Essai réel.** Un second processus a écouté les ports virtuels pendant un essai Cercle1. Il a reçu par CoreMIDI les notes, une par seconde, puis les messages d'arrêt sur les deux ports.

### Installation permanente (launchd)

```bash
deploy/install.sh                                         # ports virtuels
deploy/install.sh --sortie-a "IAC Bus 1" --sortie-b "IAC Bus 2"
deploy/install.sh --desinstaller
```

Le script installe deux agents launchd pour l'utilisateur courant :

- **`com.grame.animots`** : l'exécuteur, démarré à l'ouverture de session et relancé s'il s'arrête (`KeepAlive`), avec `--journal`, `--battement` et `--eveille` ;
- **`com.grame.animots-watchdog`** : le chien de garde (`deploy/watchdog.sh`). Chaque minute, il relance l'exécuteur si le battement n'a pas été réécrit depuis 2 minutes. C'est l'équivalent de `restart-animots` en 2013, qui relançait l'application au bout de 30 minutes sans activité.

Journal, battement et sorties sont dans `~/Library/Logs/Animots/`. Les plists contiennent le chemin absolu de `node`, car launchd ne charge pas nvm : il faut relancer `deploy/install.sh` après un changement de version de Node, et refaire `npm install` (le module natif dépend de la version).

Le script a été essayé dans un dossier personnel factice : plists validées par `plutil -lint`, et le chien de garde vérifié sur un battement ancien et sur un battement récent. **Il n'a pas été installé sur la machine.** Reste à faire : le test d'endurance de 72 heures avec Kontakt 8.

### Variante web : la page publiée ouverte au démarrage

Sur une machine connectée au Web, l'installation peut aussi tourner dans Chrome, à partir de la page publiée sur GitHub Pages. L'adresse `ui/?demarrer` lance la boucle des parties toute seule au chargement ; `&graine=N` fixe la graine. Par défaut, le kiosque ouvre la **version figée v1.4** : `https://grame-cncm.github.io/animots-web/v1.4/ui/?demarrer`.

```bash
deploy/web-kiosk.sh --reglage     # une fois : accepter l'accès MIDI, choisir les ports A et B, quitter Chrome
deploy/install-web.sh             # agent launchd : Chrome en kiosque sur la page, à chaque ouverture de session
deploy/install-web.sh --desinstaller
```

Chrome tourne avec un profil dédié (`~/Library/Application Support/Animots/Chrome`), qui garde l'autorisation MIDI et le choix des ports. `caffeinate` empêche la mise en veille. L'agent relance Chrome s'il se ferme. Une autre adresse peut être donnée, par exemple un serveur local : `deploy/install-web.sh "http://localhost:8080/ui/?demarrer"`. Ne pas installer en même temps l'exécuteur Node : les deux joueraient.

**Fiabilité.** Deux risques de cette variante sont maintenant couverts :

- **Réseau : cache hors ligne.** Chaque version publiée a un service worker (`sw.js`, produit par `scripts/build-pages.js`). Dès la première visite, il met en cache les fichiers dont la page a besoin (61 pour v1.4), puis les sert depuis le cache. Ensuite, la page démarre même sans réseau, démarrage automatique compris. Une nouvelle publication remplace le cache d'un bloc ; une page déjà ouverte garde sa version jusqu'au prochain chargement. Vérifié dans Chrome, réseau coupé : rechargement complet et démarrage automatique depuis le cache. Le navigateur intégré à l'application Claude n'accepte pas les service workers.
- **Version : adresse figée.** Chaque étiquette git `vX.Y` est publiée dans son dossier (`/v1.4/`), qui ne change plus. La racine suit `main`. Le workflow `.github/workflows/pages.yml` reconstruit le site à chaque push et à chaque nouvelle étiquette, **seulement si les tests passent**. Pour qu'une étiquette puisse publier, l'environnement `github-pages` du dépôt autorise les étiquettes `v*` en plus de `main` (Settings › Environments ; réglé le 25 novembre 2026). Pour valider une nouvelle version : `git tag -a v1.5 -m "…" && git push origin v1.5`, puis donner la nouvelle adresse au kiosque (`deploy/install-web.sh "https://grame-cncm.github.io/animots-web/v1.5/ui/?demarrer"`) ou au superviseur (`--url`).

Trois risques restent, et pour une installation permanente l'exécuteur Node reste plus sûr :

- **Navigateur.** Une mise à jour de Chrome peut redemander l'autorisation MIDI, afficher un dialogue ou changer le comportement des onglets en arrière-plan.
- **Surveillance.** Une page ne peut pas écrire de fichier de battement : si elle se bloque sans que Chrome se ferme, rien ne la relance.
- **Hébergement.** Une panne de GitHub Pages, ou un changement du dépôt, empêche une *première* visite. Une machine qui a déjà chargé sa version continue depuis le cache, tant que le profil Chrome n'est pas effacé.

Ce n'est pas vérifié : un fonctionnement de plusieurs jours en kiosque. Ont été essayés : le démarrage automatique (`?demarrer`), le cache hors ligne dans Chrome, et l'installateur dans un dossier personnel factice.

### Mode recommandé sur une machine connectée : le superviseur (web, puis headless en secours)

Le superviseur (`scripts/superviseur.js`) essaie la version web et bascule sur l'exécuteur headless si la page ne joue pas.

1. Il lance Chrome en kiosque sur la version figée, avec le profil dédié et un port de débogage local (127.0.0.1).
2. Toutes les 10 secondes, il lit le diagnostic de la page (`window.animotsDiagnostic`) par le protocole DevTools. La page n'envoie rien elle-même : il n'y a pas de requête d'un site public vers le réseau local, que Chrome restreint.
3. La page **joue** si la boucle des parties tourne, si les ports A et B sont reliés à de vraies sorties MIDI et si l'ordonnanceur bat encore.
4. Sinon, au bout d'une minute au démarrage, après trois contrôles en échec ensuite, ou dès que Chrome s'arrête, le superviseur **ferme Chrome**, attend qu'il soit fermé, puis lance l'**exécuteur headless**. Les deux ne jouent jamais ensemble. Il n'y a pas de retour au web pendant la session : le web sera retenté à l'ouverture de session suivante.

#### Installer le superviseur avec les bus IAC

**Pourquoi des bus IAC.** Kontakt écoute des entrées MIDI précises, et les deux modes doivent envoyer au même endroit. La page web (Chrome) ne peut envoyer que vers des sorties qui existent déjà sur la machine. L'exécuteur headless, lui, crée par défaut des ports virtuels (« Animots A », « Animots B ») qui n'existent que tant qu'il tourne. Si chaque mode avait ses sorties, Kontakt n'en écouterait qu'une partie, et une bascule rendrait l'installation muette. Les bus IAC sont des sorties MIDI permanentes de macOS, utilisables par les deux modes : Kontakt les écoute une fois pour toutes.

Les étapes, à faire une seule fois :

1. **Bus IAC.** Dans Configuration audio et MIDI (menu Fenêtre › Afficher le studio MIDI), double-cliquer sur le gestionnaire IAC. Le pilote doit être en ligne, avec deux bus. Sur un macOS en français, ils s'appellent « Gestionnaire IAC Bus 1 » et « Bus 2 ». On peut les renommer « Animots A » et « Animots B » ; il faut alors donner ces noms aux étapes suivantes.
2. **Kontakt 8**, en mode autonome, avec le multi chargé. Dans Options › MIDI › Inputs, mettre le bus 1 sur le **port A** et le bus 2 sur le **port B**.
3. **Réglage de la page**, dans le profil Chrome dédié :

   ```bash
   deploy/web-kiosk.sh --reglage
   ```

   Chrome s'ouvre dans une fenêtre normale. Accepter l'accès MIDI, choisir le bus 1 pour le port A et le bus 2 pour le port B, puis quitter Chrome. Le profil garde l'autorisation et les choix.
4. **Installation du superviseur**, avec les mêmes bus :

   ```bash
   deploy/install-auto.sh --sortie-a "IAC Bus 1" --sortie-b "IAC Bus 2"
   ```

   `--sortie-a` et `--sortie-b` indiquent à l'exécuteur de secours où envoyer en cas de bascule. Une partie du nom suffit : « IAC Bus 1 » trouve « Gestionnaire IAC Bus 1 ».

**Ce que fait l'installation.** Le script écrit deux agents dans `~/Library/LaunchAgents/` et les démarre aussitôt :

- `com.grame.animots-auto` : le superviseur, lancé à chaque ouverture de session et relancé s'il s'arrête ;
- `com.grame.animots-watchdog` : le chien de garde, qui vérifie chaque minute que le superviseur est vivant et le relance sinon.

Le journal (`~/Library/Logs/Animots/session.log`) note chaque décision, par exemple `la page joue (version v1.4…)`, ou `bascule sur l'exécuteur headless : au bout de 60 s, la page ne joue pas : Web MIDI refusé ou indisponible : lecture simulée, muette`. Pour tout retirer : `deploy/install-auto.sh --desinstaller`.

**Ce que l'installation ne fait pas :**

- **Elle ne lance pas Kontakt.** Il faut ajouter Kontakt 8 aux éléments ouverts à la connexion (Réglages Système › Général) et vérifier qu'il **recharge bien le multi** au démarrage, ce qui n'a pas encore été vérifié. Si Kontakt est un peu en retard, la première partie (25 s de silence) laisse le temps, et chaque partie renvoie ses CC9 au début.
- **Elle n'ouvre pas la session.** Les agents démarrent à l'ouverture de la session de l'utilisateur. Pour qu'une machine reparte seule après une coupure de courant, il faut activer l'ouverture de session automatique (Réglages Système › Utilisateurs et groupes) et le redémarrage après une panne de courant (réglages d'énergie).

Ce qui est couvert : pas de réseau à la toute première visite, page plantée ou bloquée, autorisation MIDI perdue après une mise à jour de Chrome (lecture simulée, donc muette), Chrome absent ou qui s'arrête.

Essais réalisés, avec le vrai Chrome sans fenêtre et un profil temporaire :

- page sans MIDI : bascule au bout du délai, avec la bonne raison ;
- page acceptée (`--accepter-simule`) : le superviseur reste sur le web ;
- Chrome tué en cours de route : bascule au contrôle suivant ;
- Chrome absent : bascule immédiate.

Les deux premiers essais et le dernier sont dans `tests/superviseur.test.js`. L'installateur a été essayé dans un dossier personnel factice. **Rien n'est installé sur la machine**, et un fonctionnement de plusieurs jours n'a pas été essayé.

## Robustesse : essais de longue durée

L'installation doit tourner des jours sans intervention. Trois sortes d'essais le vérifient, et l'exécuteur se répare seul dans les cas connus.

### Essais accélérés

| Commande | Ce qu'elle fait | Résultat du 27 novembre 2026 |
|---|---|---|
| `make endurance` | le vrai lecteur joue `GRAINES` × `PARTIES` parties avec une horloge factice (`scripts/endurance.js`) | 10 000 parties, soit 450 h (18,8 jours), en 5 s : aucun arrêt, aucun trou entre parties, 78 parties vides passées, 82 notes actives au plus, tas de 4,7 à 6,3 Mo |
| `make endurance-lisp` | le code Lisp de 2013 joue `GRAINES` × `PARTIES` parties de Gerland sur l'émulation, en horloge simulée, minuteries comprises (`lisp/sbcl-endurance.lisp`) | 3 décembre 2026 : 10 000 parties, 448,7 h, en 2 min : aucun problème, aucune partition refusée, tas vivant stable (41,1 puis 41,2 Mo) ; voir « Endurance accélérée (étape 7) » |
| `make endurance-audio` | la même partition passe par le module RustySynth sous Node, sans carte son, et le son est vérifié (`scripts/endurance-audio.js`) | 12 h de son en 4 min 40 s (154 fois le temps réel) : aucun NaN, aucune saturation (crête 0,123), mémoire du module constante |

Ce que ces essais cherchent :

- `make endurance` : un arrêt de la boucle, un trou entre deux parties, une erreur de calcul inconnue (seule l'anomalie de la séquence 21 est acceptée), des notes qui s'accumulent. Sa version courte tourne dans `npm test`. Avec le lecteur d'avant la correction de la partie vide, il trouve l'arrêt dès la graine 1.
- `make endurance-audio` : des échantillons NaN ou infinis, une mémoire du module qui grandit, la saturation, et les parties muettes malgré des notes.

Sur 12 h, les **séquences 14 et 15 sont restées muettes** à chaque passage. Elles utilisent le multi m5, avec P4 sur le port B, et tous les échantillons de P4 manquent. Elles retrouveront leur son avec les échantillons.

### Essai réel et bilan

```bash
make essai-long                      # 72 h, par l'échantillonneur, son compris
make essai-long DUREE_H=96 SORTIE="--sortie-a 'IAC Bus 1' --sortie-b 'IAC Bus 2'"   # par Kontakt
make rapport                         # bilan du journal out/essai-long.log
```

Pendant l'essai, l'exécuteur écrit toutes les 10 minutes une ligne de mesures : mémoire (RSS et tas), parties calculées, notes actives, retard maximal des messages MIDI. Chaque démarrage indique son rang dans le journal. `make rapport` en tire un bilan et signale :

- une relance ;
- un arrêt inattendu ;
- une alerte « ATTENTION » (partie muette, rendu bloqué, repli en stéréo) ;
- un tas JavaScript en hausse de plus de 10 % par jour (régression sur au moins six heures, hors chargement) ;
- une mémoire résidente (RSS) qui dépasse, après la première heure, son pic du chargement ;
- un retard de plus de 50 ms ;
- un journal resté muet plus de trois périodes de mesures.

La tendance du RSS est affichée sans donner d'alerte. Sous macOS, le système compresse les pages peu utilisées selon les besoins des autres programmes, si bien que le RSS varie sans qu'il y ait de fuite. Lors de l'essai du 28 novembre 2026 (24 h, échantillonneur), il a fait 302 Mo au chargement, 37 Mo au plus bas et 152 Mo à la fin, pendant que le tas restait entre 9 et 18 Mo. Une régression sur le RSS y voyait une hausse de 49 % par jour.

**À faire sur la machine de l'installation**, avec sa carte son : 72 heures pour chaque mode utilisé (page en kiosque avec Kontakt, exécuteur avec Kontakt, exécuteur avec l'échantillonneur), puis `make rapport`.

### Ce qui se répare seul

| Panne | Réaction |
|---|---|
| L'exécuteur s'arrête ou plante | launchd le relance (`KeepAlive`) |
| L'exécuteur se fige (battement de plus de 120 s) | le chien de garde le relance |
| Le rendu audio de l'échantillonneur se fige (plus de relevé de niveaux depuis 15 s) | l'exécuteur le note « ATTENTION » et s'arrête avec le code 1, puis launchd le relance ; dans la page, l'échantillonneur redémarre, et le superviseur voit une page « bloquée » |
| La fermeture de la sortie ne répond pas à l'arrêt (plus de 5 s) | l'exécuteur le note « ATTENTION », sort sans attendre la carte avec le code 1, et launchd le relance |
| Le contexte audio est suspendu (réveil, carte revenue) | il est relancé (toutes les 5 s dans la page) |
| La carte son change (nombre de voies) | dans la page, l'échantillonneur redémarre et route à nouveau ses 16 voies |
| La page ne joue pas | le superviseur bascule sur l'exécuteur headless |
| Le réseau tombe | la page est servie par le service worker, depuis son cache |
| Une partie dure 0 s | le lecteur la passe et enchaîne |

### Pannes à provoquer pendant l'essai réel

Chacune doit se voir dans le journal, puis se réparer seule :

1. tuer l'exécuteur (`kill`, puis `kill -9`) : relance par launchd ;
2. le figer (`kill -STOP`, puis attendre plus de 120 s) : relance par le chien de garde ;
3. débrancher puis rebrancher la carte son, et l'interface MIDI ;
4. mettre la machine en veille, puis la réveiller ;
5. couper le réseau (version web) ;
6. redémarrer la machine : ouverture de session automatique, puis launchd ;
7. couper l'alimentation, si la machine sait redémarrer seule après une coupure (Réglages › Énergie).

### Réglages de macOS pour une installation permanente

- **Ouverture de session automatique** pour le compte de l'installation (Réglages › Utilisateurs et groupes), et redémarrage automatique après une coupure de courant.
- **Veille** : la mise en veille de l'ordinateur désactivée, et `--eveille` (`caffeinate`) pour l'exécuteur. Sur un portable, `caffeinate` n'empêche pas la veille quand on ferme le couvercle sur batterie. Le 27 novembre 2026, deux essais se sont arrêtés ainsi. La surveillance du rendu s'est déclenchée pendant un bref réveil, au cours duquel macOS fait tourner les programmes sans la carte son. La fermeture du contexte audio a ensuite attendu le réveil complet, 6 h puis 8 h plus tard. Pour un essai sur un portable, il faut laisser le couvercle ouvert, ou brancher le secteur et un écran externe.
- **Mises à jour** : les mises à jour automatiques de macOS désactivées ou planifiées hors des heures d'ouverture. Pour Chrome en kiosque, prévoir de vérifier la page après chaque mise à jour (autorisation MIDI, autoplay).
- **Notifications** : désactivées (mode Ne pas déranger permanent), pour qu'aucune fenêtre ne passe devant le kiosque.
- **Cache du SoundFont dans la page** : le navigateur peut refuser de le garder de façon persistante (`navigator.storage.persist`), et le journal le signale. L'adresse `?sf2=…` le recharge alors au démarrage.

## Banc d'essai des séquences : l'onglet Séquences

La page du lecteur a deux onglets : **Installation**, ouvert par défaut, et **Séquences**, qui sert à essayer chaque séquence seule, sans attendre que l'installation la tire au sort. L'adresse `ui/#sequences` ouvre directement le second.

- **Choix.** Une grille des 36 séquences ; quand l'onglet est ouvert, les flèches gauche et droite passent à la voisine. L'onglet donne le commentaire d'origine de la séquence, les bornes de sa fin dans `g-parties`, son poids sur les 56 parties d'un cycle (0 pour les séquences 17 et 22, retirées) et ses lignes dans le source.
- **Calcul.** Graine (2013 par défaut, boutons −, + et Hasard) et fin en noires (tirée si le champ est vide). Le calcul est celui de `npm run export:mid` (`piece/gerland/banc.js`) : ce n'est donc pas la partie que l'installation jouerait avec la même graine, où le tirage de la séquence passe avant. Il ne touche ni à l'aléa ni aux flux partagés de l'installation, et peut donc se faire pendant qu'elle joue. L'onglet affiche la durée, le nombre de notes, la polyphonie maximale, le multi (valeurs de CC9 envoyées sur A et B, avec un signal si le commentaire d'origine annonce un autre multi), les hauteurs extrêmes et le temps de calcul. Une erreur de calcul, une anomalie (connue ou non) ou une partition vide sont signalées.
- **Partition.** Une ligne par enceinte et par port (A1 à A16, B1 à B16, et C1 à C16 pour l'anomalie de la séquence 21), le temps de gauche à droite, l'opacité suivant la vélocité. Un clic choisit le point d'où jouer.
- **Lecture.** Par le lecteur de la page et vers les sorties de l'onglet Installation, comme un essai : Jouer n'est possible que si rien ne joue, et pendant la lecture Démarrer est grisé. L'état affiche « Séquence N en cours », et les enceintes de l'onglet Installation s'allument. Jouer depuis un point donné envoie d'abord les CC9 du multi, puis les notes attaquées après ce point. Le curseur avance sur la partition et les canaux qui sonnent s'allument.
- **Échantillons.** Quand l'échantillonneur intégré est en marche, l'onglet dit combien de notes de la partition ont un échantillon dans le SoundFont chargé et, pour les autres, sur quel port, dans quel groupe et sur quelles touches (`output/soundfont-touches.js` lit les zones du SF2, `couverture` dans `piece/gerland/banc.js` suit les CC9 de chaque canal, avec la correspondance de la sortie RustySynth). Sur la partition, une note sans échantillon est dessinée en contour. Une séquence entièrement muette est signalée. Avec le SoundFont du multi, il manque des échantillons (voir « Échantillons manquants »), et une séquence peut sembler ne plus jouer : la 19 avec la graine 2013 n'a d'échantillon que pour 112 notes sur 677, toutes sur une seule touche à vélocité 25, la première à 24 s.
- **Banc complet.** Les 36 séquences sur N graines (20 par défaut, en un peu plus d'une seconde) : durées, notes, polyphonie, multi, temps de calcul maximal, part des notes qui ont un échantillon (si l'échantillonneur est en marche), erreurs, anomalies et parties vides. Une ligne du tableau ouvre la séquence, avec la graine du premier problème.
- **Adresse.** `ui/#sequences&seq=N&graine=G&fin=F&depuis=S` rouvre l'onglet sur le même calcul (bouton « Copier le lien »). `?demarrer` ouvre toujours l'onglet Installation.
- **Export.** Le bouton Exporter télécharge le `.mid` de la partition calculée, identique à celui de `npm run export:mid`.
- **Journal.** Le journal, sous les onglets, est commun aux deux.

Rien n'est calculé avant la première ouverture de l'onglet : une machine d'installation qui reste sur l'onglet Installation ne fait aucun calcul de plus. La lecture des zones du SoundFont (24 ms pour le multi) ne peut pas empêcher l'échantillonneur de démarrer : une erreur est seulement notée au journal.

**Part des notes qui ont un échantillon dans le SoundFont du multi** (graines 1 à 20, en %) :

| Séquences | Part |
|---|---|
| 2, 3, 5, 11, 26, 27, 29, 30, 31, 32 | 85 à 100 |
| 7, 9, 20, 33, 34, 36 | 58 à 100 |
| 4, 6, 8 | 56 à 74 |
| 10, 12, 21, 22, 24 | 31 à 51 |
| 13, 16, 18, 19, 23, 25, 28, 35 | 6 à 63, le plus souvent moins de 20 |
| 14, 15, 17 | 0 : muettes (P4 sur le port B ; pour la 14, aussi les touches 126 et 127 de P2 sur le port A) |

Vérifié dans le navigateur intégré à l'application Claude, en lecture simulée : passage d'un onglet à l'autre et ouverture par l'adresse, partition de la séquence 21 sur trois ports, lecture depuis un point choisi, boutons des deux onglets pendant une séquence et pendant l'installation, calcul pendant l'installation sans l'interrompre, banc complet de 36 × 20 calculs sans erreur, écran de 375 px. Pas encore essayé vers Kontakt ni par l'échantillonneur.

## Exporter une séquence en fichier MIDI

```bash
npm run export:mid -- 3 2013
```

Les arguments sont le numéro de la séquence (1 à 36) ou le nom d'un essai (`cercle1`, `cercle2`, `tutti`, `alterne`, `essai`, `essai1bis`), la graine de l'aléa (2013 par défaut) et, en option, la durée en noires. Sans durée, elle est tirée comme dans `g-parties`. Le fichier `out/sequence-3-2013.mid` est au format 1, avec une piste par port (A et B, méta-événement « MIDI port ») à 5 040 ticks par noire. Le script affiche un résumé : durée, notes par canal, plage des hauteurs.


## Régénérer les séquences

Les séquences JavaScript sont **générées** depuis le source Lisp d'origine, copié sans modification dans `source/Gerland2013-4.lsp` :

```bash
npm run transpile            # réécrit piece/gerland/sequences/
npm run transpile -- --check # vérifie seulement qu'ils sont à jour
```

On ne modifie pas les fichiers générés à la main : on corrige le transpileur (`transpiler/`), puis on régénère. `tests/transpile.test.js` échoue si un fichier généré n'est plus à jour. Le transpileur refuse, en citant la ligne du source, toute forme, tout symbole ou tout littéral qu'il ne connaît pas.

Trois vérifications portent sur la traduction elle-même :

- Les séquences 2 et 3 générées produisent exactement la même partition, graine par graine, que leur traduction manuelle (`tests/oracle-sequences.js`), écrite indépendamment en phase 2.
- Chaque séquence a autant de `prorythme` et de `n-prorythme` que dans le Lisp.
- Chaque séquence tourne sur 50 graines sans erreur et envoie le CC9 du multi indiqué dans le source.

## Organisation

```text
AGENTS.md                 consignes pour les agents de programmation
Makefile                  raccourcis : make help, web, web-auto, echantillonneur, muet, rustysynth
core/                     noyau sans DOM : navigateur et Node
  lisp.js                 sémantique Common Lisp : round au pair, mod, elt, NIL, opérateurs variadiques
  random.js               aléa reproductible : random(n), seed, état mémorisable
  generators.js           générateurs temporels (portage complet de 1-TimeGenerators.lisp)
  paj.js                  sel-al de la bibliothèque, flux partagés share-gen / use-gen / free-gen
  rhythm.js               rythmes symboliques, n-olets, liaisons, ticks à 5 040 par noire, concat...
  score.js                partition : événements datés, curseur (p-abs, p-rel), écriture des notes (NOTES), messages MIDI triés
  prorythme.js            prorythme, gnotes, n-prorythme, n-gnotes, place-tempo
  index.js                réexporte tout le noyau
piece/gerland/
  tools.js                outils définis dans Gerland2013-4.lsp (xconcat, sel-al corrigé, traj, groupe, place-prog...)
  config.js               multis, zones, trajectoires, liste pondérée et durées des parties
  parties.js              g-parties : silence de 25 s et séquence tirée au sort, en alternance ; calcul-partie
  banc.js                 banc d'essai : une séquence seule (comme export:mid), résumé de la partition, extrait
  sequences/              GÉNÉRÉ : s01.js à s36.js, essais.js, index.js (tables SEQUENCES, ESSAIS et INFOS)
source/
  Gerland2013-4.lsp       source Lisp d'origine (ISO-8859-1, fins de ligne CR), non modifié
  clce/                   sources CLCE de 2013 utilisées par Gerland, non modifiées
lisp/
  charge-animots.lisp     charge le code Lisp de 2013 sur l'émulation de MidiShare (LispWorks, SBCL)
  sbcl-charge.lisp        chargement et vérification sous SBCL (lancé par npm test)
  sbcl-midishare.lisp     tests unitaires de l'émulation de MidiShare (lancés par npm test)
  sbcl-score.lisp         tests unitaires de l'émulation de CLCE.framework (lancés par npm test)
  sbcl-player.lisp        tests de l'émulation du Player, parties jouées par player1 (lancés par npm test)
  sbcl-coremidi.lisp      essai réel du pilote CoreMIDI, écouté par validation/coremidi-essai.js
  lance-gerland.lisp      lance Gerland dans LispWorks (CoreMIDI, journal d'essai, restart-function)
  essai-session.lisp      journal d'essai d'une session et bilan (LispWorks, SBCL)
  sbcl-session.lisp       répétition d'une session en temps réel sous SBCL, sortie muette
  sbcl-endurance.lisp     endurance accélérée sous SBCL, en horloge simulée (make endurance-lisp)
  sbcl-banc.lisp          cas du banc de la phase 4 calculés sur l'émulation
  emul/                   émulation de MidiShare, de CLCE.framework et de la bibliothèque Player
  cales/sbcl.lisp         sous SBCL, les paquets mp et capi de LispWorks
  clce/                   fichiers CLCE de 2013 chargés sans modification
  reference/clce-framework/  C de CLCE.framework reconstitué d'après son binaire (référence)
validation/
  compare.js              phase 4 : compare Lisp (SBCL) et JavaScript note à note (npm run check:lisp)
  compare-emulation.js    compare le banc de la phase 4 et le Lisp d'origine sur l'émulation (lisp/)
  lisp/harness.lisp       banc SBCL : charge CLCE et Gerland d'origine, bouchons MidiShare, aléa commun
transpiler/
  reader.js               lecteur Lisp qui garde commentaires et numéros de ligne
  emit.js                 traduction des séquences et des essais en JavaScript
  generate.js             production des fichiers de piece/gerland/sequences/
output/
  node-midi.js            sortie MIDI Node : file datée, ports virtuels ou sorties existantes (RtMidi)
  player.js               ordonnanceur : anticipation, enchaînement des parties, notes actives, arrêt
  webmidi.js              sortie Web MIDI (ports A et B reliés à des sorties du système)
  simulated.js            sortie simulée (aucun son, sert à l'affichage et aux essais)
  rustysynth.js           sortie vers l'échantillonneur intégré (prototype)
  rustysynth-node.js      échantillonneur intégré sous Node (node-web-audio-api), pour l'exécuteur headless
  soundfont-touches.js    touches et vélocités qui ont un échantillon dans un SF2 (onglet Séquences)
  rustysynth/             worklet, module WebAssembly et licence MIT de RustySynth (copiés par make rustysynth, ne pas modifier ici)
  ticker.js, ticker-worker.js  battement de l'ordonnanceur (Worker, ou setInterval en repli)
  smf.js                  export en fichier MIDI standard, et relecture pour vérification
ui/
  index.html, app.js, style.css  page du lecteur (remplace la fenêtre CAPI « Animots ») : onglets Installation et Séquences
  banc.js, banc.css       onglet Séquences : banc d'essai de chaque séquence
scripts/
  export-mid.js           calcule une séquence ou un essai et l'exporte en .mid
  transpile.js            régénère les séquences depuis source/ (--check : vérifie seulement)
  serve.js                serveur local de la page (127.0.0.1, port 8080 par défaut ; un dossier en option)
  build-pages.js          construit le site Pages : main à la racine, chaque étiquette vX.Y figée, service workers
  soundfont.js            fusionne les 32 SF2 de ConvertWithMoss en un SoundFont pour l'échantillonneur intégré (prototype)
  rustysynth-copie.js     recopie le worklet du sous-module vendor/rustysynth dans output/rustysynth/ (make rustysynth)
  endurance.js            vieillissement accéléré : des milliers de parties à travers le lecteur (make endurance)
  endurance-audio.js      endurance audio accélérée par RustySynth, sans carte son (make endurance-audio)
  rapport.js              bilan du journal d'un long essai : relances, mémoire, retard, alertes (make rapport)
  headless.js             exécuteur sans navigateur (npm run headless)
  superviseur.js          essaie la page web dans Chrome, bascule sur l'exécuteur si elle ne joue pas
deploy/
  install.sh              installe ou retire les agents launchd (exécuteur et chien de garde)
  watchdog.sh             relance l'exécuteur si son battement s'arrête
  install-web.sh          variante : agent launchd qui ouvre la page dans Chrome en kiosque
  web-kiosk.sh            lance Chrome (profil dédié, kiosque, caffeinate) ; --reglage pour le premier réglage
  install-auto.sh         mode recommandé : agent launchd du superviseur (web, puis headless en secours)
.github/workflows/
  pages.yml               tests, puis publication du site sur GitHub Pages (push sur main, étiquette v*)
vendor/
  rustysynth/             sous-module : RustySynth (branche wasm de sletz/rustysynth), source du module WebAssembly
tests/                    tests node:test, dont un test qui impose la documentation du code
  oracle-sequences.js     séquences 2 et 3 traduites à la main, référence du transpileur
out/                      fichiers .mid produits (peut être effacé)
```

## Conventions

**Générateurs.** Un générateur CLCE `#'(lambda (stime ctime etime reverse) ...)` devient une fonction `(ctx) => valeur`, avec `ctx = { stime, ctime, etime, reverse }`. Toute valeur qui n'est pas une fonction, passée en argument, devient un générateur constant : `h([90, 80, 70])` s'écrit comme `(h °(90 80 70))`. Une fonction passée comme valeur (`°+`) s'enveloppe dans `G(...)`.

**Fidélité.** Le comportement de référence est celui du code Lisp exécuté, pas celui de ses commentaires. Les arguments sont évalués dans l'ordre du Lisp, car les générateurs à état (`rep`, `s`, `hs`, `alt`, `mem`, `use-gen`) en dépendent. Quand une docstring indique un ordre d'évaluation, un test le vérifie. Arrondis, modulos et erreurs d'indice suivent Common Lisp (`core/lisp.js`).

**Durées.** Les durées sont en noires, en flottants. Elles ne passent en ticks entiers (5 040 par noire, la valeur `noi` de CLCE) que par `ticks()`, qui absorbe l'erreur d'arrondi : `ticks(1/3)` vaut 1680, comme en Lisp.

**Processus.** `prorythme` et `nProrythme` écrivent dans la partition qu'on leur passe ; pendant leur exécution, c'est la partition active (`*out*` en Lisp) où écrivent `gnotes` et `nGnotes`. L'ordre et le nombre d'évaluations par élément sont ceux de `evenement` et `n-evenement`. En particulier, `laccord` est évalué deux fois dans `gnotes`, et les silences évaluent eux aussi la hauteur et la vélocité. La docstring de `core/prorythme.js` en donne le tableau, et `tests/prorythme.test.js` le vérifie avec des générateurs espions.

**Hasard.** `seed(n)` rend tout déterministe. Les tirages ne reproduisent pas ceux de LispWorks, ce qui est impossible ; seule la loi de probabilité est la même.

**Documentation.** Chaque fichier commence par un bloc `@file`. Chaque symbole exporté a un bloc JSDoc qui donne l'équivalent Lisp, les paramètres, la valeur rendue et, quand le Lisp en donne un, un exemple. `tests/documentation.test.js` fait échouer la suite si un export n'est pas documenté.

## Anomalies du source Lisp

Le portage reproduit le comportement de 2013, y compris ces anomalies probables. Les corriger ou non est une décision de restauration ; voir le document d'analyse, section 9.

| Séquence | Ce que fait le Lisp | Intention probable |
|---|---|---|
| 4 (ligne 1135) | Un accent grave devant `(share-gen n1 …)` empêche son exécution ; la zone 3 relit le générateur de la zone 2, identique : pas d'effet audible | `share-gen` normal |
| 5 | Les phrases des « zones 2 et 3 » utilisent `*zone1*` et des bornes fixes `°0 °96` au lieu de `deb2 fin2` | zones 2 et 3, toute la séquence |
| 6 | La seconde alternative du `sel` des castagnettes des zones 2 et 3 utilise `*zone1*` | zones 2 et 3 |
| 11 | « Triangles graves multicanal répétés par zone » : `(sel … (h *zone1*) (h *zone2*) (h *zone2*))`, la zone 3 n'est jamais choisie | `*zone3*` en dernier |
| 20 (ligne 3203) | `(sel (rnd °0 °3) …)` reçoit en arguments deux trajectoires complètes (ports A et B) : une fonction évalue tous ses arguments, donc **les deux** jouent | tirer l'une des deux |
| 21 | Un `laccord` jusqu'à +14 sur des canaux du port B donne des super-canaux de 32 à 45, donc le port C, sans instrument dans le multi de 2013 : ces notes étaient muettes | rester sur le port B |

## Ce qui n'est pas porté

- Dans `2GenerateursPAJ.lisp` : gauss, triangle, gmode, passe, passep et les autres générateurs que Gerland n'appelle pas.
- Dans `7Rythmes.lisp` : `fusion` et `nfusion`.
- La sortie partition Finale/ENIGMA, et les paramètres de `gnotes` et `n-gnotes` autres que `stac`, `proba`, `laccord` et `lecar` : `sil`, trilles, appoggiatures, glissandi, arpèges, transpositions, contrôleurs, accelerando, `pgchange`. Gerland ne les utilise pas ; les fournir provoque une erreur explicite. Les hauteurs fractionnaires, elles, sont gérées par pitch-bend.

## Écarts connus avec le Lisp

- **Rationnels et flottants.** Le Lisp calcule en rationnels exacts, le portage en flottants doubles. Les durées restent exactes au tick près grâce à `ticks()`, comme la phase 4 l'a vérifié. Seule exception : les décimales de la séquence 29, qui sont des flottants simple précision en Lisp et donnent jusqu'à 3,6 ms d'écart.
- **Liste nue dans un rythme.** Une liste qui ne suit pas un symbole de n-olet (`((1 2) 3)`) provoque une erreur ici. En Lisp, elle passait sans erreur mais donnait une durée incohérente.
- **Pitch-bend.** CLCE envoie un pitch-bend avant chaque note. Le port ne garde que ceux qui changent la valeur du canal, dans l'ordre du temps, ce qui a le même effet. Une note de vélocité 0 n'envoie pas le sien.
- **Durée d'une partie.** C'est la fin de la dernière note (`score.end`), notes muettes comprises. Les notes en « long staccato » (`stac` de 3 à 8) peuvent résonner au-delà de la fin tirée, comme dans le Lisp. Le `msh-seq-all-duration` d'origine, qui fixait l'enchaînement, n'est pas dans les sources disponibles. L'émulation Lisp le restaure par la fin de la partition du lecteur plus une marge de 50 ms, soit 60 à 80 ms de plus que `score.end` par partie. Reprendre cet écart dans le portage serait une décision de restauration, qui n'est pas prise.
- **Lecteur MidiShare de 2013 non émulé (décision du 25 novembre 2026).** Avant de jouer, `player` (`8Player.lisp`) ramenait les dates de 5 040 à 504 ticks par noire, avec un arrondi qui atteint 1 ms, et raccourcissait chaque note de 2 ticks à 504 par noire, soit environ 4 ms. Le portage joue la partition à 5 040 ticks par noire, avec la durée `floor(dur × stac) − 1` de CLCE. L'écart est inaudible. La phase 4 compare la partition écrite dans `*out*`, pas ce que le lecteur en jouait.
- **Notes de plus de 65 535 ticks (séquence 12), constat du 2 décembre 2026.** Le champ `dur` d'une note MidiShare a 16 bits. La séquence 12 écrit des notes de 80 639 et 120 959 ticks, soit 16 et 24 noires, réduites modulo 65 536 à 15 103 et 55 423 ticks dans `*out*`. `player` relisait ces durées par `midi-get-field`, sans signe. En 2013, ces notes jouaient donc 3 et 11 noires environ. Le portage et le banc de la phase 4 les jouent en entier. L'émulation (`lisp/`) reproduit la troncature. La reproduire dans le portage serait une décision de restauration, qui n'est pas prise. Sur 20 graines, cela concerne 407 notes.
- **`seq` en temps renversé.** À `ctime = etime`, `seq` rend NIL au lieu de l'erreur de `nth -1` du Lisp.
