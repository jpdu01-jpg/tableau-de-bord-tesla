// Portage de tests/mapbox.test.js
import Foundation
import Testing
@testable import TableauDeBordCore

private func pt(_ lat: Double, _ t: Double, _ precision: Double = 5) -> PositionGPS { PositionGPS(lat: lat, lon: 3, precision: precision, t: t) }

@Test("trace : ajoute une position éloignée") func traceAjout() { #expect(ajouterATrace([pt(48, 0)], pt(48.001, 1000)).count == 2) }
@Test("trace : ignore une position trop proche (< 20 m)") func traceProche() { #expect(ajouterATrace([pt(48, 0)], pt(48.0001, 1000)).count == 1) }
@Test("trace : ignore une position imprécise") func traceImprecise() { #expect(ajouterATrace([], pt(48, 0, 100)).isEmpty) }
@Test("trace : garde seulement les dernières positions") func traceDernieres() {
  var trace: [PositionGPS] = []
  for i in 0..<20 { trace = ajouterATrace(trace, pt(48 + Double(i) * 0.001, Double(i) * 1000)) }
  #expect(trace.count == traceMaxPoints)
  #expect(trace.last?.lat == 48 + 19 * 0.001)
}
@Test("url : coordonnées « longitude,latitude » et clé encodée") func url() {
  let u = urlMapMatching([pt(48, 1000), pt(48.001, 2000)], jeton: "pk.a/b")
  #expect(u.contains("/mapbox/driving/3.000000,48.000000;3.000000,48.001000?"), "\(u)")
  #expect(u.contains("annotations=maxspeed"))
  #expect(u.contains("overview=full"), "Mapbox refuse maxspeed sans overview=full")
  #expect(u.contains("access_token=pk.a%2Fb"))
}
@Test("url : horodatages strictement croissants même si identiques") func urlTemps() {
  #expect(urlMapMatching([pt(48, 1000), pt(48.001, 1200), pt(48.002, 1500)], jeton: "k").contains("timestamps=1;2;3"))
}

typealias V = ReponseMapMatching.Vitesse
@Test("maxspeed Mapbox : 130 km/h") func mb130() { #expect(lireMaxspeedMapbox(V(speed: 130, unit: "km/h")) == 130) }
@Test("maxspeed Mapbox : 50 mph → 80 km/h") func mbMph() { #expect(lireMaxspeedMapbox(V(speed: 50, unit: "mph")) == 80) }
@Test("maxspeed Mapbox : inconnue → nil") func mbInconnue() { #expect(lireMaxspeedMapbox(V(unknown: true)) == nil) }
@Test("maxspeed Mapbox : illimitée → nil") func mbIllimitee() { #expect(lireMaxspeedMapbox(V(none: true)) == nil) }

private func reponse(_ maxspeed: String, confiance: Double = 0.9) throws -> ReponseMapMatching {
  let json = #"{"code":"Ok","matchings":[{"confidence":\#(confiance),"legs":[{"summary":"A6","annotation":{"maxspeed":\#(maxspeed)}}]}]}"#
  return try JSONDecoder().decode(ReponseMapMatching.self, from: Data(json.utf8))
}
@Test("réponse : prend la dernière portion connue") func repDerniere() throws {
  #expect(limiteFinDeTrace(try reponse(#"[{"speed":110,"unit":"km/h"},{"speed":130,"unit":"km/h"}]"#))?.limite == 130)
}
@Test("réponse : ignore les portions inconnues en fin de trace") func repInconnues() throws {
  #expect(limiteFinDeTrace(try reponse(#"[{"speed":90,"unit":"km/h"},{"unknown":true}]"#))?.limite == 90)
}
@Test("réponse : nom de la route") func repNom() throws { #expect(limiteFinDeTrace(try reponse(#"[{"speed":90,"unit":"km/h"}]"#))?.nom == "A6") }
@Test("réponse : confiance trop faible → nil") func repConfiance() throws {
  #expect(limiteFinDeTrace(try reponse(#"[{"speed":90,"unit":"km/h"}]"#, confiance: 0.01)) == nil)
}
@Test("réponse : erreur Mapbox → nil") func repErreur() throws {
  #expect(limiteFinDeTrace(try JSONDecoder().decode(ReponseMapMatching.self, from: Data(#"{"code":"NoMatch"}"#.utf8))) == nil)
}

let nov = 1795392000000.0 // 23/11/2026 00:00 UTC
let dec = 1796083200000.0 // 01/12/2026 00:00 UTC
@Test("compteur : premier appel du mois") func cptPremier() { #expect(compterRequete(nil, maintenant: nov).n == 1) }
@Test("compteur : incrémente dans le même mois") func cptIncremente() { #expect(compterRequete(CompteurMapbox(mois: "2026-11", n: 41), maintenant: nov).n == 42) }
@Test("compteur : remis à zéro au changement de mois") func cptMois() { #expect(compterRequete(CompteurMapbox(mois: "2026-11", n: 500), maintenant: dec).n == 1) }
@Test("quota : atteint") func quota() { #expect(quotaAtteint(CompteurMapbox(mois: "2026-11", n: quotaMensuelMax), maintenant: nov)) }
@Test("quota : nouveau mois → plus atteint") func quotaMois() { #expect(!quotaAtteint(CompteurMapbox(mois: "2026-11", n: quotaMensuelMax), maintenant: dec)) }
