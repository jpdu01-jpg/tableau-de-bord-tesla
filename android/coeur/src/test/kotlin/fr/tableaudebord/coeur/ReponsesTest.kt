package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class ReponsesTest {
  @Test fun `routes Overpass`() {
    val r = lireRoutesOSM("""{"elements":[{"type":"way","tags":{"ref":"D 607","maxspeed":"80"},"geometry":[{"lat":48.0,"lon":2.0},{"lat":48.1,"lon":2.1}]},{"type":"node"}]}""")
    assertEquals(listOf(RouteOSM(mapOf("ref" to "D 607", "maxspeed" to "80"), listOf(Point(48.0, 2.0), Point(48.1, 2.1)))), r)
    assertNull(lireRoutesOSM("<html>Too many requests</html>"))
  }
  @Test fun `meteo Open-Meteo`() {
    assertEquals(Meteo(270.0, 14.2, 6.0), lireMeteo("""{"current":{"wind_speed_10m":14.2,"wind_direction_10m":270,"temperature_2m":6}}"""))
    assertNull(lireMeteo("""{"error":true}"""))
  }
}
