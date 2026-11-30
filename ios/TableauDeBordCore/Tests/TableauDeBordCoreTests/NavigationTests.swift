// Portage de tests/navigation.test.js
import Foundation
import Testing
@testable import TableauDeBordCore

@Test("polyligne : exemple Google") func polyGoogle() throws {
  let p = try decoderPolyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@", precision: 5)
  #expect(p.count == 3)
  proche(p[0].lat, 38.5, 1e-9); proche(p[0].lon, -120.2, 1e-9)
  proche(p[2].lat, 43.252, 1e-9); proche(p[2].lon, -126.453, 1e-9)
}

let traceTest = [Point(lat: 48.4046, lon: 2.70152), Point(lat: 48.0, lon: 3.1), Point(lat: 47.7986, lon: 3.5672)]
@Test("polyligne : encodage puis décodage (précision 6)") func polyAllerRetour() throws {
  let p = try decoderPolyline(encoderPolyline(traceTest))
  #expect(p.count == 3)
  proche(p[2].lat, 47.7986, 1e-6); proche(p[2].lon, 3.5672, 1e-6)
}

func varint(_ n: Int) -> [UInt8] {
  var r: [UInt8] = [], n = n
  while n >= 0x80 { r.append(UInt8((n & 0x7f) | 0x80)); n >>= 7 }
  r.append(UInt8(n))
  return r
}
/// Construit un RouteLine comme la voiture : protobuf { 1: polyligne, 2: … } en base64.
func routeLineProtobuf(_ points: [Point]) -> String {
  let poly = Array(encoderPolyline(points).utf8)
  let octets: [UInt8] = [0x0a] + varint(poly.count) + poly + [0x15, 0, 0, 0x48, 0x42]
  return Data(octets).base64EncodedString()
}
let longue = (0..<80).map { Point(lat: 48 + Double($0) * 0.01, lon: 2.5 + Double($0) * 0.013) }

@Test("RouteLine : base64 + protobuf (format réel)") func rlProtobuf() {
  let p = decoderRouteLine(routeLineProtobuf(traceTest))
  #expect(p?.count == 3)
  proche(p?.first?.lat, 48.4046, 1e-6)
}
@Test("RouteLine : long tracé (longueur sur 2 octets)") func rlLong() { #expect(decoderRouteLine(routeLineProtobuf(longue))?.count == 80) }
@Test("RouteLine : polyligne en base64") func rlBase64() { #expect(decoderRouteLine(Data(encoderPolyline(traceTest).utf8).base64EncodedString())?.count == 3) }
@Test("RouteLine : polyligne en clair") func rlClair() { #expect(decoderRouteLine(encoderPolyline(traceTest))?.count == 3) }
@Test("RouteLine : absent ou illisible → nil") func rlIllisible() {
  #expect(decoderRouteLine(nil) == nil); #expect(decoderRouteLine("") == nil); #expect(decoderRouteLine("!!!!!!") == nil)
}

@Test("champs : conversion miles → km et noms") func champsConversion() {
  let d = navigationDepuisChamps([
    "DestinationName": .texte("Lyon"), "DestinationLocation": .position(Point(lat: 45.76, lon: 4.83)),
    "MinutesToArrival": .nombre(95), "MilesToArrival": .nombre(100), "RouteTrafficMinutesDelay": .nombre(4),
    "ExpectedEnergyPercentAtTripArrival": .nombre(31),
  ])
  #expect(d.destinationNom == "Lyon")
  #expect(d.destinationPos??.lat == 45.76)
  #expect(d.minutesArrivee == 95)
  proche(d.kmArrivee ?? nil, 160.9, 0.1)
  #expect(d.retardTraficMin == 4)
  #expect(d.batterieArriveePct == 31)
}
@Test("champs : seuls les champs reçus sont renvoyés") func champsRecus() {
  var attendu = ChangementsNavigation()
  attendu.minutesArrivee = .some(12)
  #expect(navigationDepuisChamps(["MinutesToArrival": .nombre(12)]) == attendu)
}
@Test("champs : navigation annulée → vide") func champsAnnulee() {
  var nav = EtatNavigation()
  nav.appliquer(navigationDepuisChamps(["DestinationName": .texte("Lyon"), "MilesToArrival": .nombre(10), "RouteLine": .texte(encoderPolyline(traceTest))]))
  #expect(nav.active)
  nav.appliquer(navigationDepuisChamps(["DestinationName": .nul, "MilesToArrival": .nul, "RouteLine": .nul]))
  #expect(nav.destinationNom == nil); #expect(nav.kmArrivee == nil); #expect(nav.trace == nil)
  #expect(!nav.active)
}
@Test("navigation : champs non reçus conservés") func navConservee() {
  var nav = EtatNavigation()
  nav.appliquer(navigationDepuisChamps(["DestinationName": .texte("Lyon")]))
  nav.appliquer(navigationDepuisChamps(["MinutesToArrival": .nombre(12)]))
  #expect(nav.destinationNom == "Lyon"); #expect(nav.minutesArrivee == 12)
}
@Test("navigation active : destination ou tracé") func navActive() {
  var a = EtatNavigation(); a.destinationNom = "Lyon"; #expect(a.active)
  var b = EtatNavigation(); b.trace = traceTest; #expect(b.active)
  #expect(!EtatNavigation().active)
}
@Test("bascule auto") func bascule() {
  #expect(basculeAuto(avaitDestination: false, aDestination: true) == .ouvrir)
  #expect(basculeAuto(avaitDestination: true, aDestination: false) == .fermer)
  #expect(basculeAuto(avaitDestination: true, aDestination: true) == nil)
  #expect(basculeAuto(avaitDestination: false, aDestination: false) == nil)
}
@Test("heure d'arrivée : maintenant + minutes") func arrivee() {
  #expect(heureArrivee(maintenantMs: 1_795_428_000_000, minutes: 95)?.timeIntervalSince1970 == 1_795_433_700)
  #expect(heureArrivee(maintenantMs: 0, minutes: nil) == nil)
  #expect(heureArrivee(maintenantMs: 0, minutes: -1) == nil)
}
@Test("zoom : plus large sur autoroute") func zoom() {
  #expect(zoomPourVitesse(0) == 16.5); #expect(zoomPourVitesse(150) == 14); #expect(zoomPourVitesse(300) == 14)
  #expect(zoomPourVitesse(90) < zoomPourVitesse(50))
}

@Test("carte : voiture en bas de l'écran, plus large en roulant vite") func camera() {
  let p = Point(lat: 48, lon: 2)
  let arret = cameraCarte(position: p, cap: 90, vitesseKmh: 0)
  #expect(arret.distanceM == 500); #expect(arret.cap == 90)
  proche(distanceM(p, arret.centre), 60, 1) // centre placé devant la voiture
  proche(capDeg(p, arret.centre), 90, 0.1)
  proche(cameraCarte(position: p, cap: 0, vitesseKmh: 150).distanceM, 2828, 1)
  #expect(cameraCarte(position: p, cap: nil, vitesseKmh: 50).centre == p) // cap inconnu : centré sur la voiture
}
