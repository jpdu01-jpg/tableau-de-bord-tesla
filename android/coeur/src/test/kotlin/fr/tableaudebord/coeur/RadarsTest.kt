package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class RadarsTest {
  // Radar sur la D 607, limitée à 90 ; la voiture arrive du sud (cap nord)
  private val pos = Point(47.5, 3.5)
  private val radar = Radar(pos.lat, pos.lon, 90.0, "D607|N7")
  private fun sud(m: Int) = destination(pos, 180.0, m.toDouble())
  private fun nord(m: Int) = destination(pos, 0.0, m.toDouble())
  private val ville = LimiteRoute(50.0, nom = "Rue Grande")
  private fun zone(p: Point?, cap: Double? = 0.0, route: LimiteRoute? = LimiteRoute(90.0, "D 607"), trace: List<Point>? = null,
                   radars: List<Radar> = listOf(radar), enCours: Int? = null) = suivreZoneDanger(p, cap, route, trace, radars, enCours)

  @Test fun `rayon selon la vitesse autorisee`() =
    assertEquals(listOf(4000.0, 4000.0, 2000.0, 2000.0, 300.0, 2000.0), listOf(130.0, 110.0, 80.0, 70.0, 50.0, null).map(::rayonZoneM))
  @Test fun `cles de route`() {
    assertEquals("D607", cleRoute("D 607")); assertEquals("RUEDELEGLISE", cleRoute("Rue de l'Église"))
    assertEquals(setOf("D607", "N7", "ROUTEDEPARIS"), clesRouteVoiture(LimiteRoute(null, "D 607;N 7", "Route de Paris")))
    assertEquals(setOf("D607", "RUEGRANDE"), clesRouteVoiture(LimiteRoute(null, nom = "D 607, Rue Grande"))) // résumé Mapbox
    assertEquals(true, memeRoute("D607|N7", setOf("N7"))); assertEquals(false, memeRoute("D607", setOf("D60")))
    assertNull(memeRoute(null, setOf("D607"))); assertNull(memeRoute("D607", emptySet()))
  }
  @Test fun `radar devant sur la meme route, entree une seule fois`() {
    var z = zone(sud(2500))
    assertFalse(z.dedans)
    z = zone(sud(1900), enCours = z.radar)
    assertTrue(z.dedans && z.entree)
    z = zone(sud(500), enCours = z.radar)
    assertTrue(z.dedans && !z.entree)
  }
  @Test fun `radar derriere ou sur le cote`() { assertFalse(zone(nord(1000)).dedans); assertFalse(zone(sud(1000), cap = 90.0).dedans) }
  @Test fun `autre route ou route inconnue`() {
    assertFalse(zone(sud(1500), route = ville).dedans); assertFalse(zone(sud(1500), route = null).dedans)
    assertFalse(zone(sud(1500), radars = listOf(radar.copy(cles = null))).dedans)
  }
  @Test fun `avec un itineraire, seulement s'il passe par le radar`() {
    val parLeRadar = listOf(sud(3000), nord(3000))
    assertTrue(zone(sud(1500), trace = parLeRadar).dedans)
    assertFalse(zone(sud(1500), trace = listOf(sud(3000), destination(sud(3000), 60.0, 5000.0))).dedans)
    assertFalse(zone(sud(1500), route = null, trace = parLeRadar).dedans)
    assertFalse(zone(sud(1500), route = ville, trace = parLeRadar).dedans)
  }
  @Test fun `gardee 500 m apres le radar`() {
    val z = zone(sud(1000))
    assertTrue(zone(nord(400), enCours = z.radar).dedans); assertFalse(zone(nord(600), enCours = z.radar).dedans)
  }
  @Test fun `ville 300 m, autoroute 4 km`() {
    assertFalse(zone(sud(350), radars = listOf(radar.copy(vmaKmh = 50.0))).dedans)
    assertTrue(zone(sud(250), radars = listOf(radar.copy(vmaKmh = 50.0))).dedans)
    assertTrue(zone(sud(3800), radars = listOf(radar.copy(vmaKmh = 130.0))).dedans)
  }
  @Test fun `sans position, sans cap ou sans liste`() {
    assertFalse(zone(null).dedans); assertFalse(zone(sud(1000), cap = null).dedans); assertFalse(zone(sud(1000), radars = emptyList()).dedans)
  }
  @Test fun `liste des radars`() {
    assertTrue(radarsFrance.size > 2000)
    assertTrue(radarsFrance.all { it.lat > 40 || it.lat < 20 }) // métropole et outre-mer, pas d'inversion lat/lon
    assertEquals(listOf(Radar(48.4, 2.69, 90.0, "D607|N7"), Radar(48.5, 2.7, null), Radar(48.6, 2.8, 50.0)),
      lireRadars("""[[48.4,2.69,90,"D607|N7"],[48.5,2.7,null,null],[48.6,2.8,50]]"""))
  }
}
