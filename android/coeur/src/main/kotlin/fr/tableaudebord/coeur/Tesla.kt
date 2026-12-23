// Valeurs reçues de la voiture via Teslemetry (portage de Tesla.swift, src/lib/teslemetry.js et src/lib/teslaStream.js).
//
// Flux : GET https://api.teslemetry.com/sse/{VIN}?topics=data,state (en-tête « Authorization: Bearer <jeton> ») :
//   event: data  → { vin, createdAt, isCache, data: { VehicleSpeed: 34.8, Location: { latitude, longitude }, … } }
//   event: state → { vin, createdAt, state: 'online' | 'asleep' | 'offline' }
// Une valeur null = « invalide » (ex. pas de destination). Unités américaines (mph, miles), comme Tesla.
package fr.tableaudebord.coeur

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import java.time.OffsetDateTime
import kotlin.math.abs
import kotlin.math.min

internal const val MILE_KM = 1.609344

/** Une valeur de champ Tesla. */
sealed interface ValeurTesla {
  data object Nul : ValeurTesla
  data class Nombre(val n: Double) : ValeurTesla
  data class Texte(val t: String) : ValeurTesla
  data class Booleen(val b: Boolean) : ValeurTesla
  data class Position(val p: Point) : ValeurTesla
  data class Autre(val json: String) : ValeurTesla // objet non reconnu, gardé en texte JSON pour l'affichage

  val nombre: Double? get() = (this as? Nombre)?.n
  val texte: String? get() = (this as? Texte)?.t
  val position: Point? get() = (this as? Position)?.p
}

/** Champs reçus dans un message (seuls les champs présents ; une valeur Nul = champ reçu mais invalide). */
typealias ChampsTesla = Map<String, ValeurTesla>

/** Champs à cocher dans la console Teslemetry (le streaming est facturé par signal : ne pas en ajouter sans le dire). */
val CHAMPS_TESLEMETRY = listOf(
  "DestinationName", "DestinationLocation", "RouteLine", "MinutesToArrival", "MilesToArrival",
  "RouteTrafficMinutesDelay", "ExpectedEnergyPercentAtTripArrival",
  "BatteryLevel", "PackVoltage", "PackCurrent",
  "Gear", // rapport de boîte : la mise en P coupe les trajets même sans boîtier
  "BatteryHeaterOn", // chauffage de la batterie (voyant de préchauffage) : envoyé seulement quand il change
)

/** Au démarrage, Teslemetry renvoie d'abord les dernières valeurs connues (cache) : au-delà de 10 min, on les ignore. */
const val AGE_MAX_CACHE_MS = 10.0 * 60000

private val PREFIXES = mapOf("Gear" to "ShiftState") // « ShiftStateD » → « D »

/** Valeur JSON Teslemetry → valeur de l'app (positions en Point, rapport en lettre). */
fun valeurTeslemetry(nom: String, v: JsonElement?): ValeurTesla = when (v) {
  null, JsonNull -> ValeurTesla.Nul
  is JsonPrimitive -> {
    val booleen = if (v.isString) null else v.booleanOrNull
    val nombre = v.nombre()
    val prefixe = PREFIXES[nom]
    when {
      booleen != null -> ValeurTesla.Booleen(booleen)
      nombre != null -> ValeurTesla.Nombre(nombre)
      prefixe != null && v.content.startsWith(prefixe) ->
        v.content.removePrefix(prefixe).let { if (it.isEmpty()) ValeurTesla.Nul else ValeurTesla.Texte(it) }
      else -> ValeurTesla.Texte(v.content)
    }
  }
  is JsonObject -> {
    val lat = v.nombre("latitude")
    val lon = v.nombre("longitude")
    if (lat != null && lon != null) ValeurTesla.Position(Point(lat, lon)) else ValeurTesla.Autre(v.toString())
  }
  else -> ValeurTesla.Autre(v.toString())
}

/** Date ISO 8601 (avec ou sans fractions de seconde) → millisecondes depuis 1970. */
private fun lireDateISO(s: String?): Double? =
  s?.let { runCatching { OffsetDateTime.parse(it).toInstant().toEpochMilli().toDouble() }.getOrNull() }

