/**
 * @file Banc d'essai des séquences : calcul d'une séquence isolée, résumé de sa partition et
 * extrait à partir d'une date.
 *
 * Sans DOM : sert à l'onglet Séquences (`ui/banc.js`), à `scripts/export-mid.js` et aux tests. Pour
 * une même graine et une même fin, le calcul est celui de `npm run export:mid` : graine posée,
 * flux partagés vidés, début 0 et fin fixe ou tirée par `rnd` entre les bornes de `DUREES`. Ce
 * n'est donc pas la partie que jouerait `g-parties` avec cette graine, où le tirage de la
 * séquence par `hs` passe avant.
 */

import { seed, rnd, G, Score, PPQ, sharedGenerators, getRandomState, setRandomState } from '../../core/index.js';
import { SEQUENCES, ESSAIS, INFOS } from './sequences/index.js';
import { DUREES, MULTIS, PARTIES_INDICES } from './config.js';

/**
 * Avertissements connus et acceptés : l'anomalie de la séquence 21, dont des notes tombent sur le
 * « port C », muettes en 2013 aussi (README, « Anomalies du source Lisp »).
 */
export const AVERTISSEMENTS_CONNUS = [/^note hors limites : /];

/**
 * Description d'une séquence, sans la calculer.
 * @typedef {object} InfoSequence
 * @property {number} num Numéro (1 à 36).
 * @property {string} titre Titre d'origine, avec la durée annoncée : « Séquence 3 (5' - 10') ».
 * @property {Array<string>} commentaire Lignes du commentaire d'origine, après le titre.
 * @property {[number, number]} lignes Première et dernière ligne de la fonction dans le source.
 * @property {[number, number]} duree Bornes de la fin tirée dans `g-parties` (noires).
 * @property {number} poids Passages sur les 56 parties d'un cycle de `g-parties` (0 : retirée).
 */

/**
 * Description d'une séquence : commentaire d'origine, durée tirée et poids dans `g-parties`.
 * @param {number} num Numéro de la séquence (1 à 36).
 * @returns {InfoSequence}
 */
export function infoSequence(num) {
  const info = INFOS[num];
  if (!info) throw new Error(`séquence inconnue : ${num}`);
  return {
    num, titre: info.titre, commentaire: info.commentaire, lignes: info.lignes,
    duree: DUREES[num], poids: PARTIES_INDICES.filter((k) => k === num - 1).length,
  };
}

/**
 * Résultat du calcul d'une séquence ou d'un essai.
 * @typedef {object} Calcul
 * @property {Score} score Partition écrite, jusqu'à l'erreur s'il y en a une.
 * @property {number} graine Graine de l'aléa.
 * @property {number | null} fin Fin évaluée par la séquence (noires), au premier tirage ; null
 *   pour un essai, ou si la séquence ne l'a pas évaluée.
 * @property {Array<number>} fins Toutes les évaluations de la fin, dans l'ordre (la séquence 1 en
 *   fait deux, voir AGENTS.md, « Parties vides »).
 * @property {string | null} erreur Message de l'erreur qui a interrompu le calcul, ou null.
 * @property {number} ms Durée du calcul (ms).
 */

/**
 * Calcule une séquence (ou un essai) seule, comme `npm run export:mid`.
 *
 * Le calcul est sans effet de bord : l'état de l'aléa et le registre des flux partagés sont
 * rétablis ensuite. Le banc d'essai peut donc calculer pendant que l'installation joue, sans
 * changer les parties qu'elle calculera.
 * @param {number|string} quoi Numéro de la séquence (1 à 36) ou nom d'un essai (`cercle1`...).
 * @param {object} [options]
 * @param {number} [options.graine=2013] Graine de l'aléa.
 * @param {number} [options.fin] Fin en noires ; par défaut, tirée par `rnd` entre les bornes de
 *   `DUREES`, comme dans `g-parties`. Ignorée pour un essai.
 * @returns {Calcul}
 * @example calculSequence(3, { graine: 7 }).score.notes().length
 */
export function calculSequence(quoi, { graine = 2013, fin } = {}) {
  const sequence = SEQUENCES[quoi], essai = ESSAIS[quoi];
  if (!sequence && !essai) throw new Error(`inconnu : ${quoi}. Séquences 1 à 36, ou essais : ${Object.keys(ESSAIS).join(', ')}`);
  const score = new Score();
  /** @type {Array<number>} */
  const fins = [];
  let erreur = null;
  const aleaAvant = getRandomState();
  const t0 = performance.now();
  sharedGenerators.isolated(() => {
    seed(graine);
    try {
      if (essai) essai(score);
      else {
        const tirage = fin !== undefined ? G(fin) : rnd(...DUREES[quoi]);
        sequence(score, G(0), (c) => { const v = tirage(c); fins.push(v); return v; });
      }
    } catch (e) {
      erreur = /** @type {Error} */ (e).message;
    } finally {
      setRandomState(aleaAvant);
    }
  });
  return { score, graine, fin: fins[0] ?? null, fins, erreur, ms: performance.now() - t0 };
}

