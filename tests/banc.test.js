/**
 * @file Banc d'essai des séquences : calcul isolé, résumé, extrait, couverture par un SoundFont
 * (piece/gerland/banc.js, output/soundfont-touches.js), et cohérence de l'onglet Séquences de
 * ui/index.html avec ui/banc.js.
 */

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { seed, rnd, G, Score, PPQ, sharedGenerators, shareGen, useGen, getRandomState, random } from '../core/index.js';
import { SEQUENCES, INFOS } from '../piece/gerland/sequences/index.js';
import { DUREES } from '../piece/gerland/config.js';
import { calculSequence, infoSequence, resume, extrait, nomCanal, couverture, AVERTISSEMENTS_CONNUS } from '../piece/gerland/banc.js';
import { lireTouches, aEchantillon } from '../output/soundfont-touches.js';
import { writeSoundFont } from '../scripts/soundfont.js';
import { sineSample } from './soundfont-fixture.js';

test('INFOS : titre, commentaire d’origine et lignes du source pour les 36 séquences', () => {
  assert.equal(Object.keys(INFOS).length, 36);
  for (let n = 1; n <= 36; n++) {
    assert.match(INFOS[n].titre, new RegExp(`^Séquence ${n} \\(`), `séquence ${n}`);
    assert.ok(INFOS[n].commentaire.length > 0, `séquence ${n} : commentaire vide`);
    assert.ok(INFOS[n].lignes[0] < INFOS[n].lignes[1]);
  }
  assert.deepEqual(INFOS[1].commentaire, ['Silence']);
});

test('infoSequence : durées de g-parties, et poids qui totalisent les 56 parties d’un cycle', () => {
  assert.deepEqual(infoSequence(3).duree, DUREES[3]);
  assert.equal(infoSequence(17).poids, 0);
  assert.equal(infoSequence(22).poids, 0);
  let total = 0;
  for (let n = 1; n <= 36; n++) total += infoSequence(n).poids;
  assert.equal(total, 56);
  assert.throws(() => infoSequence(37), /inconnue/);
});

test('calculSequence : même partition que le calcul direct de scripts/export-mid.js d’avant', () => {
  for (const [n, graine] of [[2, 2013], [14, 7], [29, 3], [36, 11]]) {
    seed(graine);
    sharedGenerators.reset();
    const direct = new Score();
    SEQUENCES[n](direct, G(0), rnd(...DUREES[n]));
    const c = calculSequence(n, { graine });
    assert.equal(c.erreur, null);
    assert.deepEqual(c.score.messages(), direct.messages(), `séquence ${n}, graine ${graine}`);
    assert.ok(c.fin >= DUREES[n][0] && c.fin <= DUREES[n][1]);
  }
});

test('calculSequence : fin fixée, fin évaluée deux fois par la séquence 1, essais, inconnus', () => {
  const fixe = calculSequence(5, { graine: 1, fin: 30 });
  // la séquence reçoit la fin fixée ; ses notes longues peuvent sonner bien au-delà, comme en Lisp
  assert.ok(fixe.fins.length > 0 && fixe.fins.every((v) => v === 30));
  assert.ok(fixe.score.end > 0);
  // graine 7 : partie vide (AGENTS.md, « Parties vides »)
  const vide = calculSequence(1, { graine: 7 });
  assert.equal(vide.fins.length, 2);
  assert.ok(vide.fins[1] > vide.fins[0]);
  assert.equal(vide.score.end, 0);
  const essai = calculSequence('cercle1', { graine: 1 });
  assert.equal(essai.fin, null);
  assert.ok(essai.score.notes().length > 0);
  assert.throws(() => calculSequence(0), /inconnu/);
});

test('resume : séquence 21, port C de l’anomalie connue, multi M7', () => {
  const r = resume(calculSequence(21, { graine: 4 }).score);
  assert.deepEqual(r.ports, [0, 1, 2]);
  assert.equal(r.multi, 'm7');
  assert.deepEqual(r.groupes, { A: [1], B: [5] });
  assert.ok(r.avertissements.length > 0);
  assert.deepEqual(r.inconnus, []);
  assert.ok(AVERTISSEMENTS_CONNUS.some((re) => re.test(r.avertissements[0])));
  assert.ok([...r.parCanal.keys()].some((k) => k.startsWith('C')));
});

