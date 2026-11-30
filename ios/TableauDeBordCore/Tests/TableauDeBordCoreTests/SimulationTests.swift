// Mode démonstration : la voiture simulée roule, consomme et finit par se garer.
import Testing
@testable import TableauDeBordCore

@Test("démo : itinéraire chargé (Fontainebleau → Auxerre)") func routeChargee() {
  #expect(routeDemo.count == 2221)
  proche(routeDemo.first?.lat, 48.4046, 1e-6)
}
@Test("démo : la voiture accélère, consomme et reçoit une destination") func demoRoule() {
  var s = Simulation(maintenantMs: 0)
  var trajet = Trajet(), nav = EtatNavigation(), batterie: Double?
  for _ in 0..<120 {
    let (p, m) = s.avancer()
    trajet.ajouterPosition(p)
    trajet.ajouterPuissance(m.puissanceKw, t: p.t)
    if let b = m.batteriePct { batterie = b }
    if let n = m.navigation { nav.appliquer(n) }
  }
  #expect(trajet.distanceKm > 0.5)
  #expect(trajet.energieKwh > 0)
  #expect(batterie == 82)
  #expect(nav.destinationNom == "Auxerre")
  #expect((nav.kmArrivee ?? 0) > 90)
}
@Test("démo : consommation plausible à 90 km/h") func consoPlausible() {
  let kw = puissanceModelY(vitesse: 25, acceleration: 0)
  proche(consoInstantanee(puissanceKw: kw, vitesseKmh: 90), 15, 4)
}
@Test("démo : arrivée → garé en P") func demoArrivee() {
  let mini = [PointDemo(lat: 48, lon: 2, vitesse: 20), PointDemo(lat: 48.001, lon: 2, vitesse: 20), PointDemo(lat: 48.002, lon: 2, vitesse: 0)]
  var s = Simulation(route: mini, maintenantMs: 0)
  var dernier = ""
  for _ in 0..<60 { dernier = s.avancer().voiture.rapport }
  #expect(dernier == "P")
}
