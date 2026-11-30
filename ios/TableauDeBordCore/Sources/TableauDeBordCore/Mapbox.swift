// Limitation de vitesse Mapbox (API Map Matching) — portage de src/lib/mapbox.js.
// On envoie les dernières positions GPS ; Mapbox les recale sur la route et renvoie la vitesse maximale par portion.
import Foundation

public let traceMaxPoints = 8 // positions envoyées à chaque requête
public let traceEspacementM = 20.0 // écart minimal entre deux positions de la trace
public let quotaMensuelMax = 90000 // sécurité : le gratuit s'arrête à 100 000 requêtes par mois

/// Ajoute une position à la trace si elle est précise et assez loin de la précédente.
public func ajouterATrace(_ trace: [PositionGPS], _ p: PositionGPS) -> [PositionGPS] {
  if let prec = p.precision, prec > 40 { return trace }
  if let derniere = trace.last, distanceM(derniere.point, p.point) < traceEspacementM { return trace }
  return Array((trace + [p]).suffix(traceMaxPoints))
}

/// Comme encodeURIComponent en JavaScript.
func encoderComposant(_ s: String) -> String {
  let permis = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
  return s.addingPercentEncoding(withAllowedCharacters: permis) ?? s
}

/// Adresse de la requête Map Matching pour une trace (au moins 2 positions).
public func urlMapMatching(_ trace: [PositionGPS], jeton: String) -> String {
  let coords = trace.map { String(format: "%.6f,%.6f", $0.lon, $0.lat) }.joined(separator: ";")
  let rayons = trace.map { String(Int(arrondiJS(min(25, max(5, $0.precision ?? 10))))) }.joined(separator: ";")
  // Horodatages en secondes, strictement croissants (exigé par Mapbox).
  var precedent = -Double.infinity
  let temps = trace.map { p -> String in
    precedent = max((p.t / 1000).rounded(.down), precedent + 1)
    return String(Int(precedent))
  }.joined(separator: ";")
  // overview=full est exigé par Mapbox pour obtenir maxspeed (sinon erreur 422)
  return "https://api.mapbox.com/matching/v5/mapbox/driving/\(coords)"
    + "?annotations=maxspeed&overview=full&tidy=false&radiuses=\(rayons)&timestamps=\(temps)"
    + "&access_token=\(encoderComposant(jeton))"
}

/// Réponse Map Matching (seulement ce qui nous sert).
public struct ReponseMapMatching: Decodable, Sendable {
  public struct Vitesse: Decodable, Sendable {
    public var speed: Double?, unit: String?, unknown: Bool?, none: Bool?
    public init(speed: Double? = nil, unit: String? = nil, unknown: Bool? = nil, none: Bool? = nil) {
      self.speed = speed; self.unit = unit; self.unknown = unknown; self.none = none
    }
  }
  public struct Annotation: Decodable, Sendable { public var maxspeed: [Vitesse?]? }
  public struct Portion: Decodable, Sendable { public var summary: String?; public var annotation: Annotation? }
  public struct Recalage: Decodable, Sendable { public var confidence: Double?; public var legs: [Portion]? }
  public var code: String?
  public var matchings: [Recalage]?
}

/// Entrée « maxspeed » de Mapbox → km/h (nil si inconnue ou illimitée).
public func lireMaxspeedMapbox(_ e: ReponseMapMatching.Vitesse?) -> Double? {
  guard let e, e.unknown != true, e.none != true, let speed = e.speed else { return nil }
  return e.unit == "mph" ? arrondiJS(speed * 1.609344) : speed
}

/// Limitation à la position la plus récente (fin de la trace) ; nil si pas de recalage ou confiance trop faible.
public func limiteFinDeTrace(_ r: ReponseMapMatching, confianceMin: Double = 0.1) -> (limite: Double?, nom: String?)? {
  guard r.code == "Ok", let recalage = r.matchings?.last, (recalage.confidence ?? 1) >= confianceMin else { return nil }
  let portions = recalage.legs ?? []
  for portion in portions.reversed() {
    for v in (portion.annotation?.maxspeed ?? []).reversed() {
      if let v, v.unknown != true { return (lireMaxspeedMapbox(v), portion.summary.flatMap { $0.isEmpty ? nil : $0 }) }
    }
  }
  return (nil, portions.last?.summary.flatMap { $0.isEmpty ? nil : $0 })
}

/// Compteur de requêtes du mois en cours (remis à zéro au changement de mois).
public struct CompteurMapbox: Equatable, Codable, Sendable {
  public var mois: String, n: Int
  public init(mois: String, n: Int) { self.mois = mois; self.n = n }
}

func moisUTC(_ ms: Double) -> String {
  var cal = Calendar(identifier: .gregorian)
  cal.timeZone = TimeZone(identifier: "UTC")!
  let c = cal.dateComponents([.year, .month], from: Date(timeIntervalSince1970: ms / 1000))
  return String(format: "%04d-%02d", c.year!, c.month!)
}

public func compterRequete(_ compteur: CompteurMapbox?, maintenant: Double) -> CompteurMapbox {
  let mois = moisUTC(maintenant)
  return CompteurMapbox(mois: mois, n: (compteur?.mois == mois ? compteur!.n : 0) + 1)
}

public func quotaAtteint(_ compteur: CompteurMapbox?, maintenant: Double) -> Bool {
  guard let compteur else { return false }
  return compteur.mois == moisUTC(maintenant) && compteur.n >= quotaMensuelMax
}
