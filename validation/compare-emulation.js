#!/usr/bin/env node
/**
 * @file Étape 3 du plan Lisp : compare le banc de la phase 4 et le code d'origine chargé avec
 * l'émulation (MidiShare et CLCE.framework réécrits en Lisp, dossier `lisp/`).
 *
 * Les deux côtés exécutent les mêmes sources de 2013 dans SBCL, avec le même générateur d'aléa
 * et les mêmes graines. Le banc (`validation/lisp/harness.lisp`) remplace la partition `*out*`
 * par une liste ; l'émulation (`lisp/sbcl-banc.lisp`) garde la vraie `midi-score`, ses fonctions
 * S… et ses événements MidiShare. Un écart révèle donc soit une erreur de l'émulation, soit un
 * effet du framework que le banc ne reproduit pas (troncature d'un champ, tri…).
 *
 * Les événements sont comparés bruts, comme des multiensembles : même type, même date, mêmes
 * valeurs. Seul l'ordre à date égale n'est pas comparé, le banc gardant l'ordre d'écriture.
 * Les notes dont la durée sort de 16 bits sont comptées à part (voir {@link matchTruncated}).
 *
 * Usage :
 *
 *     node validation/compare-emulation.js [--seeds N] [--only 2,3,10] [--parties N] [--verbose]
 *
 * Mêmes options que `validation/compare.js`. Il faut SBCL. Code de sortie 1 s'il y a un écart.
 */

