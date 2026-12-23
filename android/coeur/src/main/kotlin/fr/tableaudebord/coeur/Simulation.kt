// Mode démonstration : rejoue un vrai itinéraire (Fontainebleau → Auxerre, 105 km) et simule la Tesla.
// Portage de Simulation.swift et src/sources/simulation.js. Pur : on appelle avancer() une fois par seconde simulée.
package fr.tableaudebord.coeur

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** Modèle simplifié de consommation d'une Model Y (kW), selon la vitesse (m/s), l'accélération (m/s²) et le vent de face (m/s). */
fun puissanceModelY(vitesse: Double, acceleration: Double, ventDeFaceMs: Double = 0.0): Double {
  val masse = 2000.0
  val cx = 0.23
  val surface = 2.66
  val crr = 0.011
  val air = 1.2
  val vAir = vitesse + ventDeFaceMs
  val resistance = 0.5 * air * cx * surface * vAir * abs(vAir) + crr * masse * 9.81
  val roues = (resistance + masse * acceleration) * vitesse // W
  val batterie = if (roues > 0) roues / 0.88 else roues * 0.7 // rendement moteur / récupération
  return batterie / 1000 + 0.6 // + équipements (clim, électronique)
}

/** Point de l'itinéraire de démo : position et vitesse estimée (m/s). */
data class PointDemo(val lat: Double, val lon: Double, val vitesse: Double) {
  val point: Point get() = Point(lat, lon)
}

/** Itinéraire de démo (fichier route-demo.json, calculé par OSRM à partir d'OpenStreetMap). */
val routeDemo: List<PointDemo> by lazy {
  runCatching { Json.parseToJsonElement(ressource("route-demo.json") ?: "[]") as? JsonArray }.getOrNull().orEmpty().mapNotNull { e ->
    val l = e as? JsonArray ?: return@mapNotNull null
    PointDemo(l[0].nombre() ?: return@mapNotNull null, l[1].nombre() ?: return@mapNotNull null, l[2].nombre() ?: 0.0)
  }
}

/** Ce que la « voiture » simulée envoie à chaque seconde. */
data class MessageDemo(
  val puissanceKw: Double,
  val rapport: String,
  val regulateurKmh: Double? = null,
  val autopilotActif: Boolean = false,
  val batteriePct: Double? = null, // une fois par minute, comme la Tesla
  val tempBatterieC: Double? = null,
  val angleMortGauche: Boolean = false, // en réel : boîtier Teslogic
  val angleMortDroit: Boolean = false,
  val chauffageBatterie: Boolean? = null, // voyant de préchauffage (en réel : Teslemetry BatteryHeaterOn)
  val navigation: ChangementsNavigation? = null, // une fois par minute, après 15 s
)

class Simulation(private val route: List<PointDemo> = routeDemo, maintenantMs: Double) {
  private val traceNav = route.filterIndexed { k, _ -> k % 5 == 0 || k == route.size - 1 }.map { it.point } // un point sur 5 suffit
  private val cumulM = route.zipWithNext { a, b -> distanceM(a.point, b.point) }.runningFold(0.0, Double::plus)

  /** Vent de face (m/s), mis à jour par l'app à partir de la vraie météo. */
  var ventDeFaceMs = 0.0

  private var i = 0
  private var dansSegment = 0.0
  private var vitesse = 0.0
  private var t = maintenantMs
  private val debut = maintenantMs
  private var batterie = 82.0
  private var derniereBatterie = Double.NEGATIVE_INFINITY
  private var derniereNav = Double.NEGATIVE_INFINITY
  private var gareJusqua: Double? = null

