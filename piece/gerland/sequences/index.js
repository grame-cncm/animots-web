/**
 * @file Tables des séquences et des essais traduits.
 *
 * Généré par `npm run transpile` (transpiler/) depuis source/Gerland2013-4.lsp.
 * Ne pas modifier à la main : corriger le transpileur, puis régénérer.
 * tests/transpile.test.js vérifie que ce fichier est à jour.
 */

import { sequence1 } from './s01.js';
import { sequence2 } from './s02.js';
import { sequence3 } from './s03.js';
import { sequence4 } from './s04.js';
import { sequence5 } from './s05.js';
import { sequence6 } from './s06.js';
import { sequence7 } from './s07.js';
import { sequence8 } from './s08.js';
import { sequence9 } from './s09.js';
import { sequence10 } from './s10.js';
import { sequence11 } from './s11.js';
import { sequence12 } from './s12.js';
import { sequence13 } from './s13.js';
import { sequence14 } from './s14.js';
import { sequence15 } from './s15.js';
import { sequence16 } from './s16.js';
import { sequence17 } from './s17.js';
import { sequence18 } from './s18.js';
import { sequence19 } from './s19.js';
import { sequence20 } from './s20.js';
import { sequence21 } from './s21.js';
import { sequence22 } from './s22.js';
import { sequence23 } from './s23.js';
import { sequence24 } from './s24.js';
import { sequence25 } from './s25.js';
import { sequence26 } from './s26.js';
import { sequence27 } from './s27.js';
import { sequence28 } from './s28.js';
import { sequence29 } from './s29.js';
import { sequence30 } from './s30.js';
import { sequence31 } from './s31.js';
import { sequence32 } from './s32.js';
import { sequence33 } from './s33.js';
import { sequence34 } from './s34.js';
import { sequence35 } from './s35.js';
import { sequence36 } from './s36.js';
import { essai, cercle1, essai1bis, cercle2, tutti, alterne } from './essais.js';

/** Séquences par numéro : `SEQUENCES[10](score, deb, fin)`. */
export const SEQUENCES = Object.freeze({
  1: sequence1,
  2: sequence2,
  3: sequence3,
  4: sequence4,
  5: sequence5,
  6: sequence6,
  7: sequence7,
  8: sequence8,
  9: sequence9,
  10: sequence10,
  11: sequence11,
  12: sequence12,
  13: sequence13,
  14: sequence14,
  15: sequence15,
  16: sequence16,
  17: sequence17,
  18: sequence18,
  19: sequence19,
  20: sequence20,
  21: sequence21,
  22: sequence22,
  23: sequence23,
  24: sequence24,
  25: sequence25,
  26: sequence26,
  27: sequence27,
  28: sequence28,
  29: sequence29,
  30: sequence30,
  31: sequence31,
  32: sequence32,
  33: sequence33,
  34: sequence34,
  35: sequence35,
  36: sequence36,
});

/** Essais par nom : `ESSAIS.cercle1(score)`. */
export const ESSAIS = Object.freeze({
  essai,
  cercle1,
  essai1bis,
  cercle2,
  tutti,
  alterne,
});

/**
 * Commentaire d'origine de chaque séquence, sans sa ligne de titre, et lignes de sa fonction
 * dans le source : `INFOS[3].titre`, `INFOS[3].commentaire`, `INFOS[3].lignes`.
 */
