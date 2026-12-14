// Portage de tests/radars.test.js
import Foundation
import Testing
@testable import TableauDeBordCore

// Radar sur la D 607, limitée à 90 ; la voiture arrive du sud (cap nord)
private let radarPos = Point(lat: 47.5, lon: 3.5)
private let radars = [Radar(lat: radarPos.lat, lon: radarPos.lon, vmaKmh: 90, cles: "D607|N7")]
private func sud(_ m: Double) -> Point { destination(radarPos, cap: 180, distance: m) }
private func nord(_ m: Double) -> Point { destination(radarPos, cap: 0, distance: m) }
private let d607 = LimiteRoute(limiteKmh: 90, ref: "D 607")
private func zone(_ p: Point?, cap: Double? = 0, route: LimiteRoute? = d607, trace: [Point]? = nil,
                  radars liste: [Radar] = radars, enCours: Int? = nil) -> (radar: Int?, dedans: Bool, entree: Bool) {
  suivreZoneDanger(position: p, cap: cap, route: route, trace: trace, radars: liste, radarEnCours: enCours)
}

@Test("zone de danger : rayon selon la vitesse autorisée au radar") func rayonZone() {
  #expect(rayonZoneM(130) == 4000)
  #expect(rayonZoneM(110) == 4000)
  #expect(rayonZoneM(80) == 2000)
  #expect(rayonZoneM(70) == 2000)
  #expect(rayonZoneM(50) == 300)
  #expect(rayonZoneM(nil) == 2000)
}

@Test("zone de danger : clés de route (numéros et noms, sans espaces ni accents)") func clesRoute() {
  #expect(cleRoute("D 607") == "D607")
  #expect(cleRoute("Rue de l'Église") == "RUEDELEGLISE")
  #expect(clesRouteVoiture(LimiteRoute(limiteKmh: nil, ref: "D 607;N 7", nom: "Route de Paris")) == ["D607", "N7", "ROUTEDEPARIS"])
  #expect(clesRouteVoiture(LimiteRoute(limiteKmh: nil, nom: "D 607, Rue Grande")) == ["D607", "RUEGRANDE"]) // résumé Mapbox
  #expect(memeRoute("D607|N7", ["N7"]) == true)
  #expect(memeRoute("D607", ["D60"]) == false)
  #expect(memeRoute(nil, ["D607"]) == nil)
  #expect(memeRoute("D607", []) == nil)
}

@Test("zone de danger : radar devant sur la même route → zone ouverte, son une seule fois") func radarDevant() {
  var z = zone(sud(2500))
  #expect(!z.dedans)
  z = zone(sud(1900), enCours: z.radar)
  #expect(z.dedans && z.entree)
  z = zone(sud(500), enCours: z.radar)
  #expect(z.dedans && !z.entree)
}

@Test("zone de danger : radar derrière ou sur le côté → pas de zone") func radarDerriere() {
  #expect(!zone(nord(1000)).dedans)
  #expect(!zone(sud(1000), cap: 90).dedans)
}

@Test("zone de danger : autre route, ou route inconnue sans itinéraire → pas de zone (Fontainebleau)") func autreRoute() {
  #expect(!zone(sud(1500), route: LimiteRoute(limiteKmh: 50, nom: "Rue Grande")).dedans)
  #expect(!zone(sud(1500), route: nil).dedans)
  #expect(!zone(sud(1500), radars: [Radar(lat: radarPos.lat, lon: radarPos.lon, vmaKmh: 90, cles: nil)]).dedans)
}

@Test("zone de danger : avec un itinéraire, seulement s'il passe par le radar") func itineraire() {
  let parLeRadar = [sud(3000), nord(3000)]
  let aCote = [sud(3000), destination(sud(3000), cap: 60, distance: 5000)]
  #expect(zone(sud(1500), trace: parLeRadar).dedans)
  #expect(!zone(sud(1500), trace: aCote).dedans)
  #expect(!zone(sud(1500), route: nil, trace: parLeRadar).dedans) // route inconnue (départ en ville) : non
  #expect(!zone(sud(1500), route: LimiteRoute(limiteKmh: 50, nom: "Rue Grande"), trace: parLeRadar).dedans)
}

@Test("zone de danger : gardée 500 m après le radar, puis fermée") func apresRadar() {
  let z = zone(sud(1000))
  #expect(zone(nord(400), enCours: z.radar).dedans)
  #expect(!zone(nord(600), enCours: z.radar).dedans)
  #expect(!zone(nord(700)).dedans)
}

@Test("zone de danger : ville 300 m, autoroute 4 km") func villeAutoroute() {
  #expect(!zone(sud(350), radars: [Radar(lat: radarPos.lat, lon: radarPos.lon, vmaKmh: 50, cles: "D607")]).dedans)
  #expect(zone(sud(250), radars: [Radar(lat: radarPos.lat, lon: radarPos.lon, vmaKmh: 50, cles: "D607")]).dedans)
  #expect(zone(sud(3800), radars: [Radar(lat: radarPos.lat, lon: radarPos.lon, vmaKmh: 130, cles: "D607")]).dedans)
}

@Test("zone de danger : sans position, sans cap ou sans liste, pas de nouvelle zone") func sansDonnees() {
  #expect(!zone(nil).dedans)
  #expect(!zone(sud(1000), cap: nil).dedans)
  #expect(!zone(sud(1000), radars: []).dedans)
}

@Test("liste des radars chargée (fichier radars.json)") func listeChargee() {
  #expect(radarsFrance.count > 2000)
  #expect(radarsFrance.allSatisfy { $0.lat > 40 || $0.lat < 20 }) // métropole et outre-mer, pas d'inversion lat/lon
}

@Test("lecture d'une ligne du fichier, avec ou sans route") func lectureLigne() throws {
  let l = try JSONDecoder().decode([Radar].self, from: Data(#"[[48.4,2.69,90,"D607|N7"],[48.5,2.7,null,null],[48.6,2.8,50]]"#.utf8))
  #expect(l[0] == Radar(lat: 48.4, lon: 2.69, vmaKmh: 90, cles: "D607|N7"))
  #expect(l[1].vmaKmh == nil && l[1].cles == nil)
  #expect(l[2].vmaKmh == 50 && l[2].cles == nil)
}
