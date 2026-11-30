// Portage de tests/geo.test.js
import Testing
@testable import TableauDeBordCore

let paris = Point(lat: 48.8566, lon: 2.3522)
let lyon = Point(lat: 45.764, lon: 4.8357)

@Test("distance Paris → Lyon ≈ 392 km") func distanceParisLyon() { proche(distanceM(paris, lyon) / 1000, 392, 2) }
@Test("distance nulle pour un même point") func distanceNulle() { #expect(distanceM(paris, paris) == 0) }
@Test("cap plein nord = 0°") func capNord() { proche(capDeg(Point(lat: 48, lon: 2), Point(lat: 49, lon: 2)), 0, 0.01) }
@Test("cap plein est ≈ 90°") func capEst() { proche(capDeg(Point(lat: 0, lon: 2), Point(lat: 0, lon: 3)), 90, 0.01) }
@Test("cap initial Paris → Lyon ≈ 150,5°") func capParisLyon() { proche(capDeg(paris, lyon), 150.5, 0.5) }
@Test("destination : 1 km au sud-est, puis distance et cap retrouvés") func destinationAllerRetour() {
  let b = destination(paris, cap: 135, distance: 1000)
  proche(distanceM(paris, b), 1000, 0.5)
  proche(capDeg(paris, b), 135, 0.1)
}
@Test("normaliser360 de -90 = 270") func normaliser() { #expect(normaliser360(-90) == 270) }
@Test("écart d'angle 350° → 10° = +20°") func ecartPositif() { #expect(ecartAngle(350, 10) == 20) }
@Test("écart d'angle 10° → 350° = -20°") func ecartNegatif() { #expect(ecartAngle(10, 350) == -20) }
@Test("point à ~111 m d'un segment nord-sud") func pointProcheSegment() {
  let r = pointSegment(Point(lat: 48.5, lon: 2.0015), Point(lat: 48, lon: 2), Point(lat: 49, lon: 2))
  proche(r.distance, 110.7, 1)
  proche(r.cap, 0, 0.01)
}
@Test("point au-delà de l'extrémité : distance à l'extrémité") func pointAuDela() {
  let a = Point(lat: 48, lon: 2), b = Point(lat: 48.001, lon: 2), p = Point(lat: 48.002, lon: 2)
  proche(pointSegment(p, a, b).distance, distanceM(p, b), 0.5)
}
