package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class TrajetTest {
  private fun pos(lat: Double, t: Double, precision: Double = 5.0, vitesse: Double = 20.0) = PositionGPS(lat, 2.0, precision, vitesse, t = t)
  private fun trajet(vararg p: PositionGPS) = Trajet().apply { p.forEach(::ajouterPosition) }

  @Test fun `puissance et consommation`() {
    assertEquals(20.0, puissanceKw(400.0, 50.0))
    assertNull(puissanceKw(400.0, null))
    assertEquals(20.0, consoInstantanee(20.0, 100.0))
    assertNull(consoInstantanee(2.0, 0.0))
  }
  @Test fun `conso instantanee, puissance moyennee sur 3 s`() {
    val p = PuissanceLissee()
    assertNull(p.moyenne)
    p.ajouter(10.0, 0.0)
    assertEquals(10.0, p.moyenne)
    p.ajouter(30.0, 1000.0)
    p.ajouter(20.0, 2000.0)
    assertEquals(20.0, p.moyenne) // (10 + 30 + 20) / 3
    p.ajouter(40.0, 3000.0) // la mesure de t = 0 sort de la fenêtre
    assertEquals(30.0, p.moyenne)
    p.ajouter(-5.0, 20000.0) // après une coupure, seules les mesures récentes comptent
    assertEquals(-5.0, p.moyenne)
  }
  @Test fun distance() {
    proche(trajet(pos(48.0, 0.0), pos(48.001, 5000.0)).distanceM, 111.2, 0.5)
    assertEquals(0.0, trajet(pos(48.0, 0.0), pos(48.01, 1000.0, precision = 200.0)).distanceM) // imprécise
    assertEquals(0.0, trajet(pos(48.0, 0.0, vitesse = 0.0), pos(48.00005, 1000.0, vitesse = 0.0)).distanceM) // dérive GPS
  }
  @Test fun energie() {
    val t = Trajet()
    for (s in 0..3600 step 2) t.ajouterPuissance(20.0, s * 1000.0)
    proche(t.energieKwh, 20.0, 0.001)
    val coupure = Trajet().apply { ajouterPuissance(20.0, 0.0); ajouterPuissance(20.0, 300000.0) } // plus de 3 min
    assertEquals(0.0, coupure.energieKwh)
    val recup = Trajet().apply { ajouterPuissance(-36.0, 0.0); ajouterPuissance(-36.0, 10000.0) }
    proche(recup.energieKwh, -0.1, 0.0001)
  }
  @Test fun `energie, puissance tenue entre deux messages espaces`() {
    val t = Trajet()
    t.ajouterPuissance(30.0, 0.0); t.ajouterPuissance(10.0, 120000.0)
    proche(t.energieKwh, 1.0, 0.0001)
    t.ajouterPuissance(10.0, 156000.0)
    proche(t.energieKwh, 1.1, 0.0001)
  }
  @Test fun moyenne() {
    assertEquals(18.0, Trajet(distanceM = 100000.0, energieKwh = 18.0).moyenneKwh100)
    assertNull(Trajet(distanceM = 500.0, energieKwh = 1.0).moyenneKwh100)
  }
  @Test fun `sauvegarde puis reprise du trajet`() {
    val t = trajet(pos(48.0, 0.0), pos(48.001, 5000.0))
    t.ajouterPuissance(20.0, 0.0); t.ajouterPuissance(20.0, 10000.0)
    assertEquals(t, Trajet.depuisJson(t.versJson()))
    assertEquals(Trajet(), Trajet.depuisJson(Trajet().versJson()))
    assertNull(Trajet.depuisJson("???"))
  }
  @Test fun `dernier mouvement = derniere position en mouvement`() {
    val t = trajet(pos(48.0, 0.0), pos(48.001, 5000.0), pos(48.00101, 600000.0, vitesse = 0.0)) // garé, dérive GPS
    assertEquals(5000.0, t.dernierMouvement)
  }
  @Test fun `nouveau trajet au redemarrage selon la duree de l'arret`() {
    assertFalse(nouveauTrajetAuDepart(null, 1e9, true))
    assertFalse(nouveauTrajetAuDepart(0.0, PAUSE_PARKING_MS - 1, true))
    assertTrue(nouveauTrajetAuDepart(0.0, PAUSE_PARKING_MS, true))
    assertFalse(nouveauTrajetAuDepart(0.0, PAUSE_MAX_MS - 1, false))
    assertTrue(nouveauTrajetAuDepart(0.0, 91 * 60000.0, false)) // cas réel du 27/11
    assertFalse(nouveauTrajetAuDepart(0.0, PAUSE_SANS_INFO_MS - 1, null))
    assertTrue(nouveauTrajetAuDepart(0.0, PAUSE_SANS_INFO_MS, null))
  }
}
