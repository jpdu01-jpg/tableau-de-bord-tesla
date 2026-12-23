// Trames réelles de la capture Teslogic du 24/11/2026.
package fr.tableaudebord.coeur

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class CanTest {
  private fun hex(t: String) = t.split(" ").map { it.toInt(16).toByte() }.toByteArray()
  private fun paquet(vararg trames: String) = hex(trames.joinToString(" "))
  private fun donnees(vararg trames: String) = donneesTeslogic(decoderPaquet(paquet(*trames)))

  private val batterieHT = "32 01 29 94 ab fe 99 3d 00 00" // 379,29 V, 34,1 A
  private val vitesse = "57 12 31 cf 3a 23 2e 60 1d 01" // 35 km/h
  private val niveau = "92 02 e6 52 bb ae ba 01 00 00" // SOCUI 72,4 %
  private val energie0 = "52 03 00 80 87 0e 8c 0a 6d 0a" // capacité 74,38 kWh, reste 54,0 kWh
  private val energie1 = "52 03 01 00 50 01 6d 0a a6 00" // réserve 3,36 kWh
  private val regulateurActif = "86 22 3c 2c 5b 23 02 08 00 00" // enclenché, 91 km/h
  private val regulateurPret = "86 22 fd 12 32 23 02 0c 00 00" // prêt, 50 km/h proposés
  private val autopilot = "99 13 01 0a ff 80 b0 44 f1 0b" // Autopilot 1, limitation 50 km/h
  private val temperature = "32 03 0c 06 5f 5e 5f 00 00 00" // cellules entre 7,0 et 7,5 °C
  private val tensions = "32 03 39 1f cb 07 17 3d 00 00" // numéro 1 : tensions des cellules (ignorées)

  @Test fun `lecture de bits petit-boutiste`() {
    assertEquals(0x9429, lireBits(hex("29 94"), 0, 16))
    assertEquals(-341, lireBits(hex("ab fe"), 0, 16, signe = true))
    assertEquals(4, lireBits(hex("65 41"), 12, 4))
  }
  @Test fun `decoupage d'un paquet en trames de 10 octets`() {
    val t = decouperTrames(paquet(batterieHT, vitesse))
    assertEquals(listOf(0x132, 0x1257), t.map { it.id })
    assertEquals(8, t[1].octets.size)
  }
  @Test fun `tension, courant et puissance`() {
    val v = decoderPaquet(paquet(batterieHT))
    proche(v.tensionV, 379.29, 0.001)
    proche(v.courantA, 34.1, 0.001)
    proche(donneesTeslogic(v).puissanceKw, 12.93, 0.01)
  }
  @Test fun `recuperation = puissance negative`() = proche(donnees("32 01 29 94 55 01 00 00 00 00").puissanceKw, -12.93, 0.01)
  @Test fun `vitesse, batterie, regulateur, limitation`() {
    val v = decoderPaquet(paquet(vitesse, niveau, regulateurPret, autopilot))
    assertEquals(35.0, v.vitesseKmh)
    proche(v.batteriePct, 72.4, 0.001)
    proche(v.consigneKmh, 50.0, 0.001)
    assertEquals(1, v.etatRegulateur)
    assertEquals(1, v.etatAutopilot)
    val d = donneesTeslogic(v)
    assertEquals(35.0, d.vitesseKmh)
    assertEquals(72.0, d.batteriePct)
    assertEquals(Recu(50.0), d.limiteKmh)
    assertEquals(Recu<Double>(null), d.regulateurKmh) // seulement prêt : on n'affiche pas
    assertEquals(false, d.autopilotActif)
  }
  @Test fun `batterie affichee = energie hors reserve (71 %)`() {
    val m = MemoireTeslogic()
    val e0 = decoderPaquet(paquet(energie0))
    proche(e0.energiePleineKwh, 74.38, 0.001)
    proche(e0.energieRestanteKwh, 54.0, 0.001)
    assertNull(donneesTeslogic(e0, m).batteriePct) // réserve pas encore connue
    val e1 = decoderPaquet(paquet(energie1, niveau))
    proche(e1.reserveKwh, 3.36, 0.001)
    assertEquals(71.0, donneesTeslogic(e1, m).batteriePct)
    assertNull(donneesTeslogic(decoderPaquet(paquet(niveau)), m).batteriePct) // 0x292 ne l'écrase plus
  }
  @Test fun `consigne affichee quand le regulateur est enclenche`() {
    assertEquals(Recu(91.0), donnees(regulateurActif).regulateurKmh)
    assertNull(donnees(regulateurActif).autopilotActif)
    assertEquals(Recu(146.0), donnees("86 22 3c 2c 5b 22 02 08 00 00").regulateurKmh) // mph
    assertNull(donnees("86 02 e5 28 5d 28 31 00 00 00").regulateurKmh) // bus 0 figé
  }
  @Test fun `Autopilot actif pour les etats 3, 4, 5 seulement`() {
    val etats = listOf(0, 1, 2, 3, 4, 5, 8).map { donnees("99 13 0$it 0a 00 00 00 00 00 00").autopilotActif }
    assertEquals(listOf<Boolean?>(false, false, false, true, true, true, false), etats)
    assertNull(donnees(vitesse).autopilotActif)
  }
  @Test fun `limitation aucune ou inconnue`() {
    assertEquals(Recu<Double>(null), decoderPaquet(paquet("99 13 01 1f 00 00 00 00 00 00")).limiteKmh)
    assertNull(decoderPaquet(paquet("99 13 01 00 00 00 00 00 00 00")).limiteKmh)
  }
  @Test fun `angle mort gauche et droit`() {
    fun am(octet: String) = donnees("99 13 $octet 0a 00 00 00 00 00 00").let { it.angleMortGauche to it.angleMortDroit }
    assertEquals<Pair<Boolean?, Boolean?>>(false to false, am("01"))
    assertEquals<Pair<Boolean?, Boolean?>>(true to false, am("11"))
    assertEquals<Pair<Boolean?, Boolean?>>(true to false, am("21"))
    assertEquals<Pair<Boolean?, Boolean?>>(false to true, am("41"))
    assertEquals<Pair<Boolean?, Boolean?>>(false to true, am("81"))
    assertEquals<Pair<Boolean?, Boolean?>>(false to false, am("f1")) // 3 = indisponible
    assertNull(donnees(vitesse).angleMortGauche)
  }
  @Test fun `messages inconnus ignores, paquet vide`() {
    assertEquals(ValeursCAN(), decoderPaquet(paquet("99 03 01 0a 00 00 00 00 00 00")))
    assertEquals(DonneesTeslogic(), donneesTeslogic(decoderPaquet(ByteArray(0))))
  }
  @Test fun `rapport de boite P, R, D`() {
    assertEquals("P", donnees("18 01 97 86 30 00 00 48 00 80").rapport)
    assertEquals("R", donnees("18 11 48 6a 55 00 00 68 08 00").rapport)
    assertEquals("D", donnees("18 01 51 64 95 00 00 c8 78 ff").rapport)
    assertNull(donnees(vitesse).rapport)
  }
  @Test fun `temperature de la batterie = cellules les plus froides`() {
    val v = decoderPaquet(paquet(temperature))
    assertEquals(7.5, v.tempBatterieMaxC)
    assertEquals(7.0, v.tempBatterieMinC)
    assertEquals(7.0, donneesTeslogic(v).tempBatterieC)
    assertNull(decoderPaquet(paquet(tensions)).tempBatterieMinC)
    assertNull(donnees(vitesse).tempBatterieC)
  }
}
