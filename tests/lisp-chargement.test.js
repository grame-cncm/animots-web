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
 * Sur macOS, avec `@julusian/midi`, le pilote CoreMIDI est essayé pour de vrai : des messages muets
 * envoyés sur deux sources virtuelles sont reçus par un moniteur (`validation/coremidi-essai.js`).
 * Une courte session de Gerland est jouée en temps réel, sortie muette (`lisp/sbcl-session.lisp`) :
 * parties enchaînées par les minuteries, journal d'essai sans ligne « ATTENTION ». Une courte
 * endurance accélérée fait enchaîner des parties en horloge simulée (`lisp/sbcl-endurance.lisp`),
 * puis vérifie que l'outil trouve l'arrêt de la chaîne et la boucle à vide qu'on lui simule.
 * Sans SBCL, ces tests sont signalés comme sautés.
 * LispWorks, lui, ne se pilote pas en ligne de commande : on y charge le même fichier à la main.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { cases } from '../validation/compare.js';
import { compareEmulation } from '../validation/compare-emulation.js';
import { loadMidi, runCoremidiTrial, summarize } from '../validation/coremidi-essai.js';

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
  assert.equal(verifications.length, 9, sortie);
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

test('session de Gerland en temps réel, sortie muette : parties jouées, journal sans « ATTENTION »', { skip: HAS_SBCL ? false : 'sbcl absent' }, () => {
  const dossier = mkdtempSync(join(tmpdir(), 'animots-session-'));
  try {
    const r = spawnSync('sbcl', ['--script', join(ROOT, 'lisp', 'sbcl-session.lisp'), '--minutes', '0.15', '--periode', '3',
      '--graine', '7', '--dossier', dossier, '--journal', join(dossier, 'essai.log')], { encoding: 'utf8', timeout: 120000 });
    const sortie = `${r.stdout}${r.stderr}`;
    assert.equal(r.status, 0, sortie.slice(-2000));
    const journal = readFileSync(join(dossier, 'essai.log'), 'utf8');
    const bilan = journal.split('\n').find((l) => l.includes('bilan :'));
    assert.ok(bilan, journal);
    assert.match(bilan, /erreurs 0 ; .* notes tenues 0$/);
    assert.ok(!journal.includes('ATTENTION'), journal);
    // le journal de Gerland (une entrée par partie) est écrit dans le dossier donné
    assert.match(readFileSync(join(dossier, 'animots-session'), 'latin1'), /NUM :\s+0,/);
  } finally {
    rmSync(dossier, { recursive: true, force: true });
  }
});

/**
 * Lance l'endurance accélérée sous SBCL, avec ARGS, dans un dossier temporaire.
 * @param {Array<string>} args Options de `lisp/sbcl-endurance.lisp`.
 * @returns {{status: number|null, sortie: string}}
 */
function endurance(args) {
  const dossier = mkdtempSync(join(tmpdir(), 'animots-endurance-'));
  try {
    const r = spawnSync('sbcl', ['--script', join(ROOT, 'lisp', 'sbcl-endurance.lisp'), '--dossier', dossier, ...args],
      { encoding: 'utf8', timeout: 120000 });
    return { status: r.status, sortie: `${r.stdout}${r.stderr}` };
  } finally {
    rmSync(dossier, { recursive: true, force: true });
  }
}

test('endurance accélérée de Gerland en horloge simulée : parties enchaînées, aucun problème', { skip: HAS_SBCL ? false : 'sbcl absent' }, () => {
  // minuteries sans retard : la marge de msh-seq-all-duration laisse le lecteur s'arrêter avant
  // la partie suivante, qui serait sinon refusée une fois sur deux
  const { status, sortie } = endurance(['--graines', '3', '--depuis', '6', '--parties', '40', '--memoire', '10', '--retard', '0']);
  assert.equal(status, 0, sortie.slice(-3000));
  assert.match(sortie, /^120 parties, 3 graines, /m);
  assert.match(sortie, /partitions refusées par le lecteur \(silence de la durée de la précédente\) : 0$/m);
  assert.match(sortie, /^aucun problème$/m);
  assert.ok(!sortie.includes('ATTENTION'), sortie);
});

test('endurance accélérée : l’outil trouve l’arrêt de la chaîne, la boucle à vide et les silences', { skip: HAS_SBCL ? false : 'sbcl absent' }, () => {
  const arret = endurance(['--graines', '1', '--parties', '20', '--panne', 'arret']);
  assert.equal(arret.status, 1, arret.sortie.slice(-3000));
  assert.match(arret.sortie, /ATTENTION endurance : arrêt : graine 1 : la partie suivante n'est plus programmée après 5 parties/);
  const vide = endurance(['--graines', '1', '--parties', '150', '--panne', 'vide']);
  assert.equal(vide.status, 1, vide.sortie.slice(-3000));
  assert.match(vide.sortie, /ATTENTION endurance : boucle à vide : graine 1 : 101 parties vides de suite/);
  // sans la marge de msh-seq-all-duration, la minuterie de next-sequence passe avant la fin du lecteur
  const sansMarge = endurance(['--graines', '1', '--parties', '10', '--retard', '0', '--marge', '0']);
  assert.equal(sansMarge.status, 1, sansMarge.sortie.slice(-3000));
  assert.match(sansMarge.sortie, /partitions refusées par le lecteur \(silence de la durée de la précédente\) : 5$/m);
  assert.match(sansMarge.sortie, /ATTENTION endurance : partie interrompue : /);
});

const HAS_COREMIDI = HAS_SBCL && process.platform === 'darwin' && (await loadMidi()) !== null;

test('pilote CoreMIDI : messages muets reçus sur les sources virtuelles, à leur date', { skip: HAS_COREMIDI ? false : 'macOS, SBCL et @julusian/midi requis' }, async () => {
  const trial = await runCoremidiTrial({ count: 20, step: 20 });
  const s = summarize(trial);
  assert.deepEqual([trial.errors, s.matched, s.wrongBytes, s.missing, s.extra], [0, 20, 0, 0, 0]);
  // à leur date : seuil large, les tests tournent en parallèle
  assert.ok(s.median < 25, `retard médian ${s.median} ms`);
});

test('pilote CoreMIDI : un horodatage futur est respecté (avance de 40 ms)', { skip: HAS_COREMIDI ? false : 'macOS, SBCL et @julusian/midi requis' }, async () => {
  const s = summarize(await runCoremidiTrial({ count: 10, step: 20, advance: 40 }));
  assert.equal(s.matched, 10);
  // une charge ne peut que retarder : la borne basse suffit à montrer que l'avance est appliquée
  assert.ok(s.min >= 35, `retard minimal ${s.min} ms`);
});
