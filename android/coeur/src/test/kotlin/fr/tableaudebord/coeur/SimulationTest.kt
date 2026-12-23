package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SimulationTest {
  @Test fun `itineraire charge`() { assertEquals(2221, routeDemo.size); proche(routeDemo.first().lat, 48.4046, 1e-6) }
  @Test fun `la voiture accelere, consomme et recoit une destination`() {
    val s = Simulation(maintenantMs = 0.0)
    val trajet = Trajet()
    var nav = EtatNavigation()
    var batterie: Double? = null
    repeat(120) {
      val (p, m) = s.avancer()
      trajet.ajouterPosition(p); trajet.ajouterPuissance(m.puissanceKw, p.t)
      m.batteriePct?.let { batterie = it }
      m.navigation?.let { nav = nav.appliquer(it) }
    }
    assertTrue(trajet.distanceKm > 0.5); assertTrue(trajet.energieKwh > 0)
    assertEquals(82.0, batterie); assertEquals("Auxerre", nav.destinationNom); assertTrue(nav.kmArrivee!! > 90)
  }
  @Test fun `consommation plausible a 90 km par heure`() = proche(consoInstantanee(puissanceModelY(25.0, 0.0), 90.0), 15.0, 4.0)
  @Test fun `arrivee, gare en P`() {
    val s = Simulation(listOf(PointDemo(48.0, 2.0, 20.0), PointDemo(48.001, 2.0, 20.0), PointDemo(48.002, 2.0, 0.0)), 0.0)
    assertEquals("P", (0 until 60).map { s.avancer().second.rapport }.last())
  }
}
