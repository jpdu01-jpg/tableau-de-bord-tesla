// Portage de tests/stations.test.js
import Foundation
import Testing
@testable import TableauDeBordCore

private let ici = Point(lat: 48.4, lon: 2.7)
private func a(_ km: Double, _ reseau: String) -> Borne {
  let p = destination(ici, cap: 90, distance: km * 1000)
  return Borne(reseau: reseau, nom: "\(reseau) \(Int(km))", lat: p.lat, lon: p.lon, kw: 150, pdc: 4)
}
private let bornes = [a(30, "electra"), a(5, "tesla"), a(10, "ionity"), a(12, "atlante"), a(55, "tesla"), a(20, "tesla")]

@Test("stations sur la carte : seulement Tesla et Electra, dans le rayon, la plus proche d'abord") func stationsTriees() {
  #expect(rayonStationsKm == 40)
  #expect(stationsProches(bornes, position: ici).map(\.nom).joined(separator: " / ") == "tesla 5 / tesla 20 / electra 30")
  #expect(stationsProches(bornes, position: ici, rayonKm: 10).count == 1)
}

@Test("stations sur la carte : sans position ou sans liste, aucune") func stationsVides() {
  #expect(stationsProches(bornes, position: nil).isEmpty)
  #expect(stationsProches([], position: ici).isEmpty)
}

@Test("stations sur la carte : liste du paquet lue (Tesla et Electra présents)") func stationsListe() {
  #expect(bornesRecharge.filter { $0.reseau == "tesla" }.count > 200)
  #expect(bornesRecharge.filter { $0.reseau == "electra" }.count > 300)
}
