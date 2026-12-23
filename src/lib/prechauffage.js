// Préchauffage automatique de la batterie avant une borne rapide qui n'est pas un Superchargeur Tesla.
// Calcul pur, sans réseau, testé dans tests/prechauffage.test.js.
//
// Pourquoi : la voiture préchauffe d'elle-même quand elle navigue vers un Superchargeur, jamais vers Electra, Ionity…
// Depuis la version 2026.44, Teslemetry peut lancer ce préchauffage à distance (commande start_manual_preconditioning).
// La destination envoyée par la voiture est toujours le prochain arrêt de l'itinéraire : si c'est une borne non Tesla,
// le tableau de bord lance le préchauffage quand l'arrivée approche, une seule fois par borne.
import { distanceM } from './geo.js';

/** Distance maximale entre la destination et une borne de la liste, quand le nom de la destination parle d'une borne. */
export const RAYON_BORNE_M = 400;
/** Sans ce nom (adresse, coordonnées envoyées par la commande Siri) : il faut viser la borne elle-même. */
export const RAYON_BORNE_EXACT_M = 30;

/** Noms de réseaux rapides non Tesla, pour une borne absente de data/bornes.json (Fastned, étranger…). */
const NOMS_NON_TESLA = /electra|ionity|atlante|fastned|allego|totalenergies|power ?dot|zunder|vianeo|ewiva|enbw|aral pulse|shell recharge/i;
const NOMS_TESLA = /supercharg|tesla/i;
/** Mots qui désignent une borne, sans nom de réseau. */
const MOTS_BORNE = /\b(recharge|charging|charger|chargeurs?|bornes?)\b/i;
const sansAccents = (texte) => (texte || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '');

/** Nom affiché de chaque réseau de la liste. */
const NOMS_RESEAUX = { electra: 'Electra', ionity: 'Ionity', atlante: 'Atlante' };

/**
 * La destination est-elle une borne rapide non Tesla ? Renvoie { reseau, nom } ou null.
 * Être près d'une borne ne suffit pas (un magasin a souvent des bornes sur son parking) : le nom de la destination
 * doit parler d'une borne, ou la destination être la borne elle-même. La borne la plus proche de la liste donne le
 * réseau (un Superchargeur au même endroit : la voiture s'en charge) ; sans borne proche, le nom seul décide.
 */
export function borneNonTesla(destinationPos, destinationNom, bornes) {
  if (!destinationPos || destinationPos.lat == null) return null;
  const nom = sansAccents(destinationNom);
  if (NOMS_TESLA.test(nom)) return null;
  const reseauDuNom = nom.match(NOMS_NON_TESLA)?.[0];
  let proche = null;
  let dMin = Infinity;
  for (const b of bornes ?? []) {
    const d = distanceM(destinationPos, b);
    if (d < dMin) [proche, dMin] = [b, d];
  }
  if (proche && dMin <= RAYON_BORNE_M) {
    if (proche.reseau === 'tesla') return null;
    if (!reseauDuNom && !MOTS_BORNE.test(nom) && dMin > RAYON_BORNE_EXACT_M) return null;
    return { reseau: proche.reseau, nom: NOMS_RESEAUX[proche.reseau] || proche.reseau };
  }
  return reseauDuNom ? { reseau: 'autre', nom: reseauDuNom } : null;
}

/**
 * Minutes avant l'arrivée où lancer le préchauffage : plus tôt quand il fait froid (batterie plus longue à chauffer).
 * Une fois chaude, la voiture la garde à température 30 min : partir trop tôt ne sert à rien.
 */
export function minutesAvantArrivee(temperatureC) {
  if (temperatureC == null) return 40;
  if (temperatureC < 5) return 45;
  if (temperatureC < 15) return 35;
  return 25;
}

/** Arrivée trop proche : la commande arriverait trop tard pour servir. */
export const MINUTES_MIN = 2;

/** Clé d'une destination (≈ 100 m) : sert à n'envoyer la commande qu'une fois par borne. */
export const cleDestination = (pos) => `${pos.lat.toFixed(3)},${pos.lon.toFixed(3)}`;

/**
 * Que faire maintenant ? Entrées : destination de la voiture (position, nom), minutes restantes, température
 * extérieure, liste des bornes et `faites` : ensemble des clés de destination déjà traitées.
 * Renvoie null (rien à afficher), ou { cle, borne, action: 'attendre' | 'demarrer', dansMin }.
 */
export function deciderPrechauffage({ destinationPos, destinationNom, minutesArrivee, temperatureC }, bornes, faites) {
  const borne = borneNonTesla(destinationPos, destinationNom, bornes);
  if (!borne || minutesArrivee == null) return null;
  const cle = cleDestination(destinationPos);
  if (faites?.has(cle)) return { cle, borne, action: null, dansMin: 0 };
  const seuil = minutesAvantArrivee(temperatureC);
  if (minutesArrivee > seuil) return { cle, borne, action: 'attendre', dansMin: minutesArrivee - seuil };
  if (minutesArrivee < MINUTES_MIN) return null;
  return { cle, borne, action: 'demarrer', dansMin: 0 };
}

/** Réponse de la voiture (raison d'un refus) en français. */
export function texteRefus(raison) {
  const r = String(raison || '');
  if (r.includes('low_battery')) return 'batterie trop basse';
  if (r.includes('dc_charger_connected')) return 'déjà branchée sur une borne rapide';
  if (r.includes('navigating_to_supercharger')) return 'la voiture va vers un Superchargeur (elle préchauffe seule)';
  if (r.includes('not_supported')) return 'non pris en charge par la voiture';
  return r || 'refus sans raison';
}
