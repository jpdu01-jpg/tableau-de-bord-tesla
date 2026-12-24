import Foundation
import Testing
@testable import TableauDeBordCore

private let depart = Point(lat: 48.4, lon: 2.7)
private let pLyon = Point(lat: 45.76, lon: 4.83)
private let trace = [depart, destination(depart, cap: 0, distance: 5000)]
private func p(_ x: Point, _ precision: Double = 5) -> PositionGPS { PositionGPS(lat: x.lat, lon: x.lon, precision: precision, vitesse: nil, cap: nil, t: 0) }
private func reponse(_ km: Double...) -> Data {
  try! JSONSerialization.data(withJSONObject: ["code": "Ok", "routes": km.map { ["geometry": encoderPolyline(trace), "distance": $0 * 1000, "duration": 3600] as [String: Any] }])
}

@Test("itinéraire : adresse de la requête") func itineraireAdresse() {
  let u = urlItineraire(depart: depart, cap: 359.8, arrivee: pLyon, jeton: "pk.a/b")
  for m in ["driving-traffic/2.700000,48.400000;4.830000,45.760000?", "alternatives=true", "geometries=polyline6", "&bearings=0,45;&", "access_token=pk.a%2Fb"] {
    #expect(u.contains(m))
  }
  #expect(!urlItineraire(depart: depart, cap: nil, arrivee: pLyon, jeton: "k").contains("bearings"))
  #expect(URL(string: u) != nil)
}
@Test("itinéraire : le plus proche de celui de la voiture") func itineraireChoix() {
  let r = lireItineraires(reponse(420, 465))
  #expect(r.map(\.km) == [420, 465]); #expect(r[0].minutes == 60); #expect(r[0].trace.count == 2)
  #expect(choisirItineraire(r, kmVoiture: 470)?.km == 465); #expect(choisirItineraire(r, kmVoiture: nil)?.km == 420)
  #expect(choisirItineraire([], kmVoiture: 10) == nil)
  #expect(lireItineraires(Data(#"{"code":"NoRoute"}"#.utf8)).isEmpty); #expect(lireItineraires(Data("???".utf8)).isEmpty)
}
@Test("itinéraire : nouvelle destination, puis sortie du tracé") func itineraireSuivi() {
  var s = SuiviItineraire()
  egal(s.faut(p(depart), arrivee: nil, maintenant: 0), false)
  egal(s.faut(p(depart), arrivee: pLyon, maintenant: 0), true)
  egal(s.faut(p(depart), arrivee: pLyon, maintenant: 1000), false) // réponse attendue
  s.recu(Itineraire(trace: trace, km: 5, minutes: 5))
  let milieu = destination(depart, cap: 0, distance: 2000), dehors = destination(milieu, cap: 90, distance: 200)
  egal(s.faut(p(milieu), arrivee: pLyon, maintenant: 60000), false) // sur le tracé
  var r: [Bool] = []
  for i in 1...15 { r.append(s.faut(p(dehors), arrivee: pLyon, maintenant: 60000 + Double(i) * 1000)) }
  #expect(r == [false, false, true] + [Bool](repeating: false, count: 12)) // pas plus d'une demande par 15 s
  egal(s.faut(p(depart), arrivee: depart, maintenant: 80000), true) // destination changée
}
@Test("itinéraire : échec, nouvel essai après 15 s ; position vague ignorée") func itineraireEchec() {
  var s = SuiviItineraire()
  _ = s.faut(p(depart), arrivee: pLyon, maintenant: 0)
  egal(s.faut(p(depart), arrivee: pLyon, maintenant: 14000), false); egal(s.faut(p(depart), arrivee: pLyon, maintenant: 15000), true)
  s.recu(Itineraire(trace: trace, km: 5, minutes: 5))
  let loin = destination(depart, cap: 90, distance: 500)
  for i in 1...5 { egal(s.faut(p(loin, 200), arrivee: pLyon, maintenant: 60000 + Double(i) * 1000), false) }
}
@Test("itinéraire : ajouté seulement avec une destination") func itineraireAjoute() {
  var c = Conduite()
  c.recevoirItineraire(trace)
  #expect(!c.navigation.active)
  var m = MessageTesla(); m.navigation.destinationNom = .some("Lyon"); m.navigation.destinationPos = .some(pLyon)
  c.recevoirTesla(m, t: 0)
  c.recevoirItineraire(trace)
  #expect(c.navigation.trace == trace)
}
@Test("itinéraire : avec Teslemetry, la voiture a 15 s pour donner le sien") func itineraireAttente() {
  var s = SuiviItineraire(attendreVoiture: true)
  egal(s.faut(p(depart), arrivee: pLyon, maintenant: 0), false); egal(s.faut(p(depart), arrivee: pLyon, maintenant: 14000), false)
  egal(s.faut(p(depart), arrivee: pLyon, maintenant: 15000), true)
}
@Test("itinéraire : celui de la voiture gardé s'il mène à la destination") func itineraireFourni() {
  var s = SuiviItineraire()
  s.fourni(trace) // reçu avant la position de la destination
  egal(s.faut(p(depart), arrivee: trace[1], maintenant: 0), false); #expect(!s.sansTrace)
  egal(s.faut(p(depart), arrivee: trace[1], maintenant: 60000), false)
  egal(s.faut(p(depart), arrivee: pLyon, maintenant: 61000), true); #expect(s.sansTrace) // autre destination : il ne sert plus
}
