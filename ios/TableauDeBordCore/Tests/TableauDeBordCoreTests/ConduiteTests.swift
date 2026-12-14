// Réunion des sources pendant un trajet (logique de src/app.js).
import Testing
@testable import TableauDeBordCore

private let min = 60000.0
private func roule(_ lat: Double, t: Double) -> PositionGPS { PositionGPS(lat: lat, lon: 2, precision: 5, vitesse: 20, cap: 0, t: t) }
private func arret(_ lat: Double, t: Double) -> PositionGPS { PositionGPS(lat: lat, lon: 2, precision: 5, vitesse: 0, cap: 0, t: t) }
private func boitier(rapport: String? = nil, vitesse: Double? = nil, puissance: Double? = nil, limite: Double?? = nil) -> DonneesTeslogic {
  var d = DonneesTeslogic(); d.rapport = rapport; d.vitesseKmh = vitesse; d.puissanceKw = puissance; d.limiteKmh = limite; return d
}

@Test("conduite : mise en P puis 5 min d'arrêt → nouveau trajet au redémarrage") func coupureParP() {
  var c = Conduite()
  c.recevoirPosition(roule(48, t: 0), maintenant: 0)
  c.recevoirPosition(roule(48.001, t: 5000), maintenant: 5000)
  let gare = c.recevoirBoitier(boitier(rapport: "P"), t: 6000)
  #expect(gare) // vient de se garer
  let court = c.recevoirPosition(roule(48.002, t: 5000 + 4 * min), maintenant: 5000 + 4 * min)
  #expect(!court) // manœuvre courte
  var d = Conduite()
  d.recevoirPosition(roule(48, t: 0), maintenant: 0)
  d.recevoirPosition(roule(48.001, t: 5000), maintenant: 5000)
  d.recevoirBoitier(boitier(rapport: "P"), t: 6000)
  d.recevoirBoitier(boitier(rapport: "D"), t: 5000 + 6 * min) // on repart : le boîtier passe en D
  let nouveau = d.recevoirPosition(roule(48.002, t: 5000 + 6 * min), maintenant: 5000 + 6 * min)
  #expect(nouveau)
  #expect(d.trajet.distanceM == 0) // trajet neuf
}
@Test("conduite : bouchon en D (boîtier) → pas coupé avant 30 min") func bouchon() {
  var c = Conduite()
  c.recevoirPosition(roule(48, t: 0), maintenant: 0)
  c.recevoirBoitier(boitier(rapport: "D"), t: 500)
  c.recevoirPosition(roule(48.001, t: 1000), maintenant: 1000)
  c.recevoirBoitier(boitier(rapport: "D"), t: 1500)
  let nouveau = c.recevoirPosition(roule(48.002, t: 1000 + 20 * min), maintenant: 1000 + 20 * min)
  #expect(!nouveau)
}
@Test("conduite : voiture endormie (Teslemetry) = garée") func endormie() {
  var c = Conduite()
  c.recevoirPosition(roule(48, t: 0), maintenant: 0)
  c.recevoirPosition(roule(48.001, t: 5000), maintenant: 5000)
  let gare = c.recevoirEtatVoiture("asleep")
  #expect(gare)
  let nouveau = c.recevoirPosition(roule(48.002, t: 5000 + 5 * min), maintenant: 5000 + 5 * min)
  #expect(nouveau)
}
@Test("conduite : boîtier prioritaire tant qu'il émet, puis retour au GPS et à Teslemetry") func prioriteBoitier() {
  var c = Conduite()
  c.recevoirPosition(roule(48, t: 0), maintenant: 0) // GPS : 72 km/h
  var m = MessageTesla(); m.donnees.puissanceKw = 30
  c.recevoirTesla(m, t: 0)
  c.recevoirBoitier(boitier(vitesse: 70, puissance: 25, limite: .some(80)), t: 0)
  var e = c.ecran(maintenant: 1000)
  #expect(e.vitesseKmh == 70); #expect(e.puissanceKw == 25); #expect(e.limiteKmh == 80); #expect(e.sourceLimite == .voiture)
  e = c.ecran(maintenant: 4000) // boîtier muet depuis plus de 3 s
  #expect(e.vitesseKmh == 72); #expect(e.puissanceKw == 30); #expect(e.limiteKmh == nil)
}
@Test("conduite : limitation Mapbox / OSM et nom de la route quand la voiture n'en connaît pas") func limiteRoute() {
  var c = Conduite()
  c.limite = LimiteRoute(limiteKmh: 110, ref: "A 6", nom: "Autoroute du Soleil"); c.sourceLimite = .mapbox
  c.recevoirBoitier(boitier(limite: .some(nil)), t: 0) // la voiture ne connaît pas de limitation
  let e = c.ecran(maintenant: 1000)
  #expect(e.limiteKmh == 110); #expect(e.sourceLimite == .mapbox); #expect(e.nomRoute == "A 6 · Autoroute du Soleil")
}
@Test("conduite : données Tesla anciennes masquées") func teslaAncienne() {
  var c = Conduite()
  var m = MessageTesla(); m.donnees.puissanceKw = 20; m.donnees.batteriePct = 64; m.donnees.regulateurKmh = .some(110)
  c.recevoirTesla(m, t: 0)
  #expect(c.ecran(maintenant: 10000).puissanceKw == 20)
  #expect(c.ecran(maintenant: 31000).puissanceKw == nil) // > 30 s
  #expect(c.ecran(maintenant: 31000).regulateurKmh == nil)
  #expect(c.ecran(maintenant: 9 * min).batteriePct == 64)
  #expect(c.ecran(maintenant: 11 * min).batteriePct == nil) // > 10 min
}
@Test("conduite : destination saisie → ouvrir la carte ; supprimée → fermer") func basculeNav() {
  var c = Conduite()
  var m = MessageTesla(); m.navigation.destinationNom = .some("Lyon"); m.navigation.minutesArrivee = .some(90)
  let ouvrir = c.recevoirTesla(m, t: 0).bascule
  #expect(ouvrir == .ouvrir)
  proche(c.ecran(maintenant: 30 * min).navigation.minutesArrivee, 60, 0.001) // décompte
  var fin = MessageTesla(); fin.navigation.destinationNom = .some(nil)
  let fermer = c.recevoirTesla(fin, t: 1000).bascule
  #expect(fermer == .fermer)
}
@Test("conduite : vent relatif à partir de la météo et du cap") func ventConduite() {
  var c = Conduite()
  c.recevoirPosition(roule(48, t: 0), maintenant: 0) // cap 0 (nord)
  c.meteo = Meteo(ventVientDe: 0, vitesseVent: 20, temperature: 7)
  let e = c.ecran(maintenant: 0)
  #expect(e.vent?.libelle == "Vent de face"); #expect(e.ventKmh == 20); #expect(e.temperature == 7)
}
@Test("conduite : résumé pour l'historique au dernier mouvement") func resumeHistorique() {
  var c = Conduite()
  c.recevoirPosition(roule(48, t: 0), maintenant: 0)
  #expect(c.resumePourHistorique(precedent: nil, maintenant: 0) == nil) // pas encore bougé
  c.recevoirPosition(roule(48.01, t: min), maintenant: min)
  c.recevoirPosition(arret(48.01, t: 5 * min), maintenant: 5 * min)
  let r = c.resumePourHistorique(precedent: nil, maintenant: 5 * min)
  #expect(r?.fin == min); proche(r?.distanceKm, 1.11, 0.01)
}

