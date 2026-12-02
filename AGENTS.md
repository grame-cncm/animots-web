# Consignes pour les agents

Ce fichier s'adresse aux agents de programmation (Claude Code, Codex…) qui travaillent dans ce dépôt. Le [README](README.md) reste la référence pour le projet lui-même : ce qu'il fait, son état, son organisation et ses conventions. Ici ne figurent que les règles de travail et les pièges déjà rencontrés.

## Le projet en deux phrases

animots-web porte en JavaScript **Animots**, l'installation sonore du Parc de Gerland (2013) : le langage CLCE/Prorythme et les 36 séquences de `source/Gerland2013-4.lsp`. Le résultat joue vers Kontakt 8 par MIDI (page web ou exécuteur Node), ou par un échantillonneur intégré, RustySynth en WebAssembly, encore à l'état de prototype.

L'analyse et le plan complets sont hors du dépôt : `../Animots-Gerland-JS-analyse-et-plan.md`.

## Commandes

| Commande | Usage |
|---|---|
| `npm test` | toute la suite (Node 20 ou plus). Elle doit passer avant chaque commit. |
| `make help` | liste des raccourcis : `web`, `web-auto`, `echantillonneur`, `muet`, `rustysynth` |
| `make web`, puis `/ui/?sansmidi#sequences` | onglet Séquences : chaque séquence seule (partition, lecture simulée, banc des 36 séquences) |
| `npm run transpile` | régénère les séquences depuis `source/` ; `--check` vérifie seulement |
| `npm run check:lisp` | compare au Lisp d'origine exécuté dans SBCL (sauté sans SBCL) |
| `sbcl --script lisp/sbcl-charge.lisp` | charge le code Lisp de 2013 sur l'émulation de MidiShare (`lisp/`) et vérifie le résultat ; dans LispWorks, charger `lisp/charge-animots.lisp` depuis l'IDE |
| `sbcl --script lisp/sbcl-midishare.lisp` | tests unitaires de l'émulation de MidiShare (`lisp/emul/midishare.lisp`) |
| `node validation/coremidi-essai.js [--cibles "IAC Bus 1,IAC Bus 2"] [--avance 30] [--charge]` | essai réel du pilote CoreMIDI (`lisp/emul/coremidi.lisp`) sous SBCL : messages muets reçus par un moniteur, retards mesurés |
| `sbcl --script lisp/sbcl-player.lisp` | tests de l'émulation de la bibliothèque Player (`lisp/emul/player.lisp`), puis 16 parties de Gerland jouées par `player1`, en horloge simulée |
| `sbcl --script lisp/sbcl-score.lisp` | tests unitaires de l'émulation de CLCE.framework (`lisp/emul/score.lisp`), repris de l'essai du C reconstitué |
| `sbcl --script lisp/sbcl-session.lisp [--minutes 60]` | répète une session de Gerland en temps réel sous SBCL, sortie muette ; journal d'essai dans `out/`, code de sortie 1 sur une ligne « ATTENTION ». Dans LispWorks, charger `lisp/lance-gerland.lisp` (CoreMIDI : l'utilisateur seul le lance) |
| `make endurance-lisp` (`sbcl --script lisp/sbcl-endurance.lisp [--graines 50] [--parties 200] [--retard 0] [--marge 50]`) | endurance accélérée du code Lisp de 2013 sous SBCL : 10 000 parties de Gerland (450 h) en horloge simulée, minuteries de MP comprises, en 2 min ; code de sortie 1 sur une ligne « ATTENTION » |
| `node validation/compare-emulation.js --seeds 20` | compare `*out*` calculé sur l'émulation (`lisp/`) au banc de la phase 4 (860 cas, 10 s) |
| `node scripts/headless.js --simule --graine 2013 --duree 60` | joue l'installation sans MIDI ni son |
| `node scripts/build-pages.js <dossier>` | construit le site GitHub Pages en local (toutes les versions figées) |
| `make endurance` | vieillissement accéléré : 10 000 parties (450 h) à travers le lecteur, en quelques secondes |
| `make endurance-audio HEURES=…` | endurance audio accélérée par RustySynth, sans carte son (environ 150 fois le temps réel) |
| `make rapport JOURNAL=…` | bilan du journal d'un long essai de l'exécuteur |

