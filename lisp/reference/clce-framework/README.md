# CLCE.framework reconstruit en C

Ce dossier contient une réécriture en C de `CLCE.framework`, faite à partir de son binaire, le source C étant perdu. Il sert de référence à l'étape 3 du plan « CLCE Lisp sans natif » (`../analyse-clce-lisp-sans-natif.md`, section « Émulation de CLCE.framework », hors du dépôt) : l'émulation en Lisp des fonctions de partition `S…`, qui doit reproduire exactement le comportement de 2011.

Le binaire est `CLCE.framework/Versions/A/CLCE`, daté du 17 octobre 2011. C'est un binaire universel ppc_7400 + i386 : il ne s'exécute plus sur aucun macOS actuel. Le C suit le désassemblage de la tranche i386, instruction par instruction. La tranche ppc a servi à trancher deux passages. Rien n'est corrigé : les anomalies du binaire sont reproduites et signalées par « SIC » dans le code.

## Fichiers

| Fichier | Contenu |
|---|---|
| `MidiShareStub.h` | types et prototypes MidiShare nécessaires, d'après `0-MidiShare-CFFI.lisp` |
| `CLCE.h` | structures reconstruites (partition, piste) et prototypes |
| `Score.c` | les 28 fonctions de partition `S…` |
| `Track.c` | les fonctions de piste `Trk…`, `Seq2Trk`, `Trk2Seq` |
| `essai/` | programme d'essai avec une fausse MidiShare (`FausseMidiShare.c`, `essai.c`, `Makefile`) |

Chaque fonction est précédée de l'adresse de son début dans la tranche i386, celle que donne `nm -arch i386 -gU`.

## Compiler et essayer

```bash
make -C lisp/reference/clce-framework/essai objets
```

```bash
make -C lisp/reference/clce-framework/essai
```

La première commande compile `Score.c` et `Track.c` par `clang -std=c99 -Wall -Wextra -c`. La seconde compile l'essai avec `-Werror`, puis le lance. Les fichiers produits vont dans `$TMPDIR/clce-framework-essai`, hors du dépôt. Le code compile sans avertissement sur arm64, même avec `-Wpedantic -Wcast-align`. L'essai passe aussi sous `-fsanitize=address,undefined`.

## Méthode

Outils : `nm -arch i386 -gU` (symboles exportés), `otool -arch i386 -tV` (désassemblage), `otool -arch i386 -Iv` et `-L` (appels importés). Les outils d'Apple ne lisent plus la tranche ppc. Elle a été extraite à son décalage (4096, 52 040 octets), puis désassemblée par `llvm-objdump` de MacPorts.

Largeur des entiers. Sur i386, `long` et les pointeurs font 4 octets. Le C emploie `CLong` et `CULong` (32 bits fixes, voir `MidiShareStub.h`), pour garder la même arithmétique sur une machine 64 bits : additions qui débordent, comparaisons signées ou non. Les décalages en octets cités (+0, +4…) sont ceux de i386.

Noms. Seuls les noms des fonctions exportées sont d'origine. Les noms des structures, des champs et des variables sont choisis ici.

## Le modèle : une partition est un curseur

Une partition est une cellule MidiShare de 16 octets (`MidiNewCell`) :

| Décalage | Champ | Rôle |
|---|---|---|
| +0 | `pos` | nombre d'événements avant le curseur |
| +4 | `date` | date courante |
| +8 | `prev` | événement juste avant le curseur ; ses `link` remontent vers le début |
| +0xc | `next` | événement juste après le curseur ; ses `link` vont vers la fin |

C'est une « fermeture éclair » : les événements avant le curseur forment une liste chaînée **à l'envers**, du plus proche du curseur au premier de la partition ; ceux d'après forment une liste dans l'ordre. Avancer d'un pas fait passer `next` en tête de la liste `prev`, et inversement. Ces pas élémentaires ne touchent jamais à la date courante. Seules certaines fonctions la mettent à jour, chacune à sa façon (voir le tableau plus bas).

Conséquence pour l'émulation : un événement avant le curseur a son champ `link` qui pointe vers l'événement **précédent**. Le code Lisp qui suit `link` à partir de `SPrevEv` remonte donc la partition. Le code Lisp de LispMidi ne le fait nulle part.

### Conventions communes

**Positions.** Elles commencent à 1. `SPrevPos` vaut `pos`, la position du dernier événement avant le curseur (0 au début). `SNextPos` vaut `pos + 1`, la position de l'événement suivant. Une partition vide a `SPrevPos = 0` et `SNextPos = 1`. Toutes les fonctions qui déplacent le curseur par position rendent `SNextPos`.

**Date courante.** Elle n'est pas toujours la date d'un événement. `SGoBeginDate` et `SGoEndDate` la fixent à la date demandée, même sans événement à cette date. Les fonctions d'écriture (`SForwardWrite`, `SBackwardWrite`) donnent cette date à l'événement écrit, en écrasant la sienne.

**Segment (`dur`, `len`).** `SSize`, `SDuration`, `SCopy`, `SCut`, `SSplice` et `STransform` agissent sur un segment qui commence au curseur et va vers la fin. Il comprend les événements après le curseur dont la date est **strictement inférieure** à date courante + `dur`. Le parcours s'arrête aussi quand `len` événements ont été retenus (sélectionnés, et pour `SCopy` copiés avec succès). Les événements écartés par la sélection ne comptent pas dans `len`, mais la borne de date s'applique à eux. La somme date + `dur` est faite sur 32 bits, puis comparée **sans signe** aux dates. Pour `SMix` et `SInsert`, la borne porte sur les dates de la source, comptées depuis 0 : date de l'événement source < `dur`.

`dur <= 0` ou `len <= 0` font rendre 0 sans rien faire, sauf exceptions notées (`STransform` ne teste pas `len`, `SInsert` ne teste que `dur`).

