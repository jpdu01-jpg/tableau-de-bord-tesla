package fr.tableaudebord.coeur

import java.time.LocalDateTime
import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class HistoriqueTest {
  private val depart = LocalDateTime.of(2026, 11, 24, 8, 5).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli().toDouble()
  private val minute = 60000.0

  @Test fun `premier resume`() {
    val r = resumeTrajet(null, MesuresTrajet(depart, depart + 10 * minute, 12.0, 2.1, 66.0, "Arpajon", 8.0, 20.0, 15.0))
    assertEquals(66.0, r.batterieDebutPct); assertEquals(66.0, r.batterieFinPct); assertEquals("Arpajon", r.destination)
    val d = detailsTrajet(r)
    assertEquals(10.0, d.dureeMin)
    proche(d.kwh100, 17.5, 0.001); proche(d.vitesseMoyKmh, 72.0, 0.001)
    proche(d.temperatureMoy, 8.0, 1e-9); proche(d.ventFaceMoyKmh, 15.0, 1e-9)
  }
  @Test fun `mise a jour, meteo ponderee par les km`() {
    var r = resumeTrajet(null, MesuresTrajet(depart, depart + minute, 10.0, 2.0, 66.0, temperature = 10.0, ventKmh = 20.0, ventFaceKmh = 20.0))
    r = resumeTrajet(r, MesuresTrajet(depart, depart + 2 * minute, 40.0, 7.0, 60.0, temperature = 2.0, ventKmh = 10.0, ventFaceKmh = -10.0))
    assertEquals(66.0, r.batterieDebutPct); assertEquals(60.0, r.batterieFinPct); assertEquals(2.0, r.tempMin); assertEquals(10.0, r.tempMax)
    val d = detailsTrajet(r)
    assertEquals(6.0, d.batterieUtiliseePct)
    proche(d.temperatureMoy, 4.0, 1e-9); proche(d.ventMoyKmh, 12.5, 1e-9); proche(d.ventFaceMoyKmh, -2.5, 1e-9)
  }
  @Test fun `valeurs manquantes`() {
    var r = resumeTrajet(null, MesuresTrajet(depart, depart + minute, 5.0, 1.0, 70.0, "Paris"))
    r = resumeTrajet(r, MesuresTrajet(depart, depart + 2 * minute, 6.0, 1.2))
    assertEquals(70.0, r.batterieFinPct); assertEquals("Paris", r.destination)
    assertNull(detailsTrajet(r).temperatureMoy); assertNull(detailsTrajet(r).ventFaceMoyKmh)
    assertNull(detailsTrajet(r.copy(distanceKm = 0.8)).kwh100)
  }
  @Test fun `trajet trop court ignore, meme depart remplace, plus recent en tete`() {
    val a = ResumeTrajet(1000.0, 2000.0, 5.0)
    var h = majHistorique(majHistorique(emptyList(), a), ResumeTrajet(5000.0, 6000.0, 3.0))
    assertEquals(listOf(5000.0, 1000.0), h.map { it.debut })
    h = majHistorique(h, a.copy(distanceKm = 8.0))
    assertEquals(2, h.size); assertEquals(8.0, h[1].distanceKm)
    assertEquals(h, majHistorique(h, ResumeTrajet(9000.0, 9000.0, DISTANCE_MIN_KM - 0.1)))
  }
  @Test fun `temperature batterie moyenne`() {
    val a = resumeTrajet(null, MesuresTrajet(depart, depart + minute, 10.0, 1.0, temperatureBatterie = 15.0))
    val b = resumeTrajet(a, MesuresTrajet(depart, depart + 2 * minute, 40.0, 5.0, temperatureBatterie = 35.0))
    val c = resumeTrajet(b, MesuresTrajet(depart, depart + 3 * minute, 50.0, 6.0)) // boîtier absent
    proche(detailsTrajet(c).temperatureBatterieMoy, 30.0, 1e-9)
    assertNull(detailsTrajet(ResumeTrajet(0.0, minute, 5.0)).temperatureBatterieMoy)
    assertTrue(";30,0;" in historiqueCsv(listOf(c)).split("\r\n")[1])
  }
  @Test fun `taille limitee`() {
    var h = emptyList<ResumeTrajet>()
    for (i in 0 until TAILLE_MAX_HISTORIQUE + 5) h = majHistorique(h, ResumeTrajet(i.toDouble(), i.toDouble(), 1.0))
    assertEquals(TAILLE_MAX_HISTORIQUE, h.size); assertEquals(TAILLE_MAX_HISTORIQUE + 4.0, h[0].debut)
  }
  @Test fun `export CSV`() {
    val r1 = resumeTrajet(null, MesuresTrajet(depart, depart + 45 * minute, 52.34, 8.765, 66.0, "Gare; quai \"B\"", 3.25, 18.0, -0.2))
    val r2 = ResumeTrajet(depart - 86_400_000, depart - 86_400_000 + 5 * minute, 0.9, 0.1)
    val lignes = historiqueCsv(listOf(r1, r2)).split("\r\n")
    assertEquals(4, lignes.size)
    assertEquals(ENTETES_CSV.joinToString(";"), lignes[0])
    assertTrue(lignes[1].startsWith("23/11/2026;08:05;08:10;5;0,9;0,10;;"), lignes[1])
    assertEquals("24/11/2026;08:05;08:50;45;52,3;8,77;16,7;70;66;66;0;3,3;3,3;3,3;;18;0;\"Gare; quai \"\"B\"\"\"", lignes[2])
    assertEquals("", lignes[3])
  }
  @Test fun totaux() {
    val t = totauxHistorique(listOf(ResumeTrajet(0.0, 30 * minute, 40.0, 6.0), ResumeTrajet(0.0, 15 * minute, 10.0, 3.0)))
    assertEquals(2, t.trajets); assertEquals(50.0, t.distanceKm); assertEquals(9.0, t.energieKwh); assertEquals(45.0, t.dureeMin)
    proche(t.kwh100, 18.0, 1e-9)
    assertNull(totauxHistorique(emptyList()).kwh100)
  }
  @Test fun `lecture du format de l'app web`() {
    val l = lireTrajets("""[{"debut":1,"fin":2,"distanceKm":3,"energieKwh":0.5,"destination":"Arpajon","tempMin":null},{"debut":"x"},null]""")
    assertEquals(1, l.size); assertEquals("Arpajon", l[0].destination); assertEquals(0.0, l[0].kmTemp)
    assertTrue(lireTrajets("???").isEmpty())
  }
}

