// Vent relatif au déplacement de la voiture (portage de src/lib/wind.js).
import Foundation

public struct VentRelatif: Equatable, Sendable {
  /// D'où vient le vent par rapport à l'avant (0 = de face, 90 = de la droite, 180 = de l'arrière, -90 = de la gauche).
  public var angleRelatif: Double
  /// Sens dans lequel souffle le vent, vu du dessus avec l'avant de la voiture en haut.
  public var rotationFleche: Double
  /// Composante de face (positive = vent de face, négative = vent arrière).
  public var face: Double
  /// Composante latérale (positive = poussée venant de la droite).
  public var lateral: Double
  public var libelle: String
}

/// - Parameters: ventVientDe : direction météo (d'où il VIENT, 0 = du nord) ; cap : cap de la voiture.
public func ventRelatif(ventVientDe: Double, vitesse: Double, cap: Double) -> VentRelatif {
  let angle = ecartAngle(cap, ventVientDe)
  let r = rad(angle)
  return VentRelatif(
    angleRelatif: angle,
    rotationFleche: normaliser360(angle + 180),
    face: vitesse * cos(r),
    lateral: vitesse * sin(r),
    libelle: libelleVent(angle, vitesse)
  )
}

func libelleVent(_ angle: Double, _ vitesse: Double) -> String {
  if vitesse < 5 { return "Vent faible" }
  let a = abs(angle)
  if a <= 30 { return "Vent de face" }
  if a >= 150 { return "Vent arrière" }
  let cote = angle > 0 ? "droite" : "gauche"
  if a <= 60 { return "De face, \(cote)" }
  if a >= 120 { return "Arrière, \(cote)" }
  return "Latéral \(cote)"
}
