// Suivi d'un trajet : distance (GPS du téléphone) et énergie (puissance batterie) — portage de Trajet.swift et src/lib/trip.js.
package fr.tableaudebord.coeur

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlin.math.max

internal const val PRECISION_MAX_M = 35.0 // on ignore les positions GPS moins précises que ça
// La voiture n'envoie la puissance que quand elle change : au-delà de 3 min sans message, flux coupé, on n'intègre pas.
internal const val TROU_MAX_S = 180.0

// Fin automatique d'un trajet : il s'arrête au dernier mouvement ; au redémarrage, nouveau trajet si l'arrêt a assez duré.
const val PAUSE_PARKING_MS = 5.0 * 60000 // voiture mise en P ou endormie
const val PAUSE_SANS_INFO_MS = 10.0 * 60000 // rapport de boîte inconnu
const val PAUSE_MAX_MS = 30.0 * 60000 // arrêt très long : nouveau trajet même sans P connu
const val VITESSE_DEPART_KMH = 5.0
// Voiture en P (ou endormie) : un déplacement lent est celui du conducteur à pied, téléphone en poche, pas un trajet.
// Au-delà de cette vitesse, on est forcément dans un véhicule (rapport P périmé : boîtier pas encore reconnecté).
const val VITESSE_PIETON_MAX_KMH = 20.0

/**
 * Position à ignorer pour le trajet : voiture garée (dernier rapport connu P) et déplacement à allure de piéton.
 * Ou à n'importe quelle vitesse si le boîtier ne répond plus (`boitierPerdu` : entendu puis plus rien) : le téléphone
 * a quitté la voiture (train, RER…). Le rapport D (boîtier revenu ou Teslemetry) relance le trajet.
 */
fun deplacementAPied(dernierRapport: String?, vitesseKmh: Double?, boitierPerdu: Boolean = false): Boolean =
  dernierRapport == "P" && (boitierPerdu || (vitesseKmh ?: 0.0) < VITESSE_PIETON_MAX_KMH)

/**
 * Au redémarrage : faut-il commencer un nouveau trajet ?
 * parque : true = mis en P / endormie ; false = rapport connu et jamais P ; null = inconnu.
 */
fun nouveauTrajetAuDepart(dernierMouvement: Double?, maintenant: Double, parque: Boolean?): Boolean {
  if (dernierMouvement == null) return false
  val pause = maintenant - dernierMouvement
  return pause >= when (parque) {
    false -> PAUSE_MAX_MS
    true -> PAUSE_PARKING_MS
    null -> PAUSE_SANS_INFO_MS
  }
}

/** Puissance en kW à partir de la tension (V) et du courant (A). */
fun puissanceKw(tension: Double?, courant: Double?): Double? =
  if (tension == null || courant == null) null else tension * courant / 1000

/** Consommation instantanée en kWh/100 km (null sous 5 km/h). */
fun consoInstantanee(puissanceKw: Double?, vitesseKmh: Double?): Double? =
  if (puissanceKw == null || vitesseKmh == null || vitesseKmh < 5) null else puissanceKw / vitesseKmh * 100

/** Durée sur laquelle la puissance est moyennée pour la consommation instantanée (affichage plus stable). */
const val LISSAGE_CONSO_MS = 3000.0

/** Moyenne de la puissance sur les dernières secondes (avant la mesure la plus récente). */
class PuissanceLissee(private val fenetreMs: Double = LISSAGE_CONSO_MS) {
  private val mesures = mutableListOf<Pair<Double, Double>>() // kW, heure

  fun ajouter(kw: Double, t: Double) {
    mesures.add(kw to t)
    mesures.removeAll { it.second <= t - fenetreMs || it.second > t }
  }

  /** Puissance moyenne en kW, null sans mesure. */
  val moyenne: Double? get() = if (mesures.isEmpty()) null else mesures.sumOf { it.first } / mesures.size
}