## Règles

1. **Langue.** La documentation, les commentaires, les messages du journal, les commits et les échanges sont en français. Les identifiants du code suivent l'existant. Exception : dans l'émulation Lisp (`lisp/emul/`), les commentaires, les docstrings et les identifiants sont en anglais, à la demande de l'utilisateur (2 décembre 2026) ; les messages écrits au journal pendant l'exécution y restent en français.
2. **Fidélité au Lisp.** La référence est le comportement du code Lisp exécuté, pas ses commentaires. Les anomalies du source sont reproduites (README, « Anomalies du source Lisp ») : les corriger est une décision de restauration, à demander, jamais à prendre seul.
3. **Fichiers générés.** `piece/gerland/sequences/` est produit par le transpileur. On ne le modifie jamais à la main : on corrige `transpiler/`, puis on lance `npm run transpile`. `tests/transpile.test.js` vérifie que ces fichiers sont à jour.
4. **Documentation imposée.** Chaque fichier `.js` commence par un bloc `@file`. Chaque export a un bloc JSDoc, avec des `@param` quand il prend des paramètres. `tests/documentation.test.js` fait échouer la suite sinon.
5. **Tests.** Toute la suite doit passer avant de valider un commit. Il faut vérifier la ligne `# fail 0` elle-même : une chaîne `npm test | grep … && git commit` valide même quand un test échoue. Une correction de bogue s'accompagne d'un test qui échoue sans elle.
6. **Fichiers copiés de RustySynth.** `output/rustysynth/` (le `.wasm`, le worklet et `LICENSE.txt`) est une copie construite depuis le sous-module `vendor/rustysynth` (branche `wasm` de `sletz/rustysynth`). On ne la modifie jamais ici : on modifie le sous-module, puis on lance `make rustysynth`. Les copies restent dans le dépôt, parce que le workflow Pages n'a ni Rust ni les sous-modules.
7. **Ne rien publier sans accord.** Pas de `git push`, pas d'étiquette poussée, pas de publication sans que l'utilisateur l'ait demandé explicitement. Une version figée (`vX.Y`) suit la procédure du README : les adresses par défaut du superviseur et de `deploy/` pointent vers elle, et le README la liste.
8. **Pas de son sans accord.** Ne pas faire sortir de son des haut-parleurs de la machine. Pour essayer : `--simule`, `--muet`, `make muet`, ou une sortie muette (`sinkId: { type: 'none' }`).
9. **SoundFont et échantillons hors du dépôt.** `gerland.sf2` (100 Mo) et les échantillons du multi Kontakt n'entrent pas dans le dépôt, qui est public : leurs droits de diffusion ne sont pas établis. On les désigne par un chemin (`SF2=…`, `?sf2=…`), et `out/` (ignoré par git) sert aux liens temporaires.
10. **La page fonctionne hors ligne.** Rien n'est chargé depuis le réseau (ni police, ni bibliothèque). Un fichier ajouté sous `ui/`, `core/`, `output/` ou `piece/` est mis en cache par le service worker. Les fichiers propres à Node vont dans `NOT_CACHED` (`scripts/build-pages.js`). Les identifiants de `ui/index.html` sont utilisés par `ui/app.js` et par le superviseur (`window.animotsDiagnostic`). Ceux de l'onglet Séquences le sont par `ui/banc.js` (préfixe `b-`) ; `tests/banc.test.js` vérifie qu'ils existent tous et qu'aucun n'est en double.
11. **Git.** On ne valide que ses propres fichiers, nommés un par un, quand d'autres sessions peuvent travailler dans le même dossier. Les messages de commit expliquent le pourquoi, en français.
12. **Historique linéaire sur `main`.** `main` n'a aucun commit de fusion (voir la section suivante).
13. **Durée.** L'installation doit tourner des jours. Toute modification du lecteur, des séquences, de la sortie RustySynth ou de l'exécuteur se vérifie aussi par `make endurance`, et par `make endurance-audio` pour l'échantillonneur. Un nouveau mode de panne s'accompagne d'une détection (journal « ATTENTION », code de sortie 1 pour une relance par launchd) et d'un signal dans `scripts/rapport.js` (README, « Robustesse »).

## Historique de `main` : linéaire