**Valeurs « infinies » passées par Lisp.** Les méthodes de `5-Midi-Score.lisp` passent `most-positive-fixnum` pour `dur` et `len`. Dans LispWorks 32 bits, en 2011, il valait 536 870 911 (2^29 − 1, à vérifier dans la documentation de LispWorks). Cette valeur dépasse le seuil de 200 000 000 de `SSplice`, et date + `dur` ne déborde pas tant que la date courante reste inférieure à environ 3,7 milliards. Dans LispWorks 64 bits, `most-positive-fixnum` vaut 2^60 − 1 : l'émulation doit le traiter comme un infini, sans le tronquer à 32 bits. Tronqué, il vaudrait −1, et la fonction ne ferait rien.

**Pointeur nul.**
- Partition nulle : `SSize`, `SDuration`, `SCopy`, `SCut`, `SSplice`, `SMix`, `SInsert`, `STransform` et `SMatchKeyOff` rendent 0. Toutes les autres déréférencent la partition sans test, et le binaire plante.
- Partition de destination ou source nulle : `SCopy`, `SCut`, `SSplice`, `SMix` rendent 0 sans rien faire. `SInsert` décale d'abord la partition, puis `SMix` rend 0.
- Sélection nulle : tous les événements sont sélectionnés.
- Transformation nulle : aucune transformation dans `SMix` et `SInsert`. `STransform` rend 0 sans rien faire.
- Événement nul passé à `SForwardWrite` ou `SBackwardWrite` : plantage.
- Une fonction qui rend un événement rend un pointeur nul s'il n'y en a pas (`SPrevEv`, `SNextEv`, `SForwardRead`…).

**Rappels.** La sélection rend un `Boolean` : le binaire ne lit que l'octet bas du registre de retour (`testb %al`). Le rappel Lisp `c-select-int` rend 1 ou 0, ce qui convient. S'il attrape une erreur, il rend `(values)`, et l'octet lu est alors indéterminé. `SGoBeforePos` retranche le résultat tel quel (0 à 255). Le rappel est appelé avec l'événement en argument, une fois par événement examiné, sauf dans `SCut` (voir plus bas). La transformation ne rend rien et peut modifier l'événement, y compris sa date.

## Tableau des fonctions de partition

« Date après » décrit la date courante en sortie. « Bouge » indique si le curseur peut se déplacer.

