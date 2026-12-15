// Stations de recharge affichées sur la carte : Superchargeurs Tesla et stations Electra (liste data/bornes.json,
// fabriquée par outils/bornes.py à partir de la base nationale des bornes). Calcul pur, sans réseau.
import { distanceM } from './geo.js';

/** Réseaux montrés sur la carte (la liste contient aussi Ionity et Atlante, pour la commande Siri). */
export const RESEAUX_CARTE = ['tesla', 'electra'];

/** Rayon autour de la voiture : au-delà, la station est hors de la carte même au zoom le plus large. */
export const RAYON_STATIONS_KM = 40;

/** Stations Tesla et Electra à moins de `rayonKm` de la position, de la plus proche à la plus lointaine. */
export function stationsProches(bornes, position, rayonKm = RAYON_STATIONS_KM) {
  if (!position || !bornes?.length) return [];
  return bornes
    .filter((b) => RESEAUX_CARTE.includes(b.reseau))
    .map((b) => ({ ...b, distanceM: distanceM(position, b) }))
    .filter((b) => b.distanceM <= rayonKm * 1000)
    .sort((a, b) => a.distanceM - b.distanceM);
}