`main` suit un historique linéaire : une seule suite de commits, sans aucun commit de fusion. Pour y intégrer le travail d'une branche :

```bash
git switch ma-branche
git rebase main                # rejoue les commits de la branche à la suite de main
npm test                       # la suite doit passer (# fail 0)
git switch main
git merge --ff-only ma-branche # avance rapide : refuse de créer un commit de fusion
```

- Pour un commit isolé, `git cherry-pick <commit>` convient aussi. Un commit déjà repris de cette façon est écarté de lui-même par un `git rebase` ultérieur (« patch contents already upstream »).
- **Ne jamais réécrire ce qui est déjà poussé.** Un rebase ne touche que des commits locaux, absents de `origin/main`. Une branche partagée qu'il faudrait rebaser est une décision de l'utilisateur.
- Avant de pousser, `git log --merges origin/main..main` ne doit rien afficher.
- Le refus des fusions peut être rendu automatique, dans un clone par `git config merge.ff only`, et sur GitHub par la règle « Require linear history » de la protection de `main`. Ces deux réglages reviennent à l'utilisateur.
- Une étiquette (`vX.Y`) désigne un commit de `main`. Un rebase ultérieur doit le laisser ancêtre de `main` : `git merge-base --is-ancestor vX.Y main` le vérifie.

Le 27 novembre 2026, la branche `rustysynth` avait d'abord été fusionnée dans `main` par un commit de fusion, alors que rien n'était encore poussé. `main` a été linéarisée par `git rebase`, avec le même arbre de fichiers à l'arrivée, puis poussée. Les branches devenues inutiles (`rustysynth` et la sauvegarde de l'ancien état) ont été supprimées.

## Pièges déjà rencontrés

