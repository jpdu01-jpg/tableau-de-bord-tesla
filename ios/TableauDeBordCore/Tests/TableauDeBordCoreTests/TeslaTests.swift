// Portage de tests/teslemetry.test.js et tests/teslaStream.test.js
import Foundation
import Testing
@testable import TableauDeBordCore

private let vin = "VIN_DE_TEST_00000"
private let t0 = 1_795_521_600_000.0 // 24/11/2026 12:00 UTC
private func message(_ data: [String: Any], _ extra: [String: Any] = [:]) -> String {
  var m: [String: Any] = ["vin": vin, "createdAt": "2026-11-24T12:00:00Z", "data": data]
  m.merge(extra) { $1 }
  return String(data: try! JSONSerialization.data(withJSONObject: m), encoding: .utf8)!
}
private func champs(_ e: EvenementTeslemetry) -> ChampsTesla {
  if case .donnees(let c, _, _) = e { return c }
  return [:]
}

@Test("Teslemetry : position → Point") func tmPosition() {
  #expect(valeurTeslemetry("DestinationLocation", ["latitude": 48.589172, "longitude": 2.246237]) == .position(Point(lat: 48.589172, lon: 2.246237)))
}
@Test("Teslemetry : rapport « ShiftStateD » → D, invalide → nul") func tmRapport() {
  #expect(valeurTeslemetry("Gear", "ShiftStateD") == .texte("D"))
  #expect(valeurTeslemetry("DestinationName", nil) == .nul)
  #expect(valeurTeslemetry("DestinationName", NSNull()) == .nul)
  #expect(valeurTeslemetry("DestinationName", "Arpajon") == .texte("Arpajon"))
}
@Test("Teslemetry : rapport de boîte transmis à l'app") func tmRapportApp() {
  var m = MemoireTesla()
  #expect(donneesTesla(champs(interpreterTeslemetry(message(["Gear": "ShiftStateP"]), vin: vin, maintenantMs: t0)), &m).rapport == "P")
  #expect(donneesTesla(["Gear": .texte("Invalid")], &m).rapport == nil)
  #expect(donneesTesla(["Gear": .nul], &m).rapport == nil)
}

@Test("Teslemetry : chauffage batterie (voyant de préchauffage)") func tmChauffage() {
  var m = MemoireTesla()
  #expect(donneesTesla(champs(interpreterTeslemetry(message(["BatteryHeaterOn": true]), vin: vin, maintenantMs: t0)), &m).chauffageBatterie == true)
  #expect(donneesTesla(["BatteryHeaterOn": .booleen(false)], &m).chauffageBatterie == false)
  #expect(donneesTesla(["BatteryHeaterOn": .nul], &m).chauffageBatterie == false) // valeur inconnue : voyant éteint
  #expect(donneesTesla(["BatteryLevel": .nombre(60)], &m).chauffageBatterie == nil) // champ absent : on garde l'état connu
}
@Test("Teslemetry : message de données décodé") func tmMessage() {
  let e = interpreterTeslemetry(message(["PackVoltage": 380, "PackCurrent": 50, "DestinationName": "Arpajon", "MinutesToArrival": 16.3]), vin: vin, maintenantMs: t0)
  guard case .donnees(let c, let t, let cache) = e else { Issue.record("pas des données"); return }
  #expect(c.count == 4); #expect(t == t0); #expect(c["DestinationName"] == .texte("Arpajon")); #expect(!cache)
}
@Test("Teslemetry : conversion vers le tableau de bord (puissance, navigation)") func tmConversion() {
  let trace = encoderPolyline([Point(lat: 48.6, lon: 2.32), Point(lat: 48.59, lon: 2.25)])
  let c = champs(interpreterTeslemetry(message([
    "PackVoltage": 380, "PackCurrent": -25, "DestinationName": "Arpajon", "MilesToArrival": 5.7727,
    "DestinationLocation": ["latitude": 48.589172, "longitude": 2.246237], "RouteLine": Data(trace.utf8).base64EncodedString(),
  ]), vin: vin, maintenantMs: t0))
  var m = MemoireTesla()
  #expect(donneesTesla(c, &m).puissanceKw == -9.5) // récupération
  var nav = EtatNavigation()
  nav.appliquer(navigationDepuisChamps(c))
  #expect(nav.destinationNom == "Arpajon"); #expect(nav.destinationPos?.lat == 48.589172); #expect(nav.trace?.count == 2)
  proche(nav.kmArrivee, 9.29, 0.01)
}
@Test("Teslemetry : cache récent gardé, cache ancien ignoré") func tmCache() {
  guard case .donnees(_, _, let cache) = interpreterTeslemetry(message(["BatteryLevel": 67], ["isCache": true]), vin: vin, maintenantMs: t0 + 60000) else {
    Issue.record("pas des données"); return
  }
  #expect(cache)
  #expect(interpreterTeslemetry(message(["DestinationName": "Hier"], ["isCache": true]), vin: vin, maintenantMs: t0 + ageMaxCacheMs + 1) == .perime)
}
@Test("Teslemetry : état de la voiture, autre voiture, texte illisible") func tmEtat() {
  #expect(interpreterTeslemetry(#"{"vin":"\#(vin)","createdAt":"2026-11-24T12:00:00Z","state":"asleep"}"#, vin: vin, maintenantMs: t0) == .etat("asleep"))
  #expect(interpreterTeslemetry(message(["BatteryLevel": 1], ["vin": "AUTRE"]), vin: vin, maintenantMs: t0) == .autre)
  #expect(interpreterTeslemetry("???", vin: vin, maintenantMs: t0) == .autre)
}
@Test("Teslemetry : date avec fractions de seconde") func tmDateFractions() {
  guard case .donnees(_, let t, _) = interpreterTeslemetry(message(["BatteryLevel": 1], ["createdAt": "2026-11-24T12:00:00.250Z"]), vin: vin, maintenantMs: 0) else {
    Issue.record("pas des données"); return
  }
  #expect(t == t0 + 250)
}
@Test("Teslemetry : résumé de la configuration") func tmConfig() {
  let r = resumerConfigTeslemetry(["fields": ["DestinationName": [:], "BatteryLevel": [:]], "streaming_allowance_percent": 12.5])
  #expect(r?.nbChamps == 2); #expect(r?.manquants.contains("RouteLine") == true); #expect(r?.manquants.contains("BatteryLevel") == false)
  #expect(r?.allocationPct == 12.5)
  #expect(resumerConfigTeslemetry(["fields": Dictionary(uniqueKeysWithValues: champsTeslemetry.map { ($0, [String: Any]()) })])?.manquants.isEmpty == true)
  #expect(resumerConfigTeslemetry([:]) == nil)
}