| Fonction | Adresse | Bouge | Date après | Rend |
|---|---|---|---|---|
| `SNew()` | 0x30b4 | — | 0 | la partition, ou 0 si MidiShare manque de cellules |
| `SFree(s)` | 0x3095 | — | — | rien |
| `SClearAll(s)` | 0x2e84 | début | 0 | rien |
| `SCurDate(s)` | 0x2a51 | non | inchangée | date courante |
| `SPrevPos(s)` | 0x2a5c | non | inchangée | `pos` |
| `SNextPos(s)` | 0x2a66 | non | inchangée | `pos + 1` |
| `SPrevEv(s)` | 0x2a71 | non | inchangée | événement précédent |
| `SNextEv(s)` | 0x2a7c | non | inchangée | événement suivant |
| `SSize(s, sel, dur, len)` | 0x2a87 | non | inchangée | nombre d'événements sélectionnés du segment |
| `SDuration(s, sel, dur, len, full)` | 0x2ae1 | non | inchangée | durée du segment |
| `SGoBeginDate(s, date)` | 0x2c30 | oui | `max(date, 0)` | `max(date, 0)` |
| `SGoEndDate(s, date)` | 0x2ce4 | oui | `max(date, 0)` | `max(date, 0)` |
| `SGoBeforePos(s, sel, pos)` | 0x2d41 | oui | suivant, sinon précédent, sinon 0 | `SNextPos` |
| `SGoAfterPos(s, pos)` | 0x2e0e | oui | précédent, sinon suivant, sinon 0 | `SNextPos` |
| `SMoveAtDate(s, sel, len)` | 0x2c8d | oui | inchangée | `SNextPos` |
| `SForwardRead(s)` | 0x2ba4 | +1 | nouveau suivant, s'il existe | l'événement lu |
| `SBackwardRead(s)` | 0x2b77 | −1 | nouveau **précédent**, s'il existe | l'événement lu |
| `SForwardWrite(s, e)` | 0x2bd1 | +1 | inchangée | `SNextPos` (après l'écriture) |
| `SBackwardWrite(s, e)` | 0x2bf4 | non | inchangée | `SNextPos` |
| `SRemoveEv(s)` | 0x2c10 | non | nouveau suivant, s'il existe | l'événement retiré |
| `SCopy(s, dst, sel, dur, len)` | 0x3001 | non | inchangée | nombre d'événements copiés |
| `SCut(s, dst, sel, dur, len)` | 0x2edb | non | inchangée | nombre d'événements coupés |
| `SSplice(s, dst, dur, len)` | 0x2f85 | non | inchangée | nombre d'événements coupés |
| `SMix(s, src, sel, trs, dur, len)` | 0x351f | non (sauf tri) | inchangée | nombre d'événements insérés |
| `SInsert(s, src, sel, trs, dur, len)` | 0x3647 | non (sauf tri) | inchangée | nombre d'événements insérés |
| `STransform(s, trs, sel, dur, len)` | 0x348a | non (sauf tri) | inchangée | nombre d'événements transformés |
| `SSort(s)` | 0x331c | oui | inchangée | rien |
| `SMatchKeyOff(s)` | 0x30e0 | bout | **0** | nombre de notes formées (ignoré par Lisp) |

Pour `dst` et `src` : `SCopy`, `SCut` et `SSplice` vident `dst` et laissent son curseur au début, date 0 ; `SMix` et `SInsert` ramènent le curseur de `src` au début, date 0, sans la modifier autrement.

## Sémantique, fonction par fonction

### Création et destruction

**`SNew` (0x30b4).** Alloue une cellule par `MidiNewCell` et met ses quatre champs à zéro : partition vide, curseur au début, date 0. Rend 0 si l'allocation échoue.

**`SFree` (0x3095).** `SClearAll`, puis `MidiFreeCell` de la partition.

**`SClearAll` (0x2e84).** Libère par `MidiFreeEv` tous les événements, avant puis après le curseur. Remet ensuite `prev`, `next`, `pos` et `date` à zéro.

### Information

**`SCurDate`, `SPrevPos`, `SNextPos`, `SPrevEv`, `SNextEv` (0x2a51 à 0x2a7c).** Lecture directe des champs, sans test du pointeur nul. `SNextPos` vaut `pos + 1`.

**`SSize` (0x2a87).** Compte les événements sélectionnés du segment. Ne bouge rien.

**`SDuration` (0x2ae1).** Parcourt le segment et rend une durée comptée depuis la date courante d0. Sans `full` (0), le résultat est `date − d0` du **dernier** événement sélectionné. Il est écrasé à chaque événement, ce n'est pas un maximum ; sur une partition triée, cela revient au même. Avec `full` non nul, le résultat est le maximum, signé et à partir de 0, de `fin − d0`. La fin vaut la date, plus la durée pour un `typeNote`. Cette durée est lue comme un entier non signé de 16 bits (`movzwl`), alors que l'interface CFFI déclare le champ `:short`. Segment vide : 0.

`midi-get-duration` appelle toujours `SDuration` avec `c-select`, même sans sélection : le rappel Lisp est alors appelé pour chaque événement et rend 1.

### Déplacements par date

**`SGoBeginDate` (0x2c30).** Une date négative vaut 0. Place le curseur **avant le premier événement de date ≥ date**, puis fixe la date courante à cette date. La fonction recule ou avance, jamais les deux. Si l'événement précédent existe et a une date ≥ date, elle recule tant que c'est vrai. Sinon, elle avance tant que l'événement suivant a une date < date. Sur une partition non triée, le résultat dépend donc du point de départ. Rend la date bornée.

**`SGoEndDate` (0x2ce4).** Symétrique : place le curseur **après le dernier événement de date ≤ date**, puis fixe la date courante. Elle avance si l'événement suivant existe et a une date ≤ date, sinon elle recule tant que le précédent a une date > date. Rend la date bornée.

**`SMoveAtDate` (0x2c8d).** Avance sur les événements dont la date est **égale** à la date courante, tant qu'ils ne sont pas sélectionnés (tous, si `sel` est nul). Elle s'arrête avant le premier sélectionné, ou après avoir examiné `len` événements : `len` est décrémenté avant chaque examen, et l'arrêt a lieu quand il atteint −1. Avec `sel` nul, elle passe donc `min(len, nombre d'événements à la date courante)` événements. Avec `len = 0`, elle ne bouge pas. La date courante n'est pas modifiée. Rend `SNextPos`.

Usage dans `midi-move` : `(sgobegindate sc date)` puis `(smoveatdate sc c-select 1)`. Avec `len = 1`, au plus un événement non sélectionné est sauté.

### Déplacements par position

**`SGoBeforePos` (0x2d41), sans sélection.** Place le curseur de façon que `SNextPos = pos`, en partant de la position actuelle. La position est bornée au début et à la fin : `pos ≤ 1` mène au début, `pos` trop grand mène au bout.

**`SGoBeforePos`, avec sélection.** Le curseur revient d'abord au début, sans changer la date. Puis, avec n = pos − 1, la fonction appelle `sel` sur l'événement suivant, retranche son résultat de n, et avance tant que n reste strictement positif. Le curseur s'arrête donc **avant le (pos − 1)-ième événement sélectionné**, ou au bout s'il n'y en a pas assez. Pour `pos ≤ 1`, il reste au début, mais `sel` est quand même appelée une fois sur le premier événement. C'est la sémantique annoncée dans l'historique de `5-Midi-Score.lisp` (17/12/91, `SGoBeforePos` prend `sel`). `midi-move` en tient compte : `(sgobeforepos sc c-select (+ len 1))` place le curseur avant le `len`-ième événement sélectionné.

Dans les deux cas, la date courante devient la date de l'événement suivant ; s'il n'y en a pas, celle du précédent ; si la partition est vide, 0. Rend `SNextPos`.

**`SGoAfterPos` (0x2e0e).** Place le curseur de façon que `SPrevPos = pos`, bornée. La date courante devient celle du **précédent**, sinon celle du suivant, sinon 0 : l'ordre inverse de `SGoBeforePos`. Rend `SNextPos`.

### Lecture, écriture, retrait

**`SForwardRead` (0x2ba4).** S'il y a un événement suivant, le passe avant le curseur et le rend. La date courante devient celle du **nouvel** événement suivant, s'il existe ; au bout, elle ne change pas. Sans événement suivant, rend 0 et ne fait rien.

**`SBackwardRead` (0x2b77).** S'il y a un événement précédent, le passe après le curseur et le rend. SIC : la date courante devient celle du **nouvel événement précédent**, s'il existe, et non celle de l'événement rendu, qui est désormais le suivant. Au début, elle ne change pas. Exemple de l'essai : après `SBackwardRead` sur `2/1 5/4 | 10/2`, le curseur est entre 2/1 et 5/4, et la date courante vaut 2, pas 5.

**`SForwardWrite` (0x2bd1).** Donne à `e` la date courante (sa date est écrasée), l'insère **avant** le curseur et le curseur reste après lui (`pos + 1`). Rend la nouvelle `SNextPos`.

**`SBackwardWrite` (0x2bf4).** Donne à `e` la date courante et l'insère **après** le curseur, qui ne bouge pas. Rend `SNextPos`.

**`SRemoveEv` (0x2c10).** Retire l'événement suivant et le rend (0 s'il n'y en a pas). `pos` ne change pas. La date courante devient celle du nouvel événement suivant, s'il existe. SIC : le champ `link` de l'événement rendu n'est pas remis à zéro ; il pointe encore vers l'événement qui le suivait.

### Ordre d'insertion à date égale

Aucune fonction d'écriture ne compare de dates : l'événement va au curseur, à la date courante. L'ordre parmi les événements de même date dépend donc de la façon dont le curseur a été placé.

- **`SGoEndDate` + `SForwardWrite`** (`midi-send`, `midi-send-at`, `midi-write-ev`, `midi-do-score`) : le nouvel événement va **après** tous ceux de même date. Les écritures successives à une même date gardent leur ordre d'arrivée.
- **`SGoBeginDate` + `SForwardWrite`** (`seq2score`) : le nouvel événement va **avant** tous ceux de même date, car `SGoBeginDate` recule aussi devant ceux qu'on vient d'écrire. Une suite d'événements simultanés est donc **inversée**. L'essai le montre : écrire 1, 2, puis 3 à la date 10 donne `10/3 10/2 10/1`.
- **`midi-move :date d` puis plusieurs `SForwardWrite`** (`midi-send-im` après `midi-move`, comme `place-all-note-off` dans Gerland) : le premier va avant les événements déjà présents à la date d, et les suivants le suivent, dans l'ordre d'écriture, puisque le curseur avance après chaque écriture.
- **`SMix`, `SInsert`** : chaque copie va **après** les événements de même date déjà présents ; les copies de même date gardent l'ordre de la source.
- **`SSort`** : voir plus bas.

### Couper, copier, coller

**`SCopy` (0x3001).** Vide `dst` (`SClearAll`), puis y place, dans l'ordre, une copie (`MidiCopyEv`) de chaque événement sélectionné du segment de `s`. La date de chaque copie est diminuée de la date courante de `s` : `dst` commence à 0. Une copie qui échoue est sautée sans compter. `s` n'est pas modifiée, son curseur ni sa date non plus. `dst` a son curseur au début et sa date à 0. Rend le nombre de copies. SIC : `dst` est vidé avant que `s` soit lue ; si `dst` vaut `s`, la partition est vidée et rien n'est copié.

**`SCut` (0x2edb).** Comme `SCopy`, mais les événements sont retirés de `s` et déplacés dans `dst`, dates ramenées de même. La position et la date courante de `s` ne changent pas : les événements retirés étaient tous après le curseur. Rend le nombre d'événements coupés.

SIC, vérifié sur les deux tranches (registre %esi sur i386, r29 sur ppc) : la fonction de sélection ne reçoit pas l'événement candidat, mais **celui qui le précède parmi les événements qui restent dans `s`**. Le candidat est coupé si `sel(précédent)` est vrai. Au premier tour, ce « précédent » est l'adresse du champ `next` de la partition, vue comme un événement. Seul son `link` a un sens : il vaut `s->next`. Ses autres champs (date, type, hauteur) sont lus au-delà de la cellule de 16 octets, dans la mémoire voisine du tas MidiShare : leur contenu est **indéterminé**. Exemple de l'essai, avec une sélection « id pair » sur les ids 1, 2, 3, 4 : la sélection reçoit successivement la tête, 1, 2, 2, puis les événements 3 et 4 sont coupés, au lieu de 2 et 4. Sans sélection, `SCut` se comporte normalement. Côté Lisp, cela touche `midi-clear` et `midi-cut` avec `:sel`, que Gerland n'emploie pas.

Autre SIC : `s->next` est lu avant `SClearAll(dst)` ; si `dst` vaut `s`, les événements parcourus ont été libérés.

**`SSplice` (0x2f85).** Appelle `SCut(s, dst, 0, dur, len)` (sans sélection), puis diminue de `dur` la date de **tous** les événements qui restent après le curseur, pour refermer le trou. Rend le résultat de `SCut`.

Si `dur > 200 000 000` (comparaison signée), le décalage n'est plus `dur` mais `date(s->next) − date courante` : le premier événement restant vient à la date courante. `midi-splice` sans `:dur` passe `most-positive-fixnum` et tombe dans ce cas. SIC : `s->next` n'est pas testé ; si tout a été coupé jusqu'au bout, le binaire lit l'adresse 4 et plante. Le C reproduit ce plantage, et l'essai évite ce cas.

### Mélanger, insérer

**`SMix` (0x351f).** Mélange une source dans `s`. La source est ramenée au début, sa date à 0. Ses événements sélectionnés de date < `dur` (au plus `len`) sont copiés un à un. Chaque copie passe par `trs` (si non nul), reçoit la date courante de `s` en plus de sa date, puis est insérée **après le curseur** de `s`, après les événements déjà présents de date ≤ la sienne. Le pointeur d'insertion ne fait qu'avancer : la source est supposée triée, et les copies sont insérées dans son ordre. Si `trs` a changé au moins une date, `SSort(s)` est appelé à la fin. Le curseur, `pos` et la date courante de `s` ne changent pas, sauf ce tri. Rend le nombre de copies insérées.

Remarque : les événements de `s` **avant** le curseur ne sont jamais comparés. Même s'ils ont une date supérieure à la date courante, les copies vont après le curseur.

**`SInsert` (0x3647).** Ajoute `dur` à la date de tous les événements après le curseur de `s`, puis appelle `SMix` avec les mêmes arguments (saut terminal). La suite de la partition est ainsi repoussée de `dur`, et la source glissée dans le trou. Seuls `s` et `dur` sont testés avant le décalage.

### Transformer, trier

**`STransform` (0x348a).** ATTENTION à l'ordre des arguments du binaire : `(s, trs, sel, dur, len)`. La déclaration CFFI de `4-Midi-Score-Interface.lisp` les nomme `(score sel trs dur len)`, mais les appels Lisp (`midi-stop`, l'ancien `midi-transform`) passent bien `c-transform` en deuxième ; seuls les noms sont inversés. Si `trs` est nul, la fonction rend 0. Elle applique `trs` à chaque événement sélectionné du segment, en place. La borne de date est testée sur la date d'avant la transformation, et le parcours suit l'ordre d'avant. `len` n'est pas testé à l'entrée : avec `len ≤ 0`, la boucle ne tourne simplement pas. Si une date a changé, `SSort(s)`. Rend le nombre d'événements transformés. `midi-transform` est réécrit en Lisp depuis 2009 et n'appelle plus `STransform`.

**`SSort` (0x331c).** Tri radix des événements par date, en quatre passes de 256 paniers, sans allocation.

SIC, et important : les passes lisent les octets d'adresse 7, 6, 5 puis 4 de l'événement, c'est-à-dire les octets 3, 2, 1 puis 0 du champ `date` en mémoire. La tranche ppc lit les mêmes octets (`lbz 7(r11)`, puis `lbzx`). En gros-boutiste (ppc), l'octet 3 est celui de poids faible : c'est un tri radix correct, du poids faible au poids fort. En petit-boutiste (i386), c'est l'inverse : la dernière passe, qui décide, porte sur l'octet de **poids faible**. La clé de tri devient la date aux octets inversés. Sur i386, une date 256 passe avant une date 1. L'essai montre que 1, 2, 256, 513 donne 256, 1, 513, 2. Le tri n'est correct sur i386 que si toutes les dates sont inférieures à 256. Il faut savoir sur quelle tranche tournait Gerland en 2013 : sur un Mac Intel, c'était la tranche i386, donc le tri faux.

À dates égales : la première passe range d'abord les événements d'après le curseur, dans leur ordre, puis ceux d'avant, **à l'envers** (du curseur vers le début). Les passes suivantes sont stables. L'ordre final des événements de même date est donc : ceux qui étaient après le curseur, puis ceux qui étaient avant, inversés.

Après le tri, le curseur revient au début, puis avance avant le premier événement de date ≥ ancienne date courante. Cette date est lue comme un entier signé et vaut 0 si elle est négative. La date courante est conservée.

`SSort` n'est appelé que par `midi-sort`, et par `SMix`, `SInsert` et `STransform` quand une transformation change une date. Gerland ne s'en sert pas directement.

### `SMatchKeyOff` (0x30e0) : former les notes

Remplace les couples (KeyOn, KeyOff) par des notes (`typeNote`).

1. Le curseur revient au début et la date courante est mise à 0.
2. La partition est parcourue jusqu'au bout. Les événements ordinaires sont simplement passés.
3. Un **KeyOn de vélocité non nulle** est rangé dans une table de 512 cases, à l'indice `((pitch << 4) | chan) & 0x1FF`. Si la case est prise, on essaie l'indice − 1, modulo 512. L'indice ne garde que les 5 bits bas de la hauteur : 60 et 92 se partagent les mêmes cases. Au-delà de 512 KeyOn en attente, les suivants ne sont pas rangés et restent des KeyOn.
4. Un **KeyOff**, ou un **KeyOn de vélocité nulle**, cherche dans la table à partir de son propre indice, en descendant, puis de 511 jusqu'à son indice + 1 : un tour complet, sans s'arrêter aux cases vides. Il prend le premier KeyOn de **même hauteur, même port et même canal**. Le type et `refNum` ne sont pas comparés.
   - S'il le trouve, le KeyOn devient `typeNote`, sa case est libérée, et sa durée vaut `(short)(date du KeyOff − date du KeyOn)`. La différence est tronquée à 16 bits, sans plafond : 70 000 donne 4 464. Le KeyOff est retiré de la partition et libéré par `MidiFreeEv`. La note garde la vélocité du KeyOn, et la vélocité du KeyOff est perdue.
   - Sinon, le KeyOff reste tel quel.
5. À la fin, le curseur est au **bout** de la partition, `pos` vaut le nombre d'événements restants, mais SIC **la date courante vaut toujours 0** : les pas élémentaires ne la mettent pas à jour.

Rend le nombre de notes formées ; l'interface Lisp déclare la fonction `:void` et ignore ce nombre.

L'appariement n'est **pas toujours FIFO**. Avec plusieurs KeyOn de même hauteur en attente, le premier prend la case k, le deuxième k − 1. Un KeyOff libère la case k ; si un nouveau KeyOn arrive avant le KeyOff suivant, il reprend la case k, et ce KeyOff suivant l'apparie au plus récent plutôt qu'au plus ancien. Essai : KeyOn 0, KeyOn 10, KeyOff 20, KeyOn 30, KeyOff 40, KeyOff 50 donne des notes 0 (durée 20), 10 (durée 40) et 30 (durée 10). Un appariement FIFO aurait donné 20, 30 et 20.

`midi-stop` appelle `SMatchKeyOff` en fin d'enregistrement, avec `:key-off :no`.

## Anomalies du binaire (récapitulatif)

Toutes sont reproduites dans le C et marquées « SIC ».

| Fonction | Adresse | Anomalie |
|---|---|---|
| `SCut` | 0x2f34 | `sel` reçoit l'événement précédent (tête : faux événement à champs indéterminés) |
| `SSort` | 0x338d, 0x33c2 | tri sur la date aux octets inversés en petit-boutiste (i386) |
| `SSplice` | 0x2fda | `s->next` non testé quand `dur > 200 000 000` : plantage si rien ne reste |
| `SBackwardRead` | 0x2b93 | date courante prise sur le nouveau précédent, non sur l'événement lu |
| `SMatchKeyOff` | 0x313f | date courante laissée à 0, curseur au bout |
| `SMatchKeyOff` | 0x32a3 | durée tronquée sur 16 bits, sans plafond |
| `SRemoveEv` | 0x2c1d | `link` de l'événement rendu non remis à zéro |
| `SCopy` | 0x3029 | `dst` vidé avant la lecture : `SCopy(s, s, …)` vide `s` |
| `SCut` | 0x2f16 | `s->next` lu avant `SClearAll(dst)` : `SCut(s, s, …)` lit de la mémoire libérée |
| `SInsert` | 0x366d | décalage fait avant le test de `src` |
| `MoveMark` (piste) | 0x3d48 | boucle arrière `do … while` : plantage si la position bornée égale la position actuelle |
| `TrkRem`, `TrkGet` | 0x4362, 0x43fe | à `pos == len`, marque déjà au bout : rend (et `TrkRem` retire) la sentinelle de fin |

## Passages incertains

| Sujet | Adresse | Incertitude |
|---|---|---|
| Faux événement de tête de `SCut` | 0x2f13, 0x2f34 | Le contenu des champs lus au-delà de la cellule (date, type, hauteur) dépend de la disposition du tas MidiShare : indéterminé. L'émulation doit choisir une valeur (proposition : un événement factice, date 0, type 0). |
| Type C des rappels | 0x2abe, 0x2d8e | `Boolean` déduit de `testb %al` et `movzbl %al` ; le source pouvait déclarer un autre type d'un octet. Sans effet tant que le rappel rend 0 ou 1. |
| Valeur de `most-positive-fixnum` en 2011 | — | 536 870 911 en LispWorks 32 bits, de mémoire ; à confirmer. Elle décide du cas `dur > 200 000 000` de `SSplice`. |
| Tranche utilisée par Gerland | — | i386 sur Mac Intel (tri `SSort` faux), ppc sur Mac PowerPC (tri correct). La machine de 2013 était vraisemblablement un Mac Intel ; à confirmer. |
| `SMatchKeyOff`, canal > 15 | 0x3197 (i386), 0x3b18 (ppc) | i386 masque `(pitch << 4) | chan` par 0x1FF ; ppc masque la hauteur seule avant le OU lors du premier essai. Différence seulement pour un canal hors de 0 à 15. Le C suit i386. |
| Champs `port` et `chan` comparés d'un coup | 0x321f | i386 compare les deux octets hauts d'un mot de 32 bits (`xorw`), ppc un demi-mot à +0xa. Le C écrit deux comparaisons ; le résultat est le même. |
| Durée d'une note | 0x2b37 | Lue sans signe sur 16 bits dans `SDuration`, écrite par troncature dans `SMatchKeyOff` ; CFFI la déclare `:short`. Une durée de 40 000 compte pour 40 000 dans `SDuration`, mais Lisp la lit −25 536. |
| Libération de pointeurs nuls | 0x401c, 0x3ee5 | `TrkNew` et `TrkCopy` en échec appellent `MidiFreeCell` et `MidiFreeEv` sur des pointeurs nuls ; le comportement dépend de MidiShare. |
| Nom et rôle du quatrième champ de piste | 0x3e2d | Mis à 0 par `TrkCopy` (et par `TrkNew`), jamais lu. |
| Valeur rendue par `AcquireRealTime` | 0x4575 | 0 si `thread_policy_set` réussit, −1 sinon (`cmp $1; sbb; not`) ; le type C exact n'est pas connu. |

## Ce que Gerland emploie

Le source de Gerland (`source/Gerland2013-4.lsp`, `source/clce/`) n'appelle les fonctions de partition qu'à travers quelques méthodes de `5-Midi-Score.lisp` : `midi-move :date` (`SGoBeginDate`, `SCurDate`, `SNextPos`), `midi-send-im` (`SForwardWrite`), `midi-get-duration` (`SDuration` avec `c-select`, puis `midi-move :date :pos`, c'est-à-dire `SGoBeginDate`, `SGoBeforePos` sans sélection, `SPrevEv`, `SNextEv`), et `midi-transform`, réécrit en Lisp (`SNextEv`, `SGoBeforePos` sans sélection). `1MidiShare-Tempi.lisp` appelle directement `SGoBeginDate` et `SForwardRead`. Viennent en plus `SNew` et `SFree`, par la création et la destruction des `midi-score`, et les fonctions de `midi-play` si Gerland s'en sert.

Les grandes anomalies (`SCut` avec sélection, `SSort`) ne sont pas atteintes par ces appels. Les détails qui comptent pour Gerland : l'ordre d'insertion à date égale, la date courante après chaque fonction, et `SDuration` sans `full`.

## Les pistes (`Trk…`)

Aucune fonction du binaire ne les appelle, pas même la lecture et l'écriture des fichiers, qui passent par des séquences MidiShare. Ce sont des exports à l'usage du Lisp : `LispMidi-move/Tools/3-Music/3-XTD-CLCE/2-Tracks/1-Tracks-Interface.lisp` les déclare par CFFI (CLCE étendu, sans usage connu dans Gerland). Une piste est une cellule `{begin, end, mark, reserved}`. `begin` est une sentinelle `typeSeqNum` de date 0 ; `end` est une sentinelle `typeEndTrack`, dont la date est la durée de la piste. La marque est une cellule `{next, prev, pos, len}`, en fermeture éclair comme la partition. `prev` part vers `begin`, et `next` va jusqu'à `end`. Les positions vont de 0 à `len`, sentinelles exclues.

| Fonction | Adresse | Rôle |
|---|---|---|
| `TrkNew()` | 0x3f70 | piste vide, durée 0, marque en 0 ; en échec, tout est libéré et rend 0 |
| `TrkFree(t)` | 0x3f16 | libère tout, sentinelles comprises |
| `TrkClear(t)` | 0x3d6b | libère les événements, durée 0, marque en 0 ; rend `t` |
| `TrkCopy(t)` | 0x3de7 | copie complète, marque à la même position ; rend 0 en échec |
| `TrkLen(t)` | 0x3bbf | nombre d'événements (0 si `t` est nul) |
| `TrkSize(t)` | 0x3bd3 | durée, c'est-à-dire la date de `end` (0 si `t` est nul) |
| `TrkResize(t, size)` | 0x40f0 | allonger : toujours ; raccourcir : marque mise au bout, accepté seulement si `size` > date du dernier événement. Rend la durée finale |
| `TrkFind(t, date)` | 0x3be7 | marque avant le premier événement de date ≥ `date` ; rend la position |
| `TrkAddDate(t, date, e)` | 0x3c4a | insère `e` daté de `max(date, 0)`, après ceux de date ≤ ; allonge la durée si `e` va au bout. Marque après `e` si elle a avancé, avant `e` si elle a reculé. Rend `t` (0 si `t` ou `e` est nul) |
| `TrkAdd(t, pos, e)` | 0x421a | insère `e` à la position `pos` (bornée, négative comptée depuis la fin). Sa date est ramenée entre celle du précédent et celle du suivant ; s'il va au bout, c'est la durée qui est allongée. Rend `t` |
| `TrkRem(t, pos)` | 0x42e0 | retire et rend l'événement en `pos` ; 0 si `pos` est hors bornes, mais la marque a bougé |
| `TrkGet(t, pos)` | 0x437c | rend l'événement en `pos` sans le retirer ; 0 si `pos` est hors bornes |
| `Seq2Trk(seq)` | 0x404c | piste des copies des événements de la séquence, sans tri, jusqu'au premier `typeEndTrack` exclu. La durée est la date de ce `typeEndTrack`, sinon celle du dernier événement. Marque au bout |
| `Trk2Seq(t)` | 0x416e | séquence des copies, marque ramenée à 0, copie de `end` comprise |
| `MoveMark` (interne) | 0x3ceb | jamais appelée : recopiée en ligne dans `TrkAdd`, `TrkRem`, `TrkGet`, `TrkResize` et `Trk2Seq` |

## Fichiers MIDI et temps réel (non reconstruits)

Gerland n'en a pas besoin. Résumé de leur rôle, d'après les symboles et les appels importés :

- `CLCE_MidiFile…` (0x4587 à 0x46ad) : enveloppes minces, souvent un simple appel, autour d'une copie interne de la bibliothèque MidiFile de GRAME (`MidiFileOpen`, `MidiFileCreate`, `MidiFileReadTrack`, `MidiFileWriteEv`…). Elles lisent et écrivent les fichiers MIDI standard (en-têtes `MThd`, `MTrk`, nombres à longueur variable, événements méta par tables `ReadEvTbl`, `WriteEvTbl`). `CLCE_MidiFileLoad` et `CLCE_MidiFileSave` lisent ou écrivent une partition entière ; elles passent par des séquences MidiShare (`MidiNewSeq`, `MidiAddSeq`, `MidiFreeSeq`), pas par les pistes `Trk…`. `MidiFileOpen` et `MidiFileCreate` écrivent aussi un journal `clce.log` (chaînes « MidiFileOpen open log file OK »).
- `CLCE_MidiShareLoad` et `CLCE_MidiShareSave` (0x4689, 0x4692) : lisent et écrivent le format de fichier propre à MidiShare (`FMidiShareReadFile`, `FMidiShareWriteSeq`, `FMidiSharePutEv`, `FMidiShareGetEv`), après conversion du nom de fichier (`cCopy`).
- `CLCE_MidiFilesVersion` (0x440f) : rend une version, lue dans les données.
- `AcquireRealTime` (0x4421) : règle l'ordonnancement du fil courant par `thread_policy_set`. Elle pose `THREAD_EXTENDED_POLICY` (temps partagé), lit la priorité de base par `thread_info` selon la politique en cours (temps partagé, RR ou FIFO), puis pose `THREAD_PRECEDENCE_POLICY` avec une importance de 64 moins la priorité de base. Rend 0 si le dernier appel réussit, −1 sinon.

## L'essai

`essai/essai.c` exerce les cas limites décrits plus haut avec une fausse MidiShare (`essai/FausseMidiShare.c`) : événements et cellules alloués par `calloc` et comptés, pour repérer les fuites. Chaque vérification compare le résultat du C à la valeur attendue d'après la lecture du désassemblage.

**Portée.** Cet essai prouve la **cohérence** du C reconstruit avec l'analyse du binaire, et rien de plus. Il ne prouve pas que le C est identique au binaire : celui-ci ne peut plus être exécuté (PowerPC et i386 32 bits). L'essai tourne sur une machine petit-boutiste, comme i386 : `SSort` y montre donc le comportement de la tranche i386. Les cas qui plantent dans le binaire (`SSplice` sans événement restant, `MoveMark` à écart nul) ne sont pas exécutés.

Résultat du 2 décembre 2026 sur arm64 (Apple clang) : **117 vérifications, 0 échec, 0 cellule non libérée**, et aucune erreur sous AddressSanitizer et UBSan. Notation : `date/id`, la barre marque le curseur ; l'id est rangé dans `refNum`, que CLCE ne lit jamais ; pour les pistes, −1 et −2 désignent les sentinelles de début et de fin.

<details>
<summary>Sortie complète de l'essai</summary>

```
== partition vide
ok      SPrevPos = 0
ok      SNextPos = 1
ok      SCurDate = 0
ok      SPrevEv nul = 1
ok      SNextEv nul = 1
ok      SSize = 0
ok      SSize(partition nulle) = 0
ok      SGoBeforePos(…, 5) rend SNextPos = 1