- **Parties vides.** La séquence 1 tirée par `g-parties` peut durer 0 s, comme en Lisp : le second tirage de sa fin aléatoire dépasse parfois le premier. Le lecteur (`output/player.js`) doit enchaîner sans s'arrêter. C'est testé avec la graine 7.
- **Mémoire WebAssembly.** Un appel qui alloue (`rs_sf2_buffer`, `rs_init`…) peut agrandir la mémoire et détacher l'ancien `memory.buffer` : il faut relire `memory.buffer` **après** l'appel.
- **RustySynth** n'applique que 40 % de l'atténuation SF2, plafonne le gain d'une note à 0 dB, ignore les modulateurs, refuse un preset ou un instrument sans zone, refuse les chaînes INFO de longueur impaire et ne lit pas les SF3. `scripts/soundfont.js` compense ou contourne chacun de ces points.
- **Le pitch-bend dépend du groupe** du multi : ±7 demi-tons pour P5 et P6, ±2 ailleurs. CLCE calcule toujours pour 7 (`BEND_RANGE`), et la sortie RustySynth reproduit cet écart.
- **node-web-audio-api** déclare `getOutputTimestamp`, mais lève « not yet implemented » : `audioTime` (`output/rustysynth.js`) retombe alors sur `currentTime`.
- **Chrome** n'autorise pas un contexte audio sans geste de l'utilisateur (il faut l'option `--autoplay-policy=no-user-gesture-required` en kiosque). Sur un profil neuf, il demande l'autorisation MIDI, ce qui bloque `?demarrer` : d'où l'option `?sansmidi`.
- **SBCL, `condition-wait` avec délai** : quand le délai expire, la fonction rend NIL **sans reprendre le verrou**. `wait-signal` (`lisp/emul/midishare.lisp`) le reprend alors.
- **Durée d'une note MidiShare.** C'est un `unsigned short` dans le C (`MidiGetField`, pilote, Player), mais l'accesseur Lisp `dur` la lit signée, comme le `:short` de l'interface CFFI. Dans l'émulation, `midishare::c-duration` donne la lecture du C. La séquence 12 écrit des notes de plus de 65 535 ticks, réduites modulo 65 536 (README, « Écarts connus avec le Lisp »).
- **Variables spéciales et processus.** Un `let` sur une variable spéciale ne vaut que dans le processus qui le fait. Le pilote de l'émulation (`midishare::*output*`) est appelé par le processus de l'horloge : il faut le poser par `setf`.
- **Fichiers de 2013 en ISO-8859-1.** Ceux de `lisp/clce/` sont déclarés dans `.gitattributes` (`working-tree-encoding=ISO-8859-1`) : git les garde en UTF-8 et les rend octet pour octet dans le dossier de travail. Sans cela, le diff d'un commit qui les touche n'est pas de l'UTF-8, et GitX lit alors tout le commit en Latin-1, message compris (« chargÃ© »). Un fichier en ISO-8859-1 ajouté ailleurs demande la même déclaration. Ceux de `source/`, déjà poussés, ne l'ont pas.
- **Horloge de `process.hrtime`.** Sur macOS, c'est `CLOCK_MONOTONIC_RAW` (`mach_continuous_time`), qui compte les mises en veille. `mach_absolute_time` ne les compte pas, et `CLOCK_MONOTONIC` en diffère de quelques secondes. Pour comparer une date d'un autre processus à `process.hrtime`, il faut donc `CLOCK_MONOTONIC_RAW` (`lisp/sbcl-coremidi.lisp`).
- **Bus IAC.** Le gestionnaire IAC change un key-on de vélocité nulle en key-off de vélocité 64. Une comparaison d'octets reçus par un bus IAC doit l'accepter (`validation/coremidi-essai.js`).
- **Essais CoreMIDI sans son.** Un instrument qui écoute toutes les entrées jouerait ce qu'on envoie. Les essais n'envoient que des messages muets (key-off, key-on de vélocité nulle), sur des sources nommées « Animots essai A » et « B ».
- **LispWorks interprète ce qu'il charge.** `load` d'un fichier source n'y compile rien : code dix fois plus lent, pile vite débordée (Prorythme dans le processus des fenêtres). `charge-animots.lisp` compile donc dans `out/fasl/`. `compile-file` n'évalue à la lecture que `in-package` : un `use-package` au niveau supérieur d'un fichier de 2013 doit être rejoué avant (`*avant-compilation*`). Sous un fichier chargé compilé, `*load-truename*` désigne le fichier de `out/fasl/` : ne pas en déduire un chemin du projet (`*racine-projet*` du chargeur).
- **Minuteries de LispWorks et CAPI.** Une minuterie `mp` s'exécute dans le processus courant à son échéance, parfois celui des fenêtres. Un champ CAPI ne se touche que dans le processus de sa fenêtre (`apply-in-pane-process`, `execute-with-interface-if-alive`) : sinon AppKit se bloque sur macOS récent, curseur qui tourne. Un échantillon du processus (Moniteur d'activité, « Échantillonner ») montre alors `setStringValue:` hors du fil principal.
- **Bibliothèques du système macOS.** Depuis macOS 11, elles ne sont plus sur le disque (cache partagé de dyld) : `/System/Library/Frameworks/X.framework/X` est un lien mort. `probe-file` de LispWorks répond NIL, celui de SBCL rend le lien ; `dlopen` les trouve dans les deux. Tester le dossier du framework.
- **Le lecteur de LispWorks lit les deux branches de données.** Un symbole `sb-alien:…` dans une liste citée, hors de `#+sbcl`, arrête la lecture du fichier dans LispWorks (« Reader cannot find package »).
- **Fin d'une partie de Gerland : course d'une milliseconde.** Le lecteur envoie `typeScoreEnd` à la date de fin, et MidiShare le lui rend au tic suivant (une date déjà atteinte part au tic suivant, `msSorter.c`) : le lecteur s'arrête 1 ms après la fin de sa partition, plus tard si l'horloge est en retard. Si la minuterie de `next-sequence` expire avant, `SetAllTrackPlayer` refuse la partition, `StartPlayer` relance la précédente, et le `typeScoreEnd` en retard l'arrête aussitôt : un silence de la durée de la partie précédente (comportement du C++ du Player ; trois fois sur 68 parties dans LispWorks). Depuis le 3 décembre 2026, `msh-seq-all-duration` ajoute 50 ms (`*end-margin*`, `emul/restorations.lisp`), décision de l'utilisateur. Ne pas la réduire sous le retard de l'horloge. `midishare::*refused-scores*` compte les refus ; `sbcl-endurance.lisp --marge 0` retrouve la course.
- **Tests en temps réel.** Une minuterie peut être en retard de plusieurs dizaines de millisecondes quand les tests tournent en parallèle. On compare donc à une minuterie témoin plutôt qu'à un seuil fixe.
