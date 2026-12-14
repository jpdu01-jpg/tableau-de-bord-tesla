// Portage de tests/radars.test.js
import Testing
@testable import TableauDeBordCore

private let radar = Point(lat: 47.5, lon: 3.5)
private let route = [Radar(lat: radar.lat, lon: radar.lon, vmaKmh: 90)]
private func a(_ m: Double) -> Point { destination(radar, cap: 0, distance: m) } // m mètres au nord du radar

@Test("zone de danger : rayon selon la vitesse autorisée au radar") func rayonZone() {
  #expect(rayonZoneM(130) == 4000)
  #expect(rayonZoneM(110) == 4000)
  #expect(rayonZoneM(80) == 2000)
  #expect(rayonZoneM(70) == 2000)
  #expect(rayonZoneM(50) == 300)
  #expect(rayonZoneM(nil) == 2000)
}

@Test("zone de danger : entrée signalée une seule fois") func entreeZone() {
  var z = suivreZoneDanger(a(2500), radars: route)
  #expect(z.dedans == false)
  z = suivreZoneDanger(a(1900), radars: route, dedans: z.dedans)
  #expect(z.dedans && z.entree)
  z = suivreZoneDanger(a(500), radars: route, dedans: z.dedans)
  #expect(z.dedans && !z.entree)
}

@Test("zone de danger : sortie 10 % plus loin que l'entrée") func sortieZone() {
  #expect(suivreZoneDanger(a(2100), radars: route, dedans: true).dedans == true)
  #expect(suivreZoneDanger(a(2100), radars: route, dedans: false).dedans == false)
  #expect(suivreZoneDanger(a(2300), radars: route, dedans: true).dedans == false)
}

@Test("zone de danger : ville 300 m, autoroute 4 km") func villeAutoroute() {
  #expect(suivreZoneDanger(a(350), radars: [Radar(lat: radar.lat, lon: radar.lon, vmaKmh: 50)]).dedans == false)
  #expect(suivreZoneDanger(a(250), radars: [Radar(lat: radar.lat, lon: radar.lon, vmaKmh: 50)]).dedans == true)
  #expect(suivreZoneDanger(a(3800), radars: [Radar(lat: radar.lat, lon: radar.lon, vmaKmh: 130)]).dedans == true)
}

@Test("zone de danger : sans position ni liste, jamais dedans") func sansDonnees() {
  #expect(suivreZoneDanger(nil, radars: route).dedans == false)
  #expect(suivreZoneDanger(a(0), radars: []).dedans == false)
}

@Test("liste des radars chargée (fichier radars.json)") func listeChargee() {
  #expect(radarsFrance.count > 2000)
  #expect(radarsFrance.allSatisfy { $0.lat > 40 || $0.lat < 20 }) // métropole et outre-mer, pas d'inversion lat/lon
}
