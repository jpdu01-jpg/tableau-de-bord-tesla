// Portage de tests/wind.test.js
import Testing
@testable import TableauDeBordCore

@Test("vent du nord, voiture vers le nord → vent de face") func ventFace() {
  let v = ventRelatif(ventVientDe: 0, vitesse: 20, cap: 0)
  #expect(v.libelle == "Vent de face")
  proche(v.face, 20, 0.01)
  proche(v.rotationFleche, 180, 0.01)
}
@Test("vent du nord, voiture vers le sud → vent arrière") func ventArriere() {
  let v = ventRelatif(ventVientDe: 0, vitesse: 20, cap: 180)
  #expect(v.libelle == "Vent arrière")
  proche(v.face, -20, 0.01)
}
@Test("vent d'ouest, voiture vers le nord → latéral gauche") func ventGauche() {
  let v = ventRelatif(ventVientDe: 270, vitesse: 20, cap: 0)
  #expect(v.libelle == "Latéral gauche")
  proche(v.lateral, -20, 0.01)
  proche(v.rotationFleche, 90, 0.01)
}
@Test("vent d'est → latéral droite") func ventDroite() { #expect(ventRelatif(ventVientDe: 90, vitesse: 20, cap: 0).libelle == "Latéral droite") }
@Test("vent de 45° à droite → de face, droite") func ventFaceDroite() { #expect(ventRelatif(ventVientDe: 45, vitesse: 20, cap: 0).libelle == "De face, droite") }
@Test("passage par 0° : vent de 350°, cap 10° → de face") func ventPassageZero() { #expect(ventRelatif(ventVientDe: 350, vitesse: 20, cap: 10).libelle == "Vent de face") }
@Test("vent faible") func ventFaible() { #expect(ventRelatif(ventVientDe: 0, vitesse: 3, cap: 0).libelle == "Vent faible") }
