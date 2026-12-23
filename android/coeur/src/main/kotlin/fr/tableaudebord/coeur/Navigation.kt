// Calculs de l'écran de navigation (portage de Navigation.swift et src/lib/navigation.js).
//
// La Tesla envoie l'itinéraire dans le champ RouteLine. Format observé : texte base64 → message protobuf →
// champ n° 1 = polyligne Google, précision 6. Le tracé ne couvre que l'étape en cours (jusqu'au prochain arrêt).
// Par sécurité, on accepte aussi une polyligne en base64 seule, ou une polyligne en clair.
package fr.tableaudebord.coeur

import java.util.Base64
import kotlin.math.abs
import kotlin.math.pow

/** Décode une polyligne au format Google (octets ASCII). IllegalArgumentException si elle est illisible. */
fun decoderPolyline(octets: ByteArray, precision: Int = 6): List<Point> {
  val facteur = 10.0.pow(precision)
  val points = mutableListOf<Point>()
  var i = 0
  var lat = 0L
  var lon = 0L
  fun lireNombre(): Long {
    var resultat = 0L
    var decalage = 0
    do {
      require(i < octets.size) { "polyligne tronquée" }
      val octet = octets[i++] - 63
      require(octet in 0..63 && decalage < 60) { "caractère invalide" }
      resultat = resultat or ((octet and 0x1f).toLong() shl decalage)
      decalage += 5
    } while (octet >= 0x20)
    return if (resultat and 1L != 0L) (resultat shr 1).inv() else resultat shr 1
  }
  while (i < octets.size) {
    lat += lireNombre()
    lon += lireNombre()
    points.add(Point(lat / facteur, lon / facteur))
  }
  return points
}

fun decoderPolyline(texte: String, precision: Int = 6): List<Point> = decoderPolyline(texte.toByteArray(), precision)

/** Encode une polyligne au format Google (sert aux tests et au mode démo). */
fun encoderPolyline(points: List<Point>, precision: Int = 6): String {
  val facteur = 10.0.pow(precision)
  var latPrec = 0L
  var lonPrec = 0L
  return buildString {
    fun ecrire(n: Long) {
      var v = if (n < 0) (n shl 1).inv() else n shl 1
      while (v >= 0x20) {
        append(((0x20L or (v and 0x1f)) + 63).toInt().toChar())
        v = v shr 5
      }
      append((v + 63).toInt().toChar())
    }
    for (p in points) {
      val lat = arrondiJS(p.lat * facteur).toLong()
      val lon = arrondiJS(p.lon * facteur).toLong()
      ecrire(lat - latPrec)
      ecrire(lon - lonPrec)
      latPrec = lat
      lonPrec = lon
    }
  }
}

/** Un tracé est plausible si toutes ses coordonnées sont sur la Terre. */
private fun plausible(points: List<Point>) = points.size >= 2 && points.all { abs(it.lat) <= 90 && abs(it.lon) <= 180 }

/** Lit le champ n° 1 (texte) d'un message protobuf, ou null s'il est absent. */
private fun champ1Protobuf(octets: ByteArray): ByteArray? {
  var i = 0
  fun varint(): Long {
    var v = 0L
    var decalage = 0
    do {
      require(i < octets.size && decalage < 63) { "protobuf tronqué" }
      val o = octets[i++].toInt()
      v = v or ((o and 0x7f).toLong() shl decalage)
      decalage += 7
    } while (o and 0x80 != 0)
    return v
  }
  while (i < octets.size) {
    val cle = varint()
    when ((cle % 8).toInt()) {
      0 -> varint()
      1 -> i += 8
      5 -> i += 4
      2 -> {
        val longueur = varint()
        require(longueur <= octets.size - i) { "protobuf tronqué" }
        val contenu = octets.copyOfRange(i, i + longueur.toInt())
        i += longueur.toInt()
        if (cle / 8 == 1L) return contenu
      }
      else -> throw IllegalArgumentException("protobuf illisible")
    }
  }
  return null
}

/** Tracé de l'itinéraire Tesla (champ RouteLine) → points, ou null si pas d'itinéraire / illisible. */
fun decoderRouteLine(valeur: String?): List<Point>? {
  if (valeur == null || valeur.length < 4) return null
  val base64 = runCatching { Base64.getDecoder().decode(valeur) }.getOrNull()
  val essais = listOf<() -> ByteArray?>(
    { base64?.let(::champ1Protobuf) }, // base64 → protobuf → polyligne
    { base64 }, // base64 → polyligne
    { valeur.toByteArray() }, // polyligne en clair
  )
  for (essai in essais) {
    val points = runCatching { essai()?.takeIf { it.isNotEmpty() }?.let { decoderPolyline(it) } }.getOrNull()
    if (points != null && plausible(points)) return points
  }
  return null
}