@Test("affichage : longue chaîne coupée") func affLongue() { #expect(texteValeur(.texte(String(repeating: "a", count: 50)), max: 10) == "aaaaaaaaaa… (50 caractères)") }
@Test("affichage : position et valeur absente") func affPosition() {
  #expect(texteValeur(.position(Point(lat: 47.94, lon: 3.24))) == "47.94, 3.24")
  #expect(texteValeur(nil) == "—"); #expect(texteValeur(.nombre(64)) == "64")
}
@Test("données : puissance = tension × courant, même reçus séparément") func dPuissance() {
  var m = MemoireTesla()
  #expect(donneesTesla(["PackVoltage": .nombre(400)], &m).puissanceKw == nil)
  #expect(donneesTesla(["PackCurrent": .nombre(50)], &m).puissanceKw == 20)
  #expect(donneesTesla(["PackCurrent": .nombre(-25)], &m).puissanceKw == -10)
}
@Test("données : régulateur en km/h ou en mph") func dRegulateur() {
  var m = MemoireTesla()
  #expect(donneesTesla(["CruiseSetSpeed": .nombre(130)], &m).regulateurKmh == .some(130))
  proche(donneesTesla(["CruiseSetSpeed": .nombre(80)], &m, unite: .mph).regulateurKmh ?? nil, 128.7, 0.1)
}
@Test("données : régulateur absent ou à 0 → nil") func dRegulateurCoupe() {
  var m = MemoireTesla()
  #expect(donneesTesla(["CruiseSetSpeed": .nul], &m).regulateurKmh == .some(nil))
  #expect(donneesTesla(["CruiseSetSpeed": .nombre(0)], &m).regulateurKmh == .some(nil))
  #expect(donneesTesla(["BatteryLevel": .nombre(60)], &m).regulateurKmh == nil) // pas reçu : rien ne change
}
@Test("données : batterie") func dBatterie() { var m = MemoireTesla(); #expect(donneesTesla(["BatteryLevel": .nombre(64)], &m).batteriePct == 64) }
@Test("unité régulateur") func uniteRegul() {
  #expect(devinerUniteRegulateur(consigne: 130, vitesseGpsKmh: 128) == .kmh)
  #expect(devinerUniteRegulateur(consigne: 80, vitesseGpsKmh: 128) == .mph)
  #expect(devinerUniteRegulateur(consigne: 80, vitesseGpsKmh: 90) == nil)
  #expect(devinerUniteRegulateur(consigne: 50, vitesseGpsKmh: 30) == nil)
}
@Test("données : champ Power (kW) utilisé directement") func dPower() {
  var m = MemoireTesla()
  #expect(donneesTesla(["Power": .nombre(28)], &m).puissanceKw == 28)
  #expect(donneesTesla(["Power": .nombre(-12)], &m).puissanceKw == -12)
}
@Test("données : Power prioritaire sur tension × courant") func dPowerPrioritaire() {
  var m = MemoireTesla()
  #expect(donneesTesla(["Power": .nombre(30), "PackVoltage": .nombre(400), "PackCurrent": .nombre(50)], &m).puissanceKw == 30)
  #expect(donneesTesla(["PackCurrent": .nombre(60)], &m).puissanceKw == nil)
}
@Test("données : batterie depuis Soc tant que BatteryLevel n'est pas arrivé") func dSoc() {
  var m = MemoireTesla()
  #expect(donneesTesla(["Soc": .nombre(67.1)], &m).batteriePct == 67)
  #expect(donneesTesla(["BatteryLevel": .nombre(66)], &m).batteriePct == 66)
  #expect(donneesTesla(["Soc": .nombre(70.4)], &m).batteriePct == nil)
}