sealed interface EvenementTeslemetry {
  data class Donnees(val champs: ChampsTesla, val t: Double, val cache: Boolean) : EvenementTeslemetry
  data class Etat(val etat: String) : EvenementTeslemetry
  data object Perime : EvenementTeslemetry
  data object Autre : EvenementTeslemetry
}

/** Interprète un événement du flux pour notre voiture. */
fun interpreterTeslemetry(texte: String, vin: String, maintenantMs: Double): EvenementTeslemetry {
  val m = runCatching { Json.parseToJsonElement(texte) as? JsonObject }.getOrNull() ?: return EvenementTeslemetry.Autre
  m["vin"].texte()?.let { if (it != vin) return EvenementTeslemetry.Autre }
  val t = lireDateISO(m["createdAt"].texte()) ?: maintenantMs
  m["state"].texte()?.let { return EvenementTeslemetry.Etat(it) }
  val data = m["data"] as? JsonObject ?: return EvenementTeslemetry.Autre
  val cache = (m["isCache"] as? JsonPrimitive)?.booleanOrNull ?: false
  if (cache && maintenantMs - t > AGE_MAX_CACHE_MS) return EvenementTeslemetry.Perime
  return EvenementTeslemetry.Donnees(data.mapValues { (nom, v) -> valeurTeslemetry(nom, v) }, t, cache)
}

private fun lireObjet(texte: String): JsonObject? = runCatching { Json.parseToJsonElement(texte) as? JsonObject }.getOrNull()

/** VIN à suivre parmi les voitures du compte (GET /api/metadata) : celui des Réglages, sinon le premier ; null si absent. */
fun choisirVin(metadata: String, vinRegle: String): String? {
  val vins = (lireObjet(metadata)?.get("vehicles") as? JsonObject)?.keys.orEmpty().sorted()
  return if (vinRegle.isEmpty()) vins.firstOrNull() else vins.firstOrNull { it == vinRegle }
}

/** Résultat d'une commande : ok, ou refus (raison) ; `reseau` : erreur passagère, à réessayer. */
data class ResultatCommande(val ok: Boolean, val reseau: Boolean = false, val raison: String? = null)

/** Réponse de Teslemetry à une commande. `code` 0 : pas de réseau. */
fun lireReponseCommande(code: Int, texte: String?): ResultatCommande {
  if (code == 0) return ResultatCommande(false, reseau = true, raison = "réseau injoignable")
  if (code == 401 || code == 403) return ResultatCommande(false, raison = "accès refusé ($code) : vérifier les droits du jeton Teslemetry")
  val corps = lireObjet(texte.orEmpty()) ?: JsonObject(emptyMap())
  if (code !in 200..299) return ResultatCommande(false, reseau = code >= 500, raison = corps["error"].texte() ?: "Teslemetry a répondu $code")
  val reponse = corps["response"] as? JsonObject ?: corps
  if ((reponse["result"] as? JsonPrimitive)?.booleanOrNull == false) return ResultatCommande(false, raison = reponse["reason"].texte().orEmpty())
  return ResultatCommande(true)
}

data class ResumeConfig(val nbChamps: Int, val manquants: List<String>, val allocationPct: Double?)

/** Résumé de la configuration Teslemetry de la voiture (GET /api/config/{vin}). */
fun resumerConfigTeslemetry(config: JsonObject): ResumeConfig? {
  val champs = config["fields"] as? JsonObject ?: return null
  return ResumeConfig(champs.size, CHAMPS_TESLEMETRY.filter { it !in champs }, config.nombre("streaming_allowance_percent"))
}

fun resumerConfigTeslemetry(config: String): ResumeConfig? = lireObjet(config)?.let(::resumerConfigTeslemetry)

