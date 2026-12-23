// Réunion des sources pendant un trajet.
package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ConduiteTest {
  private val min = 60000.0
  private fun roule(lat: Double, t: Double) = PositionGPS(lat, 2.0, 5.0, 20.0, 0.0, t)
  private fun Conduite.gps(p: PositionGPS) = recevoirPosition(p, p.t)
  private fun Conduite.rapport(r: String, t: Double) = recevoirBoitier(DonneesTeslogic(rapport = r), t)
  private fun Conduite.tesla(d: DonneesTesla, t: Double) = recevoirTesla(MessageTesla(d), t)

  @Test fun `mise en P puis 5 min d'arret, nouveau trajet au redemarrage`() {
    val c = Conduite()
    c.gps(roule(48.0, 0.0)); c.gps(roule(48.001, 5000.0))
    assertTrue(c.rapport("P", 6000.0)) // vient de se garer
    assertFalse(c.gps(roule(48.002, 5000 + 4 * min))) // manœuvre courte
    val d = Conduite()
    d.gps(roule(48.0, 0.0)); d.gps(roule(48.001, 5000.0))
    d.rapport("P", 6000.0)
    d.rapport("D", 5000 + 6 * min) // on repart : le boîtier passe en D
    assertTrue(d.gps(roule(48.002, 5000 + 6 * min)))
    assertEquals(0.0, d.trajet.distanceM) // trajet neuf
  }
  @Test fun `bouchon en D, pas coupe avant 30 min`() {
    val c = Conduite()
    c.gps(roule(48.0, 0.0)); c.rapport("D", 500.0); c.gps(roule(48.001, 1000.0)); c.rapport("D", 1500.0)
    assertFalse(c.gps(roule(48.002, 1000 + 20 * min)))
  }
  @Test fun `voiture endormie = garee`() {
    val c = Conduite()
    c.gps(roule(48.0, 0.0)); c.gps(roule(48.001, 5000.0))
    assertTrue(c.recevoirEtatVoiture("asleep"))
    assertTrue(c.gps(roule(48.002, 5000 + 5 * min)))
  }
  @Test fun `voiture en veille, l'ecran peut s'eteindre`() {
    val c = Conduite()
    assertFalse(c.voitureEnVeille(0.0)) // rien reçu de la voiture : on garde l'écran allumé
    c.tesla(DonneesTesla(rapport = "D"), 0.0); assertFalse(c.voitureEnVeille(10 * min))
    c.tesla(DonneesTesla(rapport = "P"), 0.0); assertFalse(c.voitureEnVeille(10 * min)) // en P, présence inconnue
    c.recevoirPresence(true, 0.0); assertFalse(c.voitureEnVeille(30000.0)) // en charge, conducteur à bord
    assertTrue(c.voitureEnVeille(2 * min)) // la voiture ne répond plus
    c.recevoirPresence(true, 2 * min); assertFalse(c.voitureEnVeille(2 * min))
    c.recevoirPresence(false, 3 * min); assertTrue(c.voitureEnVeille(3 * min)) // conducteur descendu
    c.gps(roule(48.0, 3 * min)); assertFalse(c.voitureEnVeille(3 * min)) // le GPS voit la voiture rouler
    c.tesla(DonneesTesla(rapport = "D"), 4 * min); assertFalse(c.voitureEnVeille(4 * min))
    c.tesla(DonneesTesla(rapport = "P"), 5 * min); assertFalse(c.voitureEnVeille(5 * min)) // l'ancienne absence est oubliée
  }
  @Test fun `voiture endormie selon Teslemetry, puis reveillee`() {
    val c = Conduite()
    c.recevoirEtatVoiture("asleep"); assertTrue(c.voitureEnVeille(0.0))
    c.recevoirPresence(true, 0.0); assertFalse(c.voitureEnVeille(0.0)) // conducteur revenu
    c.recevoirEtatVoiture("asleep")
    c.recevoirEtatVoiture("online"); assertFalse(c.voitureEnVeille(0.0))
    c.recevoirEtatVoiture("offline"); assertFalse(c.voitureEnVeille(0.0)) // sans réseau (tunnel, parking) : pas une veille
  }
  @Test fun `boitier prioritaire tant qu'il emet`() {
    val c = Conduite()
    c.gps(roule(48.0, 0.0)) // GPS : 72 km/h
    c.tesla(DonneesTesla(puissanceKw = 30.0), 0.0)
    c.recevoirBoitier(DonneesTeslogic(vitesseKmh = 70.0, puissanceKw = 25.0, limiteKmh = Recu(80.0)), 0.0)
    var e = c.ecran(1000.0)
    assertEquals(70.0, e.vitesseKmh); assertEquals(25.0, e.puissanceKw); assertEquals(80.0, e.limiteKmh)
    assertEquals(SourceLimite.VOITURE, e.sourceLimite)
    e = c.ecran(4000.0) // boîtier muet depuis plus de 3 s
    assertEquals(72.0, e.vitesseKmh); assertEquals(30.0, e.puissanceKw); assertNull(e.limiteKmh)
  }
  @Test fun `limitation et nom de la route quand la voiture n'en connait pas`() {
    val c = Conduite()
    c.limite = LimiteRoute(110.0, "A 6", "Autoroute du Soleil")
    c.sourceLimite = SourceLimite.MAPBOX
    c.recevoirBoitier(DonneesTeslogic(limiteKmh = Recu(null)), 0.0)
    val e = c.ecran(1000.0)
    assertEquals(110.0, e.limiteKmh); assertEquals(SourceLimite.MAPBOX, e.sourceLimite)
    assertEquals("A 6 · Autoroute du Soleil", e.nomRoute)
  }
  @Test fun `donnees Tesla anciennes masquees`() {
    val c = Conduite()
    c.tesla(DonneesTesla(puissanceKw = 20.0, batteriePct = 64.0, regulateurKmh = Recu(110.0)), 0.0)
    assertEquals(20.0, c.ecran(10000.0).puissanceKw)
    assertNull(c.ecran(31000.0).puissanceKw)
    assertNull(c.ecran(31000.0).regulateurKmh)
    assertEquals(64.0, c.ecran(9 * min).batteriePct)
    assertNull(c.ecran(11 * min).batteriePct)
  }
  @Test fun `destination saisie ou supprimee`() {
    val c = Conduite()
    val m = MessageTesla(navigation = ChangementsNavigation(destinationNom = Recu("Lyon"), minutesArrivee = Recu(90.0)))
    assertEquals(Bascule.OUVRIR, c.recevoirTesla(m, 0.0).bascule)
    proche(c.ecran(30 * min).navigation.minutesArrivee, 60.0, 0.001) // décompte
    val fin = MessageTesla(navigation = ChangementsNavigation(destinationNom = Recu(null)))
    assertEquals(Bascule.FERMER, c.recevoirTesla(fin, 1000.0).bascule)
  }
  @Test fun `vent relatif`() {
    val c = Conduite()
    c.gps(roule(48.0, 0.0)) // cap 0 (nord)
    c.meteo = Meteo(0.0, 20.0, 7.0)
    val e = c.ecran(0.0)
    assertEquals("Vent de face", e.vent?.libelle); assertEquals(20.0, e.ventKmh); assertEquals(7.0, e.temperature)
  }
  @Test fun `resume pour l'historique au dernier mouvement`() {
    val c = Conduite()
    c.gps(roule(48.0, 0.0))
    assertNull(c.resumePourHistorique(null, 0.0)) // pas encore bougé
    c.gps(roule(48.01, min)); c.gps(roule(48.01, 5 * min).copy(vitesse = 0.0))
    val r = c.resumePourHistorique(null, 5 * min)
    assertEquals(min, r?.fin)
    proche(r?.distanceKm, 1.11, 0.01)
  }
  @Test fun `a pied apres s'etre gare, pas de trajet`() {
    assertTrue(deplacementAPied("P", 5.0))
    assertFalse(deplacementAPied("P", 40.0)) // en voiture : rapport P périmé
    assertFalse(deplacementAPied("D", 5.0))
    assertFalse(deplacementAPied(null, 5.0))
    val c = Conduite()
    c.gps(roule(48.0, 0.0)); c.gps(roule(48.01, min)); c.rapport("P", min + 1000)
    val km = c.trajet.distanceKm
    for (i in 1..10) assertFalse(c.gps(PositionGPS(48.01 + i * 0.00075, 2.0, 5.0, 1.4, 0.0, min + i * min))) // marche à 5 km/h
    assertEquals(km, c.trajet.distanceKm); assertEquals(min, c.trajet.dernierMouvement)
    c.rapport("D", 12 * min) // retour à la voiture
    assertTrue(c.gps(roule(48.02, 12 * min)))
  }
  @Test fun `gare en P, boitier hors de portee, puis RER`() {
    assertTrue(deplacementAPied("P", 90.0, boitierPerdu = true))
    assertFalse(deplacementAPied("D", 90.0, boitierPerdu = true))
    val c = Conduite()
    c.gps(roule(48.0, 0.0)); c.gps(roule(48.01, min)); c.rapport("P", min + 1000)
    val km = c.trajet.distanceKm
    for (i in 1..5) assertFalse(c.gps(PositionGPS(48.01 + i * 0.02, 2.0, 5.0, 25.0, 0.0, 10 * min + i * min))) // RER à 90 km/h
    assertEquals(km, c.trajet.distanceKm)
    c.rapport("D", 120 * min)
    assertTrue(c.gps(roule(48.2, 120 * min)))
  }
  @Test fun `depart au pas 2 h apres s'etre gare`() {
    val c = Conduite()
    c.gps(roule(48.0, 0.0)); c.gps(roule(48.01, min)); c.rapport("P", min + 1000)
    val fin = c.trajet.dernierMouvement
    c.rapport("D", 120 * min) // sortie de place au pas (3 km/h)
    assertFalse(c.gps(PositionGPS(48.0105, 2.0, 5.0, 0.8, 0.0, 120 * min)))
    assertEquals(fin, c.trajet.dernierMouvement) // l'ancien trajet ne s'allonge pas
    c.rapport("D", 120 * min + 5000)
    assertTrue(c.gps(roule(48.011, 120 * min + 5000)))
  }
  @Test fun `voiture endormie puis marche`() {
    val c = Conduite()
    c.gps(roule(48.0, 0.0)); c.gps(roule(48.01, min)); c.recevoirEtatVoiture("asleep")
    c.gps(PositionGPS(48.02, 2.0, 5.0, 1.4, 0.0, 20 * min))
    assertEquals(min, c.trajet.dernierMouvement)
  }
  @Test fun `alerte d'angle mort eteinte quand le boitier se tait`() {
    val c = Conduite()
    c.recevoirBoitier(DonneesTeslogic(angleMortGauche = true, angleMortDroit = false), 0.0)
    assertTrue(c.ecran(1000.0).angleMortGauche); assertFalse(c.ecran(1000.0).angleMortDroit)
    assertFalse(c.ecran(4000.0).angleMortGauche)
  }
  @Test fun `zone de danger, son a l'entree seulement`() {
    val c = Conduite()
    c.radars = listOf(Radar(48.02, 2.0, 80.0, "D607")) // zone de 2 km autour, sur la D 607
    c.limite = LimiteRoute(80.0, "D 607") // la voiture roule sur la D 607, vers le nord
    c.gps(roule(48.0, 0.0)) // à 2,2 km
    assertFalse(c.ecran(0.0).zoneDanger); assertFalse(c.entreeZoneDanger)
    c.gps(roule(48.005, 30000.0)) // à 1,7 km
    assertTrue(c.ecran(30000.0).zoneDanger); assertTrue(c.entreeZoneDanger)
    c.gps(roule(48.01, 60000.0))
    assertTrue(c.ecran(60000.0).zoneDanger); assertFalse(c.entreeZoneDanger)
  }
}
