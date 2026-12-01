/**
 * @file Onglet « Séquences » du lecteur : banc d'essai de chacune des 36 séquences, seule.
 *
 * - Choix de la séquence (grille, ou flèches du clavier quand l'onglet est ouvert), avec son
 *   commentaire d'origine, sa durée tirée et son poids dans `g-parties`.
 * - Calcul avec une graine et une fin données (fin tirée par défaut), comme `npm run export:mid`
 *   (`piece/gerland/banc.js`). Le calcul ne touche ni à l'aléa ni aux flux partagés de
 *   l'installation : il peut se faire pendant qu'elle joue.
 * - Partition : une ligne par enceinte et par port, curseur de lecture. Un clic choisit l'endroit
 *   d'où jouer (extrait de la partition, CC9 du multi compris).
 * - Lecture par le lecteur de la page (`ui/app.js`), donc vers les sorties de l'onglet
 *   Installation, comme un essai : elle n'est possible que si rien ne joue.
 * - Couverture par le SoundFont de l'échantillonneur, quand il est en marche : notes qui ont un
 *   échantillon, et, pour les autres, port, groupe et touches. Sur la partition, une note sans
 *   échantillon est dessinée en contour : le SoundFont du multi n'a pas tous les échantillons de
 *   2013, et une séquence peut y être presque muette (la 19 avec la graine 2013, la 14...).
 * - Banc complet : les 36 séquences sur plusieurs graines, avec erreurs, anomalies et parties vides.
 *
 * Rien n'est calculé avant la première ouverture de l'onglet : une machine d'installation qui
 * n'ouvre jamais l'onglet ne fait aucun calcul de plus.
 */

import { PPQ } from '../core/index.js';
import { calculSequence, infoSequence, resume, extrait, nomCanal, couverture } from '../piece/gerland/banc.js';
import { aEchantillon } from '../output/soundfont-touches.js';
import { toSMF } from '../output/smf.js';

/**
 * Élément de la page par identifiant.
 * @param {string} id
 * @returns {HTMLElement}
 */
const $ = (id) => /** @type {HTMLElement} */ (document.getElementById(id));

/**
 * Champ de saisie par identifiant.
 * @param {string} id
 * @returns {HTMLInputElement}
 */
const champ = (id) => /** @type {HTMLInputElement} */ (document.getElementById(id));

/**
 * Durée en minutes et secondes.
 * @param {number} s Secondes.
 * @returns {string}
 */
function mmss(s) {
  const r = Math.max(0, Math.round(s));
  return `${Math.floor(r / 60)}:${String(r % 60).padStart(2, '0')}`;
}

/**
 * Nombre à la française (espace pour les milliers).
 * @param {number} n
 * @returns {string}
 */
const nombre = (n) => n.toLocaleString('fr-FR');

/**
 * Rend la main au navigateur, pour que la page reste fluide pendant le banc complet.
 * @returns {Promise<void>}
 */
const pause = () => new Promise((r) => setTimeout(r, 0));

/** Hauteur d'une ligne de la partition (px CSS). */
const LIGNE = 9;
/** Largeur de la colonne des noms de canaux (px CSS). */
const MARGE = 34;
/** Hauteur de l'axe du temps (px CSS). */
const AXE = 18;

/**
 * Couleur d'une variable CSS de la page.
 * @param {string} name
 * @returns {string}
 */
const couleur = (name) => getComputedStyle(document.documentElement).getPropertyValue(name).trim();

/**
 * Couleur d'un port.
 * @param {number} port
 * @returns {string}
 */
const couleurPort = (port) => couleur(['--port-a', '--port-b'][port] ?? '--port-c');

/**
 * Prépare un canevas à la taille voulue, net sur les écrans à haute densité.
 * @param {HTMLCanvasElement} cv
 * @param {number} w Largeur (px CSS).
 * @param {number} h Hauteur (px CSS).
 * @returns {CanvasRenderingContext2D}
 */
function preparer(cv, w, h) {
  const dpr = window.devicePixelRatio || 1;
  cv.width = Math.round(w * dpr);
  cv.height = Math.round(h * dpr);
  cv.style.height = `${h}px`;
  const g = /** @type {CanvasRenderingContext2D} */ (cv.getContext('2d'));
  g.setTransform(dpr, 0, 0, dpr, 0, 0);
  return g;
}

