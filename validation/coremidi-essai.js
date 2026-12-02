#!/usr/bin/env node
/**
 * @file Étape 5 du plan Lisp : essai réel du pilote CoreMIDI de l'émulation de MidiShare
 * (`lisp/emul/coremidi.lisp`), sous SBCL, écouté par un moniteur MIDI (`@julusian/midi`).
 *
 * `lisp/sbcl-coremidi.lisp` ouvre le pilote, puis envoie par MidiShare des messages muets
 * (key-off et key-on de vélocité nulle) sur les ports 0 et 1. Pour chaque message, il donne
 * l'instant prévu en nanosecondes de `CLOCK_MONOTONIC_RAW`. Le moniteur date chaque réception par
 * `process.hrtime`, qui lit la même horloge sur macOS (`mach_continuous_time` ; ni
 * `mach_absolute_time`, qui ne compte pas les mises en veille, ni `CLOCK_MONOTONIC`). L'écart entre
 * les deux est le retard réel : horloge de l'émulation, pilote, CoreMIDI et moniteur compris.
 *
 * Avec `--avance`, chaque paquet porte l'horodatage de sa date plus l'avance. Si le message
 * arrive avec ce retard, CoreMIDI respecte l'horodatage ; s'il arrive tout de suite, CoreMIDI le
 * transmet sans attendre, et c'est au récepteur (Kontakt) de le respecter.
 *
 * Le gestionnaire IAC de macOS change un key-on de vélocité nulle en key-off de vélocité 64 ; les
 * sources virtuelles transmettent les octets tels quels. Cette conversion est comptée à part.
 *
 * Avec `--charge`, un autre fil de SBCL sature le ramasse-miettes pendant l'essai : l'horloge de
 * l'émulation prend alors du retard, que l'avance doit absorber.
 *
 * Usage :
 *
 *     node validation/coremidi-essai.js [--cibles "IAC Bus 1,IAC Bus 2"] [--avance MS] [--nombre N] [--pas MS] [--charge]
 *
 * Il faut macOS, SBCL et `@julusian/midi`. Aucun son : les messages sont muets.
 */

import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const ROOT = fileURLToPath(new URL('..', import.meta.url));

/**
 * Charge `@julusian/midi`, dépendance facultative.
 * @returns {Promise<any|null>} Le module, ou null s'il est absent.
 */
export async function loadMidi() {
  try {
    const m = await import('@julusian/midi');
    return m.default ?? m;
  } catch {
    return null;
  }
}

/**
 * Lance l'essai et recueille les messages prévus et reçus.
 * @param {object} [options]
 * @param {Array<string>} [options.targets] Parties des noms de destinations existantes (bus IAC) ;
 *   sans elles, le pilote crée des sources virtuelles.
 * @param {number} [options.advance=0] Avance de l'horodatage, en ms.
 * @param {number} [options.count=40] Nombre de messages.
 * @param {number} [options.step=25] Écart entre deux messages, en ms.
 * @param {boolean} [options.load=false] Saturer le ramasse-miettes de SBCL pendant l'essai.
 * @returns {Promise<{ports: Array<string>, expected: Array<{port: number, ns: bigint, bytes: Array<number>}>,
 *   received: Array<{port: number, ns: bigint, bytes: Array<number>}>, errors: number, sent: number}>}
 * @throws {Error} Si `@julusian/midi` manque, si SBCL échoue ou si un port n'est pas visible.
 */
export async function runCoremidiTrial({ targets, advance = 0, count = 40, step = 25, load = false } = {}) {
  const midi = await loadMidi();
  if (!midi) throw new Error('@julusian/midi absent');
  const args = ['--script', join(ROOT, 'lisp/sbcl-coremidi.lisp'), '--avance', String(advance),
    '--nombre', String(count), '--pas', String(step)];
  if (targets) args.push('--cibles', targets.join(','));
  if (load) args.push('--charge', '1');
  const sbcl = spawn('sbcl', args, { stdio: ['pipe', 'pipe', 'pipe'] });
  let stderr = '';
  sbcl.stderr.on('data', (d) => { stderr += d; });
  const lines = createInterface({ input: sbcl.stdout });
  const expected = [], received = [], inputs = [];
  let ports = [], errors = 0, sent = 0;
  try {
    await new Promise((resolve, reject) => {
      sbcl.on('error', reject);
      sbcl.on('exit', (code) => (code === 0 ? resolve() : reject(new Error(`SBCL a échoué (${code}) :\n${stderr}`))));
      lines.on('line', (line) => {
        const [kind, ...f] = line.split('\t');
        if (kind === 'prêt') {
          ports = f;
          try {
            ports.forEach((name, port) => {
              const input = new midi.Input();
              const names = Array.from({ length: input.getPortCount() }, (_, k) => input.getPortName(k));
              const k = names.findIndex((n) => n.includes(name));
              if (k < 0) throw new Error(`source « ${name} » invisible du moniteur (sources : ${names.join(', ')})`);
              input.on('message', (_dt, bytes) => received.push({ port, ns: process.hrtime.bigint(), bytes }));
              input.openPort(k);
              inputs.push(input);
            });
          } catch (e) { sbcl.kill(); reject(e); return; }
          sbcl.stdin.write('go\n');
        } else if (kind === 'prévu') {
          expected.push({ port: Number(f[0]), ns: BigInt(f[1]), bytes: f[2].split(' ').map((h) => parseInt(h, 16)) });
        } else if (kind === 'fin') {
          errors = Number(f[0]); sent = Number(f[1]);
        } else if (kind === 'erreur') {
          reject(new Error(f.join(' ')));
        }
      });
    });
  } finally {
    for (const i of inputs) i.closePort();
  }
  return { ports, expected, received, errors, sent };
}