test('resume : polyphonie, plages et notes par canal sur une partition écrite à la main', () => {
  const sc = new Score();
  sc.cc(0, 0, 0, 9, 2); sc.cc(0, 1, 0, 9, 4);
  sc.pAbs(PPQ); sc.note(0, 60, 2 * PPQ, 80);   // A1, de 1 à 3
  sc.pAbs(2 * PPQ); sc.note(17, 72, PPQ, 100); // B2, de 2 à 3 : deux notes tenues
  sc.pAbs(3 * PPQ); sc.note(0, 50, PPQ, 30);   // A1, à 3 : la première est déjà relâchée
  const r = resume(sc);
  assert.equal(r.notes, 3);
  assert.equal(r.polyphonie, 2);
  assert.deepEqual(r.hauteurs, [50, 72]);
  assert.deepEqual(r.velocites, [30, 100]);
  assert.deepEqual([...r.parCanal], [['A1', 2], ['B2', 1]]);
  assert.equal(r.multi, 'm5');
  assert.equal(nomCanal(2, 3), 'C4');
});

test('extrait : CC9 ramenés au début, notes antérieures omises, le reste avancé', () => {
  const { score } = calculSequence(3, { graine: 2013 });
  assert.deepEqual(extrait(score, 0).messages(), score.messages());
  const depuis = 60 * PPQ;
  const ex = extrait(score, depuis);
  const cc9 = (s) => s.messages().filter((m) => m.kind === 'cc' && m.data[1] === 9);
  assert.equal(cc9(ex).length, cc9(score).length);
  assert.ok(cc9(ex).every((m) => m.tick === 0));
  const apres = score.notes().filter((n) => n.tick >= depuis);
  assert.deepEqual(ex.notes().map((n) => [n.tick, n.port, n.chan, n.pitch]), apres.map((n) => [n.tick - depuis, n.port, n.chan, n.pitch]));
  assert.equal(ex.end, score.end - depuis);
  assert.equal(ex.label, score.label);
});

test('calculSequence : sans effet sur l’aléa ni sur les flux partagés de l’installation', () => {
  sharedGenerators.reset();
  seed(42);
  random(10);
  const etat = getRandomState();
  shareGen('n1', G(7));
  const lecteur = useGen('n1');
  calculSequence(3, { graine: 2013 }); // la séquence 3 partage elle-même un flux « n1 »
  assert.equal(getRandomState(), etat);
  assert.equal(lecteur({}), 7);
  sharedGenerators.reset();
});

/**
 * SoundFont de test : zones globales, plages de touches et de vélocités, instrument sans
 * échantillon, preset sur la banque 16 (enceinte B1).
 * @returns {Buffer}
 */
function soundfontTest() {
  const { smpl, shdr } = sineSample();
  const sample = [53, 0], kr = (lo, hi) => [43, lo | (hi << 8)], vr = (lo, hi) => [44, lo | (hi << 8)];
  const instruments = [
    // zone globale (sans échantillon) : touches 0 à 59 par défaut ; touche 60 seulement de 100 à 127
    { name: 'bas', zones: [{ gens: [kr(0, 59)], mods: [] }, { gens: [sample], mods: [] }, { gens: [kr(60, 60), vr(100, 127), sample], mods: [] }] },
    { name: 'vide', zones: [{ gens: [kr(0, 127)], mods: [] }] },
  ];
  const presets = [
    { name: 'A1 P1', program: 0, bank: 0, zones: [{ gens: [kr(10, 127), [41, 0]], mods: [] }] },
    { name: 'A1 P2', program: 1, bank: 0, zones: [{ gens: [[41, 1]], mods: [] }] },
    { name: 'B1 P4', program: 3, bank: 16, zones: [{ gens: [[41, 0]], mods: [] }] },
  ];
  return writeSoundFont({ info: new Map([['INAM', Buffer.from('test\0')]]), smpl, sm24: null, shdr, presets, instruments });
}