class SauvegardeTest {
  private fun t(debut: Int, fin: Int, destination: String? = null) = ResumeTrajet(debut.toDouble(), fin.toDouble(), 10.0, destination = destination)

  @Test fun `seuls les trajets nouveaux ou prolonges sont renvoyes`() {
    assertEquals(2, aEnvoyer(listOf(t(1, 10), t(2, 20))).size)
    val envoyes = marquerEnvoyes(emptyMap(), listOf(t(1, 10), t(2, 20)))
    val liste = listOf(t(3, 30), t(2, 25), t(1, 10))
    assertEquals(listOf(3.0, 2.0), aEnvoyer(liste, envoyes).map { it.debut })
    assertTrue(aEnvoyer(liste, marquerEnvoyes(envoyes, liste)).isEmpty())
  }
  @Test fun `decoupage en paquets`() {
    assertEquals(listOf(200, 200, 50), paquets((0 until 450).toList()).map { it.size })
    assertTrue(paquets(emptyList<ResumeTrajet>()).isEmpty())
  }
  @Test fun fusion() {
    val f = fusionnerHistoriques(listOf(t(3, 30, "local"), t(1, 10, "local")), listOf(t(3, 35, "distant"), t(2, 20), t(1, 10, "distant")))
    assertEquals(listOf(3.0, 2.0, 1.0), f.map { it.debut }); assertEquals("distant", f[0].destination); assertEquals("local", f[2].destination)
    val g = fusionnerHistoriques((0 until TAILLE_MAX_HISTORIQUE + 10).map { t(it, it) }, emptyList())
    assertEquals(TAILLE_MAX_HISTORIQUE, g.size); assertEquals(TAILLE_MAX_HISTORIQUE + 9.0, g[0].debut)
  }
  @Test fun `format JSON identique a l'app web`() {
    val r = ResumeTrajet(1_764_512_345_000.0, 1_764_512_399_123.0, 12.5, 2.1, batterieDebutPct = 66.0, destination = "Arpajon")
    val json = ecrireTrajets(listOf(r))
    for (attendu in listOf("\"debut\":1764512345000,", "\"destination\":\"Arpajon\"", "\"batterieDebutPct\":66,", "\"kmTemp\":0,")) {
      assertTrue(attendu in json, "$attendu absent de $json")
    }
    assertEquals(listOf(r), lireTrajets(json))
  }
  @Test fun `heures entieres`() {
    val t = Trajet()
    t.ajouterPosition(PositionGPS(48.0, 2.0, 5.0, 20.0, t = 1_764_512_345_123.456))
    t.ajouterPosition(PositionGPS(48.01, 2.0, 5.0, 20.0, t = 1_764_512_405_987.6))
    assertEquals(1_764_512_345_123.0, t.debut); assertEquals(1_764_512_405_988.0, t.dernierMouvement)
    val r = resumeTrajet(null, MesuresTrajet(1_000.4, 2_000.6, 1.0, 0.0))
    assertEquals(1_000.0, r.debut); assertEquals(2_001.0, r.fin)
    val relu = lireTrajets("""[{"debut":1764512345123.456,"fin":1764512405987.6,"distanceKm":3}]""")
    assertEquals(1_764_512_345_123.0, relu[0].debut)
  }
  @Test fun `trajets supprimes retires`() {
    val liste = listOf(t(3, 30), t(2, 20), t(1, 10))
    assertEquals(listOf(3.0, 1.0), retirerSupprimes(liste, listOf(2.0)).map { it.debut })
    assertEquals(liste, retirerSupprimes(liste, emptyList()))
    assertEquals(liste, retirerSupprimes(liste, listOf(9.0)))
  }
}
