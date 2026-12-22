// Itinéraire calculé par la page (Mapbox Directions) quand la voiture ne donne que sa destination (page bluetooth/).
// Mêmes calculs que Itineraire.kt (app Android). Fonctions pures, testées dans tests/itineraire.test.js.
// La voiture calcule le sien avec son propre service : le tracé peut différer. Pour s'en approcher, on demande plusieurs
// itinéraires et on garde celui dont la longueur est la plus proche de la distance restante annoncée par la voiture.
import { distanceM, normalize360, pointToSegment } from './geo.js';
import { decoderPolyline } from './navigation.js';

/** Adresse de la requête. `cap` : sens de la marche (évite un demi-tour au départ), null à l'arrêt. */
export function urlItineraire(depart, cap, arrivee, jeton) {
  const p = (x) => `${x.lon.toFixed(6)},${x.lat.toFixed(6)}`;
  const sens = cap == null ? '' : `&bearings=${normalize360(Math.round(cap))},45;`;
  return `https://api.mapbox.com/directions/v5/mapbox/driving-traffic/${p(depart)};${p(arrivee)}` +
    `?alternatives=true&geometries=polyline6&overview=full${sens}&access_token=${encodeURIComponent(jeton)}`;
}

/** Itinéraires proposés par Mapbox, le plus rapide d'abord : [{ trace, km, minutes }]. */
export function lireItineraires(reponse) {
  return (reponse?.routes ?? []).flatMap((r) => {
    try {
      const trace = decoderPolyline(r.geometry);
      return trace.length >= 2 && Number.isFinite(r.distance) && Number.isFinite(r.duration)
        ? [{ trace, km: r.distance / 1000, minutes: r.duration / 60 }] : [];
    } catch {
      return [];
    }
  });
}

/** Celui qui ressemble le plus au trajet de la voiture ; le plus rapide si elle n'annonce pas de distance. */
export function choisirItineraire(propositions, kmVoiture) {
  if (kmVoiture == null) return propositions[0] ?? null;
  const ecart = (i) => Math.abs(i.km - kmVoiture);
  return propositions.reduce((m, i) => (m == null || ecart(i) < ecart(m) ? i : m), null);
}

/** Distance de la voiture au tracé, en mètres. */
export function distanceTraceM(p, trace) {
  let min = Infinity;
  for (let i = 1; i < trace.length; i++) min = Math.min(min, pointToSegment(p, trace[i - 1], trace[i]).distance);
  return min;
}

const ECART_MAX_M = 60;
const DELAI_MIN_MS = 15000; // aussi le délai avant un nouvel essai après un échec

/** Décide quand demander un nouvel itinéraire : nouvelle destination, ou voiture sortie du tracé. */
export class SuiviItineraire {
  #destination = null;
  #trace = null;
  #derniereDemande = -Infinity;
  #ecarts = 0; // positions consécutives hors du tracé

  /** Aucun tracé pour la destination actuelle. */
  get sansTrace() { return this.#trace == null; }
  recu(itineraire) { this.#trace = itineraire.trace; }

  /** À chaque position GPS : true s'il faut demander un itinéraire maintenant. */
  faut(p, arrivee, maintenant) {
    if (!arrivee) {
      this.#destination = this.#trace = null;
      return false;
    }
    if (!this.#destination || distanceM(this.#destination, arrivee) > 50) {
      this.#destination = arrivee;
      this.#trace = null;
    } else {
      if (p.accuracy != null && p.accuracy > 40) return false; // position trop vague pour conclure
      this.#ecarts = this.#trace && distanceTraceM(p, this.#trace) > ECART_MAX_M ? this.#ecarts + 1 : 0;
      if ((this.#trace && this.#ecarts < 3) || maintenant - this.#derniereDemande < DELAI_MIN_MS) return false;
    }
    this.#ecarts = 0;
    this.#derniereDemande = maintenant;
    return true;
  }
}
