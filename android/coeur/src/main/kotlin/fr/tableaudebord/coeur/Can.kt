// Décodage des trames CAN du boîtier Teslogic V2 (Bluetooth) — portage de CAN.swift et src/lib/can.js.
//
// Le boîtier envoie des paquets de 240 octets = 24 trames de 10 octets :
//   2 octets : identifiant du message (petit-boutiste ; le chiffre des milliers en hexadécimal = numéro du bus CAN)
//   8 octets : contenu du message.
// Positions des valeurs : fichiers « DBC » publics d'opendbc, vérifiées sur une capture réelle (24/11/2026).
package fr.tableaudebord.coeur

import kotlin.math.max

/** Lit `n` bits à partir du bit `debut` (ordre petit-boutiste, comme Tesla). */
fun lireBits(octets: ByteArray, debut: Int, n: Int, signe: Boolean = false): Int {
  var v = 0
  for (i in 0 until n) {
    val b = debut + i
    val octet = octets.getOrNull(b shr 3)?.toInt() ?: continue
    if (octet and (1 shl (b and 7)) != 0) v = v or (1 shl i)
  }
  return if (signe && v >= 1 shl (n - 1)) v - (1 shl n) else v
}

class TrameCAN(val id: Int, val octets: ByteArray)

/** Découpe un paquet Bluetooth en trames. */
fun decouperTrames(paquet: ByteArray): List<TrameCAN> = (0..paquet.size - 10 step 10).map { i ->
  TrameCAN((paquet[i].toInt() and 0xff) or ((paquet[i + 1].toInt() and 0xff) shl 8), paquet.copyOfRange(i + 2, i + 10))
}

/** Valeurs brutes d'un paquet (seulement celles présentes ; la dernière trame de chaque type l'emporte). */
data class ValeursCAN(
  var tensionV: Double? = null,
  var courantA: Double? = null,
  var vitesseKmh: Double? = null,
  var batteriePct: Double? = null,
  var energiePleineKwh: Double? = null,
  var energieRestanteKwh: Double? = null,
  var reserveKwh: Double? = null,
  var consigneKmh: Double? = null,
  var etatRegulateur: Int? = null,
  var etatAutopilot: Int? = null,
  /** null = pas reçu ; Recu(null) = la voiture ne connaît pas de limitation. */
  var limiteKmh: Recu<Double>? = null,
  /** Alerte d'angle mort (DAS_blindSpotRearLeft/Right) : 0 = rien, 1 et 2 = alerte, 3 = indisponible. */
  var angleMortGauche: Int? = null,
  var angleMortDroit: Int? = null,
  var rapport: String? = null,
  var tempBatterieMinC: Double? = null,
  var tempBatterieMaxC: Double? = null,
)

private val RAPPORTS = mapOf(1 to "P", 2 to "R", 3 to "N", 4 to "D") // 0 = invalide, 7 = indisponible

fun decoderPaquet(paquet: ByteArray): ValeursCAN {
  val v = ValeursCAN()
  for (t in decouperTrames(paquet)) {
    val o = t.octets
    when (t.id) {
      0x118, 0x1118 -> v.rapport = RAPPORTS[lireBits(o, 21, 3)] // état du moteur (DI_systemStatus) : rapport de boîte
      0x132 -> { // batterie haute tension : tension et courant (positif = la batterie se décharge)
        v.tensionV = lireBits(o, 0, 16) * 0.01
        v.courantA = lireBits(o, 16, 16, signe = true) * -0.1
      }
      0x257, 0x1257 -> v.vitesseKmh = lireBits(o, 24, 9).toDouble() // vitesse affichée au tableau de bord
      0x292 -> v.batteriePct = lireBits(o, 10, 10) * 0.1 // « SOCUI », secours si 0x352 n'est pas encore arrivé
      0x352 -> when (lireBits(o, 0, 2)) { // énergie de la batterie, en deux messages alternés
        0 -> {
          v.energiePleineKwh = lireBits(o, 16, 16) * 0.02
          v.energieRestanteKwh = lireBits(o, 32, 16) * 0.02
        }
        1 -> v.reserveKwh = lireBits(o, 16, 16) * 0.01 // réserve que la voiture ne montre pas
      }
      0x332 -> if (lireBits(o, 0, 2) == 0) { // températures des cellules (BattBrickMinMax) ; le message 1 porte les tensions
        v.tempBatterieMaxC = lireBits(o, 16, 8) * 0.5 - 40
        v.tempBatterieMinC = lireBits(o, 24, 8) * 0.5 - 40
      }
      0x1286, 0x2286 -> { // DI_state : état du régulateur et consigne (le 0x286 du bus 0 est figé)
        v.etatRegulateur = lireBits(o, 12, 3)
        val c = lireBits(o, 15, 9) * 0.5
        v.consigneKmh = if (lireBits(o, 24, 1) == 1) c else c * MILE_KM // bit d'unité : 1 = km/h, 0 = mph
      }
      0x1399 -> { // Autopilot et limitation connue de la voiture (bus 1 seulement)
        v.etatAutopilot = lireBits(o, 0, 4)
        v.angleMortGauche = lireBits(o, 4, 2) // alerte d'angle mort à l'arrière, gauche puis droite
        v.angleMortDroit = lireBits(o, 6, 2)
        val l = lireBits(o, 8, 5) // par pas de 5 km/h ; 31 = aucune, 0 = inconnue
        if (l != 0) v.limiteKmh = Recu(if (l == 31) null else l * 5.0)
      }
    }
  }
  return v
}

