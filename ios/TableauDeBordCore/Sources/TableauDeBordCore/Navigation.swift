// Calculs de l'écran de navigation (portage de src/lib/navigation.js).
//
// La Tesla envoie l'itinéraire dans le champ RouteLine. Format observé : texte base64 → message protobuf →
// champ n° 1 = polyligne Google, précision 6. Le tracé ne couvre que l'étape en cours (jusqu'au prochain arrêt).
// Par sécurité, on accepte aussi une polyligne en base64 seule, ou une polyligne en clair.
import Foundation

enum ErreurPolyligne: Error { case tronquee, caractereInvalide }

/// Décode une polyligne au format Google (octets ASCII).
public func decoderPolyline(_ octets: [UInt8], precision: Int = 6) throws -> [Point] {
  let facteur = pow(10, Double(precision))
  var points: [Point] = [], i = 0, lat = 0, lon = 0
  func lireNombre() throws -> Int {
    var resultat = 0, decalage = 0, octet = 0
    repeat {
      guard i < octets.count else { throw ErreurPolyligne.tronquee }
      octet = Int(octets[i]) - 63
      i += 1
      guard (0...63).contains(octet) else { throw ErreurPolyligne.caractereInvalide }
      resultat |= (octet & 0x1f) << decalage
      decalage += 5
    } while octet >= 0x20
    return resultat & 1 != 0 ? ~(resultat >> 1) : resultat >> 1
  }
  while i < octets.count {
    lat += try lireNombre()
    lon += try lireNombre()
    points.append(Point(lat: Double(lat) / facteur, lon: Double(lon) / facteur))
  }
  return points
}

public func decoderPolyline(_ texte: String, precision: Int = 6) throws -> [Point] {
  try decoderPolyline(Array(texte.utf8), precision: precision)
}

/// Encode une polyligne au format Google (sert aux tests et au mode démo).
public func encoderPolyline(_ points: [Point], precision: Int = 6) -> String {
  let facteur = pow(10, Double(precision))
  var texte = "", latPrec = 0, lonPrec = 0
  func ecrire(_ n: Int) {
    var v = n < 0 ? ~(n << 1) : n << 1
    while v >= 0x20 {
      texte.append(Character(UnicodeScalar(UInt8((0x20 | (v & 0x1f)) + 63))))
      v >>= 5
    }
    texte.append(Character(UnicodeScalar(UInt8(v + 63))))
  }
  for p in points {
    let lat = Int(arrondiJS(p.lat * facteur)), lon = Int(arrondiJS(p.lon * facteur))
    ecrire(lat - latPrec)
    ecrire(lon - lonPrec)
    latPrec = lat
    lonPrec = lon
  }
  return texte
}

/// Un tracé est plausible si toutes ses coordonnées sont sur la Terre.
func plausible(_ points: [Point]) -> Bool {
  points.count >= 2 && points.allSatisfy { abs($0.lat) <= 90 && abs($0.lon) <= 180 }
}

/// Lit le champ n° 1 (texte) d'un message protobuf, ou nil s'il est absent.
func champ1Protobuf(_ octets: [UInt8]) throws -> [UInt8]? {
  var i = 0
  func varint() throws -> Int {
    var v = 0, mult = 1, o: UInt8 = 0
    repeat {
      guard i < octets.count else { throw ErreurPolyligne.tronquee }
      o = octets[i]
      i += 1
      v += Int(o & 0x7f) * mult
      mult *= 128
    } while o & 0x80 != 0
    return v
  }
  while i < octets.count {
    let cle = try varint()
    switch cle % 8 {
    case 0: _ = try varint()
    case 1: i += 8
    case 5: i += 4
    case 2:
      let longueur = try varint()
      guard i + longueur <= octets.count else { throw ErreurPolyligne.tronquee }
      let contenu = Array(octets[i..<(i + longueur)])
      i += longueur
      if cle / 8 == 1 { return contenu }
    default: throw ErreurPolyligne.caractereInvalide
    }
  }
  return nil
}

/// Tracé de l'itinéraire Tesla (champ RouteLine) → points, ou nil si pas d'itinéraire / illisible.
public func decoderRouteLine(_ valeur: String?) -> [Point]? {
  guard let valeur, valeur.count >= 4 else { return nil }
  var essais: [() throws -> [UInt8]?] = []
  if let donnees = Data(base64Encoded: valeur) {
    let octets = [UInt8](donnees)
    essais.append { try champ1Protobuf(octets) } // base64 → protobuf → polyligne
    essais.append { octets } // base64 → polyligne
  }
  essais.append { Array(valeur.utf8) } // polyligne en clair
  for essai in essais {
    if let texte = try? essai(), !texte.isEmpty, let points = try? decoderPolyline(texte), plausible(points) {
      return points
    }
  }
  return nil
}

