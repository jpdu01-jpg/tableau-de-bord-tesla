// Portage de src/lib/radars.js : zones de danger autour des radars fixes de vitesse (liste radars.json,
// fabriquée par outils/radars.py). La loi interdit d'indiquer l'emplacement précis d'un radar : l'app affiche
// seulement « Zone de danger » sur une longue portion de route avant lui et un peu après, jamais sa position,
// sa distance ni son type. Une zone ne s'ouvre que pour un radar devant la voiture, sur la route où elle roule,
// et, si un itinéraire est suivi dans la Tesla, sur cet itinéraire.
import Foundation

/// Radar fixe de vitesse : position, vitesse maximale autorisée (km/h, parfois inconnue), clés de sa route
/// (« D607|N7 », nil si aucune route reconnue).
public struct Radar: Sendable, Equatable, Decodable {
  public var lat, lon: Double
  public var vmaKmh: Double?
  public var cles: String?
  public init(lat: Double, lon: Double, vmaKmh: Double?, cles: String? = nil) {
    self.lat = lat; self.lon = lon; self.vmaKmh = vmaKmh; self.cles = cles
  }
  /// Ligne du fichier : [lat, lon, vma, clés]
  public init(from decoder: Decoder) throws {
    var c = try decoder.unkeyedContainer()
    lat = try c.decode(Double.self)
    lon = try c.decode(Double.self)
    vmaKmh = c.isAtEnd ? nil : try c.decodeNil() ? nil : try c.decode(Double.self)
    cles = c.isAtEnd ? nil : try c.decodeNil() ? nil : try c.decode(String.self)
  }
  var point: Point { Point(lat: lat, lon: lon) }
}

/// Radars fixes de vitesse de France (fichier radars.json, le même que data/radars.json de l'app web).
public let radarsFrance: [Radar] = {
  guard let url = Bundle.module.url(forResource: "radars", withExtension: "json"),
        let donnees = try? Data(contentsOf: url),
        let liste = try? JSONDecoder().decode([Radar].self, from: donnees) else { return [] }
  return liste
}()

/// Marge de sortie : on quitte la zone 10 % plus loin qu'on n'y entre, pour qu'elle ne clignote pas en bordure.
public let margeSortieZone = 1.1
/// Radar « devant » : à moins de 60° du cap de la voiture (la route peut tourner un peu d'ici au radar).
public let ecartDevantDeg = 60.0
/// Zone déjà ouverte : gardée tant que le radar n'est pas passé derrière (virages).
public let ecartGardeDeg = 100.0
/// Après le radar, la zone reste encore 500 m : sa fin ne doit pas révéler l'emplacement du radar.
public let apresRadarM = 500.0
/// L'itinéraire de la Tesla passe par le radar s'il en passe à moins de 80 m (positions parfois à ± 50 m).
public let itineraireMaxM = 80.0
private let mParDegreLat = 111320.0

/// Rayon de la zone autour d'un radar, selon la vitesse maximale autorisée à son emplacement (inconnue : route).
public func rayonZoneM(_ vmaKmh: Double?) -> Double {
  guard let v = vmaKmh else { return 2000 }
  if v >= 110 { return 4000 } // autoroute, voie rapide
  if v >= 70 { return 2000 } // route
  return 300 // ville
}

/// « D 607 » → « D607 », « Avenue de Fontainebleau » → « AVENUEDEFONTAINEBLEAU » (comme outils/radars.py).
public func cleRoute(_ texte: String) -> String {
  let sansAccents = texte.applyingTransform(.stripDiacritics, reverse: false) ?? texte
  return String(sansAccents.uppercased().unicodeScalars.filter { ("A"..."Z").contains($0) || ("0"..."9").contains($0) })
}

/// Clés de la route où roule la voiture : numéro(s) et nom (OpenStreetMap ou Mapbox, séparés par « ; » ou « , »).
public func clesRouteVoiture(_ route: LimiteRoute?) -> Set<String> {
  let morceaux = [route?.ref, route?.nom].compactMap { $0 }.flatMap { $0.split(whereSeparator: { $0 == ";" || $0 == "," }) }
  return Set(morceaux.map { cleRoute(String($0)) }.filter { !$0.isEmpty })
}

/// Même route : une clé en commun. nil si on ne peut pas savoir (route du radar ou de la voiture inconnue).
public func memeRoute(_ clesRadar: String?, _ clesVoiture: Set<String>) -> Bool? {
  guard let clesRadar, !clesVoiture.isEmpty else { return nil }
  return clesRadar.split(separator: "|").contains { clesVoiture.contains(String($0)) }
}

/// L'itinéraire passe-t-il par le radar ?
public func itinerairePasse(_ radar: Point, _ trace: [Point]) -> Bool {
  guard trace.count >= 2 else { return false }
  for i in 1..<trace.count where pointSegment(radar, trace[i - 1], trace[i]).distance <= itineraireMaxM { return true }
  return false
}

/// Suit l'entrée et la sortie des zones de danger. `radarEnCours` : numéro du radar de la zone ouverte.
/// `entree` n'est vrai qu'au moment où une zone s'ouvre (pour le son).
public func suivreZoneDanger(position: Point?, cap: Double?, route: LimiteRoute?, trace: [Point]?,
                             radars: [Radar], radarEnCours: Int? = nil) -> (radar: Int?, dedans: Bool, entree: Bool) {
  guard let position, !radars.isEmpty else { return (nil, false, false) }

  // Zone ouverte : gardée jusqu'à 500 m après le radar (ou si la voiture s'en éloigne nettement)
  if let i = radarEnCours, radars.indices.contains(i) {
    let r = radars[i]
    let d = distanceM(position, r.point)
    let devant = cap.map { abs(ecartAngle($0, capDeg(position, r.point))) <= ecartGardeDeg } ?? true
    if d <= rayonZoneM(r.vmaKmh) * margeSortieZone && (devant || d <= apresRadarM) { return (i, true, false) }
  }

  // Nouvelle zone : radar proche, devant, sur la même route, et sur l'itinéraire s'il y en a un
  guard let cap else { return (nil, false, false) } // à l'arrêt, le GPS ne donne pas de cap
  let clesVoiture = clesRouteVoiture(route)
  let trace = (trace?.count ?? 0) >= 2 ? trace : nil
  for (i, r) in radars.enumerated() {
    let rayon = rayonZoneM(r.vmaKmh)
    if abs(r.lat - position.lat) * mParDegreLat > rayon { continue } // tri rapide : trop au nord ou au sud
    if distanceM(position, r.point) > rayon { continue }
    if abs(ecartAngle(cap, capDeg(position, r.point))) > ecartDevantDeg { continue }
    // Toujours sur la route du radar (route inconnue : pas de zone) ; avec un itinéraire, il doit aussi y passer
    if memeRoute(r.cles, clesVoiture) != true { continue }
    if let trace, !itinerairePasse(r.point, trace) { continue }
    return (i, true, true)
  }
  return (nil, false, false)
}
