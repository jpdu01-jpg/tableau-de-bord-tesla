// Portage de Radars.swift et src/lib/radars.js : zones de danger autour des radars fixes de vitesse (liste radars.json,
// fabriquée par outils/radars.py). La loi interdit d'indiquer l'emplacement précis d'un radar : l'app affiche
// seulement « Zone de danger » sur une longue portion de route avant lui et un peu après, jamais sa position,
// sa distance ni son type. Une zone ne s'ouvre que pour un radar devant la voiture, sur la route où elle roule,
// et, si un itinéraire est suivi dans la Tesla, sur cet itinéraire.
package fr.tableaudebord.coeur

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import java.text.Normalizer
import kotlin.math.abs

/** Radar fixe de vitesse : position, vitesse maximale autorisée (km/h, parfois inconnue), clés de sa route (« D607|N7 »). */
data class Radar(val lat: Double, val lon: Double, val vmaKmh: Double?, val cles: String? = null) {
  val point: Point get() = Point(lat, lon)
}

/** Lignes du fichier : [lat, lon, vma, clés] ; les deux dernières valeurs peuvent manquer. */
internal fun lireRadars(json: String): List<Radar> =
  runCatching { Json.parseToJsonElement(json) as? JsonArray }.getOrNull().orEmpty().mapNotNull { e ->
    val l = e as? JsonArray ?: return@mapNotNull null
    Radar(l.getOrNull(0).nombre() ?: return@mapNotNull null, l.getOrNull(1).nombre() ?: return@mapNotNull null,
      l.getOrNull(2).nombre(), l.getOrNull(3).texte())
  }

/** Radars fixes de vitesse de France (le même fichier que l'app iPhone et l'app web). */
val radarsFrance: List<Radar> by lazy { lireRadars(ressource("radars.json") ?: "[]") }

/** Marge de sortie : on quitte la zone 10 % plus loin qu'on n'y entre, pour qu'elle ne clignote pas en bordure. */
const val MARGE_SORTIE_ZONE = 1.1
/** Radar « devant » : à moins de 60° du cap de la voiture (la route peut tourner un peu d'ici au radar). */
const val ECART_DEVANT_DEG = 60.0
/** Zone déjà ouverte : gardée tant que le radar n'est pas passé derrière (virages). */
const val ECART_GARDE_DEG = 100.0
/** Après le radar, la zone reste encore 500 m : sa fin ne doit pas révéler l'emplacement du radar. */
const val APRES_RADAR_M = 500.0
/** L'itinéraire de la Tesla passe par le radar s'il en passe à moins de 80 m (positions parfois à ± 50 m). */
const val ITINERAIRE_MAX_M = 80.0
private const val M_PAR_DEGRE_LAT = 111320.0

/** Rayon de la zone autour d'un radar, selon la vitesse maximale autorisée à son emplacement (inconnue : route). */
fun rayonZoneM(vmaKmh: Double?): Double = when {
  vmaKmh == null -> 2000.0
  vmaKmh >= 110 -> 4000.0 // autoroute, voie rapide
  vmaKmh >= 70 -> 2000.0 // route
  else -> 300.0 // ville
}

/** « D 607 » → « D607 », « Avenue de Fontainebleau » → « AVENUEDEFONTAINEBLEAU » (comme outils/radars.py). */
fun cleRoute(texte: String): String =
  Normalizer.normalize(texte, Normalizer.Form.NFD).uppercase().filter { it in 'A'..'Z' || it in '0'..'9' }

/** Clés de la route où roule la voiture : numéro(s) et nom (OpenStreetMap ou Mapbox, séparés par « ; » ou « , »). */
fun clesRouteVoiture(route: LimiteRoute?): Set<String> =
  listOfNotNull(route?.ref, route?.nom).flatMap { it.split(';', ',') }.map(::cleRoute).filter { it.isNotEmpty() }.toSet()

/** Même route : une clé en commun. null si on ne peut pas savoir (route du radar ou de la voiture inconnue). */
fun memeRoute(clesRadar: String?, clesVoiture: Set<String>): Boolean? =
  if (clesRadar == null || clesVoiture.isEmpty()) null else clesRadar.split('|').any { it in clesVoiture }

/** L'itinéraire passe-t-il par le radar ? */
fun itinerairePasse(radar: Point, trace: List<Point>): Boolean =
  trace.zipWithNext().any { (a, b) -> pointSegment(radar, a, b).distance <= ITINERAIRE_MAX_M }

/** `radar` : numéro du radar de la zone ouverte ; `entree` n'est vrai qu'au moment où une zone s'ouvre (pour le son). */
data class ZoneDanger(val radar: Int?, val dedans: Boolean, val entree: Boolean)

private val HORS_ZONE = ZoneDanger(null, dedans = false, entree = false)

/** Suit l'entrée et la sortie des zones de danger. `radarEnCours` : numéro du radar de la zone ouverte. */
fun suivreZoneDanger(
  position: Point?, cap: Double?, route: LimiteRoute?, trace: List<Point>?, radars: List<Radar>, radarEnCours: Int? = null,
): ZoneDanger {
  if (position == null || radars.isEmpty()) return HORS_ZONE

  // Zone ouverte : gardée jusqu'à 500 m après le radar (ou si la voiture s'en éloigne nettement)
  val enCours = radarEnCours?.let(radars::getOrNull)
  if (enCours != null) {
    val d = distanceM(position, enCours.point)
    val devant = cap == null || abs(ecartAngle(cap, capDeg(position, enCours.point))) <= ECART_GARDE_DEG
    if (d <= rayonZoneM(enCours.vmaKmh) * MARGE_SORTIE_ZONE && (devant || d <= APRES_RADAR_M)) {
      return ZoneDanger(radarEnCours, dedans = true, entree = false)
    }
  }

  // Nouvelle zone : radar proche, devant, sur la même route, et sur l'itinéraire s'il y en a un
  if (cap == null) return HORS_ZONE // à l'arrêt, le GPS ne donne pas de cap
  val clesVoiture = clesRouteVoiture(route)
  val itineraire = trace?.takeIf { it.size >= 2 }
  radars.forEachIndexed { i, r ->
    val rayon = rayonZoneM(r.vmaKmh)
    if (abs(r.lat - position.lat) * M_PAR_DEGRE_LAT > rayon) return@forEachIndexed // tri rapide : trop au nord ou au sud
    if (distanceM(position, r.point) > rayon) return@forEachIndexed
    if (abs(ecartAngle(cap, capDeg(position, r.point))) > ECART_DEVANT_DEG) return@forEachIndexed
    // Toujours sur la route du radar (route inconnue : pas de zone) ; avec un itinéraire, il doit aussi y passer
    if (memeRoute(r.cles, clesVoiture) != true) return@forEachIndexed
    if (itineraire != null && !itinerairePasse(r.point, itineraire)) return@forEachIndexed
    return ZoneDanger(i, dedans = true, entree = true)
  }
  return HORS_ZONE
}