/** Texte court pour le diagnostic (les longues chaînes, comme RouteLine, sont coupées). */
fun texteValeur(v: ValeurTesla?, max: Int = 40): String {
  val s = when (v) {
    null, ValeurTesla.Nul -> return "—"
    is ValeurTesla.Position -> return "${nombreJS(v.p.lat)}, ${nombreJS(v.p.lon)}"
    is ValeurTesla.Nombre -> nombreJS(v.n)
    is ValeurTesla.Texte -> v.t
    is ValeurTesla.Booleen -> v.b.toString()
    is ValeurTesla.Autre -> v.json
  }
  return if (s.length > max) "${s.take(max)}… (${s.length} caractères)" else s
}

/** Nombre écrit comme en JavaScript (« 64 » et non « 64.0 »). */
private fun nombreJS(n: Double): String = if (n == Math.rint(n) && abs(n) < 1e15) n.toLong().toString() else n.toString()

// ---------- Conversion des champs Tesla en données du tableau de bord ----------

enum class UniteRegulateur { KMH, MPH }

/** Unité de CruiseSetSpeed, devinée en roulant (régulateur engagé : vitesse GPS proche de la consigne). */
fun devinerUniteRegulateur(consigne: Double?, vitesseGpsKmh: Double?): UniteRegulateur? {
  if (consigne == null || consigne <= 0 || vitesseGpsKmh == null || vitesseGpsKmh < 50) return null
  val ecartKmh = abs(consigne - vitesseGpsKmh)
  val ecartMph = abs(consigne * MILE_KM - vitesseGpsKmh)
  if (min(ecartKmh, ecartMph) > 8) return null // régulateur probablement pas engagé
  return if (ecartMph < ecartKmh) UniteRegulateur.MPH else UniteRegulateur.KMH
}

/** Ce que l'app garde d'un message à l'autre (tension et courant arrivent séparément). */
class MemoireTesla {
  var tension: Double? = null
  var courant: Double? = null
  var puissanceDirecte = false
  var niveauRecu = false
}

/** Données du tableau de bord tirées d'un message (null = rien de nouveau ; regulateurKmh == Recu(null) = régulateur coupé). */
data class DonneesTesla(
  var puissanceKw: Double? = null,
  var regulateurKmh: Recu<Double>? = null,
  var rapport: String? = null,
  var batteriePct: Double? = null,
  var chauffageBatterie: Boolean? = null, // null = pas reçu dans ce message
)

fun donneesTesla(champs: ChampsTesla, memoire: MemoireTesla, unite: UniteRegulateur = UniteRegulateur.KMH): DonneesTesla {
  val d = DonneesTesla()
  champs["PackVoltage"]?.let { memoire.tension = it.nombre }
  champs["PackCurrent"]?.let { memoire.courant = it.nombre }
  val directe = champs["Power"]
  if (directe != null) {
    // Champ « Power » (kW, négatif en récupération) : prioritaire sur tension × courant.
    memoire.puissanceDirecte = true
    d.puissanceKw = directe.nombre
  } else if (!memoire.puissanceDirecte && ("PackVoltage" in champs || "PackCurrent" in champs)) {
    d.puissanceKw = puissanceKw(memoire.tension, memoire.courant) // courant positif = la batterie se décharge
  }
  champs["CruiseSetSpeed"]?.let { c ->
    d.regulateurKmh = Recu(c.nombre?.takeIf { it > 0 }?.let { if (unite == UniteRegulateur.MPH) it * MILE_KM else it })
  }
  // Rapport de boîte : la mise en P marque la fin du trajet.
  d.rapport = champs["Gear"]?.texte?.takeIf { it in setOf("P", "R", "N", "D") }
  // Chauffage de la batterie en marche (préchauffage avant un Superchargeur, ou batterie froide)
  d.chauffageBatterie = champs["BatteryHeaterOn"]?.let { it == ValeurTesla.Booleen(true) }
  // BatteryLevel n'est envoyé que quand il varie d'au moins 1 % : en attendant, on affiche Soc.
  val niveau = champs["BatteryLevel"]?.nombre
  val soc = champs["Soc"]?.nombre
  if (niveau != null) {
    memoire.niveauRecu = true
    d.batteriePct = niveau
  } else if (soc != null && !memoire.niveauRecu) {
    d.batteriePct = arrondiJS(soc)
  }
  return d
}