export const INFOS = Object.freeze({
  1: { titre: "Séquence 1 (1' - 4')", commentaire: ["Silence"], lignes: [850, 864] },
  2: { titre: "Séquence 2 (5' - 10')", commentaire: ["Nuit         Multi M2","version pour 16 points"], lignes: [886, 914] },
  3: { titre: "Séquence 3 (5' - 10')", commentaire: ["Jour","version pour 8 points         Multi M2","avec fond général (proba 1/2) tenu jour","avec trajectoires d'oiseaux","avec oiseaux aléatoire non répétés","avec phrase monocanal d'oiseaux"], lignes: [937, 1039] },
  4: { titre: "Séquence 4 (4' - 9')", commentaire: ["Guiro","version pour 16 points         Multi M2","avec fond général nuit (proba 1/2)","avec trajectoires d'oiseaux","avec insectes et oiseaux aléatoire","avec phrase monocanal de faux insectes"], lignes: [1062, 1173] },
  5: { titre: "Séquence 5 (5' - 10')", commentaire: ["Rivière","version pour 16 points         Multi M2","avec fond général rivière","avec trajectoires d'oiseaux","avec insectes et oiseaux aléatoire","avec phrase monocanal d'oiseaux"], lignes: [1196, 1263] },
  6: { titre: "Séquence 6 (4' - 8')", commentaire: ["Percu Castagnet","version pour 16 points         Multi M2","avec fond général nuit (proba 1/2)","avec insectes aléatoire","avec phrase monocanal de percu castagnet","avec phrase monocanal de guiro"], lignes: [1287, 1412] },
  7: { titre: "Séquence 7 (4' - 8')", commentaire: ["Percu","version pour 16 points         Multi M2","avec insectes aléatoire","avec phrase monocanal de percu castagnet","avec un peu de \"tenu\" brèves aléatoires","avec un peu de guiro aléatoire"], lignes: [1435, 1533] },
  8: { titre: "Séquence 8 (4' - 8')", commentaire: ["Percu Zen","version pour 16 points         Multi M2","avec fond général jour ou nuit par brefs moments","avec percus rares répétées","avec phrase monocanal de percu","avec insectes aléatoires rares"], lignes: [1558, 1640] },
  9: { titre: "Séquence 9 (4' - 8')", commentaire: ["Percu Trajectoires","version pour 16 points         Multi M2","avec fond général jour / nuit synchro par moments brefs","avec percus rares répétées (2 fois)","avec trajectoires de percussions"], lignes: [1662, 1750] },
  10: { titre: "Séquence 10 (4' - 8')", commentaire: ["Voix principales","version pour 16 points groupés         Multi M7","avec phrase de voix + percu et/ou oiseaux, éclatée sur des groupes d'enceintes.","avec oiseaux rares","avec voix rares"], lignes: [1772, 1857] },
  11: { titre: "Séquence 11 (4' - 9')", commentaire: ["Cloches (rares)","version pour 16 points       Multi M4","phrase éclatée (par groupe) de triangles","triangles aigus répétés","insectes rares aléatoires"], lignes: [1879, 1990] },
  12: { titre: "Séquence 12 (4' - 8')", commentaire: ["Cloches et voix","version pour 16 points       Multi M8","avec phrase éclatée de triangles","avec triangles graves ou aigus répétés","avec voix rares aléatoires"], lignes: [2012, 2085] },
  13: { titre: "Séquence 13 (3' - 9')", commentaire: ["Cécilia et voix","version pour 16 points       Multi M5","avec cécilia long répétés","avec cécilia aigus répétés","avec voix répétées","avec triangles aigus répétés"], lignes: [2108, 2272] },
  14: { titre: "Séquence 14 (3' - 8')", commentaire: ["Motif doux et bouclé","version pour 16 points       Multi M5","avec motifs cécilia doux aigu et bouclés","avec coucou cécilia","avec itératifs cécilia","avec rivière"], lignes: [2295, 2377] },
  15: { titre: "Séquence 15 (3' - 8')", commentaire: ["Gouttes 0       Multi M5","version pour 16 points","goutte aigüe","note longue (ou moins longue) et aigüe rare"], lignes: [2399, 2543] },
  16: { titre: "Séquence 16 (3' - 6')", commentaire: ["Gouttes 1        Multi M5","version pour 16 points","goutte aigüe même rythme","note moins longue (ou moins longue) et aigüe rare, rep 2 fois","percu, répétée 2 fois"], lignes: [2566, 2656] },
  17: { titre: "Séquence 17 (2' - 5') --------> cette séquence n'est plus jouée (5-11-2013)", commentaire: ["OUI et Non avec trainées aigüe       Multi M5","version pour 16 points","voix et notes répétée"], lignes: [2680, 2823] },
  18: { titre: "Séquence 18 (3' - 7')", commentaire: ["Petites gouttes à densité croissante","version pour 16 points       Multi M5","avec triangle","avec faux insectes","avec fond nuit"], lignes: [2847, 2956] },
  19: { titre: "Séquence 19 (4' - 7')", commentaire: ["Gouttes répétées et gong et voix répétées","version pour 16 points       Multi M5","avec triangle régulier tout canaux","avec voix soufflée rare","avec voix rares tout canaux 2 fois"], lignes: [2979, 3096] },
  20: { titre: "Séquence 20 (3' - 7')", commentaire: ["Trajectoires          Multi M2","version pour 16 points","percus rares répétées","trajectoires completes sur les 16 enceintes enchainées"], lignes: [3119, 3233] },
  21: { titre: "Séquence 21 (2' - 5')", commentaire: ["version pour 16 points groupés         Multi M7","trajectoires circulaires de vois aléatoires parfois doublées par des oiseaux et/ou percu","rythme constant °(1/8 1/8 1/8 1/8) ou °(1)","voix aléatoires répétées de plus en plus et circulairement","oiseaux/percu aléatoires répétées de plus en plus et circulairement et synchrone aux voix"], lignes: [3258, 3291] },
  22: { titre: "Séquence 22 (2' - 5') --------> cette séquence n'est plus jouée (5-11-2013)", commentaire: ["version pour 16 points groupés         Multi M7","trajectoires circulaires de voix aléatoires répétées parfois doublées par des percus","rythme constant °(1/8 1/8 1/8 1/8)","staccato variables"], lignes: [3314, 3347] },
  23: { titre: "Séquence 23 (2' - 5')", commentaire: ["version pour 16 points groupés         Multi M7","trajectoires circulaires de voix aléatoires longuement répétées","alternées avec petits objets, long staccato","avec accidents de percu"], lignes: [3370, 3392] },
  24: { titre: "Séquence 24 (3' - 5')", commentaire: ["version pour 16 points groupés         Multi M7","trajectoires circulaires de voix aléatoires répétées","trajectoires circulaires de percus répétées désynchronisées"], lignes: [3414, 3446] },
  25: { titre: "Séquence 25 (3' - 6')", commentaire: ["Gouttes 1        Multi M3","version pour 16 points","goutte aigüe même rythme","note moins longue et aigüe rare, rep 2 fois","guiro, rep 2 fois","percu, rep 2 fois"], lignes: [3470, 3572] },
  26: { titre: "Séquence 26 (3' - 6')", commentaire: ["Guirro généralisé","version pour 16 points       Multi M4","avec faux insectes, rep 2 fois"], lignes: [3592, 3685] },
  27: { titre: "Séquence 27 (3' - 6')", commentaire: ["Guirro, oiseaux, triangle en deux coups, faux insectes","version pour 16 points       Multi M8"], lignes: [3704, 3796] },
  28: { titre: "Séquence 28 (4' - 6')", commentaire: ["Gouttes (cécilia) répétées et gong et voix répétées","version pour 16 points       Multi M5","voix soufflée rare","triangle régulier tout canaux"], lignes: [3817, 4132] },
  29: { titre: "Séquence 29 (3' - 8')", commentaire: ["Triangles harmoniques lent et calme, quasi synchrones     Multi M5","avec quelques voix rares et répétées","version pour 16 points"], lignes: [4154, 4243] },
  30: { titre: "Séquence 30 (3' - 6')", commentaire: ["Violons aléatoires alternés côte à côte          Multi M9","version pour 16 points"], lignes: [4265, 4325] },
  31: { titre: "Séquence 31 (3' - 5')", commentaire: ["violons harmoniques lents, quasi synchrones et calmes          Multi M9","version pour 16 points"], lignes: [4347, 4429] },
  32: { titre: "Séquence 32 (3' - 5')", commentaire: ["violons harmoniques lents, synchronisés et calmes 2        Multi M9","version pour 16 points"], lignes: [4453, 4471] },
  33: { titre: "Séquence 33 (3' - 5')", commentaire: ["Fond jour seul","version pour 16 points         Multi M2","avec insectes et oiseaux aléatoire"], lignes: [4492, 4521] },
  34: { titre: "Séquence 34 (3' - 5')", commentaire: ["Rivière seule","version pour 16 points         Multi M2","avec un peu d'insectes et oiseaux aléatoire"], lignes: [4542, 4570] },
  35: { titre: "Séquence 35 (3' - 5')", commentaire: ["version pour 16 points groupés         Multi M7","trajectoires circulaires de guiro longuement répétées, long staccato","avec accidents de percu"], lignes: [4592, 4612] },
  36: { titre: "Séquence 36 (3' - 6')", commentaire: ["2 phrases monorales de percu-castagnet","version pour 16 points         Multi M2","avec insectes et oiseaux aléatoire","avec phrase monocanal de castagnet"], lignes: [4633, 4689] },
});
