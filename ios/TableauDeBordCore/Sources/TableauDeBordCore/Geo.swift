// Calculs géographiques de base (portage de src/lib/geo.js).
import Foundation

/// Un point sur la Terre, en degrés.
public struct Point: Equatable, Codable, Sendable {
  public var lat: Double
  public var lon: Double
  public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
}

let rTerre = 6371008.8 // rayon moyen de la Terre, en mètres
@inline(__always) func rad(_ d: Double) -> Double { d * .pi / 180 }
@inline(__always) func deg(_ r: Double) -> Double { r * 180 / .pi }

/// Distance en mètres entre deux points (formule de haversine).
public func distanceM(_ a: Point, _ b: Point) -> Double {
  let dLat = rad(b.lat - a.lat), dLon = rad(b.lon - a.lon)
  let h = pow(sin(dLat / 2), 2) + cos(rad(a.lat)) * cos(rad(b.lat)) * pow(sin(dLon / 2), 2)
  return 2 * rTerre * asin(min(1, h.squareRoot()))
}

/// Cap en degrés (0 = nord, 90 = est) pour aller de a vers b.
public func capDeg(_ a: Point, _ b: Point) -> Double {
  let φ1 = rad(a.lat), φ2 = rad(b.lat), dλ = rad(b.lon - a.lon)
  let y = sin(dλ) * cos(φ2)
  let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(dλ)
  return normaliser360(deg(atan2(y, x)))
}

/// Point situé à `distance` mètres de `depart`, dans la direction `cap` (degrés).
public func destination(_ depart: Point, cap: Double, distance: Double) -> Point {
  let δ = distance / rTerre, θ = rad(cap)
  let φ1 = rad(depart.lat), λ1 = rad(depart.lon)
  let φ2 = asin(sin(φ1) * cos(δ) + cos(φ1) * sin(δ) * cos(θ))
  let λ2 = λ1 + atan2(sin(θ) * sin(δ) * cos(φ1), cos(δ) - sin(φ1) * sin(φ2))
  return Point(lat: deg(φ2), lon: deg(λ2))
}

/// Ramène un angle dans [0, 360[.
public func normaliser360(_ a: Double) -> Double {
  let r = a.truncatingRemainder(dividingBy: 360)
  return r < 0 ? r + 360 : r
}

/// Écart signé de a vers b, dans ]-180, 180].
public func ecartAngle(_ a: Double, _ b: Double) -> Double {
  let d = normaliser360(b - a)
  return d > 180 ? d - 360 : d
}

/// Distance en mètres entre un point p et le segment [a, b], et cap du segment (a → b).
/// Projection plane locale : précise à quelques centimètres sur les petites distances.
public func pointSegment(_ p: Point, _ a: Point, _ b: Point) -> (distance: Double, cap: Double) {
  let kx = cos(rad(p.lat)) * rad(1) * rTerre // mètres par degré de longitude
  let ky = rad(1) * rTerre // mètres par degré de latitude
  let ax = (a.lon - p.lon) * kx, ay = (a.lat - p.lat) * ky
  let bx = (b.lon - p.lon) * kx, by = (b.lat - p.lat) * ky
  let dx = bx - ax, dy = by - ay
  let len2 = dx * dx + dy * dy
  let t = len2 == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len2))
  return (hypot(ax + t * dx, ay + t * dy), capDeg(a, b))
}
