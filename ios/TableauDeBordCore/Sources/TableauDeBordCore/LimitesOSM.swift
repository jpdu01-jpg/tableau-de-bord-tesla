// Limitations de vitesse OpenStreetMap et choix de la route suivie (portage de src/lib/maxspeed.js).
import Foundation

// Limitations « implicites » françaises quand OSM indique une catégorie au lieu d'un nombre.
let implicites: [String: Double] = [
  "FR:motorway": 130, "FR:rural": 80, "FR:urban": 50, "FR:zone30": 30,
  "FR:zone20": 20, "FR:living_street": 20, "FR:walk": 6,
]

/// Valeur OSM « maxspeed » → km/h, ou nil si inconnue ou non chiffrée (« none », « signals »…).
public func lireMaxspeed(_ valeur: String?) -> Double? {
  guard let valeur else { return nil }
  let v = (valeur.split(separator: ";", omittingEmptySubsequences: false).first.map(String.init) ?? "")
    .trimmingCharacters(in: .whitespaces) // « 90;110 » : on garde la première valeur
  if let n = implicites[v] { return n }
  guard let m = v.wholeMatch(of: /(\d+(?:\.\d+)?)\s*([mM][pP][hH])?/), let n = Double(m.1) else { return nil }
  return m.2 != nil ? arrondiJS(n * 1.609344) : n
}

/// Une route OpenStreetMap telle que renvoyée par Overpass.
public struct RouteOSM: Equatable, Sendable {
  public var tags: [String: String]
  public var geometrie: [Point]
  public init(tags: [String: String], geometrie: [Point]) { self.tags = tags; self.geometrie = geometrie }
}

/// Limitation applicable selon le sens de circulation (sensDirect = dans le sens de dessin de la route).
public func limitePourSens(_ tags: [String: String], sensDirect: Bool) -> Double? {
  let specifique = sensDirect ? tags["maxspeed:forward"] : tags["maxspeed:backward"]
  return lireMaxspeed(specifique ?? tags["maxspeed"])
}

func sensUnique(_ tags: [String: String]) -> Bool {
  tags["oneway"] == "yes" || tags["oneway"] == "1" || tags["highway"] == "motorway" || tags["junction"] == "roundabout"
}

public struct RouteTrouvee: Equatable, Sendable {
  public var route: RouteOSM
  public var distance: Double
  public var limite: Double?
}

/// Route la plus probable pour une position et un cap (nil si inconnu). nil si aucune route à moins de distanceMax m.
public func trouverRoute(_ routes: [RouteOSM], position: Point, cap: Double?, distanceMax: Double = 40) -> RouteTrouvee? {
  var meilleur: (score: Double, route: RouteOSM, distance: Double, sensDirect: Bool)?
  for route in routes {
    let g = route.geometrie
    guard g.count >= 2 else { continue }
    for i in 0..<(g.count - 1) {
      let (distance, capSegment) = pointSegment(position, g[i], g[i + 1])
      if distance > distanceMax { continue }
      // Pénalité si la route ne va pas dans la même direction que la voiture.
      var sensDirect = true, ecart = 0.0
      if let cap {
        let direct = abs(ecartAngle(cap, capSegment))
        let inverse = abs(ecartAngle(cap, capSegment + 180))
        if sensUnique(route.tags) {
          ecart = direct // on ne peut pas rouler à contresens
        } else {
          sensDirect = direct <= inverse
          ecart = min(direct, inverse)
        }
      }
      let bretelle = (route.tags["highway"] ?? "").hasSuffix("_link") ? 8.0 : 0
      let score = distance + ecart / 3 + bretelle // 30° d'écart ≈ 10 m d'éloignement
      if meilleur == nil || score < meilleur!.score { meilleur = (score, route, distance, sensDirect) }
    }
  }
  guard let m = meilleur else { return nil }
  return RouteTrouvee(route: m.route, distance: m.distance, limite: limitePourSens(m.route.tags, sensDirect: m.sensDirect))
}