test('lireTouches : zones globales, intersection preset et instrument, vélocités, preset absent', () => {
  const t = lireTouches(soundfontTest());
  assert.equal(t.presets.size, 3);
  assert.equal(aEchantillon(t, 0, 0, 5, 64), false, 'hors de la plage du preset');
  assert.equal(aEchantillon(t, 0, 0, 30, 64), true, 'plage héritée de la zone globale');
  assert.equal(aEchantillon(t, 0, 0, 60, 64), false, 'vélocité trop faible');
  assert.equal(aEchantillon(t, 0, 0, 60, 110), true);
  assert.equal(aEchantillon(t, 0, 0, 61, 110), false);
  assert.equal(aEchantillon(t, 0, 1, 30, 64), false, 'instrument sans échantillon');
  assert.equal(aEchantillon(t, 16, 3, 5, 64), true);
  assert.equal(aEchantillon(t, 1, 0, 30, 64), null, 'preset absent');
  const u8 = new Uint8Array(soundfontTest()); // ArrayBuffer ou Uint8Array, comme dans le navigateur
  assert.equal(aEchantillon(lireTouches(u8.buffer.slice(u8.byteOffset, u8.byteOffset + u8.byteLength)), 0, 0, 30, 64), true);
  assert.throws(() => lireTouches(new Uint8Array(16)), /pas un fichier SF2/);
});

test('couverture : banque de l’enceinte, groupe du CC9 au fil du temps, port C à part', () => {
  const t = lireTouches(soundfontTest());
  const f = (b, p, k, v) => aEchantillon(t, b, p, k, v);
  const sc = new Score();
  sc.pAbs(PPQ); sc.note(0, 30, PPQ, 80);       // A1, P1 avant tout CC9 : a un échantillon
  sc.cc(2 * PPQ, 0, 0, 9, 2);                   // A1 passe en P2 (instrument vide) à la date 2
  sc.pAbs(2 * PPQ); sc.note(0, 30, PPQ, 80);   // même date que le CC9 : P2, muette
  sc.cc(0, 1, 0, 9, 4);                         // B1 en P4 : banque 16, programme 3
  sc.pAbs(3 * PPQ); sc.note(16, 20, PPQ, 80);  // B1 : a un échantillon
  sc.pAbs(3 * PPQ); sc.note(1, 30, PPQ, 80);   // A2 : banque 1 absente du SoundFont
  sc.pAbs(4 * PPQ); sc.note(32, 30, PPQ, 80);  // port C : ignoré
  const c = couverture(sc, f);
  assert.equal(c.notes, 4);
  assert.equal(c.sonnent, 2);
  assert.equal(c.portC, 1);
  assert.deepEqual(c.manques.map((m) => [m.port, m.groupe, m.notes, m.touches, m.sansPreset]), [['A', 2, 1, [30], false], ['A', 1, 1, [30], true]]);
  assert.equal(c.muettes.size, 2);
  assert.ok([...c.muettes].every((n) => n.tick >= 2 * PPQ && n.port === 0));
});

test('ui/index.html : tous les identifiants de ui/banc.js et de ui/app.js, sans doublon', () => {
  const html = readFileSync(new URL('../ui/index.html', import.meta.url), 'utf8');
  const ids = [...html.matchAll(/\sid="([\w-]+)"/g)].map((m) => m[1]);
  assert.deepEqual(ids.filter((id, k) => ids.indexOf(id) !== k), [], 'identifiants en double');
  for (const f of ['banc.js', 'app.js']) {
    const js = readFileSync(new URL(`../ui/${f}`, import.meta.url), 'utf8');
    const used = new Set([...js.matchAll(/(?:\$|champ)\('([\w-]+)'\)/g)].map((m) => m[1]));
    assert.ok(used.size > 10, f);
    for (const id of used) assert.ok(ids.includes(id), `#${id} (ui/${f}) absent de ui/index.html`);
  }
  // l'onglet Séquences est fermé au chargement : une machine d'installation ne le voit pas
  assert.match(html, /id="onglet-sequences"[^>]*\shidden/);
});