/** Navigation de la voiture, telle que l'app la garde. */
data class EtatNavigation(
  val destinationNom: String? = null,
  val destinationPos: Point? = null,
  val trace: List<Point>? = null,
  val minutesArrivee: Double? = null,
  val kmArrivee: Double? = null,
  val retardTraficMin: Double? = null,
  val batterieArriveePct: Double? = null,
) {
  /** Une navigation est en cours si la voiture a une destination ou un itinéraire. */
  val active: Boolean get() = destinationNom != null || !trace.isNullOrEmpty()

  /** Applique les changements reçus (les champs non reçus gardent leur valeur). */
  fun appliquer(c: ChangementsNavigation) = EtatNavigation(
    destinationNom = c.destinationNom.ou(destinationNom),
    destinationPos = c.destinationPos.ou(destinationPos),
    trace = c.trace.ou(trace),
    minutesArrivee = c.minutesArrivee.ou(minutesArrivee),
    kmArrivee = c.kmArrivee.ou(kmArrivee),
    retardTraficMin = c.retardTraficMin.ou(retardTraficMin),
    batterieArriveePct = c.batterieArriveePct.ou(batterieArriveePct),
  )
}

private fun <T> Recu<T>?.ou(ancienne: T?): T? = if (this != null) valeur else ancienne

/** Changements reçus : null = champ non reçu ; Recu(null) = reçu vide (plus de destination). */
data class ChangementsNavigation(
  val destinationNom: Recu<String>? = null,
  val destinationPos: Recu<Point>? = null,
  val trace: Recu<List<Point>>? = null,
  val minutesArrivee: Recu<Double>? = null,
  val kmArrivee: Recu<Double>? = null,
  val retardTraficMin: Recu<Double>? = null,
  val batterieArriveePct: Recu<Double>? = null,
)

/** Champs Tesla de navigation (unités américaines) → changements pour l'app. Seuls les champs présents comptent. */
fun navigationDepuisChamps(champs: ChampsTesla) = ChangementsNavigation(
  destinationNom = champs["DestinationName"]?.let { v -> Recu(v.texte?.ifEmpty { null }) },
  destinationPos = champs["DestinationLocation"]?.let { Recu(it.position) },
  trace = champs["RouteLine"]?.let { Recu(decoderRouteLine(it.texte)) },
  minutesArrivee = champs["MinutesToArrival"]?.let { Recu(it.nombre) },
  kmArrivee = champs["MilesToArrival"]?.let { v -> Recu(v.nombre?.let { it * MILE_KM }) },
  retardTraficMin = champs["RouteTrafficMinutesDelay"]?.let { Recu(it.nombre) },
  batterieArriveePct = champs["ExpectedEnergyPercentAtTripArrival"]?.let { Recu(it.nombre) },
)

enum class Bascule { OUVRIR, FERMER }

/** Bascule automatique : ouvre la carte quand une destination apparaît, la ferme quand elle disparaît. */
fun basculeAuto(avaitDestination: Boolean, aDestination: Boolean): Bascule? = when {
  !avaitDestination && aDestination -> Bascule.OUVRIR
  avaitDestination && !aDestination -> Bascule.FERMER
  else -> null
}

/** Heure d'arrivée (ms) à partir de maintenant (ms) et des minutes restantes. */
fun heureArrivee(maintenantMs: Double, minutes: Double?): Double? =
  if (minutes == null || !minutes.isFinite() || minutes < 0) null else maintenantMs + minutes * 60000

/** Zoom de la carte selon la vitesse : proche en ville, plus large sur autoroute. */
fun zoomPourVitesse(kmh: Double?): Double = 16.5 - (kmh ?: 0.0).coerceIn(0.0, 150.0) / 150 * 2.5 // 16,5 à l'arrêt → 14 à 150 km/h

/** Caméra de la carte : sens de la marche vers le haut, voiture dans le bas de l'écran, plus large quand on roule vite. */
data class CameraCarte(val centre: Point, val distanceM: Double, val cap: Double, val inclinaison: Double)

fun cameraCarte(position: Point, cap: Double?, vitesseKmh: Double?): CameraCarte {
  // zoom 16,5 (arrêt) → 500 m ; chaque niveau de zoom en moins double la distance (≈ 2,8 km à 150 km/h)
  val distance = 500 * 2.0.pow(16.5 - zoomPourVitesse(vitesseKmh))
  val centre = if (cap == null) position else destination(position, cap, distance * 0.12)
  return CameraCarte(centre, distance, cap ?: 0.0, 50.0)
}
