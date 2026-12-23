package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class LimitesOSMTest {
  @Test fun maxspeed() {
    val attendus = mapOf("130" to 130.0, "50 mph" to 80.0, "FR:urban" to 50.0, "FR:rural" to 80.0, "90;110" to 90.0, "none" to null)
    for ((texte, kmh) in attendus) assertEquals(kmh, lireMaxspeed(texte), texte)
    assertNull(lireMaxspeed(null))
  }
  @Test fun `limitation par sens`() {
    val tags = mapOf("maxspeed" to "80", "maxspeed:forward" to "70")
    assertEquals(70.0, limitePourSens(tags, true)); assertEquals(80.0, limitePourSens(tags, false))
  }

  // Deux voies parallèles d'autoroute (une par sens) et une bretelle.
  private val sud = RouteOSM(mapOf("highway" to "motorway", "maxspeed" to "130", "ref" to "A 6"), listOf(Point(48.01, 3.0), Point(48.0, 3.0)))
  private val nord = RouteOSM(mapOf("highway" to "motorway", "maxspeed" to "110", "ref" to "A 6"), listOf(Point(48.0, 3.0003), Point(48.01, 3.0003)))
  private val bretelle = RouteOSM(mapOf("highway" to "motorway_link", "maxspeed" to "70"), listOf(Point(48.0, 3.0006), Point(48.01, 3.0006)))
  private val routes = listOf(sud, nord, bretelle)

  @Test fun `chaussee selon le cap`() {
    val milieu = Point(48.005, 3.00015)
    assertEquals(130.0, trouverRoute(routes, milieu, 180.0)?.limite)
    assertEquals(110.0, trouverRoute(routes, milieu, 0.0)?.limite)
    assertNull(trouverRoute(routes, Point(48.1, 3.1), 0.0))
  }
  @Test fun `double sens, limitation backward en sens inverse`() {
    val r = RouteOSM(mapOf("highway" to "primary", "maxspeed" to "80", "maxspeed:backward" to "50"), listOf(Point(48.0, 3.0), Point(48.01, 3.0)))
    assertEquals(50.0, trouverRoute(listOf(r), Point(48.005, 3.0), 180.0)?.limite)
    assertEquals(80.0, trouverRoute(listOf(r), Point(48.005, 3.0), 0.0)?.limite)
  }
  @Test fun `cap inconnu, la route la plus proche gagne`() =
    assertEquals(sud, trouverRoute(listOf(sud, nord), Point(48.005, 3.00002), null)?.route)
}

class MapboxTest {
  private fun pt(lat: Double, t: Double, precision: Double = 5.0) = PositionGPS(lat, 3.0, precision, t = t)

  @Test fun trace() {
    assertEquals(2, ajouterATrace(listOf(pt(48.0, 0.0)), pt(48.001, 1000.0)).size)
    assertEquals(1, ajouterATrace(listOf(pt(48.0, 0.0)), pt(48.0001, 1000.0)).size) // < 20 m
    assertTrue(ajouterATrace(emptyList(), pt(48.0, 0.0, 100.0)).isEmpty()) // imprécise
    var trace = emptyList<PositionGPS>()
    for (i in 0 until 20) trace = ajouterATrace(trace, pt(48 + i * 0.001, i * 1000.0))
    assertEquals(TRACE_MAX_POINTS, trace.size); assertEquals(48 + 19 * 0.001, trace.last().lat)
  }
  @Test fun url() {
    val u = urlMapMatching(listOf(pt(48.0, 1000.0), pt(48.001, 2000.0)), "pk.a/b")
    for (m in listOf("/mapbox/driving/3.000000,48.000000;3.000000,48.001000?", "annotations=maxspeed", "overview=full", "access_token=pk.a%2Fb")) {
      assertTrue(m in u, "$m absent de $u")
    }
    // horodatages strictement croissants même si identiques
    assertTrue("timestamps=1;2;3" in urlMapMatching(listOf(pt(48.0, 1000.0), pt(48.001, 1200.0), pt(48.002, 1500.0)), "k"))
  }
  @Test fun `maxspeed Mapbox`() {
    assertEquals(130.0, lireMaxspeedMapbox(VitesseMapbox(130.0, "km/h"))); assertEquals(80.0, lireMaxspeedMapbox(VitesseMapbox(50.0, "mph")))
    assertNull(lireMaxspeedMapbox(VitesseMapbox(unknown = true))); assertNull(lireMaxspeedMapbox(VitesseMapbox(none = true)))
  }
  private fun reponse(maxspeed: String, confiance: Double = 0.9) =
    """{"code":"Ok","matchings":[{"confidence":$confiance,"legs":[{"summary":"A6","annotation":{"maxspeed":$maxspeed}}]}]}"""
  @Test fun reponses() {
    assertEquals(LimiteMapbox(130.0, "A6"), limiteFinDeTrace(reponse("""[{"speed":110,"unit":"km/h"},{"speed":130,"unit":"km/h"}]""")))
    assertEquals(90.0, limiteFinDeTrace(reponse("""[{"speed":90,"unit":"km/h"},{"unknown":true}]"""))?.limite)
    assertNull(limiteFinDeTrace(reponse("""[{"speed":90,"unit":"km/h"}]""", 0.01))) // confiance trop faible
    assertNull(limiteFinDeTrace("""{"code":"NoMatch"}"""))
  }
  @Test fun compteur() {
    val nov = 1795392000000.0 // 23/11/2026 00:00 UTC
    val dec = 1796083200000.0 // 01/12/2026 00:00 UTC
    assertEquals(1, compterRequete(null, nov).n)
    assertEquals(42, compterRequete(CompteurMapbox("2026-11", 41), nov).n)
    assertEquals(1, compterRequete(CompteurMapbox("2026-11", 500), dec).n)
    assertTrue(quotaAtteint(CompteurMapbox("2026-11", QUOTA_MENSUEL_MAX), nov))
    assertFalse(quotaAtteint(CompteurMapbox("2026-11", QUOTA_MENSUEL_MAX), dec))
  }
}
