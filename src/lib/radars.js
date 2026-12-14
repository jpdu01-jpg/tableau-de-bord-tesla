// Zones de danger autour des radars fixes de vitesse (liste data/radars.json, fabriquée par outils/radars.py).
// La loi interdit d'indiquer l'emplacement précis d'un radar : l'app affiche seulement « Zone de danger » sur
// une longue portion de route autour de lui (longueurs habituelles : 4 km sur autoroute, 2 km sur route, 300 m en
// ville), jamais sa position, sa distance ni son type. Fonctions pures, testées dans tests/radars.test.js.
import { distanceM } from './geo.js';

/** Marge de sortie : on quitte la zone 10 % plus loin qu'on n'y entre, pour qu'elle ne clignote pas en bordure. */
export const MARGE_SORTIE = 1.1;
const M_PAR_DEGRE_LAT = 111320;

/** Rayon de la zone autour d'un radar, selon la vitesse maximale autorisée à son emplacement (inconnue : route). */
export function rayonZoneM(vmaKmh) {
  if (vmaKmh == null) return 2000;
  if (vmaKmh >= 110) return 4000; // autoroute, voie rapide
  if (vmaKmh >= 70) return 2000; // route
  return 300; // ville
}

/**
 * Suit l'entrée et la sortie des zones de danger.
 * radars : [[lat, lon, vma], …] ; dedans : état précédent.
 * Rend { dedans, entree } — entree est vrai seulement au moment où l'on entre dans une zone (pour le son).
 */
export function suivreZoneDanger(position, radars, dedans = false) {
  if (!position || !radars?.length) return { dedans: false, entree: false };
  const marge = dedans ? MARGE_SORTIE : 1;
  let trouve = false;
  for (const [lat, lon, vma] of radars) {
    const r = rayonZoneM(vma) * marge;
    if (Math.abs(lat - position.lat) * M_PAR_DEGRE_LAT > r) continue; // tri rapide : trop au nord ou au sud
    if (distanceM(position, { lat, lon }) <= r) { trouve = true; break; }
  }
  return { dedans: trouve, entree: trouve && !dedans };
}
