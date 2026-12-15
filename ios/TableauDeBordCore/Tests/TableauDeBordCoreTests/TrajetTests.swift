// Portage de tests/trip.test.js
import Foundation
import Testing
@testable import TableauDeBordCore

private func pos(_ lat: Double, t: Double, precision: Double = 5, vitesse: Double = 20) -> PositionGPS {
  PositionGPS(lat: lat, lon: 2, precision: precision, vitesse: vitesse, t: t)
}

@Test("puissance : 400 V × 50 A = 20 kW") func puissance() { #expect(puissanceKw(tension: 400, courant: 50) == 20) }
@Test("puissance : donnée manquante → nil") func puissanceManquante() { #expect(puissanceKw(tension: 400, courant: nil) == nil) }
@Test("20 kW à 100 km/h = 20 kWh/100 km") func conso() { #expect(consoInstantanee(puissanceKw: 20, vitesseKmh: 100) == 20) }
@Test("consommation instantanée à l'arrêt → nil") func consoArret() { #expect(consoInstantanee(puissanceKw: 2, vitesseKmh: 0) == nil) }

@Test("conso instantanée : puissance moyennée sur les 3 dernières secondes") func puissanceLissee() {
  #expect(lissageConsoMs == 3000)
  var p = PuissanceLissee()
  #expect(p.moyenne == nil)
  p.ajouter(10, t: 0)
  #expect(p.moyenne == 10)
  p.ajouter(30, t: 1000)
  p.ajouter(20, t: 2000)
  #expect(p.moyenne == 20) // (10 + 30 + 20) / 3
  p.ajouter(40, t: 3000) // la mesure de t = 0 sort de la fenêtre
  #expect(p.moyenne == 30) // (30 + 20 + 40) / 3
  p.ajouter(-5, t: 20000) // après une coupure, seules les mesures récentes comptent
  #expect(p.moyenne == -5)
}

@Test("distance : deux points à ~111 m") func distanceDeuxPoints() {
  var t = Trajet()
  t.ajouterPosition(pos(48, t: 0)); t.ajouterPosition(pos(48.001, t: 5000))
  proche(t.distanceM, 111.2, 0.5)
}
@Test("distance : position imprécise ignorée") func positionImprecise() {
  var t = Trajet()
  t.ajouterPosition(pos(48, t: 0)); t.ajouterPosition(pos(48.01, t: 1000, precision: 200))
  #expect(t.distanceM == 0)
}
@Test("distance : dérive GPS à l'arrêt ignorée") func deriveGPS() {
  var t = Trajet()
  t.ajouterPosition(pos(48, t: 0, vitesse: 0)); t.ajouterPosition(pos(48.00005, t: 1000, vitesse: 0))
  #expect(t.distanceM == 0)
}
@Test("énergie : 20 kW pendant 1 h = 20 kWh") func energieUneHeure() {
  var t = Trajet()
  for s in stride(from: 0.0, through: 3600, by: 2) { t.ajouterPuissance(20, t: s * 1000) }
  proche(t.energieKwh, 20, 0.001)
}
@Test("énergie : coupure de données > 3 min non intégrée") func energieCoupure() {
  var t = Trajet()
  t.ajouterPuissance(20, t: 0); t.ajouterPuissance(20, t: 300000)
  #expect(t.energieKwh == 0)
}
@Test("énergie : la récupération réduit la consommation") func energieRecup() {
  var t = Trajet()
  t.ajouterPuissance(-36, t: 0); t.ajouterPuissance(-36, t: 10000)
  proche(t.energieKwh, -0.1, 0.0001)
}
@Test("moyenne : 18 kWh sur 100 km = 18 kWh/100 km") func moyenne() { #expect(Trajet(distanceM: 100000, energieKwh: 18).moyenneKwh100 == 18) }
@Test("moyenne : moins de 1 km → nil") func moyenneCourte() { #expect(Trajet(distanceM: 500, energieKwh: 1).moyenneKwh100 == nil) }
@Test("sauvegarde puis reprise du trajet") func sauvegarde() throws {
  var t = Trajet()
  t.ajouterPosition(pos(48, t: 0)); t.ajouterPosition(pos(48.001, t: 5000))
  t.ajouterPuissance(20, t: 0); t.ajouterPuissance(20, t: 10000)
  let repris = try JSONDecoder().decode(Trajet.self, from: JSONEncoder().encode(t))
  #expect(repris == t)
  #expect(repris.debut == 0)
}
@Test("énergie : puissance tenue entre deux messages espacés") func energieTenue() {
  var t = Trajet()
  t.ajouterPuissance(30, t: 0); t.ajouterPuissance(10, t: 120000)
  proche(t.energieKwh, 1, 0.0001)
  t.ajouterPuissance(10, t: 156000)
  proche(t.energieKwh, 1.1, 0.0001)
}
@Test("trajet : dernier mouvement = dernière position en mouvement") func dernierMouvement() {
  var t = Trajet()
  t.ajouterPosition(pos(48, t: 0)); t.ajouterPosition(pos(48.001, t: 5000))
  t.ajouterPosition(pos(48.00101, t: 600000, vitesse: 0)) // garé, dérive GPS
  #expect(t.dernierMouvement == 5000)
}
@Test("trajet : nouveau trajet au redémarrage selon la durée de l'arrêt") func nouveauTrajet() {
  #expect(!nouveauTrajetAuDepart(dernierMouvement: nil, maintenant: 1e9, parque: true))
  #expect(!nouveauTrajetAuDepart(dernierMouvement: 0, maintenant: pauseParkingMs - 1, parque: true))
  #expect(nouveauTrajetAuDepart(dernierMouvement: 0, maintenant: pauseParkingMs, parque: true))
  #expect(!nouveauTrajetAuDepart(dernierMouvement: 0, maintenant: pauseMaxMs - 1, parque: false))
  #expect(nouveauTrajetAuDepart(dernierMouvement: 0, maintenant: 91 * 60000, parque: false)) // cas réel du 27/11
  #expect(!nouveauTrajetAuDepart(dernierMouvement: 0, maintenant: pauseSansInfoMs - 1, parque: nil))
  #expect(nouveauTrajetAuDepart(dernierMouvement: 0, maintenant: pauseSansInfoMs, parque: nil))
}