/** Position GPS : vitesse en m/s, t en millisecondes. */
data class PositionGPS(
  val lat: Double,
  val lon: Double,
  val precision: Double? = null,
  val vitesse: Double? = null,
  val cap: Double? = null,
  val t: Double,
) {
  val point: Point get() = Point(lat, lon)
}

data class PointDate(val lat: Double, val lon: Double, val t: Double)
data class PuissanceDatee(val kw: Double, val t: Double)

data class Trajet(
  var distanceM: Double = 0.0,
  var energieKwh: Double = 0.0,
  var debut: Double? = null, // horodatage (ms) du premier point
  var dernierPoint: PointDate? = null,
  var dernierMouvement: Double? = null, // heure (ms) de la dernière position en mouvement : la « fin » du trajet
  var dernierePuissance: PuissanceDatee? = null,
) {
  fun ajouterPosition(p: PositionGPS) {
    // Heures arrondies à la milliseconde : l'heure de départ sert de clé (nombre entier) dans la sauvegarde en ligne.
    if (debut == null) debut = arrondiJS(p.t)
    if (p.precision != null && p.precision > PRECISION_MAX_M) return
    dernierPoint?.let { d0 ->
      val d = distanceM(Point(d0.lat, d0.lon), p.point)
      val enMouvement = (p.vitesse ?: 0.0) > 1 || d > 15 // filtre la « dérive » GPS à l'arrêt
      if (!enMouvement) return
      distanceM += d
      dernierMouvement = arrondiJS(p.t)
    }
    dernierPoint = PointDate(p.lat, p.lon, p.t)
  }

  /** Puissance batterie en kW (positif = consommation), t en ms. */
  fun ajouterPuissance(kw: Double, t: Double) {
    if (debut == null) debut = arrondiJS(t)
    dernierePuissance?.let { prec ->
      val dt = (t - prec.t) / 1000
      if (dt > 0 && dt <= TROU_MAX_S) energieKwh += prec.kw * dt / 3600 // la valeur précédente est restée valable
    }
    dernierePuissance = PuissanceDatee(kw, t)
  }

  val distanceKm: Double get() = distanceM / 1000

  /** Consommation moyenne en kWh/100 km (null tant que moins de 1 km parcouru). */
  val moyenneKwh100: Double? get() = if (distanceKm < 1) null else energieKwh / distanceKm * 100

  fun dureeS(maintenant: Double): Double = debut?.let { max(0.0, (maintenant - it) / 1000) } ?: 0.0

  /** Texte JSON, pour que le trajet survive à une fermeture de l'app. */
  fun versJson(): String = buildJsonObject {
    put("distanceM", nombreJson(distanceM))
    put("energieKwh", nombreJson(energieKwh))
    put("debut", nombreJson(debut))
    put("dernierMouvement", nombreJson(dernierMouvement))
    dernierPoint?.let { p ->
      put("dernierPoint", buildJsonObject { put("lat", nombreJson(p.lat)); put("lon", nombreJson(p.lon)); put("t", nombreJson(p.t)) })
    }
    dernierePuissance?.let { p ->
      put("dernierePuissance", buildJsonObject { put("kw", nombreJson(p.kw)); put("t", nombreJson(p.t)) })
    }
  }.toString()

  companion object {
    /** Trajet relu, ou null si le texte est illisible. */
    fun depuisJson(texte: String): Trajet? {
      val o = runCatching { Json.parseToJsonElement(texte) as? JsonObject }.getOrNull() ?: return null
      val point = (o["dernierPoint"] as? JsonObject)?.let { p ->
        PointDate(p.nombre("lat") ?: return@let null, p.nombre("lon") ?: return@let null, p.nombre("t") ?: return@let null)
      }
      val puissance = (o["dernierePuissance"] as? JsonObject)?.let { p ->
        PuissanceDatee(p.nombre("kw") ?: return@let null, p.nombre("t") ?: return@let null)
      }
      return Trajet(o.nombre("distanceM") ?: return null, o.nombre("energieKwh") ?: 0.0, o.nombre("debut"), point,
        o.nombre("dernierMouvement"), puissance)
    }
  }
}
