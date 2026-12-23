// Vent relatif au déplacement de la voiture (portage de Vent.swift et src/lib/wind.js).
package fr.tableaudebord.coeur

import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

data class VentRelatif(
  /** D'où vient le vent par rapport à l'avant (0 = de face, 90 = de la droite, 180 = de l'arrière, -90 = de la gauche). */
  val angleRelatif: Double,
  /** Sens dans lequel souffle le vent, vu du dessus avec l'avant de la voiture en haut. */
  val rotationFleche: Double,
  /** Composante de face (positive = vent de face, négative = vent arrière). */
  val face: Double,
  /** Composante latérale (positive = poussée venant de la droite). */
  val lateral: Double,
  val libelle: String,
)

/** ventVientDe : direction météo (d'où il VIENT, 0 = du nord) ; cap : cap de la voiture. */
fun ventRelatif(ventVientDe: Double, vitesse: Double, cap: Double): VentRelatif {
  val angle = ecartAngle(cap, ventVientDe)
  val r = rad(angle)
  return VentRelatif(angle, normaliser360(angle + 180), vitesse * cos(r), vitesse * sin(r), libelleVent(angle, vitesse))
}

internal fun libelleVent(angle: Double, vitesse: Double): String {
  if (vitesse < 5) return "Vent faible"
  val a = abs(angle)
  if (a <= 30) return "Vent de face"
  if (a >= 150) return "Vent arrière"
  val cote = if (angle > 0) "droite" else "gauche"
  if (a <= 60) return "De face, $cote"
  if (a >= 120) return "Arrière, $cote"
  return "Latéral $cote"
}
