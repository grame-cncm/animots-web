/**
 * @file Code Lisp d'origine sur l'émulation de MidiShare (`lisp/`) : chargement complet.
 *
 * Vérifie que tous les fichiers listés par `lisp/charge-animots.lisp` existent, puis, si `sbcl`
 * est installé, que le chargement réussit sous SBCL et laisse CLCE dans l'état attendu
 * (`lisp/sbcl-charge.lisp` : application « clce » ouverte et connectée, `*out*`, Prorythme,
 * Gerland et le lecteur de 2013 chargés, une note et une fonction différée jouées par CLCE),
 * et que les tests unitaires de l'émulation de MidiShare passent (`lisp/sbcl-midishare.lisp`).
 * Sans SBCL, ces tests sont signalés comme sautés.
 * LispWorks, lui, ne se pilote pas en ligne de commande : on y charge le même fichier à la main.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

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
  assert.ok(verifications.length >= 38, sortie);
  assert.ok(verifications.every((l) => l.startsWith('  ok')), sortie);
});