  /** Avance d'une seconde simulée. */
  fun avancer(): Pair<PositionGPS, MessageDemo> {
    gareJusqua?.let { fin ->
      t += PAS_S * 1000
      val dernier = route.last()
      if (t >= fin) { // nouveau tour
        gareJusqua = null
        i = 0
        dansSegment = 0.0
        vitesse = 0.0
      }
      return PositionGPS(dernier.lat, dernier.lon, 5.0, 0.0, null, t) to MessageDemo(0.3, "P")
    }
    val cible = route[i].vitesse * 1.08 // OSRM est prudent : on roule un peu plus vite
    val acceleration = ((cible - vitesse) / PAS_S).coerceIn(-ACCELERATION_MAX, ACCELERATION_MAX)
    vitesse = max(0.0, vitesse + acceleration * PAS_S)
    dansSegment += vitesse * PAS_S

    var longueur = distanceM(route[i].point, route[i + 1].point)
    while (dansSegment > longueur && i < route.size - 2) {
      dansSegment -= longueur
      i += 1
      longueur = distanceM(route[i].point, route[i + 1].point)
    }
    if (i == route.size - 2 && dansSegment >= longueur) {
      gareJusqua = t + PAUSE_ARRIVEE_S * 1000 // arrivé : on se gare
      vitesse = 0.0
    }
    val p1 = route[i]
    val p2 = route[i + 1]
    val f = if (longueur > 0) min(1.0, dansSegment / longueur) else 0.0
    t += PAS_S * 1000
    val position = PositionGPS(p1.lat + (p2.lat - p1.lat) * f, p1.lon + (p2.lon - p1.lon) * f, 5.0, vitesse, capDeg(p1.point, p2.point), t)

    val kmh = vitesse * 3.6
    val puissance = puissanceModelY(vitesse, acceleration, ventDeFaceMs)
    batterie -= puissance * PAS_S / 3600 / CAPACITE_KWH * 100
    val cycle = (t - debut) % 40000 // angle mort : un véhicule à gauche puis à droite, toutes les 40 s
    var msg = MessageDemo(
      puissanceKw = puissance,
      rapport = "D",
      regulateurKmh = if (kmh > 70) arrondiJS(kmh / 5) * 5 else null, // régulateur au-dessus de 70 km/h
      autopilotActif = kmh > 70,
      angleMortGauche = kmh > 30 && cycle >= 10000 && cycle < 14000,
      angleMortDroit = kmh > 30 && cycle >= 25000 && cycle < 28000,
    )
    if (t - derniereBatterie >= 60000) {
      val temp = min(40.0, 12 + (t - debut) / 60000) // préchauffage en route, de 12 à 40 °C
      msg = msg.copy(batteriePct = arrondiJS(batterie), tempBatterieC = temp, chauffageBatterie = temp < 40)
      derniereBatterie = t
    }
    if (t - debut >= NAV_APRES_S * 1000 && t - derniereNav >= 60000) {
      val restantKm = (cumulM.last() - cumulM[i] - dansSegment) / 1000
      msg = msg.copy(navigation = ChangementsNavigation(
        destinationNom = Recu("Auxerre"),
        destinationPos = Recu(traceNav.last()),
        trace = Recu(traceNav),
        kmArrivee = Recu(restantKm),
        minutesArrivee = Recu(restantKm / KMH_MOYEN_NAV * 60),
        retardTraficMin = Recu(3.0),
        batterieArriveePct = Recu(arrondiJS(batterie - restantKm * 0.17 / CAPACITE_KWH * 100)),
      ))
      derniereNav = t
    }
    return position to msg
  }

  private companion object {
    const val ACCELERATION_MAX = 1.5 // m/s²
    const val PAS_S = 1.0 // une position par seconde, comme un vrai GPS
    const val CAPACITE_KWH = 75.0 // capacité utile approximative d'une Model Y Grande Autonomie
    const val NAV_APRES_S = 15.0 // la « destination est saisie dans la Tesla » après 15 s
    const val KMH_MOYEN_NAV = 85.0
    const val PAUSE_ARRIVEE_S = 180.0 // à l'arrivée : garé (P) 3 min, puis nouveau tour
  }
}