private val AUTOPILOT_ACTIF = setOf(3, 4, 5) // actif, actif restreint, navigation Autopilot
private val REGULATEUR_ACTIF = setOf(2, 3, 4) // actif, arrêté derrière un véhicule, pied sur l'accélérateur
private val ALERTE_ANGLE_MORT = setOf(1, 2) // véhicule présent, alerte forte (clignotant mis de ce côté)

/** Données du boîtier pour le tableau de bord (null = pas d'information dans ce paquet). */
data class DonneesTeslogic(
  var puissanceKw: Double? = null,
  var vitesseKmh: Double? = null,
  var batteriePct: Double? = null,
  var tempBatterieC: Double? = null,
  var autopilotActif: Boolean? = null,
  /** Recu(null) = régulateur pas enclenché (rien à afficher). */
  var regulateurKmh: Recu<Double>? = null,
  var limiteKmh: Recu<Double>? = null,
  var angleMortGauche: Boolean? = null,
  var angleMortDroit: Boolean? = null,
  var rapport: String? = null,
)

/** Énergies gardées d'un paquet à l'autre (les deux messages 0x352 n'arrivent pas ensemble). */
class MemoireTeslogic {
  var energiePleineKwh: Double? = null
  var energieRestanteKwh: Double? = null
  var reserveKwh: Double? = null
}

fun donneesTeslogic(v: ValeursCAN, memoire: MemoireTeslogic = MemoireTeslogic()): DonneesTeslogic {
  val d = DonneesTeslogic()
  d.puissanceKw = puissanceKw(v.tensionV, v.courantA)
  d.vitesseKmh = v.vitesseKmh
  v.energiePleineKwh?.let { memoire.energiePleineKwh = it }
  v.energieRestanteKwh?.let { memoire.energieRestanteKwh = it }
  v.reserveKwh?.let { memoire.reserveKwh = it }
  val pleine = memoire.energiePleineKwh
  val reste = memoire.energieRestanteKwh
  val reserve = memoire.reserveKwh
  val niveau = v.batteriePct
  if (pleine != null && pleine > 0 && reste != null && reserve != null && pleine > reserve) {
    // pourcentage affiché par la voiture : énergie restante hors réserve / capacité hors réserve
    if (v.energieRestanteKwh != null || v.reserveKwh != null || v.energiePleineKwh != null) {
      d.batteriePct = max(0.0, arrondiJS((reste - reserve) / (pleine - reserve) * 100))
    }
  } else if (niveau != null) {
    d.batteriePct = arrondiJS(niveau)
  }
  d.autopilotActif = v.etatAutopilot?.let { it in AUTOPILOT_ACTIF } // volant bleu à l'écran
  v.etatRegulateur?.let { r ->
    d.regulateurKmh = Recu(v.consigneKmh?.takeIf { r in REGULATEUR_ACTIF && it > 0 }?.let(::arrondiJS))
  }
  d.limiteKmh = v.limiteKmh
  d.angleMortGauche = v.angleMortGauche?.let { it in ALERTE_ANGLE_MORT }
  d.angleMortDroit = v.angleMortDroit?.let { it in ALERTE_ANGLE_MORT }
  d.rapport = v.rapport
  d.tempBatterieC = v.tempBatterieMinC // cellules les plus froides : elles limitent la puissance de recharge
  return d
}