/**
 * Prépare l'onglet Séquences.
 * @param {object} options
 * @param {import('../output/player.js').Player} options.player Lecteur de la page.
 * @param {import('../output/simulated.js').SimulatedSink} options.sim Sortie simulée de la page,
 *   qui dit quels canaux sonnent.
 * @param {(text: string, alerte?: boolean) => void} options.journal Journal de la page.
 * @param {(score: import('../core/score.js').Score, libelle: string) => void} options.jouer Joue
 *   une partition une fois, comme un essai.
 * @param {() => string} options.sortie Description de la sortie choisie dans l'onglet Installation.
 * @param {() => ({nom: string, touches: import('../output/soundfont-touches.js').TouchesSoundFont} | null)} options.soundfont
 *   SoundFont de l'échantillonneur en marche, ou null.
 * @param {URLSearchParams} options.depart Réglages donnés par l'adresse (`seq`, `graine`, `fin`, `depuis`).
 * @param {(p: URLSearchParams) => void} options.adresse Reçoit les réglages courants, pour l'adresse.
 * @returns {{montrer: () => void, etat: (state: string) => void, appliquer: (p: URLSearchParams) => void, soundfont: () => void}}
 *   `montrer` à l'ouverture de l'onglet ; `etat` à chaque changement d'état du lecteur ;
 *   `appliquer` pour des réglages venus d'une nouvelle adresse (`seq`, `graine`, `fin`, `depuis`) ;
 *   `soundfont` quand l'échantillonneur démarre ou s'arrête.
 */
