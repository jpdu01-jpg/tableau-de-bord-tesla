// Itinéraire calculé par l'app (Mapbox Directions) quand la voiture ne donne que sa destination (Bluetooth).
// La voiture calcule le sien avec son propre service : le tracé peut différer. Pour s'en approcher, on demande plusieurs
// itinéraires et on garde celui dont la longueur est la plus proche de la distance restante annoncée par la voiture.
// Portage de Itineraire.kt.
import Foundation

public struct Itineraire: Equatable, Sendable {
  public var trace: [Point]
  public var km, minutes: Double
}

/// Adresse de la requête. `cap` : sens de la marche (évite un demi-tour au départ), nil à l'arrêt.
public func urlItineraire(depart: Point, cap: Double?, arrivee: Point, jeton: String) -> String {
  func p(_ x: Point) -> String { String(format: "%.6f,%.6f", x.lon, x.lat) }
  let sens = cap.map { "&bearings=\(Int(normaliser360(arrondiJS($0)))),45;" } ?? ""
  return "https://api.mapbox.com/directions/v5/mapbox/driving-traffic/\(p(depart));\(p(arrivee))"
    + "?alternatives=true&geometries=polyline6&overview=full\(sens)&access_token=\(encoderComposant(jeton))"
}

/// Itinéraires proposés par Mapbox, le plus rapide d'abord ; liste vide si aucun ou réponse illisible.
public func lireItineraires(_ reponse: Data) -> [Itineraire] {
  let json = (try? JSONSerialization.jsonObject(with: reponse)) as? [String: Any]
  return (json?["routes"] as? [[String: Any]] ?? []).compactMap { r in
    guard let g = r["geometry"] as? String, let trace = try? decoderPolyline(g), trace.count >= 2,
          let m = (r["distance"] as? NSNumber)?.doubleValue, let s = (r["duration"] as? NSNumber)?.doubleValue else { return nil }
    return Itineraire(trace: trace, km: m / 1000, minutes: s / 60)
  }
}

/// Celui qui ressemble le plus au trajet de la voiture ; le plus rapide si elle n'annonce pas de distance.
public func choisirItineraire(_ propositions: [Itineraire], kmVoiture: Double?) -> Itineraire? {
  guard let kmVoiture else { return propositions.first }
  return propositions.min { abs($0.km - kmVoiture) < abs($1.km - kmVoiture) }
}

/// Distance de la voiture au tracé, en mètres.
func distanceTraceM(_ p: Point, _ trace: [Point]) -> Double {
  zip(trace, trace.dropFirst()).map { pointSegment(p, $0, $1).distance }.min() ?? .infinity
}

/// Décide quand demander un nouvel itinéraire : nouvelle destination, ou voiture sortie du tracé.
/// `attendreVoiture` (avec Teslemetry) : laisse 15 s à la voiture pour donner le sien avant d'en calculer un.
public struct SuiviItineraire: Sendable {
  public static let ecartMaxM = 60.0
  public static let delaiMinMs = 15000.0 // aussi le délai avant un nouvel essai après un échec
  private let attendreVoiture: Bool
  private var traceVoiture: [Point]?
  private var destination: Point?
  private var trace: [Point]?
  private var derniereDemande = -Double.infinity
  private var ecarts = 0 // positions consécutives hors du tracé
  public init(attendreVoiture: Bool = false) { self.attendreVoiture = attendreVoiture }

  /// À chaque position GPS : true s'il faut demander un itinéraire maintenant.
  public mutating func faut(_ p: PositionGPS, arrivee: Point?, maintenant: Double) -> Bool {
    guard let arrivee else {
      destination = nil
      trace = nil
      return false
    }
    if destination.map({ distanceM($0, arrivee) > 50 }) ?? true { // nouvelle destination
      destination = arrivee
      trace = traceVoiture.flatMap { meneA($0, arrivee) ? $0 : nil }
      ecarts = 0
      derniereDemande = maintenant
      return trace == nil && !attendreVoiture
    }
    if let prec = p.precision, prec > 40 { return false } // position trop vague pour conclure
    ecarts = trace.map { distanceTraceM(p.point, $0) > Self.ecartMaxM } == true ? ecarts + 1 : 0
    if (trace == nil || ecarts >= 3) && maintenant - derniereDemande >= Self.delaiMinMs {
      derniereDemande = maintenant
      ecarts = 0
      return true
    }
    return false
  }

  /// Aucun tracé pour la destination actuelle.
  public var sansTrace: Bool { trace == nil }
  public mutating func recu(_ i: Itineraire) { trace = i.trace }

  /// Itinéraire donné par la voiture elle-même (Teslemetry) ; liste vide : elle n'en a plus.
  public mutating func fourni(_ t: [Point]) {
    traceVoiture = t.isEmpty ? nil : t
    if !t.isEmpty { trace = t }
    ecarts = 0
  }
}
