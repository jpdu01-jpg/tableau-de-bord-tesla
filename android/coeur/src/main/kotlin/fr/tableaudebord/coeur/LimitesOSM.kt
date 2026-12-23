// Limitations de vitesse OpenStreetMap et choix de la route suivie (portage de LimitesOSM.swift et src/lib/maxspeed.js).
package fr.tableaudebord.coeur

import kotlin.math.abs
import kotlin.math.min

// Limitations « implicites » françaises quand OSM indique une catégorie au lieu d'un nombre.
private val IMPLICITES = mapOf(
  "FR:motorway" to 130.0, "FR:rural" to 80.0, "FR:urban" to 50.0, "FR:zone30" to 30.0,
  "FR:zone20" to 20.0, "FR:living_street" to 20.0, "FR:walk" to 6.0,
)
private val FORMAT_MAXSPEED = Regex("""(\d+(?:\.\d+)?)\s*([mM][pP][hH])?""")

/** Valeur OSM « maxspeed » → km/h, ou null si inconnue ou non chiffrée (« none », « signals »…). */
fun lireMaxspeed(valeur: String?): Double? {
  val v = valeur?.substringBefore(';')?.trim() ?: return null // « 90;110 » : on garde la première valeur
  IMPLICITES[v]?.let { return it }
  val m = FORMAT_MAXSPEED.matchEntire(v) ?: return null
  val n = m.groupValues[1].toDoubleOrNull() ?: return null
  return if (m.groupValues[2].isNotEmpty()) arrondiJS(n * MILE_KM) else n
}

/** Une route OpenStreetMap telle que renvoyée par Overpass. */
data class RouteOSM(val tags: Map<String, String>, val geometrie: List<Point>)

/** Limitation applicable selon le sens de circulation (sensDirect = dans le sens de dessin de la route). */
fun limitePourSens(tags: Map<String, String>, sensDirect: Boolean): Double? =
  lireMaxspeed((if (sensDirect) tags["maxspeed:forward"] else tags["maxspeed:backward"]) ?: tags["maxspeed"])

private fun sensUnique(tags: Map<String, String>): Boolean =
  tags["oneway"] == "yes" || tags["oneway"] == "1" || tags["highway"] == "motorway" || tags["junction"] == "roundabout"

data class RouteTrouvee(val route: RouteOSM, val distance: Double, val limite: Double?)

/** Route la plus probable pour une position et un cap (null si inconnu). null si aucune route à moins de distanceMax m. */
fun trouverRoute(routes: List<RouteOSM>, position: Point, cap: Double?, distanceMax: Double = 40.0): RouteTrouvee? {
  class Candidat(val score: Double, val route: RouteOSM, val distance: Double, val sensDirect: Boolean)
  var meilleur: Candidat? = null
  for (route in routes) {
    for ((a, b) in route.geometrie.zipWithNext()) {
      val (distance, capSegment) = pointSegment(position, a, b)
      if (distance > distanceMax) continue
      // Pénalité si la route ne va pas dans la même direction que la voiture.
      var sensDirect = true
      var ecart = 0.0
      if (cap != null) {
        val direct = abs(ecartAngle(cap, capSegment))
        val inverse = abs(ecartAngle(cap, capSegment + 180))
        if (sensUnique(route.tags)) {
          ecart = direct // on ne peut pas rouler à contresens
        } else {
          sensDirect = direct <= inverse
          ecart = min(direct, inverse)
        }
      }
      val bretelle = if (route.tags["highway"].orEmpty().endsWith("_link")) 8.0 else 0.0
      val score = distance + ecart / 3 + bretelle // 30° d'écart ≈ 10 m d'éloignement
      if (meilleur == null || score < meilleur.score) meilleur = Candidat(score, route, distance, sensDirect)
    }
  }
  return meilleur?.let { RouteTrouvee(it.route, it.distance, limitePourSens(it.route.tags, it.sensDirect)) }
}
