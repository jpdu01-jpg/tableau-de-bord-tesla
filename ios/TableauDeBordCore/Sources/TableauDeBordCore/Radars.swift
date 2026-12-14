// Portage de src/lib/radars.js : zones de danger autour des radars fixes de vitesse (liste radars.json,
// fabriquée par outils/radars.py). La loi interdit d'indiquer l'emplacement précis d'un radar : l'app affiche
// seulement « Zone de danger » sur une longue portion de route autour de lui, jamais sa position, sa distance
// ni son type.
import Foundation

/// Radar fixe de vitesse : position et vitesse maximale autorisée à son emplacement (km/h, parfois inconnue).
public struct Radar: Sendable, Equatable {
  public var lat, lon: Double
  public var vmaKmh: Double?
  public init(lat: Double, lon: Double, vmaKmh: Double?) { self.lat = lat; self.lon = lon; self.vmaKmh = vmaKmh }
}

/// Radars fixes de vitesse de France (fichier radars.json, le même que data/radars.json de l'app web).
public let radarsFrance: [Radar] = {
  guard let url = Bundle.module.url(forResource: "radars", withExtension: "json"),
        let donnees = try? Data(contentsOf: url),
        let liste = try? JSONDecoder().decode([[Double?]].self, from: donnees) else { return [] }
  return liste.compactMap { r in
    guard r.count >= 2, let lat = r[0], let lon = r[1] else { return nil }
    return Radar(lat: lat, lon: lon, vmaKmh: r.count > 2 ? r[2] : nil)
  }
}()

/// Marge de sortie : on quitte la zone 10 % plus loin qu'on n'y entre, pour qu'elle ne clignote pas en bordure.
public let margeSortieZone = 1.1
private let mParDegreLat = 111320.0

/// Rayon de la zone autour d'un radar, selon la vitesse maximale autorisée à son emplacement (inconnue : route).
public func rayonZoneM(_ vmaKmh: Double?) -> Double {
  guard let v = vmaKmh else { return 2000 }
  if v >= 110 { return 4000 } // autoroute, voie rapide
  if v >= 70 { return 2000 } // route
  return 300 // ville
}

/// Suit l'entrée et la sortie des zones de danger. `entree` n'est vrai qu'au moment où l'on entre (pour le son).
public func suivreZoneDanger(_ position: Point?, radars: [Radar], dedans: Bool = false) -> (dedans: Bool, entree: Bool) {
  guard let position, !radars.isEmpty else { return (false, false) }
  let marge = dedans ? margeSortieZone : 1
  for radar in radars {
    let r = rayonZoneM(radar.vmaKmh) * marge
    if abs(radar.lat - position.lat) * mParDegreLat > r { continue } // tri rapide : trop au nord ou au sud
    if distanceM(position, Point(lat: radar.lat, lon: radar.lon)) <= r { return (true, !dedans) }
  }
  return (false, false)
}
