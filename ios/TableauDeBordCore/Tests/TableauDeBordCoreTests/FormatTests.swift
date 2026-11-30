// Portage de tests/format.test.js
import Testing
@testable import TableauDeBordCore

private let t = texteConsoInstantanee
private let p = textePuissance

@Test("conso : une décimale sous 10") func consoDecimale() { #expect(t(9.64) == " 9,6") }
@Test("conso : négative sous 10") func consoNegative() { #expect(t(-5.71) == "-5,7") }
@Test("conso : entier à partir de 10") func consoEntier() { #expect(t(12.3) == "  12") }
@Test("conso : négative à partir de 10") func consoNegativeEntier() { #expect(t(-12.3) == " -12") }
@Test("conso : 9,96 arrondi à 10 → entier") func consoArrondi10() { #expect(t(9.96) == "  10") }
@Test("conso : -9,96 arrondi à -10 → entier") func consoArrondiMoins10() { #expect(t(-9.96) == " -10") }
@Test("conso : bornée à -99 et 999") func consoBornee() { #expect(t(-250) == " -99"); #expect(t(1500) == " 999") }
@Test("conso : -0,02 → 0,0") func consoMoinsZero() { #expect(t(-0.02) == " 0,0") }
@Test("conso : inconnue → --") func consoInconnue() { #expect(t(nil) == "  --") }
@Test("conso : toujours 4 caractères") func consoLargeur() {
  for v in stride(from: -150.0, through: 1100, by: 0.37) { #expect(t(v).count == 4, "\(v) → « \(t(v)) »") }
}
@Test("puissance : entier sur 4 caractères") func puissanceEntier() {
  #expect(p(3.4) == "   3"); #expect(p(-12.4) == " -12"); #expect(p(105) == " 105")
}
@Test("puissance : bornée à -99 et 999") func puissanceBornee() { #expect(p(-150) == " -99"); #expect(p(1200) == " 999") }
@Test("puissance : -0,3 → 0") func puissanceMoinsZero() { #expect(p(-0.3) == "   0") }
@Test("puissance : inconnue → --") func puissanceInconnue() { #expect(p(nil) == "  --") }
@Test("puissance : toujours 4 caractères") func puissanceLargeur() {
  for v in stride(from: -150.0, through: 1100, by: 0.37) { #expect(p(v).count == 4, "\(v) → « \(p(v)) »") }
}