== ordre d'insertion à date égale
ok      SGoEndDate + SForwardWrite (midi-send) : 2/1 5/4 | 10/2 10/3 (pos=2 date=5)
ok      SClearAll : | (pos=0 date=0)
ok      SForwardWrite rend SNextPos = 2
ok      SGoBeginDate + SForwardWrite (seq2score) : 10/3 | 10/2 10/1 (pos=1 date=10)
ok      SBackwardWrite rend SNextPos = 2
ok      SBackwardWrite : 10/3 | 10/4 10/2 10/1 (pos=1 date=10)

== lecture et retrait
ok      SGoBeginDate(0) rend 0 = 0
ok      au début : | 2/1 5/4 10/2 10/3 (pos=0 date=0)
ok      SForwardRead rend id = 1
ok      date = celle du nouveau suivant : 2/1 | 5/4 10/2 10/3 (pos=1 date=5)
ok      SForwardRead rend id = 4
ok      SBackwardRead rend id = 4
ok      date = celle du nouveau PRÉCÉDENT : 2/1 | 5/4 10/2 10/3 (pos=1 date=2)
ok      au bout, date inchangée : 2/1 5/4 10/2 10/3 | (pos=4 date=10)
ok      SForwardRead au bout nul = 1
ok      SRemoveEv rend id = 4
ok      SRemoveEv : link non remis à nul = 1
ok      après SRemoveEv : 2/1 | 10/2 10/3 (pos=1 date=10)