/// Navigation de la voiture, telle que l'app la garde.
public struct EtatNavigation: Equatable, Sendable {
  public var destinationNom: String?
  public var destinationPos: Point?
  public var trace: [Point]?
  public var minutesArrivee: Double?
  public var kmArrivee: Double?
  public var retardTraficMin: Double?
  public var batterieArriveePct: Double?
  public init() {}

  /// Une navigation est en cours si la voiture a une destination ou un itinéraire.
  public var active: Bool { destinationNom != nil || !(trace ?? []).isEmpty }
}

/// Changements reçus : nil = champ non reçu ; .some(nil) = reçu vide (plus de destination).
public struct ChangementsNavigation: Equatable, Sendable {
  public var destinationNom: String??
  public var destinationPos: Point??
  public var trace: [Point]??
  public var minutesArrivee: Double??
  public var kmArrivee: Double??
  public var retardTraficMin: Double??
  public var batterieArriveePct: Double??
  public var vide: Bool { self == ChangementsNavigation() }
}

/// Champs Tesla de navigation (unités américaines) → changements pour l'app. Seuls les champs présents comptent.
public func navigationDepuisChamps(_ champs: ChampsTesla) -> ChangementsNavigation {
  var d = ChangementsNavigation()
  if let v = champs["DestinationName"] { d.destinationNom = .some(v.texte.flatMap { $0.isEmpty ? nil : $0 }) }
  if let v = champs["DestinationLocation"] { d.destinationPos = .some(v.position) }
  if let v = champs["RouteLine"] { d.trace = .some(decoderRouteLine(v.texte)) }
  if let v = champs["MinutesToArrival"] { d.minutesArrivee = .some(v.nombre) }
  if let v = champs["MilesToArrival"] { d.kmArrivee = .some(v.nombre.map { $0 * mileKm }) }
  if let v = champs["RouteTrafficMinutesDelay"] { d.retardTraficMin = .some(v.nombre) }
  if let v = champs["ExpectedEnergyPercentAtTripArrival"] { d.batterieArriveePct = .some(v.nombre) }
  return d
}

extension EtatNavigation {
  /// Applique les changements reçus (les champs non reçus gardent leur valeur).
  public mutating func appliquer(_ c: ChangementsNavigation) {
    if let v = c.destinationNom { destinationNom = v }
    if let v = c.destinationPos { destinationPos = v }
    if let v = c.trace { trace = v }
    if let v = c.minutesArrivee { minutesArrivee = v }
    if let v = c.kmArrivee { kmArrivee = v }
    if let v = c.retardTraficMin { retardTraficMin = v }
    if let v = c.batterieArriveePct { batterieArriveePct = v }
  }
}

public enum Bascule: Sendable { case ouvrir, fermer }

/// Bascule automatique : ouvre la carte quand une destination apparaît, la ferme quand elle disparaît.
public func basculeAuto(avaitDestination: Bool, aDestination: Bool) -> Bascule? {
  if !avaitDestination && aDestination { return .ouvrir }
  if avaitDestination && !aDestination { return .fermer }
  return nil
}

/// Heure d'arrivée à partir de maintenant (ms) et des minutes restantes.
public func heureArrivee(maintenantMs: Double, minutes: Double?) -> Date? {
  guard let minutes, minutes.isFinite, minutes >= 0 else { return nil }
  return Date(timeIntervalSince1970: (maintenantMs + minutes * 60000) / 1000)
}

/// Zoom de la carte selon la vitesse : proche en ville, plus large sur autoroute.
public func zoomPourVitesse(_ kmh: Double?) -> Double {
  let v = min(max(kmh ?? 0, 0), 150)
  return 16.5 - v / 150 * 2.5 // 16,5 à l'arrêt → 14 à 150 km/h
}

/// Caméra de la carte native : sens de la marche vers le haut, voiture dans le bas de l'écran (on voit loin devant,
/// et elle reste au-dessus du bandeau d'informations),
/// plus large quand on roule vite (même progression que le zoom de la carte web).
public struct CameraCarte: Equatable, Sendable {
  public var centre: Point
  public var distanceM: Double // distance de la caméra au centre, en mètres
  public var cap: Double
  public var inclinaison: Double
}

public func cameraCarte(position: Point, cap: Double?, vitesseKmh: Double?) -> CameraCarte {
  // zoom 16,5 (arrêt) → 500 m ; chaque niveau de zoom en moins double la distance (≈ 2,8 km à 150 km/h)
  let distance = 500 * pow(2, 16.5 - zoomPourVitesse(vitesseKmh))
  let centre = cap.map { destination(position, cap: $0, distance: distance * 0.12) } ?? position
  return CameraCarte(centre: centre, distanceM: distance, cap: cap ?? 0, inclinaison: 50)
}