/**
 * Nom d'un canal pour l'affichage : port (A, B, C...) et numéro d'enceinte (1 à 16).
 * @param {number} port 0 (A), 1 (B), 2 (C : notes de la séquence 21 hors du multi).
 * @param {number} chan Canal MIDI (0 à 15).
 * @returns {string} Par exemple « A1 » ou « B16 ».
 */
export const nomCanal = (port, chan) => `${'ABCDEFGH'[port] ?? `P${port}`}${chan + 1}`;

/**
 * Résumé d'une partition.
 * @typedef {object} Resume
 * @property {number} noires Durée (noires).
 * @property {number} secondes Durée (secondes, d'après les tempos).
 * @property {number} notes Nombre de notes jouées (vélocité non nulle).
 * @property {[number, number] | null} hauteurs Hauteurs MIDI extrêmes.
 * @property {[number, number] | null} velocites Vélocités extrêmes.
 * @property {Map<string, number>} parCanal Notes par canal (« A1 », « B16 »...), dans l'ordre.
 * @property {Array<number>} ports Ports qui reçoivent des notes.
 * @property {{A: Array<number>, B: Array<number>}} groupes Valeurs de CC9 (groupe du multi, 1 à
 *   6) envoyées sur chaque port.
 * @property {string | null} multi Nom du multi (`m1` à `m9`) si les groupes en désignent un.
 * @property {number} polyphonie Nombre maximal de notes tenues en même temps.
 * @property {Array<string>} avertissements Anomalies relevées pendant l'écriture.
 * @property {Array<string>} inconnus Ceux qui ne sont pas dans {@link AVERTISSEMENTS_CONNUS}.
 */

/**
 * Résume une partition : durée, notes, canaux, groupes du multi, polyphonie, anomalies.
 * @param {Score} score
 * @returns {Resume}
 */
export function resume(score) {
  const notes = score.notes();
  const parCanal = new Map();
  const ports = new Set();
  let hMin = Infinity, hMax = -Infinity, vMin = Infinity, vMax = -Infinity;
  /** @type {Array<[number, number]>} Débuts (+1) et fins (-1) de notes, pour la polyphonie. */
  const bornes = [];
  for (const n of notes) {
    const k = nomCanal(n.port, n.chan);
    parCanal.set(k, (parCanal.get(k) ?? 0) + 1);
    ports.add(n.port);
    hMin = Math.min(hMin, n.pitch); hMax = Math.max(hMax, n.pitch);
    vMin = Math.min(vMin, n.vel); vMax = Math.max(vMax, n.vel);
    bornes.push([n.tick, 1], [n.tick + n.dur, -1]);
  }
  // à date égale, les fins passent avant les débuts (comme les note-off avant les note-on)
  bornes.sort((a, b) => a[0] - b[0] || a[1] - b[1]);
  let tenues = 0, polyphonie = 0;
  for (const [, d] of bornes) { tenues += d; polyphonie = Math.max(polyphonie, tenues); }

  const groupes = { A: new Set(), B: new Set() };
  for (const e of score.events) {
    if (e.type === 'cc' && e.ctrl === 9 && e.port < 2) groupes[e.port ? 'B' : 'A'].add(e.value);
  }
  const A = [...groupes.A].sort((a, b) => a - b), B = [...groupes.B].sort((a, b) => a - b);
  const multi = A.length === 1 && B.length === 1
    ? Object.keys(MULTIS).find((m) => MULTIS[m][0] === A[0] && MULTIS[m][1] === B[0]) ?? null
    : null;

  const ordre = [...parCanal.keys()].sort((a, b) => a.localeCompare(b, 'fr', { numeric: true }));
  return {
    noires: score.end / PPQ,
    secondes: score.seconds(score.end),
    notes: notes.length,
    hauteurs: notes.length ? [hMin, hMax] : null,
    velocites: notes.length ? [vMin, vMax] : null,
    parCanal: new Map(ordre.map((k) => [k, parCanal.get(k)])),
    ports: [...ports].sort((a, b) => a - b),
    groupes: { A, B },
    multi,
    polyphonie,
    avertissements: score.warnings,
    inconnus: score.warnings.filter((w) => !AVERTISSEMENTS_CONNUS.some((re) => re.test(w))),
  };
}

/**
 * Extrait d'une partition à partir d'une date, pour jouer une séquence depuis son milieu.
 *
 * Les contrôleurs et les tempos d'avant la date sont ramenés au début de l'extrait, dans leur
 * ordre : les CC9 du multi restent donc en place. Les notes attaquées avant la date sont omises,
 * même si elles sonnent encore. Chaque note garde son pitch-bend, et la première note de chaque
 * canal l'envoie toujours (`Score#messages`). Le reste est avancé de `tick` ; le nom et les
 * anomalies sont repris.
 * @param {Score} score
 * @param {number} tick Date de début de l'extrait (ticks) ; 0 rend une copie complète.
 * @returns {Score}
 */