== positions
ok      SGoBeforePos(nul, 3) = 3
ok        état : 2/1 5/4 | 10/2 10/3 (pos=2 date=10)
ok      SGoBeforePos(nul, 99) = 5
ok        état : 2/1 5/4 10/2 10/3 | (pos=4 date=10)
ok      SGoBeforePos(nul, -5) = 1
ok        état : | 2/1 5/4 10/2 10/3 (pos=0 date=2)
ok      SGoBeforePos(nul, 2) = 2
ok        date du suivant : 2/1 | 5/4 10/2 10/3 (pos=1 date=5)
ok      SGoAfterPos(1) = 2
ok        date du précédent : 2/1 | 5/4 10/2 10/3 (pos=1 date=2)
ok      SGoAfterPos(0) = 1
ok        date du suivant faute de précédent : | 2/1 5/4 10/2 10/3 (pos=0 date=2)
ok      SGoBeforePos(pair, 1) = 1
ok        appels de sel : 1
ok      SGoBeforePos(pair, 2) : avant le 1er sélectionné = 2
ok        état : 2/1 | 5/4 10/2 10/3 (pos=1 date=5)
ok      SGoBeforePos(pair, 3) : avant le 2e sélectionné = 3
ok        état : 2/1 5/4 | 10/2 10/3 (pos=2 date=10)
ok      SGoBeforePos(pair, 10) = 5

