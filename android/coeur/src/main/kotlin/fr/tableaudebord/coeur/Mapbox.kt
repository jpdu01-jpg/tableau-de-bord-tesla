// Limitation de vitesse Mapbox (API Map Matching) — portage de Mapbox.swift et src/lib/mapbox.js.
// On envoie les dernières positions GPS ; Mapbox les recale sur la route et renvoie la vitesse maximale par portion.
package fr.tableaudebord.coeur

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import java.net.URLEncoder
import java.time.Instant
import java.time.ZoneOffset
import java.util.Locale
import kotlin.math.floor
import kotlin.math.max

const val TRACE_MAX_POINTS = 8 // positions envoyées à chaque requête
const val TRACE_ESPACEMENT_M = 20.0 // écart minimal entre deux positions de la trace
const val QUOTA_MENSUEL_MAX = 90000 // sécurité : le gratuit s'arrête à 100 000 requêtes par mois

/** Ajoute une position à la trace si elle est précise et assez loin de la précédente. */
fun ajouterATrace(trace: List<PositionGPS>, p: PositionGPS): List<PositionGPS> {
  if (p.precision != null && p.precision > 40) return trace
  if (trace.isNotEmpty() && distanceM(trace.last().point, p.point) < TRACE_ESPACEMENT_M) return trace
  return (trace + p).takeLast(TRACE_MAX_POINTS)
}

/** Adresse de la requête Map Matching pour une trace (au moins 2 positions). */
fun urlMapMatching(trace: List<PositionGPS>, jeton: String): String {
  val coords = trace.joinToString(";") { String.format(Locale.US, "%.6f,%.6f", it.lon, it.lat) }
  val rayons = trace.joinToString(";") { arrondiJS((it.precision ?: 10.0).coerceIn(5.0, 25.0)).toInt().toString() }
  // Horodatages en secondes, strictement croissants (exigé par Mapbox).
  var precedent = Double.NEGATIVE_INFINITY
  val temps = trace.joinToString(";") {
    precedent = max(floor(it.t / 1000), precedent + 1)
    precedent.toLong().toString()
  }
  // overview=full est exigé par Mapbox pour obtenir maxspeed (sinon erreur 422)
  return "https://api.mapbox.com/matching/v5/mapbox/driving/$coords" +
    "?annotations=maxspeed&overview=full&tidy=false&radiuses=$rayons&timestamps=$temps" +
    "&access_token=${URLEncoder.encode(jeton, "UTF-8")}"
}

/** Entrée « maxspeed » de Mapbox. */
data class VitesseMapbox(val speed: Double? = null, val unit: String? = null, val unknown: Boolean = false, val none: Boolean = false)

/** Entrée « maxspeed » de Mapbox → km/h (null si inconnue ou illimitée). */
fun lireMaxspeedMapbox(e: VitesseMapbox?): Double? {
  if (e == null || e.unknown || e.none || e.speed == null) return null
  return if (e.unit == "mph") arrondiJS(e.speed * MILE_KM) else e.speed
}

data class LimiteMapbox(val limite: Double?, val nom: String?)

private fun JsonObject.vrai(cle: String) = (this[cle] as? JsonPrimitive)?.booleanOrNull == true

/** Limitation à la position la plus récente (fin de la trace) ; null si pas de recalage ou confiance trop faible. */
fun limiteFinDeTrace(reponse: String, confianceMin: Double = 0.1): LimiteMapbox? {
  val r = runCatching { Json.parseToJsonElement(reponse) as? JsonObject }.getOrNull() ?: return null
  if (r["code"].texte() != "Ok") return null
  val recalage = (r["matchings"] as? JsonArray)?.lastOrNull() as? JsonObject ?: return null
  if ((recalage.nombre("confidence") ?: 1.0) < confianceMin) return null
  val portions = (recalage["legs"] as? JsonArray).orEmpty().filterIsInstance<JsonObject>()
  fun nom(p: JsonObject) = p["summary"].texte()?.ifEmpty { null }
  for (portion in portions.reversed()) {
    val vitesses = ((portion["annotation"] as? JsonObject)?.get("maxspeed") as? JsonArray).orEmpty()
    for (v in vitesses.reversed()) {
      if (v !is JsonObject || v.vrai("unknown")) continue
      return LimiteMapbox(lireMaxspeedMapbox(VitesseMapbox(v.nombre("speed"), v["unit"].texte(), none = v.vrai("none"))), nom(portion))
    }
  }
  return LimiteMapbox(null, portions.lastOrNull()?.let(::nom))
}

/** Compteur de requêtes du mois en cours (remis à zéro au changement de mois). */
data class CompteurMapbox(val mois: String, val n: Int)

private fun moisUTC(ms: Double): String = Instant.ofEpochMilli(ms.toLong()).atOffset(ZoneOffset.UTC).toString().take(7)

fun compterRequete(compteur: CompteurMapbox?, maintenant: Double): CompteurMapbox {
  val mois = moisUTC(maintenant)
  return CompteurMapbox(mois, (if (compteur?.mois == mois) compteur.n else 0) + 1)
}

fun quotaAtteint(compteur: CompteurMapbox?, maintenant: Double): Boolean =
  compteur != null && compteur.mois == moisUTC(maintenant) && compteur.n >= QUOTA_MENSUEL_MAX
