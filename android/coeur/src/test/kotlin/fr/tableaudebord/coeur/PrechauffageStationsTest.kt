package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class PrechauffageTest {
  private val electra = Borne("electra", "Aire de X", 47.0, 3.0, 300, 8)
  private val tesla = Borne("tesla", "Beaune", 47.5, 4.8, 250, 12)
  private val bornes = listOf(electra, tesla, destination(tesla.point, 0.0, 600.0).let { Borne("ionity", "Beaune", it.lat, it.lon, 350, 6) })

  @Test fun `borne Electra de la liste reconnue, meme a 200 m pres`() {
    assertEquals("Electra", borneNonTesla(electra.point, "Électra", bornes)?.nom)
    assertEquals("electra", borneNonTesla(destination(electra.point, 90.0, 200.0), "Électra Aire de X", bornes)?.reseau)
    assertNull(borneNonTesla(destination(electra.point, 90.0, RAYON_BORNE_M + 100), "Station de recharge", bornes))
  }
  @Test fun `un magasin pres d'une borne n'est pas une borne`() {
    fun borne(nom: String?, distance: Double = 150.0) = borneNonTesla(destination(electra.point, 90.0, distance), nom, bornes)
    assertNull(borne("Grand Frais")); assertNull(borne("Osborne")); assertNull(borne("Tesla Supercharger"))
    assertNull(borne(null)) // nom pas encore reçu : on attend
    assertEquals("Electra", borne("Station de recharge")?.nom)
    assertEquals("Electra", borne("12 rue des Lilas", 10.0)?.nom) // envoyée par la commande Siri
  }
  @Test fun `rien vers un Superchargeur ni une adresse quelconque`() {
    assertNull(borneNonTesla(tesla.point, "Supercharger Beaune", bornes))
    assertNull(borneNonTesla(destination(tesla.point, 0.0, 100.0), "Ionity Beaune", bornes))
    assertNull(borneNonTesla(Point(45.0, 5.0), "Maison", bornes))
    assertNull(borneNonTesla(null, "Electra", bornes))
  }
  @Test fun `borne absente de la liste, reconnue par son nom`() {
    val p = Point(50.8, 4.3)
    assertEquals(BorneNonTesla("autre", "Fastned"), borneNonTesla(p, "Fastned Bruxelles", bornes))
    assertEquals("Ionity", borneNonTesla(p, "Arrêt 2 : Aire de Y (Ionity)", emptyList())?.nom)
    assertNull(borneNonTesla(p, "Tesla Supercharger", emptyList()))
  }
  @Test fun `plus tot quand il fait froid`() =
    assertEquals(listOf(45.0, 35.0, 25.0, 40.0), listOf(-3.0, 10.0, 22.0, null).map(::minutesAvantArrivee))
  @Test fun `attendre, puis demarrer une seule fois par borne`() {
    fun d(min: Double?, pos: Point = electra.point, faites: Set<String> = emptySet()) = deciderPrechauffage(pos, "Electra", min, 2.0, bornes, faites)
    assertEquals(ActionPrechauffage.ATTENDRE, d(75.0)?.action); assertEquals(30.0, d(75.0)?.dansMin)
    assertEquals(ActionPrechauffage.DEMARRER, d(44.0)?.action)
    assertNull(assertNotNull(d(30.0, faites = setOf(cleDestination(electra.point)))).action)
    assertNull(d(1.0)); assertNull(d(null)); assertNull(d(20.0, tesla.point))
  }
  @Test fun `raisons de refus en francais`() {
    assertEquals("batterie trop basse", texteRefus("START_MANUAL_PRECON_low_battery"))
    assertTrue("Superchargeur" in texteRefus("START_MANUAL_PRECON_navigating_to_supercharger"))
    assertEquals("refus sans raison", texteRefus(""))
  }
}

class StationsTest {
  private val ici = Point(48.4, 2.7)
  private fun a(km: Int, reseau: String) = destination(ici, 90.0, km * 1000.0).let { Borne(reseau, "$reseau $km", it.lat, it.lon) }
  private val bornes = listOf(a(30, "electra"), a(5, "tesla"), a(10, "ionity"), a(12, "atlante"), a(55, "tesla"), a(20, "tesla"))

  @Test fun `Tesla et Electra dans le rayon, la plus proche d'abord`() {
    assertEquals(listOf("tesla 5", "tesla 20", "electra 30"), stationsProches(bornes, ici).map { it.nom })
    assertEquals(1, stationsProches(bornes, ici, 10.0).size)
    assertTrue(stationsProches(bornes, null).isEmpty()); assertTrue(stationsProches(emptyList(), ici).isEmpty())
  }
  @Test fun `liste du fichier lue`() {
    assertTrue(bornesRecharge.count { it.reseau == "tesla" } > 200)
    assertTrue(bornesRecharge.count { it.reseau == "electra" } > 300)
  }
}