== SMoveAtDate
ok      SMoveAtDate(nul, 2) = 3
ok      SMoveAtDate(pair, 5) : avant le 1er sélectionné = 2
ok      SMoveAtDate(pair, 1) = 2
ok      SMoveAtDate(nul, 0) = 1
ok      SMoveAtDate à une date sans événement = 1
ok        date inchangée = 5

== SSize, SDuration
ok      SSize(nul, 1000, 1000) = 4
ok      SSize(nul, 200, …) : borne stricte = 3
ok      SSize(nul, 1000, 2) = 2
ok      SSize(pair, 1000, 1) = 1
ok      SSize(nul, 0, 5) = 0
ok      SDuration(nul, 1000, 1000, 0) = 200
ok      SDuration(nul, 200, 1000, 0) = 80
ok      SDuration(nul, 200, 1000, 1) = 100
ok      SDuration(nul, 1000, 1000, 1) depuis 50 = 150
ok        le curseur n'a pas bougé = 2

== SCopy, SCut, SSplice
ok      SCopy(nul, 100, 1000) = 2
ok        destination : | 0/2 30/3 (pos=0 date=0)
ok        source inchangée : 0/1 | 50/2 80/3 200/4 (pos=1 date=50)
ok      SCut(pair, 1000, 1000) = 2
ok        sel reçoit le PRÉCÉDENT : tête 1 2 2
ok        source : | 0/1 10/2 (pos=0 date=0)
ok        destination : | 20/3 30/4 (pos=0 date=0)
ok      SSplice(15, grand) = 2
ok        source refermée de 15 : 0/1 | 15/4 (pos=1 date=10)
ok        destination : | 0/2 10/3 (pos=0 date=0)
ok      SSplice(300000000, 1) = 1
ok        premier restant ramené à la date courante : 0/1 | 10/3 20/4 (pos=1 date=10)

