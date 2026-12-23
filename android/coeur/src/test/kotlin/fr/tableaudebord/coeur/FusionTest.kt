package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull

class FusionTest {
  private val depart = Point(48.4, 2.7)
  private val lyon = Point(45.76, 4.83)
  private val nice = Point(43.7, 7.26)
  private val versLyon = listOf(depart, lyon)
  private fun nav(nom: String?, pos: Point?, trace: Recu<List<Point>>? = null) =
    ChangementsNavigation(destinationNom = Recu(nom), destinationPos = Recu(pos), trace = trace)
  private fun bt(n: ChangementsNavigation) = MessageTesla(DonneesTesla(puissanceKw = 20.0), n)

  @Test fun `Teslemetry seul, message inchange`() {
    val m = MessageTesla(DonneesTesla(puissanceKw = 12.0, rapport = "D"), nav("Lyon", lyon, Recu(versLyon)))
    assertEquals(m, FusionTesla().parTeslemetry(m, 0.0))
  }
  @Test fun `Bluetooth seul, message inchange`() {
    val m = bt(nav("Lyon", lyon))
    assertEquals(m, FusionTesla().parBluetooth(m, 0.0))
  }
  @Test fun `Bluetooth prioritaire, Teslemetry ajoute l'itineraire une seule fois`() {
    val f = FusionTesla()
    f.parBluetooth(bt(nav("Lyon", lyon)), 0.0)
    val recu = f.parTeslemetry(MessageTesla(DonneesTesla(puissanceKw = 5.0, regulateurKmh = Recu(130.0), rapport = "P"), nav("Lyon", lyon, Recu(versLyon))), 1000.0)
    assertEquals(MessageTesla(DonneesTesla(regulateurKmh = Recu(130.0))), recu)
    assertNull(f.parBluetooth(MessageTesla(DonneesTesla(batteriePct = 60.0)), 1500.0).navigation.trace) // charge : rien à ajouter
    assertEquals(Recu(versLyon), f.parBluetooth(bt(nav("Lyon", lyon)), 2000.0).navigation.trace)
    assertNull(f.parBluetooth(bt(nav("Lyon", lyon)), 3000.0).navigation.trace)
    val nouveau = versLyon.toList().let { listOf(it[0], destination(it[0], 90.0, 900.0), it[1]) }
    f.parTeslemetry(MessageTesla(navigation = ChangementsNavigation(trace = Recu(nouveau))), 3500.0) // la voiture a recalculé
    assertEquals(Recu(nouveau), f.parBluetooth(bt(nav("Lyon", lyon)), 4000.0).navigation.trace)
  }
  @Test fun `itineraire d'une autre destination ignore`() {
    val f = FusionTesla()
    f.parTeslemetry(MessageTesla(navigation = nav("Lyon", lyon, Recu(versLyon))), 0.0)
    assertNull(f.parBluetooth(bt(nav("Nice", nice)), 1000.0).navigation.trace)
  }
  @Test fun `Bluetooth perdu, Teslemetry redonne la destination`() {
    val f = FusionTesla()
    f.parBluetooth(bt(nav("Lyon", lyon)), 0.0)
    f.parTeslemetry(MessageTesla(navigation = nav("Nice", nice)), 1000.0)
    val minutes = MessageTesla(navigation = ChangementsNavigation(minutesArrivee = Recu(50.0)))
    val t = FusionTesla.BLUETOOTH_VALIDE_MS
    assertFalse(f.bluetoothRecent(t))
    assertEquals(nav("Nice", nice).copy(minutesArrivee = Recu(50.0)), f.parTeslemetry(minutes, t).navigation)
    assertEquals(minutes, f.parTeslemetry(minutes, t + 1000)) // ensuite, seulement les changements
  }
  @Test fun `destination supprimee, l'itineraire calcule disparait`() {
    val c = Conduite()
    val f = FusionTesla()
    c.recevoirTesla(f.parTeslemetry(MessageTesla(navigation = nav("Lyon", lyon)), 0.0), 0.0)
    c.recevoirItineraire(versLyon)
    assertEquals(Bascule.FERMER, c.recevoirTesla(f.parTeslemetry(MessageTesla(navigation = nav(null, null)), 1000.0), 1000.0).bascule)
  }
}
