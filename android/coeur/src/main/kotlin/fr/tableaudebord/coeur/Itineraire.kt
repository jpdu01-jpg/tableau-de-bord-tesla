// Itinéraire calculé par l'app (Mapbox Directions) quand la voiture ne donne que sa destination.
// La voiture calcule le sien avec son propre service : le tracé peut différer. Pour s'en approcher, on demande plusieurs
// itinéraires et on garde celui dont la longueur est la plus proche de la distance restante annoncée par la voiture.
package fr.tableaudebord.coeur

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import java.net.URLEncoder
import java.util.Locale
import kotlin.math.abs

data class Itineraire(val trace: List<Point>, val km: Double, val minutes: Double)

/** Adresse de la requête. `cap` : sens de la marche (évite un demi-tour au départ), null à l'arrêt. */
fun urlItineraire(depart: Point, cap: Double?, arrivee: Point, jeton: String): String {
  fun p(x: Point) = String.format(Locale.US, "%.6f,%.6f", x.lon, x.lat)
  val sens = cap?.let { "&bearings=${(arrondiJS(it).toInt() % 360 + 360) % 360},45;" } ?: ""
  return "https://api.mapbox.com/directions/v5/mapbox/driving-traffic/${p(depart)};${p(arrivee)}" +
    "?alternatives=true&geometries=polyline6&overview=full$sens&access_token=${URLEncoder.encode(jeton, "UTF-8")}"
}

/** Itinéraires proposés par Mapbox, le plus rapide d'abord ; liste vide si aucun ou réponse illisible. */
fun lireItineraires(reponse: String): List<Itineraire> {
  val r = runCatching { Json.parseToJsonElement(reponse) as? JsonObject }.getOrNull() ?: return emptyList()
  return (r["routes"] as? JsonArray).orEmpty().filterIsInstance<JsonObject>().mapNotNull { route ->
    val trace = route["geometry"].texte()?.let { g -> runCatching { decoderPolyline(g) }.getOrNull() }
    val m = route.nombre("distance")
    val s = route.nombre("duration")
    if (trace == null || trace.size < 2 || m == null || s == null) null else Itineraire(trace, m / 1000, s / 60)
  }
}

/** Celui qui ressemble le plus au trajet de la voiture ; le plus rapide si elle n'annonce pas de distance. */
fun choisirItineraire(propositions: List<Itineraire>, kmVoiture: Double?): Itineraire? =
  if (kmVoiture == null) propositions.firstOrNull() else propositions.minByOrNull { abs(it.km - kmVoiture) }

/** Distance de la voiture au tracé, en mètres. */
fun distanceTraceM(p: Point, trace: List<Point>): Double =
  trace.zipWithNext().minOfOrNull { (a, b) -> pointSegment(p, a, b).distance } ?: Double.POSITIVE_INFINITY

/**
 * Décide quand demander un nouvel itinéraire : nouvelle destination, ou voiture sortie du tracé.
 * `attendreVoiture` (avec Teslemetry) : laisse 15 s à la voiture pour donner le sien avant d'en calculer un.
 */
class SuiviItineraire(private val attendreVoiture: Boolean = false) {
  private var traceVoiture: List<Point>? = null
  private var destination: Point? = null
  private var trace: List<Point>? = null
  private var derniereDemande = Double.NEGATIVE_INFINITY
  private var ecarts = 0 // positions consécutives hors du tracé

  /** À chaque position GPS : true s'il faut demander un itinéraire maintenant. */
  fun faut(p: PositionGPS, arrivee: Point?, maintenant: Double): Boolean {
    if (arrivee == null) {
      destination = null
      trace = null
      return false
    }
    val nouvelle = destination?.let { distanceM(it, arrivee) > 50 } ?: true
    if (nouvelle) {
      destination = arrivee
      trace = traceVoiture?.takeIf { meneA(it, arrivee) }
      ecarts = 0
      derniereDemande = maintenant
      return trace == null && !attendreVoiture
    }
    if (p.precision != null && p.precision > 40) return false // position trop vague pour conclure
    val t = trace
    ecarts = if (t != null && distanceTraceM(p.point, t) > ECART_MAX_M) ecarts + 1 else 0
    if ((t == null || ecarts >= 3) && maintenant - derniereDemande >= DELAI_MIN_MS) {
      derniereDemande = maintenant
      ecarts = 0
      return true
    }
    return false
  }

  /** Aucun tracé pour la destination actuelle. */
  val sansTrace: Boolean get() = trace == null
  fun recu(i: Itineraire) { trace = i.trace }

  /** Itinéraire donné par la voiture elle-même (Teslemetry) ; liste vide : elle n'en a plus. */
  fun fourni(t: List<Point>) {
    traceVoiture = t.ifEmpty { null }
    if (t.isNotEmpty()) trace = t
    ecarts = 0
  }

  companion object {
    const val ECART_MAX_M = 60.0
    const val DELAI_MIN_MS = 15000.0 // aussi le délai avant un nouvel essai après un échec
  }
}