== SMix, SInsert
ok      SMix(nul, nul, 20, 100) = 3
ok        après les événements de même date : 0/1 | 10/2 10/5 10/6 20/3 20/7 (pos=1 date=10)
ok        source ramenée au début : | 0/5 0/6 10/7 50/8 (pos=0 date=0)
ok      SInsert(nul, nul, 20, 100) = 3
ok        la suite reculée de 20 : 0/1 | 10/5 10/6 20/7 30/2 40/3 (pos=1 date=10)
ok      SInsert(source nulle) : décale quand même = 0
ok        état : 0/1 | 15/5 15/6 25/7 35/2 45/3 (pos=1 date=10)

== STransform, SSort
ok      STransform(trs, nul, …) : trs en 2e argument = 3
ok        vélocité changée = 99
ok      STransform(trs nul) rend 0 = 0
ok      STransform(+256 sur id 1) = 1
ok        SSort i386 : 256 passe avant 10 et 20 : | 256/1 10/2 20/3 (pos=0 date=0)
ok      SSort de 1, 2, 256, 513 (clé = date aux octets inversés) : 256/3 1/1 | 513/4 2/2 (pos=2 date=513)
ok      SSort à dates égales : après le curseur, puis avant à l'envers : | 7/3 7/4 7/2 7/1 (pos=0 date=7)

