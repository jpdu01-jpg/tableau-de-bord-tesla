// Portage de tests/maxspeed.test.js
import Testing
@testable import TableauDeBordCore

@Test("maxspeed « 130 » → 130") func ms130() { #expect(lireMaxspeed("130") == 130) }
@Test("maxspeed « 50 mph » → 80 km/h") func msMph() { #expect(lireMaxspeed("50 mph") == 80) }
@Test("maxspeed « FR:urban » → 50") func msUrbain() { #expect(lireMaxspeed("FR:urban") == 50) }
@Test("maxspeed « FR:rural » → 80") func msRural() { #expect(lireMaxspeed("FR:rural") == 80) }
@Test("maxspeed « 90;110 » → 90") func msDouble() { #expect(lireMaxspeed("90;110") == 90) }
@Test("maxspeed « none » → nil") func msNone() { #expect(lireMaxspeed("none") == nil) }
@Test("maxspeed absent → nil") func msAbsent() { #expect(lireMaxspeed(nil) == nil) }
@Test("limitation par sens : forward") func sensForward() {
  #expect(limitePourSens(["maxspeed": "80", "maxspeed:forward": "70"], sensDirect: true) == 70)
}
@Test("limitation par sens : backward absent → maxspeed") func sensBackward() {
  #expect(limitePourSens(["maxspeed": "80", "maxspeed:forward": "70"], sensDirect: false) == 80)
}

// Deux voies parallèles d'autoroute (une par sens) et une bretelle.
let sud = RouteOSM(tags: ["highway": "motorway", "maxspeed": "130", "ref": "A 6"], geometrie: [Point(lat: 48.01, lon: 3.0), Point(lat: 48.0, lon: 3.0)])
let nord = RouteOSM(tags: ["highway": "motorway", "maxspeed": "110", "ref": "A 6"], geometrie: [Point(lat: 48.0, lon: 3.0003), Point(lat: 48.01, lon: 3.0003)])
let bretelle = RouteOSM(tags: ["highway": "motorway_link", "maxspeed": "70"], geometrie: [Point(lat: 48.0, lon: 3.0006), Point(lat: 48.01, lon: 3.0006)])
let routes = [sud, nord, bretelle]
let entreLesDeux = Point(lat: 48.005, lon: 3.00015)

@Test("roulant vers le sud → chaussée sud (130)") func versSud() { #expect(trouverRoute(routes, position: entreLesDeux, cap: 180)?.limite == 130) }
@Test("roulant vers le nord → chaussée nord (110)") func versNord() { #expect(trouverRoute(routes, position: entreLesDeux, cap: 0)?.limite == 110) }
@Test("aucune route proche → nil") func aucuneRoute() { #expect(trouverRoute(routes, position: Point(lat: 48.1, lon: 3.1), cap: 0) == nil) }
@Test("route à double sens : limitation backward en sens inverse") func doubleSens() {
  let r = RouteOSM(tags: ["highway": "primary", "maxspeed": "80", "maxspeed:backward": "50"], geometrie: [Point(lat: 48, lon: 3), Point(lat: 48.01, lon: 3)])
  #expect(trouverRoute([r], position: Point(lat: 48.005, lon: 3), cap: 180)?.limite == 50)
  #expect(trouverRoute([r], position: Point(lat: 48.005, lon: 3), cap: 0)?.limite == 80)
}
@Test("cap inconnu : la route la plus proche gagne") func capInconnu() {
  #expect(trouverRoute([sud, nord], position: Point(lat: 48.005, lon: 3.00002), cap: nil)?.route == sud)
}