import { spawnSync } from 'node:child_process';
import { readFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { cases, runLisp } from './compare.js';

const ROOT = fileURLToPath(new URL('..', import.meta.url));

/**
 * Lance le code d'origine sur l'émulation (`lisp/sbcl-banc.lisp`) pour une liste de cas.
 * @param {Array<string>} specs Cas au format de harness.lisp.
 * @returns {{cases: Array<{case: string, parts: Array<{label: string|null, error: string|null, events: Array<Array<any>>}>}>, caught: number}}
 *   `caught` : erreurs attrapées par MidiShare émulé (tâches, alarmes, pilote).
 * @throws {Error} Si SBCL est absent ou échoue.
 */
export function runEmulation(specs) {
  const dir = mkdtempSync(join(tmpdir(), 'animots-emul-'));
  const file = join(dir, 'emul.json');
  try {
    const r = spawnSync('sbcl', ['--script', join(ROOT, 'lisp/sbcl-banc.lisp'), file, ...specs], { encoding: 'utf8', maxBuffer: 64 << 20 });
    if (r.error) throw new Error(`SBCL introuvable (${r.error.message})`);
    if (r.status !== 0) throw new Error(`SBCL a échoué :\n${r.stderr.split('\n').slice(0, 20).join('\n')}`);
    const data = JSON.parse(readFileSync(file, 'utf8'));
    data.caught = Number(/MidiShare émulé : (\d+)/.exec(r.stderr)?.[1] ?? 0);
    return data;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

/**
 * Compare deux listes d'événements bruts comme des multiensembles.
 * @param {Array<Array<any>>} a Événements du banc.
 * @param {Array<Array<any>>} b Événements de l'émulation.
 * @returns {{equal: boolean, onlyBanc: Array<string>, onlyEmul: Array<string>}} Écarts, triés par date.
 */
export function diffRaw(a, b) {
  const count = new Map();
  for (const e of a) { const k = JSON.stringify(e); count.set(k, (count.get(k) ?? 0) + 1); }
  for (const e of b) { const k = JSON.stringify(e); count.set(k, (count.get(k) ?? 0) - 1); }
  const onlyBanc = [], onlyEmul = [];
  for (const [k, n] of count) {
    for (let i = 0; i < n; i++) onlyBanc.push(k);
    for (let i = 0; i < -n; i++) onlyEmul.push(k);
  }
  const date = (k) => JSON.parse(k)[1];
  onlyBanc.sort((x, y) => date(x) - date(y));
  onlyEmul.sort((x, y) => date(x) - date(y));
  return { equal: onlyBanc.length === 0 && onlyEmul.length === 0, onlyBanc, onlyEmul };
}

/**
 * Apparie les notes qui ne diffèrent que par une durée tronquée à 16 bits. Le champ `dur` d'une
 * note MidiShare est un unsigned short : une durée hors de 0 à 65 535 ticks y est réduite modulo
 * 65 536, puis le Player de 2013 en fait un key-off à date + durée réduite. Le banc garde la
 * durée entière. C'est un effet du format de 2013, non une erreur de l'émulation.
 * @param {Array<string>} onlyBanc Événements seulement au banc (JSON).
 * @param {Array<string>} onlyEmul Événements seulement dans l'émulation (JSON).
 * @returns {{truncated: Array<Array<any>>, onlyBanc: Array<string>, onlyEmul: Array<string>}}
 *   Notes du banc tronquées, et ce qui reste de chaque côté.
 */
export function matchTruncated(onlyBanc, onlyEmul) {
  const emul = onlyEmul.map((k) => JSON.parse(k));
  const truncated = [], restBanc = [];
  for (const k of onlyBanc) {
    const a = JSON.parse(k);
    const i = a[0] !== 'note' ? -1 : emul.findIndex((b) => b && b[0] === 'note'
      && a.every((v, j) => (j === 3 ? ((v % 65536) + 65536) % 65536 === b[3] : v === b[j])));
    if (i >= 0) { emul[i] = null; truncated.push(a); } else restBanc.push(k);
  }
  return { truncated, onlyBanc: restBanc, onlyEmul: onlyEmul.filter((_, i) => emul[i] !== null) };
}

/**
 * Résultat de la comparaison d'un cas.
 * @typedef {object} CaseResult
 * @property {string} spec
 * @property {boolean} equal Aucun écart.
 * @property {Array<string>} problems Descriptions des écarts.
 * @property {number} events Nombre d'événements comparés (côté banc).
 * @property {Array<Array<any>>} truncated Notes du banc dont la durée sort de 16 bits (voir {@link matchTruncated}).
 */

/**
 * Compare le banc et l'émulation sur une liste de cas.
 * @param {Array<string>} specs
 * @returns {{results: Array<CaseResult>, caught: number}}
 */
export function compareEmulation(specs) {
  const banc = runLisp(specs);
  const emul = runEmulation(specs);
  const results = banc.cases.map((c, i) => {
    const e = emul.cases[i];
    const problems = [];
    let events = 0;
    const truncated = [];
    if (!e || e.case !== c.case) return { spec: c.case, equal: false, problems: ['cas absent de l\'émulation'], events, truncated };
    if (e.parts.length !== c.parts.length) problems.push(`${c.parts.length} parties au banc, ${e.parts.length} dans l'émulation`);
    c.parts.forEach((bp, k) => {
      const ep = e.parts[k];
      if (!ep) return;
      const where = c.parts.length > 1 ? `partie ${k + 1} : ` : '';
      events += bp.events.length;
      if (bp.label !== ep.label) problems.push(`${where}nom « ${bp.label} » au banc, « ${ep.label} » dans l'émulation`);
      if (bp.error !== ep.error) problems.push(`${where}erreur « ${bp.error} » au banc, « ${ep.error} » dans l'émulation`);
      const raw = diffRaw(bp.events, ep.events);
      const d = matchTruncated(raw.onlyBanc, raw.onlyEmul);
      truncated.push(...d.truncated);
      if (d.onlyBanc.length || d.onlyEmul.length) {
        problems.push(`${where}${d.onlyBanc.length} événement(s) seulement au banc, ${d.onlyEmul.length} seulement dans l'émulation`
          + `\n      banc : ${d.onlyBanc.slice(0, 4).join(' ') || '—'}\n      émul : ${d.onlyEmul.slice(0, 4).join(' ') || '—'}`);
      }
    });
    return { spec: c.case, equal: problems.length === 0, problems, events, truncated };
  });
  return { results, caught: emul.caught };
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const arg = (name, def) => { const i = process.argv.indexOf(name); return i < 0 ? def : process.argv[i + 1]; };
  const seeds = Number(arg('--seeds', 5));
  const only = (arg('--only', '') || '').split(',').filter(Boolean).map(Number);
  const parties = Number(arg('--parties', 12));
  const verbose = process.argv.includes('--verbose');
  const t0 = Date.now();
  const { results, caught } = compareEmulation(cases({ seeds, only, parties }));
  const bad = results.filter((r) => !r.equal);
  for (const r of results) {
    const tr = r.truncated.length ? ` ; ${r.truncated.length} note(s) de durée tronquée à 16 bits` : '';
    if (!r.equal || verbose || tr) console.log(`${r.equal ? 'identique' : 'ÉCART    '}  ${r.spec}  (${r.events} événements${tr})${r.problems.map((p) => `\n    ${p}`).join('')}`);
  }
  const allTruncated = results.flatMap((r) => r.truncated);
  if (allTruncated.length) {
    const durs = [...new Set(allTruncated.map((n) => n[3]))].sort((x, y) => x - y);
    console.log(`\nDurées tronquées par le champ de 16 bits (effet de 2013, absent du banc) : ${allTruncated.length} notes,`
      + ` durées ${durs.slice(0, 8).join(', ')}${durs.length > 8 ? '…' : ''} ticks`);
  }
  const total = results.reduce((a, r) => a + r.events, 0);
  console.log(`\n${results.length} cas, ${total} événements comparés : ${results.length - bad.length} identiques, ${bad.length} avec écart`
    + ` (${((Date.now() - t0) / 1000).toFixed(1)} s ; erreurs attrapées par MidiShare émulé : ${caught})`);
  process.exit(bad.length ? 1 : 0);
}