@Test("conduite : à pied après s'être garé (app restée ouverte) → pas de trajet") func aPied() {
  #expect(deplacementAPied(dernierRapport: "P", vitesseKmh: 5))
  #expect(!deplacementAPied(dernierRapport: "P", vitesseKmh: 40)) // en voiture : rapport P périmé
  #expect(!deplacementAPied(dernierRapport: "D", vitesseKmh: 5))
  #expect(!deplacementAPied(dernierRapport: nil, vitesseKmh: 5))
  var c = Conduite()
  c.recevoirPosition(roule(48, t: 0), maintenant: 0)
  c.recevoirPosition(roule(48.01, t: min), maintenant: min)
  c.recevoirBoitier(boitier(rapport: "P"), t: min + 1000)
  let km = c.trajet.distanceKm
  // marche à 5 km/h pendant 10 min (≈ 830 m)
  for i in 1...10 {
    let p = PositionGPS(lat: 48.01 + Double(i) * 0.00075, lon: 2, precision: 5, vitesse: 1.4, cap: 0, t: min + Double(i) * min)
    let nouveau = c.recevoirPosition(p, maintenant: p.t)
    #expect(!nouveau)
  }
  #expect(c.trajet.distanceKm == km); #expect(c.trajet.dernierMouvement == min)
  // retour à la voiture, rapport D : on roule de nouveau, nouveau trajet (garé plus de 5 min)
  c.recevoirBoitier(boitier(rapport: "D"), t: 12 * min)
  let nouveau = c.recevoirPosition(roule(48.02, t: 12 * min), maintenant: 12 * min)
  #expect(nouveau)
}
@Test("conduite : garé en P, boîtier hors de portée, puis RER → ignoré") func rer() {
  #expect(deplacementAPied(dernierRapport: "P", vitesseKmh: 90, boitierPerdu: true))
  #expect(!deplacementAPied(dernierRapport: "D", vitesseKmh: 90, boitierPerdu: true))
  var c = Conduite()
  c.recevoirPosition(roule(48, t: 0), maintenant: 0)
  c.recevoirPosition(roule(48.01, t: min), maintenant: min)
  c.recevoirBoitier(boitier(rapport: "P"), t: min + 1000) // garé à la gare, puis le boîtier ne répond plus
  let km = c.trajet.distanceKm
  for i in 1...5 { // RER à 90 km/h
    let p = PositionGPS(lat: 48.01 + Double(i) * 0.02, lon: 2, precision: 5, vitesse: 25, cap: 0, t: 10 * min + Double(i) * min)
    let nouveau = c.recevoirPosition(p, maintenant: p.t)
    #expect(!nouveau)
  }
  #expect(c.trajet.distanceKm == km)
  // retour à la voiture : le boîtier revient en D, nouveau trajet
  c.recevoirBoitier(boitier(rapport: "D"), t: 120 * min)
  let nouveau = c.recevoirPosition(roule(48.2, t: 120 * min), maintenant: 120 * min)
  #expect(nouveau)
}
@Test("conduite : départ au pas 2 h après s'être garé → nouveau trajet (pas la suite de l'ancien)") func departAuPas() {
  var c = Conduite()
  c.recevoirPosition(roule(48, t: 0), maintenant: 0)
  c.recevoirPosition(roule(48.01, t: min), maintenant: min)
  c.recevoirBoitier(boitier(rapport: "P"), t: min + 1000) // arrivé à la maison
  let fin = c.trajet.dernierMouvement
  // 2 h plus tard : retour à la voiture, boîtier reconnecté, passage en D, sortie de place au pas (3 km/h)
  c.recevoirBoitier(boitier(rapport: "D"), t: 120 * min)
  let auPas = PositionGPS(lat: 48.0105, lon: 2, precision: 5, vitesse: 0.8, cap: 0, t: 120 * min)
  let n1 = c.recevoirPosition(auPas, maintenant: auPas.t)
  #expect(!n1); #expect(c.trajet.dernierMouvement == fin) // l'ancien trajet ne s'allonge pas
  c.recevoirBoitier(boitier(rapport: "D"), t: 120 * min + 5000)
  let n2 = c.recevoirPosition(roule(48.011, t: 120 * min + 5000), maintenant: 120 * min + 5000)
  #expect(n2) // nouveau trajet
}
@Test("conduite : voiture endormie puis marche → ignorée") func endormieAPied() {
  var c = Conduite()
  c.recevoirPosition(roule(48, t: 0), maintenant: 0)
  c.recevoirPosition(roule(48.01, t: min), maintenant: min)
  c.recevoirEtatVoiture("asleep")
  let p = PositionGPS(lat: 48.02, lon: 2, precision: 5, vitesse: 1.4, cap: 0, t: 20 * min)
  c.recevoirPosition(p, maintenant: p.t)
  #expect(c.trajet.dernierMouvement == min)
}

