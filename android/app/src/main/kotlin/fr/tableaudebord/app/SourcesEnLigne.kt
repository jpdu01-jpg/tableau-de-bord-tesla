// Limitations OpenStreetMap (Overpass) et météo Open-Meteo : gratuits, sans clé. Portage de SourceLimites.swift.
package fr.tableaudebord.app

import fr.tableaudebord.coeur.LimiteRoute
import fr.tableaudebord.coeur.Meteo
import fr.tableaudebord.coeur.Point
import fr.tableaudebord.coeur.PositionGPS
import fr.tableaudebord.coeur.RouteOSM
import fr.tableaudebord.coeur.destination
import fr.tableaudebord.coeur.distanceM
import fr.tableaudebord.coeur.lireMeteo
import fr.tableaudebord.coeur.lireRoutesOSM
import fr.tableaudebord.coeur.trouverRoute
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.Locale

/** `texte` : null en cas d'échec ; `code` : réponse du serveur, 0 sans réseau. */
class ReponseWeb(val code: Int, val texte: String?)

/** `corps` présent : requête POST. */
suspend fun telecharger(adresse: String, delaiMs: Int, corps: String? = null): ReponseWeb = withContext(Dispatchers.IO) {
  val c = URL(adresse).openConnection() as HttpURLConnection
  try {
    c.connectTimeout = delaiMs
    c.readTimeout = delaiMs
    c.setRequestProperty("User-Agent", "TableauDeBord-Android/0.1")
    if (corps != null) {
      c.doOutput = true
      c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
      c.outputStream.use { it.write(corps.toByteArray()) }
    }
    val code = c.responseCode
    ReponseWeb(code, if (code == 200) c.inputStream.bufferedReader().use { it.readText() } else null)
  } catch (_: IOException) {
    ReponseWeb(0, null)
  } finally {
    c.disconnect()
  }
}

class SourceOSM(private val portee: CoroutineScope) {
  var etat = EtatSource.ATTENTE
    private set
  private var routes = emptyList<RouteOSM>()
  private var centre: Point? = null
  private var enCours = false
  private var derniereRequete = 0L
  private var serveur = 0

  /** À chaque position : limitation de la route la plus probable (zone téléchargée devant la voiture). */
  fun mettreAJour(p: PositionGPS): LimiteRoute? {
    val maintenant = System.currentTimeMillis()
    val loin = centre?.let { distanceM(it, p.point) > DISTANCE_RECHARGEMENT_M } ?: true
    if (loin && !enCours && maintenant - derniereRequete > DELAI_MIN_MS) {
      enCours = true
      derniereRequete = maintenant
      val devant = p.cap?.let { destination(p.point, it, AVANCE_M) } ?: p.point
      portee.launch { charger(devant); enCours = false }
    }
    return trouverRoute(routes, p.point, p.cap)?.let { LimiteRoute(it.limite, it.route.tags["ref"], it.route.tags["name"]) }
  }

  private suspend fun charger(c: Point) {
    val zone = String.format(Locale.US, "%d,%.5f,%.5f", RAYON_M, c.lat, c.lon)
    val requete = "[out:json][timeout:25];way(around:$zone)[highway~\"^($TYPES_ROUTES)$\"];out tags geom;"
    repeat(SERVEURS.size) {
      val lues = telecharger(SERVEURS[serveur], 30000, "data=" + URLEncoder.encode(requete, "UTF-8")).texte?.let(::lireRoutesOSM)
      if (lues != null) {
        routes = lues
        centre = c
        etat = EtatSource.OK
        return
      }
      serveur = (serveur + 1) % SERVEURS.size // serveur saturé : on essaie le suivant
    }
    etat = EtatSource.ERREUR // on garde l'ancienne zone et on réessaiera
  }

  private companion object {
    val SERVEURS = listOf(
      "https://overpass-api.de/api/interpreter",
      "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
      "https://overpass.private.coffee/api/interpreter",
    )
    const val RAYON_M = 1200
    const val AVANCE_M = 600.0 // centre de la zone placé devant la voiture
    const val DISTANCE_RECHARGEMENT_M = 600.0
    const val DELAI_MIN_MS = 15000L
    const val TYPES_ROUTES = "motorway|trunk|primary|secondary|tertiary|unclassified|residential|living_street|" +
      "motorway_link|trunk_link|primary_link|secondary_link|tertiary_link"
  }
}

/** Vent et température, toutes les 10 min ou après 10 km. */
class SourceMeteo(private val portee: CoroutineScope) {
  var etat = EtatSource.ATTENTE
    private set
  private var meteo: Meteo? = null
  private var position: Point? = null
  private var prochaine = 0L // pas de requête avant cette heure, sauf après 10 km
  private var enCours = false

  fun mettreAJour(p: PositionGPS): Meteo? {
    val loin = position?.let { distanceM(it, p.point) > 10000 } ?: false
    if ((System.currentTimeMillis() >= prochaine || loin) && !enCours) {
      enCours = true
      portee.launch { charger(p.point); enCours = false }
    }
    return meteo
  }

  private suspend fun charger(p: Point) {
    val lieu = String.format(Locale.US, "latitude=%.3f&longitude=%.3f", p.lat, p.lon)
    val lue = telecharger("https://api.open-meteo.com/v1/forecast?$lieu" +
      "&current=wind_speed_10m,wind_direction_10m,temperature_2m&wind_speed_unit=kmh", 15000).texte?.let(::lireMeteo)
    position = p
    if (lue != null) meteo = lue
    etat = if (lue != null) EtatSource.OK else EtatSource.ERREUR
    prochaine = System.currentTimeMillis() + if (lue != null) 10 * 60000 else 60000 // échec : nouvel essai dans 1 min
  }
}