export function initBanc({ player, sim, journal, jouer: jouerPartition, sortie, soundfont, depart, adresse }) {
  /** Numéro de la séquence choisie. */
  let num = Math.min(36, Math.max(1, Math.round(Number(depart.get('seq'))) || 2));
  /** @type {import('../piece/gerland/banc.js').Calcul | null} */
  let calcul = null;
  /** @type {import('../piece/gerland/banc.js').Resume | null} */
  let res = null;
  /** @type {import('../piece/gerland/banc.js').Couverture | null} Couverture par le SoundFont en marche. */
  let cov = null;
  /** Date d'où jouer (ticks). */
  let tickDepuis = 0;
  /** @type {(tick: number) => number} Conversion ticks -> secondes de la partition courante. */
  let toSec = (tick) => tick / PPQ;
  /** La lecture en cours a été lancée par l'onglet (et non par l'installation ou un essai). */
  let bancJoue = false;
  /** L'onglet a déjà été ouvert (le premier calcul est fait). */
  let pret = false;
  /** @type {URLSearchParams | null} Réglages à appliquer à la prochaine ouverture de l'onglet. */
  let enAttente = null;
  /** @type {{ports: Array<number>, largeur: number, hauteur: number, parTick: number}} */
  let geo = { ports: [0, 1], largeur: 0, hauteur: 0, parTick: 0 };

  enAttente = depart;

  /**
   * Date (ticks) d'un instant de la partition courante (secondes), par dichotomie sur ses tempos.
   * @param {number} s
   * @returns {number}
   */
  function secToTick(s) {
    let lo = 0, hi = Math.max(1, calcul?.score.end ?? 0);
    if (toSec(hi) <= s) return hi;
    for (let k = 0; k < 40 && hi - lo > 1; k++) {
      const mid = Math.floor((lo + hi) / 2);
      if (toSec(mid) < s) lo = mid; else hi = mid;
    }
    return hi;
  }

  /**
   * Abscisse d'une date (ticks).
   * @param {number} tick
   * @returns {number}
   */
  const xDe = (tick) => MARGE + tick * geo.parTick;

  // ______________________________________________________ grille des séquences

  /** @type {Array<HTMLButtonElement>} Boutons de la grille, par numéro. */
  const boutons = [];
  for (let n = 1; n <= 36; n++) {
    const info = infoSequence(n);
    const b = document.createElement('button');
    b.textContent = String(n);
    b.title = `${info.titre} — ${info.commentaire.map((l) => l.replace(/\s+/g, ' ')).join(' ; ')}${info.poids ? '' : ' (plus tirée par l’installation)'}`;
    if (!info.poids) b.classList.add('retiree');
    b.addEventListener('click', () => choisir(n));
    $('b-grille').append(b);
    boutons[n] = b;
  }

  /**
   * Lit la graine saisie (entier non signé sur 32 bits) ; une saisie invalide revient à 2013.
   * @returns {number}
   */
  function lireGraine() {
    const t = champ('b-graine').value.trim(), v = Number(t);
    const g = t !== '' && Number.isFinite(v) ? Math.trunc(v) >>> 0 : 2013;
    champ('b-graine').value = String(g);
    return g;
  }

  /**
   * Lit la fin saisie (noires), ou undefined pour une fin tirée.
   * @returns {number | undefined}
   */
  function lireFin() {
    const t = champ('b-fin').value.trim().replace(',', '.'), v = Number(t);
    if (t === '' || !Number.isFinite(v) || v < 0) { champ('b-fin').value = ''; return undefined; }
    return v;
  }

  /**
   * Choisit une séquence, la décrit et la calcule.
   * @param {number} n
   * @returns {void}
   */
  function choisir(n) {
    num = Math.min(36, Math.max(1, n));
    boutons.forEach((b, k) => b?.setAttribute('aria-pressed', String(k === num)));
    const info = infoSequence(num);
    $('b-titre').textContent = info.titre;
    $('b-commentaire').replaceChildren(...info.commentaire.map((l) => {
      const li = document.createElement('li');
      li.textContent = l.replace(/\s+/g, ' ');
      return li;
    }));
    $('b-poids').textContent = info.poids ? `${info.poids} sur 56 parties` : 'retirée (0 sur 56)';
    $('b-source').textContent = `lignes ${info.lignes[0]} à ${info.lignes[1]}`;
    $('b-source').title = 'source/Gerland2013-4.lsp';
    champ('b-fin').placeholder = `tirée entre ${info.duree[0]} et ${info.duree[1]}`;
    for (const tr of document.querySelectorAll('#b-table tbody tr')) {
      tr.classList.toggle('choisie', /** @type {HTMLElement} */ (tr).dataset.seq === String(num));
    }
    recalculer();
  }

  /**
   * Calcule la séquence choisie avec la graine et la fin saisies, puis montre le résultat. Arrête
   * la lecture lancée par l'onglet, qui ne correspondrait plus à la partition affichée.
   * @returns {void}
   */
  function recalculer() {
    if (bancJoue && player.state === 'unique') player.stop();
    const graine = lireGraine(), fin = lireFin();
    calcul = calculSequence(num, { graine, fin });
    res = resume(calcul.score);
    toSec = calcul.score.timeline();
    tickDepuis = Math.min(tickDepuis, calcul.score.end);
    if (!tickDepuis) champ('b-depuis').value = '';

    const info = infoSequence(num);
    const fins = calcul.fins.length > 1 ? calcul.fins.join(' puis ') : String(calcul.fin ?? '—');
    $('b-duree').textContent = `${info.duree[0]} à ${info.duree[1]} noires · ${fin === undefined ? 'tirée' : 'fixée'} : ${fins}`;

    $('b-r-duree').textContent = mmss(res.secondes);
    $('b-r-duree').title = `${res.noires.toFixed(2)} noires, ${res.secondes.toFixed(2)} s`;
    $('b-r-notes').textContent = nombre(res.notes);
    $('b-r-poly').textContent = String(res.polyphonie);
    const annonce = /Multi\s*M(\d)/i.exec(info.commentaire.join(' '));
    const multi = res.multi ? res.multi.toUpperCase() : '?';
    const ecart = annonce && `M${annonce[1]}` !== multi;
    $('b-r-multi').textContent = `${multi} (${res.groupes.A.join(',') || '—'} / ${res.groupes.B.join(',') || '—'})${ecart ? ` ≠ M${annonce[1]}` : ''}`;
    $('b-r-multi').title = ecart
      ? `Le commentaire d'origine annonce M${annonce[1]} ; le code envoie ${multi}.`
      : 'Groupes du multi Kontakt envoyés par CC9 sur les ports A et B.';
    $('b-r-hauteurs').textContent = res.hauteurs ? `${res.hauteurs[0]} à ${res.hauteurs[1]}` : '—';
    $('b-r-calcul').textContent = `${calcul.ms < 10 ? calcul.ms.toFixed(1) : Math.round(calcul.ms)} ms`;
    montrerAnomalies();
    majCouverture();
    dessiner();
    majAdresse();
    journal(`banc : séquence ${num}, graine ${graine}, fin ${fins} : ${nombre(res.notes)} notes, ${mmss(res.secondes)}`
      + `${calcul.erreur ? ` — erreur : ${calcul.erreur}` : ''}${res.avertissements.length ? ` — ${res.avertissements.length} anomalie(s)` : ''}`,
    Boolean(calcul.erreur) || res.inconnus.length > 0);
  }

  /**
   * Montre l'erreur de calcul, les anomalies et la partition vide, s'il y a lieu.
   * @returns {void}
   */
  function montrerAnomalies() {
    const box = $('b-anomalies');
    box.replaceChildren();
    box.className = 'anomalies';
    if (!calcul || !res) { box.hidden = true; return; }
    const lignes = [];
    if (calcul.erreur) {
      box.classList.add('erreur');
      lignes.push(`Erreur pendant le calcul : ${calcul.erreur}. La partition s'arrête là ; l'installation l'ignorait (ignore-errors).`);
    }
    if (res.inconnus.length) {
      box.classList.add('erreur');
      lignes.push(`${res.inconnus.length} anomalie(s) inconnue(s).`);
    }
    const connues = res.avertissements.length - res.inconnus.length;
    if (connues) lignes.push(`${connues} note(s) hors limites : l'anomalie connue de la séquence 21 (port C, muet en 2013 aussi ; README, « Anomalies du source Lisp »).`);
    if (calcul.score.end === 0) lignes.push(`Partition vide (0 s) : la fin a été évaluée ${calcul.fins.length} fois (${calcul.fins.join(', ')}), et l'écriture n'a rien produit, comme en Lisp (AGENTS.md, « Parties vides »).`);
    box.hidden = lignes.length === 0;
    for (const l of lignes) { const p = document.createElement('div'); p.textContent = l; box.append(p); }
    if (res.avertissements.length) {
      const ul = document.createElement('ul');
      for (const w of res.avertissements.slice(0, 50)) { const li = document.createElement('li'); li.textContent = w; ul.append(li); }
      if (res.avertissements.length > 50) { const li = document.createElement('li'); li.textContent = `… et ${res.avertissements.length - 50} autres`; ul.append(li); }
      box.append(ul);
    }
  }

  /**
   * Couverture d'une partition par le SoundFont en marche, ou null sans échantillonneur.
   * @param {import('../core/score.js').Score} score
   * @returns {import('../piece/gerland/banc.js').Couverture | null}
   */
  function couvertureDe(score) {
    const sf = soundfont();
    return sf ? couverture(score, (b, p, k, v) => aEchantillon(sf.touches, b, p, k, v)) : null;
  }

  /**
   * Calcule et montre la couverture de la partition par le SoundFont de l'échantillonneur.
   * @returns {void}
   */
  function majCouverture() {
    const box = $('b-couverture');
    box.replaceChildren();
    box.className = 'couverture';
    const sf = soundfont();
    cov = calcul ? couvertureDe(calcul.score) : null;
    $('b-legende-muette').hidden = !cov;
    if (!sf || !cov) {
      box.classList.add('inactive');
      box.textContent = 'Échantillons : activer l’échantillonneur intégré (onglet Installation) pour savoir quelles notes ont un échantillon dans le SoundFont.';
      return;
    }
    const tete = document.createElement('div');
    if (cov.notes === 0) tete.textContent = `${sf.nom} : aucune note à jouer.`;
    else {
      const pct = Math.round((100 * cov.sonnent) / cov.notes);
      tete.textContent = `${sf.nom} : ${nombre(cov.sonnent)} notes sur ${nombre(cov.notes)} ont un échantillon (${pct} %).`;
      if (cov.sonnent === 0) { box.classList.add('muette'); tete.textContent += ' La séquence est muette avec ce SoundFont.'; }
      else if (cov.manques.length) box.classList.add('partielle');
    }
    box.append(tete);
    const lignes = cov.manques.map((m) => {
      const t = m.touches.slice(0, 8).join(', ') + (m.touches.length > 8 ? '…' : '');
      return `port ${m.port}, P${m.groupe} : ${nombre(m.notes)} note(s) sans échantillon (touche${m.touches.length > 1 ? 's' : ''} ${t})${m.sansPreset ? ' ; preset absent du SoundFont' : ''}`;
    });
    if (cov.portC) lignes.push(`port C : ${nombre(cov.portC)} note(s) ignorées par l’échantillonneur (anomalie de la séquence 21)`);
    if (lignes.length) {
      const ul = document.createElement('ul');
      for (const l of lignes) { const li = document.createElement('li'); li.textContent = l; ul.append(li); }
      box.append(ul);
    }
  }

  /**
   * Transmet les réglages courants, pour l'adresse de la page.
   * @returns {void}
   */
  function majAdresse() {
    const p = new URLSearchParams();
    p.set('seq', String(num));
    p.set('graine', champ('b-graine').value);
    if (champ('b-fin').value) p.set('fin', champ('b-fin').value);
    if (tickDepuis) p.set('depuis', toSec(tickDepuis).toFixed(1));
    adresse(p);
  }

  // ______________________________________________________ partition

  /**
   * Dessine la partition : une ligne par canal (A1 à A16, B1 à B16, et C si la séquence en a),
   * les notes en rectangles à la couleur du port, l'opacité suivant la vélocité.
   * @returns {void}
   */
  function dessiner() {
    const cv = /** @type {HTMLCanvasElement} */ ($('b-notes'));
    if (!calcul || !res || !cv.clientWidth) return; // onglet fermé : dessiné à son ouverture
    const ports = [0, 1, ...res.ports.filter((p) => p > 1)];
    const largeur = cv.clientWidth;
    const hauteur = ports.length * 16 * LIGNE + AXE;
    const end = Math.max(calcul.score.end, PPQ);
    geo = { ports, largeur, hauteur, parTick: (largeur - MARGE - 6) / end };
    const g = preparer(cv, largeur, hauteur);
    g.clearRect(0, 0, largeur, hauteur);

    // bandes des ports et noms des canaux
    g.font = `8px ${couleur('--mono') || 'monospace'}`;
    g.textBaseline = 'middle';
    ports.forEach((port, i) => {
      for (let c = 0; c < 16; c++) {
        const y = (i * 16 + c) * LIGNE;
        if (c % 2 === 0) { g.fillStyle = couleur('--bord'); g.globalAlpha = 0.35; g.fillRect(MARGE, y, largeur - MARGE, LIGNE); g.globalAlpha = 1; }
        g.fillStyle = couleur('--doux');
        g.fillText(nomCanal(port, c), 4, y + LIGNE / 2 + 0.5);
      }
      if (i) { g.fillStyle = couleur('--doux'); g.fillRect(0, i * 16 * LIGNE, largeur, 1); }
    });

    // notes ; en contour, celles qui n'ont pas d'échantillon dans le SoundFont en marche
    for (const n of calcul.score.notes()) {
      const i = ports.indexOf(n.port);
      if (i < 0) continue;
      const x = xDe(n.tick), y = (i * 16 + n.chan) * LIGNE + 1, w = Math.max(1.5, n.dur * geo.parTick);
      if (cov?.muettes.has(n)) {
        g.strokeStyle = couleurPort(n.port);
        g.globalAlpha = 0.55;
        g.strokeRect(x + 0.5, y + 0.5, Math.max(1, w - 1), LIGNE - 3);
      } else {
        g.fillStyle = couleurPort(n.port);
        g.globalAlpha = 0.25 + 0.75 * Math.min(1, n.vel / 127);
        g.fillRect(x, y, w, LIGNE - 2);
      }
    }
    g.globalAlpha = 1;

    // axe du temps : une marque toutes les 5 s à 10 min, selon la durée et la largeur (40 px au moins)
    const total = toSec(end);
    const marques = Math.min(12, (largeur - MARGE) / 40);
    const pas = [5, 10, 15, 30, 60, 120, 300, 600].find((p) => total / p <= marques) ?? 1200;
    const yAxe = ports.length * 16 * LIGNE;
    g.fillStyle = couleur('--doux');
    g.fillRect(MARGE, yAxe, largeur - MARGE, 1);
    g.textBaseline = 'top';
    g.font = `10px ${couleur('--sans') || 'sans-serif'}`;
    for (let s = 0; s <= total; s += pas) {
      const x = xDe(secToTick(s));
      g.fillRect(x, yAxe, 1, 4);
      g.fillText(mmss(s), Math.min(x + 2, largeur - 28), yAxe + 5);
    }
    dessinerCurseur();
  }

  /** Canaux qui sonnent (« port:canal »), relevés au plus toutes les 100 ms. */
  let sonnent = new Set();
  let dernierReleve = 0;

  /**
   * Dessine par-dessus la partition : le point de départ choisi, le curseur de lecture et les
   * canaux qui sonnent.
   * @returns {void}
   */
  function dessinerCurseur() {
    if (!geo.largeur) return;
    const g = preparer(/** @type {HTMLCanvasElement} */ ($('b-curseur')), geo.largeur, geo.hauteur);
    g.clearRect(0, 0, geo.largeur, geo.hauteur);
    const lignes = geo.ports.length * 16 * LIGNE;
    if (tickDepuis > 0) {
      g.strokeStyle = couleur('--texte');
      g.setLineDash([3, 3]);
      g.beginPath(); g.moveTo(xDe(tickDepuis) + 0.5, 0); g.lineTo(xDe(tickDepuis) + 0.5, lignes); g.stroke();
      g.setLineDash([]);
    }
    const p = player.queue[0];
    if (!bancJoue || player.state !== 'unique' || !p) return;
    const t = performance.now();
    if (t - dernierReleve > 100) { sonnent = sim.soundingAt(t); dernierReleve = t; }
    g.font = `8px ${couleur('--mono') || 'monospace'}`;
    g.textBaseline = 'middle';
    for (const key of sonnent) {
      const [port, chan] = key.split(':').map(Number);
      const i = geo.ports.indexOf(port);
      if (i < 0) continue;
      const y = (i * 16 + chan) * LIGNE;
      g.fillStyle = couleurPort(port);
      g.fillRect(0, y, MARGE - 4, LIGNE);
      g.fillStyle = '#fff';
      g.fillText(nomCanal(port, chan), 4, y + LIGNE / 2 + 0.5);
    }
    if (t >= p.start) {
      const tick = secToTick(toSec(tickDepuis) + (t - p.start) / 1000);
      g.fillStyle = couleur('--arret');
      g.fillRect(xDe(tick), 0, 2, lignes);
    }
  }

  requestAnimationFrame(function frame() {
    if (bancJoue && player.state === 'unique' && !$('b-notes').closest('[hidden]')) dessinerCurseur();
    requestAnimationFrame(frame);
  });

  new ResizeObserver(() => dessiner()).observe($('b-rouleau'));

  /**
   * Date (ticks) et canal sous le pointeur, ou null hors des notes.
   * @param {MouseEvent} e
   * @returns {{tick: number, port: number, chan: number} | null}
   */
  function sousPointeur(e) {
    const r = $('b-curseur').getBoundingClientRect();
    const x = e.clientX - r.left, y = e.clientY - r.top;
    const row = Math.floor(y / LIGNE);
    if (x < MARGE || row < 0 || row >= geo.ports.length * 16 || !calcul) return null;
    const tick = Math.max(0, Math.min(calcul.score.end, Math.round((x - MARGE) / geo.parTick)));
    return { tick, port: geo.ports[Math.floor(row / 16)], chan: row % 16 };
  }

  $('b-curseur').addEventListener('mousemove', (e) => {
    const s = sousPointeur(e);
    $('b-survol').textContent = s ? `${toSec(s.tick).toFixed(1)} s · ${nomCanal(s.port, s.chan)} (enceinte ${s.chan + 1}, port ${'ABC'[s.port] ?? s.port})` : '';
  });
  $('b-curseur').addEventListener('mouseleave', () => { $('b-survol').textContent = ''; });
  $('b-curseur').addEventListener('click', (e) => {
    const s = sousPointeur(e);
    if (!s) return;
    choisirDepart(toSec(s.tick));
    if (bancJoue && player.state === 'unique') jouer();
  });

  /**
   * Fixe l'instant d'où jouer (secondes), borné à la partition.
   * @param {number} s
   * @returns {void}
   */
  function choisirDepart(s) {
    if (!calcul) return;
    const borne = Math.max(0, Math.min(s, toSec(calcul.score.end)));
    tickDepuis = borne > 0 ? secToTick(borne) : 0;
    champ('b-depuis').value = tickDepuis ? toSec(tickDepuis).toFixed(1) : '';
    dessinerCurseur();
    majAdresse();
  }

  // ______________________________________________________ commandes

  /**
   * Joue la partition calculée, depuis l'instant choisi.
   * @returns {void}
   */
  function jouer() {
    if (!calcul) return;
    const score = tickDepuis > 0 ? extrait(calcul.score, tickDepuis) : calcul.score;
    jouerPartition(score, `Séquence ${num} en cours`);
    bancJoue = true;
    etat(player.state);
    journal(`banc : lecture de la séquence ${num}${tickDepuis ? ` depuis ${mmss(toSec(tickDepuis))}` : ''} (sortie ${sortie()})`);
  }

  /**
   * Suit l'état du lecteur : Jouer n'est utilisable que si rien ne joue, Arrêter dès que quelque
   * chose joue. Pendant l'installation, une note le dit.
   * @param {string} state 'arrêt', 'boucle' ou 'unique'.
   * @returns {void}
   */
  function etat(state) {
    if (state === 'arrêt') bancJoue = false;
    const start = /** @type {HTMLButtonElement} */ ($('b-jouer'));
    const stop = /** @type {HTMLButtonElement} */ ($('b-arreter'));
    const focused = document.activeElement;
    start.disabled = state !== 'arrêt';
    stop.disabled = state === 'arrêt';
    $('b-commandes').dataset.etat = state;
    if (focused === start && start.disabled) stop.focus();
    if (focused === stop && stop.disabled) start.focus();
    $('b-occupe').hidden = state !== 'boucle';
    $('b-sortie').textContent = `Sortie : ${sortie()}, réglée dans l'onglet Installation.`;
    dessinerCurseur();
  }

  $('b-jouer').addEventListener('click', jouer);
  $('b-arreter').addEventListener('click', () => { player.stop(); journal('arrêt'); });

  champ('b-graine').addEventListener('change', recalculer);
  champ('b-fin').addEventListener('change', recalculer);
  champ('b-depuis').addEventListener('change', () => choisirDepart(Number(champ('b-depuis').value.replace(',', '.')) || 0));
  $('b-graine-moins').addEventListener('click', () => { champ('b-graine').value = String(Math.max(0, lireGraine() - 1)); recalculer(); });
  $('b-graine-plus').addEventListener('click', () => { champ('b-graine').value = String((lireGraine() + 1) >>> 0); recalculer(); });
  $('b-graine-hasard').addEventListener('click', () => {
    champ('b-graine').value = String(crypto.getRandomValues(new Uint32Array(1))[0]);
    recalculer();
  });

  $('b-exporter').addEventListener('click', () => {
    if (!calcul) return;
    const url = URL.createObjectURL(new Blob([toSMF(calcul.score)], { type: 'audio/midi' }));
    const a = document.createElement('a');
    a.href = url;
    a.download = `sequence-${num}-${calcul.graine}.mid`;
    a.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
  });

  $('b-lien').addEventListener('click', () => {
    majAdresse();
    navigator.clipboard?.writeText(location.href)
      .then(() => journal(`lien copié : ${location.href}`))
      .catch(() => journal(`lien : ${location.href}`));
  });

  document.addEventListener('keydown', (e) => {
    const t = /** @type {HTMLElement} */ (e.target);
    if ($('b-grille').closest('[hidden]') || ['INPUT', 'SELECT', 'TEXTAREA'].includes(t.tagName) || e.altKey || e.ctrlKey || e.metaKey) return;
    if (e.key === 'ArrowLeft' && num > 1) { e.preventDefault(); choisir(num - 1); boutons[num].focus(); }
    if (e.key === 'ArrowRight' && num < 36) { e.preventDefault(); choisir(num + 1); boutons[num].focus(); }
  });

  // ______________________________________________________ banc complet

  let bancInterrompu = false;

  /**
   * Entier lu dans un champ, borné ; la valeur par défaut si la saisie est invalide.
   * @param {string} id
   * @param {number} min
   * @param {number} max
   * @param {number} defaut
   * @returns {number}
   */
  function entier(id, min, max, defaut) {
    const v = Math.trunc(Number(champ(id).value));
    const r = Number.isFinite(v) && champ(id).value.trim() !== '' ? Math.min(max, Math.max(min, v)) : defaut;
    champ(id).value = String(r);
    return r;
  }

  /**
   * Plage « min à max » de valeurs, ou la valeur seule.
   * @param {number} a
   * @param {number} b
   * @param {(v: number) => string} [f]
   * @returns {string}
   */
  const plage = (a, b, f = (v) => String(Math.round(v))) => (f(a) === f(b) ? f(a) : `${f(a)} à ${f(b)}`);

  /**
   * Calcule les 36 séquences sur plusieurs graines et en dresse le tableau.
   * @returns {Promise<void>}
   */
  async function banc() {
    const n = entier('b-nombre', 1, 1000, 20), premiere = entier('b-depart', 0, 0xffffffff, 1);
    bancInterrompu = false;
    /** @type {HTMLButtonElement} */ ($('b-lancer')).disabled = true;
    /** @type {HTMLButtonElement} */ ($('b-interrompre')).disabled = false;
    const tbody = /** @type {HTMLElement} */ ($('b-table').querySelector('tbody'));
    tbody.replaceChildren();
    for (const b of boutons) b?.classList.remove('ok', 'connue', 'probleme');
    const t0 = performance.now();
    const avecSoundfont = Boolean(soundfont());
    let problemes = 0, faites = 0;
    for (let s = 1; s <= 36 && !bancInterrompu; s++) {
      $('b-banc-etat').textContent = `séquence ${s} sur 36…`;
      const a = { d: [Infinity, -Infinity], notes: [Infinity, -Infinity], poly: 0, ms: 0, multis: new Set(), erreurs: 0, inconnues: 0, connues: 0, vides: 0, premier: /** @type {number|null} */ (null), pct: [Infinity, -Infinity] };
      for (let k = 0; k < n && !bancInterrompu; k++) {
        const graine = (premiere + k) >>> 0;
        const c = calculSequence(s, { graine });
        const r = resume(c.score);
        a.d = [Math.min(a.d[0], r.secondes), Math.max(a.d[1], r.secondes)];
        a.notes = [Math.min(a.notes[0], r.notes), Math.max(a.notes[1], r.notes)];
        a.poly = Math.max(a.poly, r.polyphonie);
        a.ms = Math.max(a.ms, c.ms);
        a.multis.add(r.multi ? r.multi.toUpperCase() : '?');
        if (c.erreur) a.erreurs++;
        if (r.inconnus.length) a.inconnues++;
        if (r.avertissements.length > r.inconnus.length) a.connues++;
        if (c.score.end === 0) a.vides++;
        const cv = avecSoundfont ? couvertureDe(c.score) : null;
        if (cv && cv.notes) {
          const pct = (100 * cv.sonnent) / cv.notes;
          a.pct = [Math.min(a.pct[0], pct), Math.max(a.pct[1], pct)];
        }
        if ((c.erreur || r.inconnus.length) && a.premier === null) a.premier = graine;
        if (k % 4 === 3) await pause();
      }
      if (bancInterrompu) break;
      faites++;
      const etatSeq = a.erreurs || a.inconnues ? 'probleme' : a.connues ? 'connue' : 'ok';
      if (etatSeq === 'probleme') problemes++;
      const texte = [
        a.erreurs ? `erreur sur ${a.erreurs} graine(s), dont ${a.premier}` : '',
        a.inconnues ? `anomalie inconnue sur ${a.inconnues} graine(s)` : '',
        a.connues ? `anomalie connue sur ${a.connues}/${n}` : '',
        a.vides ? `${a.vides} partie(s) vide(s)` : '',
      ].filter(Boolean).join(' ; ') || 'sans anomalie';
      const info = infoSequence(s);
      const tr = document.createElement('tr');
      tr.dataset.seq = String(s);
      tr.dataset.graine = String(a.premier ?? premiere);
      tr.title = `${info.titre} : ${info.commentaire.map((l) => l.replace(/\s+/g, ' ')).join(' ; ')}\nOuvrir avec la graine ${a.premier ?? premiere}`;
      if (s === num) tr.classList.add('choisie');
      const cells = [
        [String(s), ''], [info.commentaire[0].replace(/\s+/g, ' '), 'contenu'], [[...a.multis].join(', '), ''],
        [plage(a.d[0], a.d[1]), 'nb'], [plage(a.notes[0], a.notes[1], nombre), 'nb'], [String(a.poly), 'nb'],
        [`${a.ms.toFixed(1)} ms`, 'nb'],
        a.pct[1] < 0 ? ['—', 'nb'] : [`${plage(a.pct[0], a.pct[1])} %${a.pct[1] === 0 ? ' (muette)' : ''}`, `nb${a.pct[1] === 0 ? ' muette' : ''}`],
        [texte, `resultat ${etatSeq}`],
      ];
      for (const [t, cls] of cells) { const td = document.createElement('td'); td.textContent = t; if (cls) td.className = cls; tr.append(td); }
      tr.addEventListener('click', () => {
        champ('b-graine').value = /** @type {string} */ (tr.dataset.graine);
        champ('b-fin').value = '';
        choisir(s);
        $('b-grille').scrollIntoView({ behavior: 'smooth', block: 'start' });
      });
      tbody.append(tr);
      boutons[s].classList.add(etatSeq);
      await pause();
    }
    const duree = ((performance.now() - t0) / 1000).toFixed(1);
    const bilan = `${faites} séquence(s) × ${n} graine(s) (${premiere} à ${premiere + n - 1}) en ${duree} s : ${problemes ? `${problemes} séquence(s) en erreur ou avec une anomalie inconnue` : 'aucune erreur, aucune anomalie inconnue'}${bancInterrompu ? ' (interrompu)' : ''}`;
    $('b-banc-etat').textContent = bilan;
    journal(`banc complet : ${bilan}`, problemes > 0);
    /** @type {HTMLButtonElement} */ ($('b-lancer')).disabled = false;
    /** @type {HTMLButtonElement} */ ($('b-interrompre')).disabled = true;
  }

  $('b-lancer').addEventListener('click', banc);
  $('b-interrompre').addEventListener('click', () => { bancInterrompu = true; });

  /**
   * Applique des réglages (séquence, graine, fin, point de départ), puis calcule. Sans `seq`, la
   * séquence choisie ne change pas.
   * @param {URLSearchParams} p
   * @returns {void}
   */
  function appliquer(p) {
    if (p.get('seq')) num = Math.min(36, Math.max(1, Math.round(Number(p.get('seq'))) || num));
    if (p.get('graine')) champ('b-graine').value = p.get('graine') ?? '';
    if (p.has('seq')) champ('b-fin').value = p.get('fin') ?? '';
    tickDepuis = 0;
    choisir(num);
    if (p.get('depuis')) choisirDepart(Number(p.get('depuis')) || 0);
  }

  return {
    montrer() {
      etat(player.state);
      if (enAttente) {
        const p = enAttente;
        enAttente = null;
        pret = true;
        appliquer(p);
      } else {
        dessiner();
        majAdresse();
      }
    },
    etat,
    soundfont() {
      if (!pret) return;
      majCouverture();
      dessiner();
    },
    appliquer(p) {
      if (pret) appliquer(p); else enAttente = p;
    },
  };
}
