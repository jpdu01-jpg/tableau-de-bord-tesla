package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ItineraireTest {
  private val depart = Point(48.4, 2.7)
  private val lyon = Point(45.76, 4.83)
  private val trace = listOf(depart, destination(depart, 0.0, 5000.0))
  private fun p(pt: Point, precision: Double = 5.0) = PositionGPS(pt.lat, pt.lon, precision, t = 0.0)
  private fun reponse(vararg km: Int) = """{"code":"Ok","routes":[${km.joinToString(",") {
    """{"geometry":"${encoderPolyline(trace).replace("\\", "\\\\")}","distance":${it * 1000},"duration":3600}""" }}]}"""

  @Test fun adresse() {
    val u = urlItineraire(depart, 359.8, lyon, "pk.a/b")
    for (m in listOf("driving-traffic/2.700000,48.400000;4.830000,45.760000?", "alternatives=true", "geometries=polyline6", "&bearings=0,45;&", "access_token=pk.a%2Fb")) assertTrue(m in u, "$m absent de $u")
    assertFalse("bearings" in urlItineraire(depart, null, lyon, "k"))
  }
  @Test fun `lecture et choix du plus proche de la voiture`() {
    val r = lireItineraires(reponse(420, 465))
    assertEquals(listOf(420.0, 465.0), r.map { it.km }); assertEquals(60.0, r[0].minutes); assertEquals(2, r[0].trace.size)
    assertEquals(465.0, choisirItineraire(r, 470.0)?.km); assertEquals(420.0, choisirItineraire(r, null)?.km)
    assertNull(choisirItineraire(emptyList(), 10.0))
    assertTrue(lireItineraires("""{"code":"NoRoute"}""").isEmpty()); assertTrue(lireItineraires("???").isEmpty())
  }
  @Test fun `nouvelle destination, puis sortie du trace`() {
    val s = SuiviItineraire()
    assertFalse(s.faut(p(depart), null, 0.0))
    assertTrue(s.faut(p(depart), lyon, 0.0))
    assertFalse(s.faut(p(depart), lyon, 1000.0)) // réponse attendue
    s.recu(Itineraire(trace, 5.0, 5.0))
    assertFalse(s.faut(p(destination(depart, 0.0, 2000.0)), lyon, 60000.0)) // sur le tracé
    val dehors = destination(destination(depart, 0.0, 2000.0), 90.0, 200.0)
    assertEquals(listOf(false, false, true), (1..3).map { s.faut(p(dehors), lyon, 60000.0 + it * 1000) })
    assertFalse((4..15).any { s.faut(p(dehors), lyon, 60000.0 + it * 1000) }) // pas plus d'une demande par 15 s
    assertTrue(s.faut(p(depart), depart, 80000.0)) // destination changée
  }
  @Test fun `echec, nouvel essai apres 15 s`() {
    val s = SuiviItineraire()
    s.faut(p(depart), lyon, 0.0)
    assertFalse(s.faut(p(depart), lyon, 14000.0)); assertTrue(s.faut(p(depart), lyon, 15000.0))
  }
  @Test fun `position vague ignoree`() {
    val s = SuiviItineraire()
    s.faut(p(depart), lyon, 0.0); s.recu(Itineraire(trace, 5.0, 5.0))
    val loin = destination(depart, 90.0, 500.0)
    assertFalse((1..5).any { s.faut(p(loin, 200.0), lyon, 60000.0 + it * 1000) })
  }
  @Test fun `trace ajoutee seulement avec une destination`() {
    val c = Conduite()
    c.recevoirItineraire(trace)
    assertFalse(c.navigation.active)
    c.recevoirTesla(MessageTesla(navigation = ChangementsNavigation(destinationNom = Recu("Lyon"), destinationPos = Recu(lyon))), 0.0)
    c.recevoirItineraire(trace)
    assertEquals(trace, c.navigation.trace)
  }
  @Test fun `avec Teslemetry, la voiture a 15 s pour donner son itineraire`() {
    val s = SuiviItineraire(attendreVoiture = true)
    assertFalse(s.faut(p(depart), lyon, 0.0)); assertFalse(s.faut(p(depart), lyon, 14000.0))
    assertTrue(s.faut(p(depart), lyon, 15000.0)) // rien reçu : on le calcule
  }
  @Test fun `itineraire de la voiture garde s'il mene a la destination`() {
    val arrivee = trace.last()
    val s = SuiviItineraire()
    s.fourni(trace) // reçu avant la position de la destination
    assertFalse(s.faut(p(depart), arrivee, 0.0)); assertFalse(s.sansTrace)
    assertFalse(s.faut(p(depart), arrivee, 60000.0))
    assertTrue(s.faut(p(depart), lyon, 61000.0)); assertTrue(s.sansTrace) // autre destination : il ne sert plus
  }
}
