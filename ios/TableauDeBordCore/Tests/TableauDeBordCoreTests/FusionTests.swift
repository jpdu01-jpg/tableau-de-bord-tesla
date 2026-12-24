import Testing
@testable import TableauDeBordCore

private let depart = Point(lat: 48.4, lon: 2.7), pLyon = Point(lat: 45.76, lon: 4.83), nice = Point(lat: 43.7, lon: 7.26)
private let versLyon = [depart, pLyon]
private func msg(_ nom: String?, _ pos: Point?, trace: [Point]?? = nil, kw: Double? = nil) -> MessageTesla {
  var m = MessageTesla()
  m.navigation.destinationNom = .some(nom); m.navigation.destinationPos = .some(pos); m.navigation.trace = trace; m.donnees.puissanceKw = kw
  return m
}

@Test("fusion : une seule source, message inchangé") func fusionSeule() {
  let m = msg("Lyon", pLyon, trace: .some(versLyon), kw: 12), b = msg("Lyon", pLyon, kw: 20)
  var f = FusionTesla(), g = FusionTesla()
  let r = f.parTeslemetry(m, t: 0), s = g.parBluetooth(b, t: 0)
  #expect(r.navigation == m.navigation); #expect(r.donnees == m.donnees)
  #expect(s.navigation == b.navigation); #expect(s.donnees == b.donnees)
}
@Test("fusion : Bluetooth prioritaire, Teslemetry ajoute l'itinéraire une seule fois") func fusionPriorite() {
  var f = FusionTesla()
  _ = f.parBluetooth(msg("Lyon", pLyon), t: 0)
  var m = msg("Lyon", pLyon, trace: .some(versLyon), kw: 5)
  m.donnees.regulateurKmh = .some(130); m.donnees.rapport = "P"
  let r = f.parTeslemetry(m, t: 1000)
  #expect(r.navigation.vide); #expect(r.donnees.regulateurKmh == .some(130)); #expect(r.donnees.rapport == nil); #expect(r.donnees.puissanceKw == nil)
  egal(f.parBluetooth(MessageTesla(), t: 1500).navigation.trace, nil) // charge : rien à ajouter
  egal(f.parBluetooth(msg("Lyon", pLyon), t: 2000).navigation.trace, .some(versLyon))
  egal(f.parBluetooth(msg("Lyon", pLyon), t: 3000).navigation.trace, nil)
  let nouveau = [depart, destination(depart, cap: 90, distance: 900), pLyon] // la voiture a recalculé
  var recalcul = MessageTesla(); recalcul.navigation.trace = .some(nouveau)
  _ = f.parTeslemetry(recalcul, t: 3500)
  egal(f.parBluetooth(msg("Lyon", pLyon), t: 4000).navigation.trace, .some(nouveau))
}
@Test("fusion : itinéraire d'une autre destination ignoré") func fusionAutre() {
  var f = FusionTesla()
  _ = f.parTeslemetry(msg("Lyon", pLyon, trace: .some(versLyon)), t: 0)
  egal(f.parBluetooth(msg("Nice", nice), t: 1000).navigation.trace, nil)
}
@Test("fusion : Bluetooth perdu, Teslemetry redonne la destination") func fusionPerdu() {
  var f = FusionTesla()
  _ = f.parBluetooth(msg("Lyon", pLyon), t: 0)
  _ = f.parTeslemetry(msg("Nice", nice), t: 1000)
  var minutes = MessageTesla(); minutes.navigation.minutesArrivee = .some(50)
  let t = FusionTesla.bluetoothValideMs
  #expect(!f.bluetoothRecent(t))
  let r = f.parTeslemetry(minutes, t: t).navigation
  #expect(r.destinationNom == .some("Nice")); #expect(r.destinationPos == .some(nice)); #expect(r.minutesArrivee == .some(50))
  egal(f.parTeslemetry(minutes, t: t + 1000).navigation, minutes.navigation) // ensuite, seulement les changements
}
@Test("fusion : destination supprimée, l'itinéraire calculé disparaît") func fusionSupprimee() {
  var c = Conduite(), f = FusionTesla()
  c.recevoirTesla(f.parTeslemetry(msg("Lyon", pLyon), t: 0), t: 0)
  c.recevoirItineraire(versLyon)
  egal(c.recevoirTesla(f.parTeslemetry(msg(nil, nil), t: 1000), t: 1000).bascule, .fermer)
}
