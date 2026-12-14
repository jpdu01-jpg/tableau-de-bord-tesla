// Zones de danger autour des radars fixes de vitesse (liste data/radars.json, fabriquée par outils/radars.py).
// La loi interdit d'indiquer l'emplacement précis d'un radar : l'app affiche seulement « Zone de danger » sur
// une longue portion de route avant lui (longueurs habituelles : 4 km sur autoroute, 2 km sur route, 300 m en
// ville) et un peu après, jamais sa position, sa distance ni son type.
// Une zone ne s'ouvre que pour un radar devant la voiture, sur la route où elle roule, et, si un itinéraire est
// suivi dans la Tesla, sur cet itinéraire. Fonctions pures, testées dans tests/radars.test.js.
import { distanceM, bearingDeg, angleDiff, pointToSegment } from './geo.js';

/** Marge de sortie : on quitte la zone 10 % plus loin qu'on n'y entre, pour qu'elle ne clignote pas en bordure. */
export const MARGE_SORTIE = 1.1;
/** Radar « devant » : à moins de 60° du cap de la voiture (la route peut tourner un peu d'ici au radar). */
export const ECART_DEVANT_DEG = 60;
/** Zone déjà ouverte : gardée tant que le radar n'est pas passé derrière (virages). */
export const ECART_GARDE_DEG = 100;
/** Après le radar, la zone reste encore 500 m : sa fin ne doit pas révéler l'emplacement du radar. */
export const APRES_RADAR_M = 500;
/** L'itinéraire de la Tesla passe par le radar s'il en passe à moins de 80 m (positions parfois à ± 50 m). */
export const ITINERAIRE_MAX_M = 80;
const M_PAR_DEGRE_LAT = 111320;

/** Rayon de la zone autour d'un radar, selon la vitesse maximale autorisée à son emplacement (inconnue : route). */
export function rayonZoneM(vmaKmh) {
  if (vmaKmh == null) return 2000;
  if (vmaKmh >= 110) return 4000; // autoroute, voie rapide
  if (vmaKmh >= 70) return 2000; // route
  return 300; // ville
}

/** « D 607 » → « D607 », « Avenue de Fontainebleau » → « AVENUEDEFONTAINEBLEAU » (comme outils/radars.py). */
export function cleRoute(texte) {
  return String(texte).normalize('NFD').replace(/[̀-ͯ]/g, '').toUpperCase().replace(/[^A-Z0-9]/g, '');
}

/** Clés de la route où roule la voiture : numéro(s) et nom (OpenStreetMap ou Mapbox, plusieurs séparés par « ; » ou « , »). */
export function clesRouteVoiture(route) {
  const morceaux = [route?.ref, route?.name].filter(Boolean).flatMap((t) => String(t).split(/[;,]/));
  return new Set(morceaux.map(cleRoute).filter(Boolean));
}

/** Même route : une clé en commun. null si on ne peut pas savoir (route du radar ou de la voiture inconnue). */
export function memeRoute(clesRadar, clesVoiture) {
  if (!clesRadar || !clesVoiture.size) return null;
  return clesRadar.split('|').some((c) => clesVoiture.has(c));
}

/** L'itinéraire (liste de points {lat, lon}) passe-t-il par le radar ? */
export function itinerairePasse(radar, trace) {
  for (let i = 1; i < trace.length; i++) {
    if (pointToSegment(radar, trace[i - 1], trace[i]).distance <= ITINERAIRE_MAX_M) return true;
  }
  return false;
}

/**
 * Suit l'entrée et la sortie des zones de danger.
 * voiture : { position, cap, route: { ref, name }, trace } — trace : itinéraire de la Tesla (absent si aucun).
 * radars : [[lat, lon, vma, clés de la route], …] ; radarEnCours : numéro du radar de la zone ouverte (ou null).
 * Rend { radar, dedans, entree } — entree est vrai seulement au moment où une zone s'ouvre (pour le son).
 */
export function suivreZoneDanger(voiture, radars, radarEnCours = null) {
  const aucune = { radar: null, dedans: false, entree: false };
  const { position, cap } = voiture ?? {};
  if (!position || !radars?.length) return aucune;

  // Zone ouverte : gardée jusqu'à 500 m après le radar (ou si la voiture s'en éloigne nettement)
  const enCours = radarEnCours == null ? null : radars[radarEnCours];
  if (enCours) {
    const [lat, lon, vma] = enCours;
    const d = distanceM(position, { lat, lon });
    const devant = cap == null || Math.abs(angleDiff(cap, bearingDeg(position, { lat, lon }))) <= ECART_GARDE_DEG;
    if (d <= rayonZoneM(vma) * MARGE_SORTIE && (devant || d <= APRES_RADAR_M)) {
      return { radar: radarEnCours, dedans: true, entree: false };
    }
  }

  // Nouvelle zone : radar proche, devant, sur la même route, et sur l'itinéraire s'il y en a un
  if (cap == null) return aucune; // à l'arrêt, le GPS ne donne pas de cap
  const clesVoiture = clesRouteVoiture(voiture.route);
  const trace = voiture.trace?.length >= 2 ? voiture.trace : null;
  for (let i = 0; i < radars.length; i++) {
    const [lat, lon, vma, cles] = radars[i];
    const r = rayonZoneM(vma);
    if (Math.abs(lat - position.lat) * M_PAR_DEGRE_LAT > r) continue; // tri rapide : trop au nord ou au sud
    const radar = { lat, lon };
    if (distanceM(position, radar) > r) continue;
    if (Math.abs(angleDiff(cap, bearingDeg(position, radar))) > ECART_DEVANT_DEG) continue;
    // Toujours sur la route du radar (route inconnue : pas de zone) ; avec un itinéraire, il doit aussi y passer
    if (memeRoute(cles, clesVoiture) !== true) continue;
    if (trace && !itinerairePasse(radar, trace)) continue;
    return { radar: i, dedans: true, entree: true };
  }
  return aucune;
}
