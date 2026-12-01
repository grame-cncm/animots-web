/**
 * @file Touches couvertes par un SoundFont (.sf2) : pour chaque preset (banque, programme), les
 * plages de touches et de vélocités où une zone désigne un échantillon.
 *
 * Sert à l'onglet Séquences pour dire quelles notes d'une partition sonneront par l'échantillonneur
 * intégré : le SoundFont du multi (`scripts/soundfont.js`) n'a pas tous les échantillons de 2013
 * (README, « Échantillons manquants »). Ne lit que le bloc `pdta` (les en-têtes), sans copier les
 * échantillons, et fonctionne dans le navigateur comme sous Node (ArrayBuffer, DataView).
 *
 * Les zones globales d'un preset et d'un instrument donnent leurs plages par défaut aux autres
 * zones ; une zone de preset et une zone d'instrument comptent pour leur intersection. Les autres
 * générateurs (atténuation, enveloppes) sont ignorés : une note « couverte » peut encore être très
 * faible, mais une note non couverte est muette.
 */

/** Générateurs SF2 utilisés. */
const KEY_RANGE = 43, VEL_RANGE = 44, INSTRUMENT = 41, SAMPLE_ID = 53;

/**
 * Plages de touches et de vélocités d'un SoundFont, par preset.
 * @typedef {object} TouchesSoundFont
 * @property {Map<string, Array<[number, number, number, number]>>} presets Clé « banque:programme »
 *   → zones `[touche min, touche max, vélocité min, vélocité max]` qui ont un échantillon.
 */

/**
 * Lit les plages couvertes d'un SoundFont.
 * @param {ArrayBuffer | Uint8Array} donnees Contenu du fichier .sf2.
 * @returns {TouchesSoundFont}
 * @throws {Error} Si ce n'est pas un SF2, ou s'il manque un bloc d'en-têtes.
 */
export function lireTouches(donnees) {
  const u8 = donnees instanceof Uint8Array ? donnees : new Uint8Array(donnees);
  const dv = new DataView(u8.buffer, u8.byteOffset, u8.byteLength);
  const id = (o) => String.fromCharCode(u8[o], u8[o + 1], u8[o + 2], u8[o + 3]);
  if (u8.length < 12 || id(0) !== 'RIFF' || id(8) !== 'sfbk') throw new Error('pas un fichier SF2');

  /** @type {Record<string, {o: number, n: number}>} Blocs de `pdta` : début et taille. */
  const pdta = {};
  for (let o = 12; o + 8 <= u8.length;) {
    const size = dv.getUint32(o + 4, true);
    if (id(o) === 'LIST' && id(o + 8) === 'pdta') {
      for (let p = o + 12; p + 8 <= o + 8 + size;) {
        const n = dv.getUint32(p + 4, true);
        pdta[id(p)] = { o: p + 8, n };
        p += 8 + n + (n & 1);
      }
    }
    o += 8 + size + (size & 1);
  }
  for (const b of ['phdr', 'pbag', 'pgen', 'inst', 'ibag', 'igen']) if (!pdta[b]) throw new Error(`bloc ${b} manquant`);

  /**
   * Générateurs des zones d'un en-tête : une table opérateur → valeur par zone.
   * @param {{o: number}} bags
   * @param {{o: number}} gens
   * @param {number} z0 Première zone.
   * @param {number} z1 Zone suivant la dernière.
   * @returns {Array<Map<number, number>>}
   */
  const zones = (bags, gens, z0, z1) => {
    const out = [];
    for (let z = z0; z < z1; z++) {
      const g0 = dv.getUint16(bags.o + z * 4, true), g1 = dv.getUint16(bags.o + (z + 1) * 4, true);
      const m = new Map();
      for (let g = g0; g < g1; g++) m.set(dv.getUint16(gens.o + g * 4, true), dv.getUint16(gens.o + g * 4 + 2, true));
      out.push(m);
    }
    return out;
  };
  /**
   * Plage d'un générateur (octet bas : minimum, octet haut : maximum), ou la valeur par défaut.
   * @param {Map<number, number> | undefined} z
   * @param {number} op
   * @param {[number, number]} defaut
   * @returns {[number, number]}
   */
  const plage = (z, op, defaut) => (z?.has(op) ? [/** @type {number} */ (z.get(op)) & 255, /** @type {number} */ (z.get(op)) >> 8] : defaut);

  const nInst = pdta.inst.n / 22 - 1;
  /** @type {Array<Array<[number, number, number, number]>>} Zones utiles de chaque instrument. */
  const instruments = [];
  for (let i = 0; i < nInst; i++) {
    const o = pdta.inst.o + i * 22;
    const zs = zones(pdta.ibag, pdta.igen, dv.getUint16(o + 20, true), dv.getUint16(o + 22 + 20, true));
    const globale = zs[0] && !zs[0].has(SAMPLE_ID) ? zs[0] : undefined;
    const k0 = plage(globale, KEY_RANGE, [0, 127]), v0 = plage(globale, VEL_RANGE, [0, 127]);
    instruments.push(zs.filter((z) => z.has(SAMPLE_ID)).map((z) => [...plage(z, KEY_RANGE, k0), ...plage(z, VEL_RANGE, v0)]));
  }

  const presets = new Map();
  for (let i = 0; i < pdta.phdr.n / 38 - 1; i++) {
    const o = pdta.phdr.o + i * 38;
    const programme = dv.getUint16(o + 20, true), banque = dv.getUint16(o + 22, true);
    const zs = zones(pdta.pbag, pdta.pgen, dv.getUint16(o + 24, true), dv.getUint16(o + 38 + 24, true));
    const globale = zs[0] && !zs[0].has(INSTRUMENT) ? zs[0] : undefined;
    const k0 = plage(globale, KEY_RANGE, [0, 127]), v0 = plage(globale, VEL_RANGE, [0, 127]);
    /** @type {Array<[number, number, number, number]>} */
    const utiles = [];
    for (const z of zs) {
      if (!z.has(INSTRUMENT)) continue;
      const [klo, khi] = plage(z, KEY_RANGE, k0), [vlo, vhi] = plage(z, VEL_RANGE, v0);
      for (const [a, b, c, d] of instruments[/** @type {number} */ (z.get(INSTRUMENT))] ?? []) {
        const r = /** @type {[number, number, number, number]} */ ([Math.max(a, klo), Math.min(b, khi), Math.max(c, vlo), Math.min(d, vhi)]);
        if (r[0] <= r[1] && r[2] <= r[3]) utiles.push(r);
      }
    }
    const cle = `${banque}:${programme}`;
    if (!presets.has(cle)) presets.set(cle, utiles); // un preset en double : le premier compte
  }
  return { presets };
}

/**
 * Dit si une note a un échantillon dans un preset.
 * @param {TouchesSoundFont} touches Rendu par {@link lireTouches}.
 * @param {number} banque
 * @param {number} programme
 * @param {number} touche Hauteur MIDI (0 à 127).
 * @param {number} velocite Vélocité MIDI (1 à 127).
 * @returns {boolean | null} null si le SoundFont n'a pas ce preset.
 */
export function aEchantillon(touches, banque, programme, touche, velocite) {
  const zs = touches.presets.get(`${banque}:${programme}`);
  if (!zs) return null;
  return zs.some(([klo, khi, vlo, vhi]) => touche >= klo && touche <= khi && velocite >= vlo && velocite <= vhi);
}