/**
 * Vrai si REÇU est le message PRÉVU, ou sa conversion par le gestionnaire IAC (key-on de vélocité
 * nulle devenu key-off de vélocité 64).
 * @param {Array<number>} expected Octets envoyés.
 * @param {Array<number>} received Octets reçus.
 * @returns {'same'|'iac'|false} Identiques, convertis par IAC, ou différents.
 */
export function compareBytes(expected, received) {
  if (expected.join() === received.join()) return 'same';
  const [s, k, v] = expected;
  if ((s & 0xf0) === 0x90 && v === 0 && received.join() === [0x80 | (s & 0x0f), k, 64].join()) return 'iac';
  return false;
}

/**
 * Apparie les messages prévus et reçus, port par port et dans l'ordre, et mesure les retards.
 * @param {{expected: Array<{port: number, ns: bigint, bytes: Array<number>}>, received: Array<{port: number, ns: bigint, bytes: Array<number>}>}} trial
 *   Résultat de {@link runCoremidiTrial}.
 * @returns {{matched: number, wrongBytes: number, converted: number, missing: number, extra: number, latenciesMs: Array<number>,
 *   median: number, p99: number, max: number, min: number}} Retards en ms (réception moins date prévue).
 */
export function summarize({ expected, received }) {
  let wrongBytes = 0, converted = 0, matched = 0, missing = 0, extra = 0;
  const latenciesMs = [];
  for (const port of new Set(expected.map((e) => e.port))) {
    const exp = expected.filter((e) => e.port === port);
    const rec = received.filter((r) => r.port === port);
    exp.forEach((e, i) => {
      const r = rec[i];
      if (!r) { missing++; return; }
      matched++;
      const c = compareBytes(e.bytes, r.bytes);
      if (!c) wrongBytes++;
      if (c === 'iac') converted++;
      latenciesMs.push(Number(r.ns - e.ns) / 1e6);
    });
    extra += Math.max(0, rec.length - exp.length);
  }
  const sorted = [...latenciesMs].sort((a, b) => a - b);
  const q = (p) => (sorted.length ? sorted[Math.min(sorted.length - 1, Math.floor(p * sorted.length))] : NaN);
  return { matched, wrongBytes, converted, missing, extra, latenciesMs, median: q(0.5), p99: q(0.99), max: sorted.at(-1) ?? NaN, min: sorted[0] ?? NaN };
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  const arg = (name, def) => { const i = process.argv.indexOf(name); return i < 0 ? def : process.argv[i + 1]; };
  const targets = arg('--cibles', null)?.split(',').map((s) => s.trim());
  const advance = Number(arg('--avance', 0));
  const trial = await runCoremidiTrial({ targets, advance, count: Number(arg('--nombre', 40)), step: Number(arg('--pas', 25)), load: process.argv.includes('--charge') });
  const s = summarize(trial);
  const f = (x) => x.toFixed(2);
  console.log(`ports : ${trial.ports.join(', ')} ; avance ${advance} ms${process.argv.includes('--charge') ? ' ; ramasse-miettes saturé' : ''}`);
  console.log(`${trial.expected.length} prévus, ${trial.sent} envoyés, ${trial.received.length} reçus ; ${s.matched} appariés, `
    + `${s.wrongBytes} aux octets faux, ${s.converted} convertis par IAC, ${s.missing} manquants, ${s.extra} en trop ; erreurs attrapées : ${trial.errors}`);
  console.log(`retard (réception − date prévue) : min ${f(s.min)} ms, médiane ${f(s.median)} ms, 99 % ${f(s.p99)} ms, max ${f(s.max)} ms`);
  if (advance > 0) {
    console.log(s.median > advance / 2
      ? `l'horodatage futur est respecté : les messages arrivent avec l'avance (${advance} ms)`
      : 'l\'horodatage futur n\'est pas respecté par CoreMIDI : les messages arrivent à leur date, le récepteur doit appliquer l\'horodatage');
  }
  process.exit(s.missing || s.wrongBytes || trial.errors ? 1 : 0);
}
