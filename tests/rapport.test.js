/**
 * @file Tests du bilan de journal (scripts/rapport.js) : journal sain, puis chaque signal
 * d'alerte (relance, arrêt inattendu, alerte, mémoire au-dessus du chargement, tas en hausse, retard,
 * journal muet), et le RSS qui oscille sous macOS sans donner d'alerte.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { analyser, formatBilan } from '../scripts/rapport.js';

/**
 * Ligne de journal datée.
 * @param {number} heures Heures depuis le début.
 * @param {string} texte
 * @returns {string}
 */
const ligne = (heures, texte) => `${new Date(Date.UTC(2026, 10, 27) + heures * 3600000).toISOString()}  ${texte}`;

/**
 * Ligne de mesures.
 * @param {number} heures
 * @param {number} rss Mémoire (Mo).
 * @param {number} [retard=1.2] Retard maximal (ms).
 * @param {number} [tas=8] Tas JavaScript (Mo).
 * @returns {string}
 */
const mesure = (heures, rss, retard = 1.2, tas = 8) => ligne(heures, `mesures : mémoire ${rss} Mo (tas ${tas.toFixed(1)} Mo), 10 parties calculées en ${heures.toFixed(2)} h, 4 notes actives, retard maximal ${retard} ms`);

/**
 * Journal de 24 heures, mesures toutes les 10 minutes.
 * @param {(h: number) => number} rss Mémoire en fonction de l'heure.
 * @param {(h: number) => number} [tas] Tas en fonction de l'heure (8 Mo par défaut).
 * @returns {Array<string>}
 */
function journal(rss, tas = () => 8) {
  const l = [ligne(0, 'démarrage, graine 2013'), ligne(0, 'partie 1 : SEQUENCE 1, 0:25, aléa 7dd')];
  for (let k = 1; k <= 144; k++) l.push(mesure(k / 6, rss(k / 6), 1.2, tas(k / 6)));
  l.push(ligne(24.01, 'partie 2 : SEQUENCE 29, 3:19, aléa 7dd'), ligne(24.02, 'arrêt (SIGTERM) ; 1000 messages envoyés, retard maximal 3.0 ms'));
  return l;
}

test('journal sain de 24 h : aucun signal, tendance de mémoire calculée', () => {
  const b = analyser(journal(() => 120).join('\n'));
  assert.deepEqual(b.signaux, [], formatBilan(b));
  assert.equal(b.demarrages, 1);
  assert.equal(b.parties, 2);
  assert.equal(b.mesures.length, 144);
  assert.ok(Math.abs(b.croissance) < 1e-9);
  assert.ok(Math.abs(b.croissanceTas) < 1e-9);
  assert.equal(b.mesures.filter((x) => x.chargement).length, 6, 'la première heure est le chargement');
  assert.equal(b.retardMax, 3);
});

test('signaux : relance, arrêt inattendu, alerte, mémoire au-dessus du chargement, retard, journal muet', () => {
  const l = journal((h) => 100 + h); // 101 Mo au plus pendant le chargement, 124 Mo à la fin
  l.splice(40, 0, ligne(6.6, '  ATTENTION : la partie précédente est restée muette malgré 120 notes'));
  l.splice(60, 30); // cinq heures sans aucune ligne
  l.push(ligne(24.1, 'démarrage, graine 77 (démarrage n° 2 de ce journal)'), mesure(24.2, 130, 80), ligne(24.3, 'arrêt (fin) ; 10 messages envoyés'));
  const b = analyser(l.join('\n'));
  const s = b.signaux.join('\n');
  assert.match(s, /1 relance/);
  assert.match(s, /arrêt\(s\) inattendu\(s\) : fin/);
  assert.match(s, /1 alerte\(s\) « ATTENTION »/);
  assert.match(s, /mémoire \(RSS\) montée à 1\d\d(\.\d+)? Mo après le chargement, au-dessus du pic du chargement \(101 Mo\)/);
  assert.doesNotMatch(s, /tas JavaScript/);
  assert.match(s, /messages jusqu'à 80\.0 ms en retard/);
  assert.match(s, /journal muet pendant [\d.]+ min/);
});

test('tas JavaScript en hausse : signal, même avec un RSS stable', () => {
  const b = analyser(journal(() => 120, (h) => 10 + h / 4).join('\n')); // + 6 Mo par jour sur environ 13 Mo
  assert.match(b.signaux.join('\n'), /tas JavaScript en hausse de [\d.]+ % par jour/);
  assert.equal(b.signaux.length, 1, formatBilan(b));
});

test('RSS qui oscille sous le pic du chargement (compression de macOS) : aucun signal', () => {
  // profil de l'essai du 28 novembre 2026 : 300 Mo au chargement, puis le RSS descend vers 40 Mo
  // et remonte à 150 Mo en fin d'essai, tas stable ; une régression sur le RSS y voyait +49 % par jour
  const rss = (h) => (h <= 1 ? 300 : h < 13 ? 110 - 6 * (h - 1) : 40 + 10 * (h - 13));
  const tas = (h) => 9 + 9 * ((h * 1.3) % 1); // dents de scie du ramasse-miettes
  const b = analyser(journal(rss, tas).join('\n'));
  assert.deepEqual(b.signaux, [], formatBilan(b));
  assert.ok(b.croissance > 0.10, 'la tendance du RSS reste affichée, sans alerte');
  assert.match(formatBilan(b), /pic du chargement 300 Mo, max ensuite 1\d\d(\.\d+)? Mo/);
});

test('moins de six heures de mesures : pas de tendance, pas de signal de mémoire', () => {
  const l = [ligne(0, 'démarrage, graine 1'), mesure(0.5, 300), mesure(1, 200), mesure(1.5, 100, 1.2, 8), mesure(2, 150, 1.2, 30), ligne(2, 'arrêt (durée de 7200 s atteinte) ; 1 messages envoyés')];
  const b = analyser(l.join('\n'));
  assert.equal(b.croissance, null);
  assert.equal(b.croissanceTas, null);
  assert.deepEqual(b.signaux, []);
});

test('RSS au-dessus du pic du chargement : signal même sur un essai court, pour chaque démarrage', () => {
  const l = [
    ligne(0, 'démarrage, graine 1'), mesure(0.5, 300), mesure(1.5, 310),
    ligne(2, 'démarrage, graine 2 (démarrage n° 2 de ce journal)'), mesure(2.5, 250), mesure(3.5, 200),
  ];
  const b = analyser(l.join('\n'));
  assert.deepEqual(b.depassements, [{ pic: 300, max: 310 }]);
  assert.match(b.signaux.join('\n'), /montée à 310 Mo après le chargement, au-dessus du pic du chargement \(300 Mo\)/);
});