== SMatchKeyOff
ok      SMatchKeyOff rend le nombre de notes = 2
ok        événements : 0/1/note100 10/2/note140 200/5/t2 300/6/t1
ok        curseur au bout, date 0 : 0/1 10/2 200/5 300/6 | (pos=4 date=0)
ok      durée tronquée sur 16 bits (70000 - 65536) : 0/1/note4464
ok      appariement non FIFO (case libérée reprise) : 0/1/note20 10/2/note40 30/4/note10
ok      canal ou port différents : pas de note = 0

== pistes (sentinelles : début -1, fin -2)
ok      TrkNew : 0/-1 | 0/-2 (pos=0 len=0)
ok      TrkAddDate 10, 5, 10 : 0/-1 5/2 10/1 10/3 | 10/-2 (pos=3 len=3)
ok      TrkAddDate -3 : marque avant l'événement : 0/-1 | 0/4 5/2 10/1 10/3 10/-2 (pos=0 len=4)
ok      TrkLen = 4
ok      TrkSize = 10
ok      TrkGet(2) rend id = 1
ok      TrkFind(6) = 2
ok      TrkAdd(1, date 100) : date ramenée à 5 : 0/-1 0/4 | 5/5 5/2 10/1 10/3 10/-2 (pos=1 len=5)
ok      TrkAdd(99, date 50) : durée allongée : 0/-1 0/4 5/5 5/2 10/1 10/3 | 50/6 50/-2 (pos=5 len=6)
ok      TrkResize(20) refusé = 50
ok      TrkResize(70) = 70
ok      TrkRem(0) rend id = 4
ok      TrkGet(10) hors bornes = 1
ok      TrkGet(len) marque au bout : sentinelle de fin = 1
ok      TrkCopy : 0/-1 5/5 5/2 10/1 10/3 50/6 | 70/-2 (pos=5 len=5)
ok      Trk2Seq : événements + fin de piste = 6
ok        dernier : typeEndTrack = 143
ok        daté de la durée = 70
ok        marque ramenée à 0 = 0
ok      Seq2Trk : jusqu'au premier typeEndTrack : 0/-1 0/5 5/2 10/1 10/3 50/6 | 70/-2 (pos=5 len=5)
ok      TrkClear : 0/-1 | 0/-2 (pos=0 len=0)
ok      TrkResize(0) d'une piste vide = 0
ok      TrkResize(0) après 30 : refusé = 30

== bilan
ok      cellules non libérées = 0

117 vérifications, 0 échec(s)
```

</details>
