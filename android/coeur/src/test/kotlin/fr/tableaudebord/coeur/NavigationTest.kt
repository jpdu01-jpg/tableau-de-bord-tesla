package fr.tableaudebord.coeur

import java.util.Base64
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class NavigationTest {
  private val trace = listOf(Point(48.4046, 2.70152), Point(48.0, 3.1), Point(47.7986, 3.5672))
  private fun base64(o: ByteArray) = Base64.getEncoder().encodeToString(o)

  @Test fun `polyligne, exemple Google`() {
    val p = decoderPolyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@", 5)
    assertEquals(3, p.size)
    proche(p[0].lat, 38.5, 1e-9); proche(p[0].lon, -120.2, 1e-9); proche(p[2].lat, 43.252, 1e-9); proche(p[2].lon, -126.453, 1e-9)
  }
  @Test fun `polyligne, aller-retour`() {
    val p = decoderPolyline(encoderPolyline(trace))
    assertEquals(3, p.size)
    proche(p[2].lat, 47.7986, 1e-6); proche(p[2].lon, 3.5672, 1e-6)
  }

  /** RouteLine comme la voiture : protobuf { 1: polyligne, 2: … } en base64. */
  private fun routeLine(points: List<Point>): String {
    val poly = encoderPolyline(points).toByteArray()
    var n = poly.size
    var octets = byteArrayOf(0x0a)
    while (n >= 0x80) { octets += ((n and 0x7f) or 0x80).toByte(); n = n shr 7 }
    return base64(octets + n.toByte() + poly + byteArrayOf(0x15, 0, 0, 0x48, 0x42))
  }
  @Test fun `RouteLine, tous les formats`() {
    proche(decoderRouteLine(routeLine(trace))?.first()?.lat, 48.4046, 1e-6)
    assertEquals(80, decoderRouteLine(routeLine((0 until 80).map { Point(48 + it * 0.01, 2.5 + it * 0.013) }))?.size) // longueur sur 2 octets
    assertEquals(3, decoderRouteLine(base64(encoderPolyline(trace).toByteArray()))?.size)
    assertEquals(3, decoderRouteLine(encoderPolyline(trace))?.size)
    for (illisible in listOf(null, "", "!!!!!!")) assertNull(decoderRouteLine(illisible))
  }

  private fun t(s: String) = ValeurTesla.Texte(s)
  private fun n(v: Double) = ValeurTesla.Nombre(v)
  @Test fun `champs, conversion miles en km`() {
    val d = navigationDepuisChamps(mapOf("DestinationName" to t("Lyon"), "DestinationLocation" to ValeurTesla.Position(Point(45.76, 4.83)),
      "MinutesToArrival" to n(95.0), "MilesToArrival" to n(100.0), "RouteTrafficMinutesDelay" to n(4.0), "ExpectedEnergyPercentAtTripArrival" to n(31.0)))
    assertEquals(Recu("Lyon"), d.destinationNom); assertEquals(45.76, d.destinationPos?.valeur?.lat); assertEquals(Recu(95.0), d.minutesArrivee)
    proche(d.kmArrivee?.valeur, 160.9, 0.1)
    assertEquals(Recu(4.0), d.retardTraficMin); assertEquals(Recu(31.0), d.batterieArriveePct)
    assertEquals(ChangementsNavigation(minutesArrivee = Recu(12.0)), navigationDepuisChamps(mapOf("MinutesToArrival" to n(12.0))))
  }
  @Test fun `navigation annulee, champs non recus conserves`() {
    var nav = EtatNavigation().appliquer(navigationDepuisChamps(mapOf("DestinationName" to t("Lyon"), "MilesToArrival" to n(10.0), "RouteLine" to t(encoderPolyline(trace)))))
    assertTrue(nav.active)
    nav = nav.appliquer(navigationDepuisChamps(mapOf("MinutesToArrival" to n(12.0))))
    assertEquals("Lyon", nav.destinationNom); assertEquals(12.0, nav.minutesArrivee)
    nav = nav.appliquer(navigationDepuisChamps(listOf("DestinationName", "MilesToArrival", "RouteLine").associateWith { ValeurTesla.Nul }))
    assertNull(nav.destinationNom); assertNull(nav.kmArrivee); assertNull(nav.trace)
    assertFalse(nav.active)
    assertTrue(EtatNavigation(trace = trace).active)
  }
  @Test fun `bascule auto`() {
    assertEquals(Bascule.OUVRIR, basculeAuto(false, true)); assertEquals(Bascule.FERMER, basculeAuto(true, false))
    assertNull(basculeAuto(true, true)); assertNull(basculeAuto(false, false))
  }
  @Test fun `heure d'arrivee`() {
    assertEquals(1_795_433_700_000.0, heureArrivee(1_795_428_000_000.0, 95.0))
    assertNull(heureArrivee(0.0, null)); assertNull(heureArrivee(0.0, -1.0))
  }
  @Test fun `zoom et camera`() {
    assertEquals(16.5, zoomPourVitesse(0.0)); assertEquals(14.0, zoomPourVitesse(150.0)); assertEquals(14.0, zoomPourVitesse(300.0))
    val p = Point(48.0, 2.0)
    val arret = cameraCarte(p, 90.0, 0.0)
    assertEquals(500.0, arret.distanceM)
    proche(distanceM(p, arret.centre), 60.0, 1.0); proche(capDeg(p, arret.centre), 90.0, 0.1)
    proche(cameraCarte(p, 0.0, 150.0).distanceM, 2828.0, 1.0)
    assertEquals(p, cameraCarte(p, null, 50.0).centre) // cap inconnu : centré sur la voiture
  }
}
