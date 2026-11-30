// Couleurs du tableau de bord (les mêmes que l'app web, styles.css).
import SwiftUI

extension Color {
  init(hex: UInt32, opacite: Double = 1) {
    self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255,
              blue: Double(hex & 0xff) / 255, opacity: opacite)
  }
  static let fond = Color(hex: 0x05070a)
  static let verre = Color.white.opacity(0.035)
  static let bord = Color.white.opacity(0.08)
  static let texte = Color(hex: 0xeef3f8)
  static let doux = Color(hex: 0x7d8a99)
  static let accent = Color(hex: 0x5fe3ff)
  static let bleu = Color(hex: 0x1e6bff)
  static let bleuTesla = Color(hex: 0x3e82ff)
  static let vert = Color(hex: 0x3ee6a0)
  static let ambre = Color(hex: 0xffb547)
  static let rouge = Color(hex: 0xff4d5e)
}

/// Nombre à la française (« 12,3 ») ou « -- » si inconnu.
func nombre(_ v: Double?, decimales: Int = 0) -> String {
  guard let v, v.isFinite else { return "--" }
  return v.formatted(.number.precision(.fractionLength(decimales)).locale(Locale(identifier: "fr_FR")))
}
