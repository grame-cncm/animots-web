/**
 * @file Code Lisp d'origine sur l'émulation de MidiShare (`lisp/`) : chargement complet.
 *
 * Vérifie que tous les fichiers listés par `lisp/charge-animots.lisp` existent, puis, si `sbcl`
 * est installé, que le chargement réussit sous SBCL et laisse CLCE dans l'état attendu
 * (`lisp/sbcl-charge.lisp` : application « clce » ouverte et connectée, `*out*`, Prorythme,
 * Gerland et le lecteur de 2013 chargés, une note et une fonction différée jouées par CLCE),
 * que les tests unitaires de l'émulation de MidiShare, de CLCE.framework et de la bibliothèque
 * Player passent (`lisp/sbcl-midishare.lisp`, `lisp/sbcl-score.lisp`, `lisp/sbcl-player.lisp`,
 * ce dernier avec des parties de Gerland jouées par `player1`), et que la partition `*out*` calculée sur
 * l'émulation est celle du banc de la phase 4, sur une graine (`validation/compare-emulation.js` ;
 * la comparaison complète, sur 20 graines, se lance à la main).
 * Sans SBCL, ces tests sont signalés comme sautés.
 * LispWorks, lui, ne se pilote pas en ligne de commande : on y charge le même fichier à la main.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { cases } from '../validation/compare.js';
import { compareEmulation } from '../validation/compare-emulation.js';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const HAS_SBCL = !spawnSync('sbcl', ['--version'], { encoding: 'utf8' }).error;

test('chaque fichier listé par charge-animots.lisp existe', () => {
  const texte = readFileSync(join(ROOT, 'lisp', 'charge-animots.lisp'), 'utf8');
  const entrees = [...texte.matchAll(/\(:(emul|ancien|source) "([^"]+)"\)/g)];
  assert.ok(entrees.length >= 25, `seulement ${entrees.length} fichiers listés`);
  const absents = entrees
    .map(([, genre, chemin]) => join(ROOT, genre === 'source' ? 'source' : 'lisp', chemin))
    .filter((p) => !existsSync(p));
  assert.deepEqual(absents, []);
});

test('SBCL charge CLCE, Prorythme et Gerland sur l’émulation', { skip: HAS_SBCL ? false : 'sbcl absent' }, () => {
  const r = spawnSync('sbcl', ['--script', join(ROOT, 'lisp', 'sbcl-charge.lisp')], { encoding: 'utf8', timeout: 120000 });
  const sortie = `${r.stdout}${r.stderr}`;
  assert.equal(r.status, 0, sortie);
  const verifications = sortie.split('\n').filter((l) => /^ {2}(ok|ÉCHEC)/.test(l));
  assert.equal(verifications.length, 8, sortie);
  assert.ok(verifications.every((l) => l.startsWith('  ok')), sortie);
});

test('émulation de MidiShare : tests unitaires sous SBCL', { skip: HAS_SBCL ? false : 'sbcl absent' }, () => {
  const r = spawnSync('sbcl', ['--script', join(ROOT, 'lisp', 'sbcl-midishare.lisp')], { encoding: 'utf8', timeout: 120000 });
  const sortie = `${r.stdout}${r.stderr}`;
  assert.equal(r.status, 0, sortie);
  const verifications = sortie.split('\n').filter((l) => /^ {2}(ok|ÉCHEC)/.test(l));
  assert.ok(verifications.length >= 39, sortie);
  assert.ok(verifications.every((l) => l.startsWith('  ok')), sortie);
});

test('émulation de CLCE.framework : tests unitaires sous SBCL (essai du C reconstruit)', { skip: HAS_SBCL ? false : 'sbcl absent' }, () => {
  const r = spawnSync('sbcl', ['--script', join(ROOT, 'lisp', 'sbcl-score.lisp')], { encoding: 'utf8', timeout: 120000 });
  const sortie = `${r.stdout}${r.stderr}`;
  assert.equal(r.status, 0, sortie);
  const verifications = sortie.split('\n').filter((l) => /^ {2}(ok|ÉCHEC)/.test(l));
  assert.ok(verifications.length >= 99, sortie);
  assert.ok(verifications.every((l) => l.startsWith('  ok')), sortie);
});

test('émulation de la bibliothèque Player : tests sous SBCL, parties de Gerland jouées par player1', { skip: HAS_SBCL ? false : 'sbcl absent' }, () => {
  const r = spawnSync('sbcl', ['--script', join(ROOT, 'lisp', 'sbcl-player.lisp')], { encoding: 'utf8', timeout: 120000 });
  const sortie = `${r.stdout}${r.stderr}`;
  assert.equal(r.status, 0, sortie);
  const verifications = sortie.split('\n').filter((l) => /^ {2}(ok|ÉCHEC)/.test(l));
  assert.ok(verifications.length >= 24, sortie);
  assert.ok(verifications.every((l) => l.startsWith('  ok')), sortie);
});

test('*out* calculé sur l’émulation : identique au banc de la phase 4 (36 séquences, essais, parties)', { skip: HAS_SBCL ? false : 'sbcl absent' }, () => {
  const { results } = compareEmulation(cases({ seeds: 1, only: [], parties: 3 }));
  const ecarts = results.filter((r) => !r.equal);
  assert.equal(results.length, 43);
  assert.deepEqual(ecarts.map((r) => `${r.spec} : ${r.problems.join(' ; ')}`), []);
  // seule la séquence 12 a des notes de plus de 65 535 ticks, que le champ de 16 bits tronque
  const tronquees = results.filter((r) => r.truncated.length).map((r) => r.spec);
  assert.deepEqual(tronquees, ['seq:12:1:277']);
});