@Test("conduite : alerte d'angle mort du boîtier, éteinte quand il se tait") func angleMortConduite() {
  var c = Conduite()
  var d = DonneesTeslogic(); d.angleMortGauche = true; d.angleMortDroit = false
  c.recevoirBoitier(d, t: 0)
  let e = c.ecran(maintenant: 1000)
  #expect(e.angleMortGauche); #expect(!e.angleMortDroit)
  #expect(!c.ecran(maintenant: 4000).angleMortGauche) // boîtier muet depuis plus de 3 s
}

@Test("conduite : zone de danger, son à l'entrée seulement") func zoneDangerConduite() {
  var c = Conduite()
  c.radars = [Radar(lat: 48.02, lon: 2, vmaKmh: 80, cles: "D607")] // zone de 2 km autour, sur la D 607
  c.limite = LimiteRoute(limiteKmh: 80, ref: "D 607") // la voiture roule sur la D 607, vers le nord
  c.recevoirPosition(roule(48, t: 0), maintenant: 0) // à 2,2 km
  #expect(!c.ecran(maintenant: 0).zoneDanger); #expect(!c.entreeZoneDanger)
  c.recevoirPosition(roule(48.005, t: 30000), maintenant: 30000) // à 1,7 km
  #expect(c.ecran(maintenant: 30000).zoneDanger); #expect(c.entreeZoneDanger)
  c.recevoirPosition(roule(48.01, t: 60000), maintenant: 60000)
  #expect(c.ecran(maintenant: 60000).zoneDanger); #expect(!c.entreeZoneDanger)
}