export function extrait(score, tick) {
  const out = new Score();
  out.label = score.label;
  out.warnings = score.warnings;
  out.meta = score.meta;
  out.end = Math.max(0, score.end - tick);
  for (const e of score.events) {
    if (e.type === 'note') {
      if (e.tick < tick) continue;
      out.events.push({ ...e, tick: e.tick - tick, bendTick: Math.max(0, e.bendTick - tick) });
    } else {
      out.events.push({ ...e, tick: Math.max(0, e.tick - tick) });
    }
  }
  return out;
}

/**
 * Notes sans échantillon d'un groupe du multi, sur un port.
 * @typedef {object} Manque
 * @property {string} port « A » ou « B ».
 * @property {number} groupe Groupe du multi (1 à 6, P1 à P6).
 * @property {number} notes Nombre de notes sans échantillon.
 * @property {Array<number>} touches Leurs hauteurs, des plus fréquentes aux plus rares.
 * @property {boolean} sansPreset Le SoundFont n'a pas le preset de ce groupe (pour au moins une
 *   enceinte) : ce que jouerait l'échantillonneur n'est alors pas connu.
 */

/**
 * Couverture d'une partition par un SoundFont.
 * @typedef {object} Couverture
 * @property {number} notes Notes des ports A et B (les seuls que joue l'échantillonneur).
 * @property {number} sonnent Celles qui ont un échantillon.
 * @property {number} portC Notes du port C, ignorées par l'échantillonneur (séquence 21).
 * @property {Array<Manque>} manques Notes sans échantillon, par port et par groupe, les plus
 *   nombreuses d'abord.
 * @property {Set<object>} muettes Les notes (objets de `score.notes()`) sans échantillon.
 */

/**
 * Dit quelles notes d'une partition ont un échantillon, avec la correspondance de la sortie
 * RustySynth (`output/rustysynth.js`) : enceinte c du port p → banque `16 p + c` ; groupe Pn
 * (CC9 de valeur n, P1 avant tout CC9) → programme n − 1. Le CC9 d'un canal vaut pour les notes
 * de même date et suivantes, comme dans l'ordre des messages (`Score#messages`).
 * @param {Score} score
 * @param {(banque: number, programme: number, touche: number, velocite: number) => boolean | null} aEchantillon
 *   Réponse du SoundFont (`output/soundfont-touches.js`) : null si le preset manque.
 * @returns {Couverture}
 */
export function couverture(score, aEchantillon) {
  /** @type {Map<number, Array<[number, number]>>} CC9 de chaque canal (16 port + canal) : [date, groupe]. */
  const cc9 = new Map();
  for (const e of score.events) {
    if (e.type !== 'cc' || e.ctrl !== 9 || e.port > 1) continue;
    const k = e.port * 16 + e.chan;
    if (!cc9.has(k)) cc9.set(k, []);
    cc9.get(k).push([e.tick, Math.min(6, Math.max(1, Math.round(e.value)))]);
  }
  for (const l of cc9.values()) l.sort((a, b) => a[0] - b[0]); // tri stable : l'ordre d'écriture à date égale
  /** @type {Map<string, {port: string, groupe: number, notes: number, touches: Map<number, number>, sansPreset: boolean}>} */
  const parGroupe = new Map();
  const muettes = new Set();
  let notes = 0, sonnent = 0, portC = 0;
  for (const n of score.notes()) {
    if (n.port > 1) { portC++; continue; }
    notes++;
    const k = n.port * 16 + n.chan;
    let groupe = 1;
    for (const [t, g] of cc9.get(k) ?? []) { if (t > n.tick) break; groupe = g; }
    const touche = Math.max(0, Math.min(127, n.pitch)), vel = Math.max(1, Math.min(127, Math.round(n.vel)));
    const r = aEchantillon(k, groupe - 1, touche, vel);
    if (r) { sonnent++; continue; }
    muettes.add(n);
    const cle = `${n.port}:${groupe}`;
    if (!parGroupe.has(cle)) parGroupe.set(cle, { port: 'AB'[n.port], groupe, notes: 0, touches: new Map(), sansPreset: false });
    const m = parGroupe.get(cle);
    m.notes++;
    m.touches.set(touche, (m.touches.get(touche) ?? 0) + 1);
    if (r === null) m.sansPreset = true;
  }
  const manques = [...parGroupe.values()].sort((a, b) => b.notes - a.notes).map((m) => ({
    port: m.port, groupe: m.groupe, notes: m.notes, sansPreset: m.sansPreset,
    touches: [...m.touches].sort((a, b) => b[1] - a[1] || a[0] - b[0]).map(([t]) => t),
  }));
  return { notes, sonnent, portC, manques, muettes };
}
