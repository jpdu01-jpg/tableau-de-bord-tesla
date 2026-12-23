// Portage de tests/prechauffage.test.js
import Foundation
import Testing
@testable import TableauDeBordCore

private let electra = Borne(reseau: "electra", nom: "Aire de X", lat: 47.0, lon: 3.0, kw: 300, pdc: 8)
private let tesla = Borne(reseau: "tesla", nom: "Beaune", lat: 47.5, lon: 4.8, kw: 250, pdc: 12)
private let pIonity = destination(tesla.point, cap: 0, distance: 600)
private let ionityPresTesla = Borne(reseau: "ionity", nom: "Beaune", lat: pIonity.lat, lon: pIonity.lon, kw: 350, pdc: 6)
private let bornes = [electra, tesla, ionityPresTesla]

@Test("préchauffage : une borne Electra de la liste est reconnue, même à 200 m près") func prechauffageElectra() {
  #expect(borneNonTesla(destinationPos: electra.point, destinationNom: "Électra", bornes: bornes)?.nom == "Electra")
  #expect(borneNonTesla(destinationPos: destination(electra.point, cap: 90, distance: 200), destinationNom: "Électra Aire de X", bornes: bornes)?.reseau == "electra")
  #expect(borneNonTesla(destinationPos: destination(electra.point, cap: 90, distance: rayonBorneM + 100), destinationNom: "Station de recharge", bornes: bornes) == nil)
}

@Test("préchauffage : un magasin près d'une borne n'est pas une borne") func prechauffageMagasin() {
  func borne(_ nom: String?, _ distance: Double = 150) -> BorneNonTesla? {
    borneNonTesla(destinationPos: destination(electra.point, cap: 90, distance: distance), destinationNom: nom, bornes: bornes)
  }
  #expect(borne("Grand Frais") == nil)
  #expect(borne(nil) == nil) // nom pas encore reçu : on attend
  #expect(borne("Osborne") == nil)
  #expect(borne("Station de recharge")?.nom == "Electra")
  #expect(borne("Tesla Supercharger") == nil)
  #expect(borne("12 rue des Lilas", 10)?.nom == "Electra") // envoyée par la commande Siri
}

@Test("préchauffage : rien vers un Superchargeur, ni vers une adresse quelconque") func prechauffageRien() {
  #expect(borneNonTesla(destinationPos: tesla.point, destinationNom: "Supercharger Beaune", bornes: bornes) == nil)
  #expect(borneNonTesla(destinationPos: destination(tesla.point, cap: 0, distance: 100), destinationNom: "Ionity Beaune", bornes: bornes) == nil)
  #expect(borneNonTesla(destinationPos: Point(lat: 45, lon: 5), destinationNom: "Maison", bornes: bornes) == nil)
  #expect(borneNonTesla(destinationPos: nil, destinationNom: "Electra", bornes: bornes) == nil)
}

@Test("préchauffage : borne absente de la liste, reconnue par son nom") func prechauffageNom() {
  #expect(borneNonTesla(destinationPos: Point(lat: 50.8, lon: 4.3), destinationNom: "Fastned Bruxelles", bornes: bornes)?.reseau == "autre")
  #expect(borneNonTesla(destinationPos: Point(lat: 50.8, lon: 4.3), destinationNom: "Arrêt 2 : Aire de Y (Ionity)", bornes: [])?.nom == "Ionity")
  #expect(borneNonTesla(destinationPos: Point(lat: 50.8, lon: 4.3), destinationNom: "Tesla Supercharger", bornes: []) == nil)
}

@Test("préchauffage : plus tôt quand il fait froid") func prechauffageFroid() {
  #expect(minutesAvantArrivee(temperatureC: -3) == 45)
  #expect(minutesAvantArrivee(temperatureC: 10) == 35)
  #expect(minutesAvantArrivee(temperatureC: 22) == 25)
  #expect(minutesAvantArrivee(temperatureC: nil) == 40)
}

@Test("préchauffage : attendre, puis démarrer une seule fois par borne") func prechauffageUneFois() {
  func d(_ min: Double?, _ pos: Point = electra.point, _ faites: Set<String> = []) -> DecisionPrechauffage? {
    deciderPrechauffage(destinationPos: pos, destinationNom: "Electra", minutesArrivee: min, temperatureC: 2, bornes: bornes, faites: faites)
  }
  #expect(d(75)?.action == .attendre)
  #expect(d(75)?.dansMin == 30)
  #expect(d(44)?.action == .demarrer)
  let r = d(30, electra.point, [cleDestination(electra.point)])
  #expect(r != nil && r?.action == nil)
  #expect(d(1) == nil) // déjà arrivé
  #expect(d(nil) == nil)
  #expect(d(20, tesla.point) == nil)
}

@Test("préchauffage : raisons de refus de la voiture en français") func prechauffageRefus() {
  #expect(texteRefus("START_MANUAL_PRECON_low_battery") == "batterie trop basse")
  #expect(texteRefus("START_MANUAL_PRECON_navigating_to_supercharger").contains("Superchargeur"))
  #expect(texteRefus("") == "refus sans raison")
}
